import Foundation
import Testing
@testable import RemapperCore

@Suite("Backup")
struct BackupTests {
    private let items: [String: JSONValue] = ["global/gate": .string("x"), "device/istPro/settings": .string("a")]
    private let macros = ["kbd-1": MacroBlob(count: 2, data: Data("hunter2 password".utf8))]

    private func make(passphrase: String?, macros: [String: MacroBlob]? = nil) throws -> PerchBundle {
        try PerchBundle.make(items: items, macros: macros ?? self.macros, passphrase: passphrase, appVersion: "1.0", host: "Studio", iterations: 1000)
    }

    @Test func aBackupWithoutAPassphraseNeverContainsMacros() throws {
        for pass in [nil, ""] as [String?] {
            let bundle = try make(passphrase: pass)
            #expect(!bundle.hasMacros)
            let text = String(decoding: try bundle.data(), as: UTF8.self)
            #expect(!text.contains("hunter2") && !text.contains("sealedMacros"))
        }
    }

    @Test func sealedMacrosOpenWithThePassphraseAndOnlyThat() throws {
        let bundle = try make(passphrase: "correct horse")
        let file = try bundle.data()
        #expect(!String(decoding: file, as: UTF8.self).contains("hunter2"))                              // not readable in the file
        let reopened = try PerchBundle.read(file)
        #expect(reopened == bundle && reopened.items == items)
        #expect(try reopened.macros(passphrase: "correct horse") == macros)
        #expect(throws: BackupError.wrongPassphrase) { try reopened.macros(passphrase: "wrong") }
        #expect(throws: BackupError.noMacros) { try make(passphrase: nil).macros(passphrase: "x") }
    }

    @Test func aTamperedSealIsRefusedNotMisread() throws {
        var bundle = try make(passphrase: "pw")
        bundle.sealedMacros!.box[bundle.sealedMacros!.box.count - 3] ^= 0xFF
        #expect(throws: BackupError.wrongPassphrase) { try bundle.macros(passphrase: "pw") }
        bundle.sealedMacros!.iterations = 999_999_999                                                     // a hostile file cannot make Perch spin
        #expect(throws: BackupError.self) { try bundle.macros(passphrase: "pw") }
    }

    @Test func eachSealUsesFreshRandomness() throws {
        let a = try make(passphrase: "pw"), b = try make(passphrase: "pw")
        #expect(a.sealedMacros!.salt != b.sealedMacros!.salt && a.sealedMacros!.box != b.sealedMacros!.box)
    }

    @Test func onlyRealCompatibleFilesAreRead() throws {
        #expect(throws: BackupError.notABackup) { try PerchBundle.read(Data("{}".utf8)) }
        #expect(throws: BackupError.notABackup) { try PerchBundle.read(Data("nonsense".utf8)) }
        #expect(throws: BackupError.notABackup) { try PerchBundle.read(Data(#"{"format":"perch-sync"}"#.utf8)) }
        #expect(throws: BackupError.newerFormat(9)) { try PerchBundle.read(Data(#"{"format":"perch-backup","schemaVersion":9}"#.utf8)) }
        #expect(throws: BackupError.tooLarge) { try PerchBundle.read(Data(count: PerchBundle.maximumBytes + 1)) }
        #expect(throws: BackupError.self) { try PerchBundle.read(Data(#"{"format":"perch-backup","schemaVersion":1}"#.utf8)) }   // right label, missing body
        let file = String(decoding: try make(passphrase: nil).data(), as: UTF8.self)
        #expect(file.contains("\"format\" : \"perch-backup\"") && file.contains("\"host\" : \"Studio\""))   // readable, labelled JSON
    }

    // MARK: Restore preview

    @Test func aPreviewSaysWhatWouldChangeAndLeavesTheRestAlone() {
        let current: [String: JSONValue] = ["global/gate": .string("old"), "device/a/settings": .string("1"), "profile/any/x": .string("p"), "registry/z": .string("r"), "same": .string("s")]
        let incoming: [String: JSONValue] = ["global/gate": .string("new"), "device/b/settings": .string("2"), "same": .string("s")]
        let preview = BackupRestore.preview(incoming: incoming, current: current)
        func kinds() -> [String: RestorePreview.Kind] { Dictionary(uniqueKeysWithValues: preview.entries.map { ($0.key, $0.kind) }) }
        #expect(kinds() == ["global/gate": .changed, "device/b/settings": .added, "device/a/settings": .removed, "profile/any/x": .removed])
        #expect(preview.entries.contains { $0.key == "registry/z" } == false)                              // kept: restore does not delete these
        #expect(BackupRestore.preview(incoming: current, current: current).isEmpty)
    }

    @Test func aKeyboardChangeIsShownKeyByKeyWithoutMacroText() throws {
        func item(_ codes: [UInt16]) throws -> JSONValue {
            let state = KeyboardState(vendorID: 0x4F57, productID: 0x4110, protocolVersion: 12, layers: 1, rows: 1, cols: 2, codes: codes, macroCount: 1, macros: Data("secret".utf8))
            return try JSONValue.of(KeyboardSyncState(name: "Alice", state: state))
        }
        let preview = BackupRestore.preview(incoming: ["keyboard/k": try item([4, 6])], current: ["keyboard/k": try item([4, 5])])
        #expect(preview.entries.count == 1 && preview.entries[0].kind == .changed)
        let words = preview.entries[0].details.map(\.text).joined(separator: " ")
        #expect(!preview.entries[0].details.isEmpty && !words.contains("secret"))
    }

    // MARK: Files

    @Test func automaticBackupsArePrunedAndManualOnesNeverAre() {
        let day: (Int) -> Date = { Date(timeIntervalSince1970: 1_800_000_000 + Double($0) * 86_400) }
        let files = (0..<5).map { (name: "perch-auto-\($0)-studio.perch", date: day($0)) } + [(name: "perch-backup-old-studio.perch", date: day(-100))]
        #expect(Set(BackupFiles.toDelete(files, keep: 2)) == ["perch-auto-0-studio.perch", "perch-auto-1-studio.perch", "perch-auto-2-studio.perch"])
        #expect(BackupFiles.toDelete(files, keep: 99).isEmpty)
        #expect(BackupFiles.toDelete(files, keep: 0).count == 4)                                          // never prunes to nothing
        #expect(BackupFiles.hasAutomatic(on: day(3), among: files))
        #expect(!BackupFiles.hasAutomatic(on: day(30), among: files))
    }

    @Test func aBackupNeverTakesAnotherFilesName() {
        let taken: Set<String> = ["a.perch", "a-2.perch"]
        #expect(BackupFiles.unique("b.perch") { taken.contains($0) } == "b.perch")
        #expect(BackupFiles.unique("a.perch") { taken.contains($0) } == "a-3.perch")
    }

    @Test func fileNamesAreSafeAndSortable() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Australia/Melbourne")!
        let date = cal.date(from: DateComponents(year: 2026, month: 10, day: 17, hour: 9, minute: 5))!
        #expect(BackupFiles.name(automatic: false, date: date, host: "Paul's MacBook Pro/..", calendar: cal) == "perch-backup-2026-10-17-090500-paul-s-macbook-pro---.perch")
        #expect(BackupFiles.isAutomatic(BackupFiles.name(automatic: true, date: date, host: "x", calendar: cal)))
    }
}
