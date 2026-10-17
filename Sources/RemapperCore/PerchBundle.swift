import Foundation
import CryptoKit
import CommonCrypto

/// The text of one keyboard's macros. Macros can hold passwords, so they only ever leave Perch inside a backup that is
/// sealed with a passphrase.
public struct MacroBlob: Codable, Equatable, Sendable {
    public var count: Int
    public var data: Data
    public init(count: Int, data: Data) { self.count = count; self.data = data }
}

public enum BackupError: Error, LocalizedError, Equatable {
    case notABackup
    case newerFormat(Int)
    case tooLarge
    case wrongPassphrase
    case needsPassphrase
    case noMacros
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .notABackup: return "That file is not a Perch backup."
        case .newerFormat(let v): return "That backup was made by a newer Perch (format \(v)). Update Perch to read it."
        case .tooLarge: return "That file is too large to be a Perch backup."
        case .wrongPassphrase: return "That passphrase did not open the macros in this backup."
        case .needsPassphrase: return "This backup holds sealed macros. Enter its passphrase to include them."
        case .noMacros: return "This backup has no macros."
        case .damaged(let why): return "That backup is damaged: \(why)"
        }
    }
}

/// A backup file: plain, readable JSON (so it can be opened, diffed and moved to another Mac, or one day another system).
/// It carries the same items that sync carries. Macros are included only when a passphrase seals them.
public struct PerchBundle: Codable, Equatable, Sendable {
    public static let format = "perch-backup"
    public static let currentSchema = 1
    public static let maximumBytes = 8 * 1024 * 1024
    public static let defaultIterations = 600_000

    public struct Sealed: Codable, Equatable, Sendable {
        public var kdf: String
        public var iterations: Int
        public var salt: Data
        public var box: Data
    }

    public var format: String
    public var schemaVersion: Int
    public var createdAt: Date
    public var appVersion: String
    public var host: String
    public var items: [String: JSONValue]
    public var sealedMacros: Sealed?

    public init(createdAt: Date, appVersion: String, host: String, items: [String: JSONValue], sealedMacros: Sealed? = nil) {
        self.format = Self.format; self.schemaVersion = Self.currentSchema
        self.createdAt = createdAt; self.appVersion = appVersion; self.host = host; self.items = items; self.sealedMacros = sealedMacros
    }

    public var hasMacros: Bool { sealedMacros != nil }

    // MARK: Making one

    /// Macros are written only when `passphrase` is given and not empty; otherwise they are left out entirely.
    public static func make(items: [String: JSONValue], macros: [String: MacroBlob] = [:], passphrase: String? = nil, appVersion: String, host: String,
                            date: Date = Date(), iterations: Int = defaultIterations) throws -> PerchBundle {
        var bundle = PerchBundle(createdAt: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)), appVersion: appVersion, host: host, items: items)
        if let passphrase, !passphrase.isEmpty, !macros.isEmpty {
            var salt = Data(count: 16)
            let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
            guard status == errSecSuccess else { throw BackupError.damaged("no random numbers available to seal the macros") }
            let key = try derive(passphrase, salt: salt, iterations: iterations)
            let plain = try encoder().encode(macros)
            let box = try AES.GCM.seal(plain, using: key, authenticating: header(salt)).combined!
            bundle.sealedMacros = Sealed(kdf: "pbkdf2-hmac-sha256", iterations: iterations, salt: salt, box: box)
        }
        return bundle
    }

    // MARK: Opening one

    /// Check a file before anything is read from it.
    public static func read(_ data: Data) throws -> PerchBundle {
        guard data.count <= maximumBytes else { throw BackupError.tooLarge }
        struct Head: Decodable { var format: String?; var schemaVersion: Int? }
        guard let head = try? decoder().decode(Head.self, from: data), head.format == format else { throw BackupError.notABackup }
        if let v = head.schemaVersion, v > currentSchema { throw BackupError.newerFormat(v) }
        do { return try decoder().decode(PerchBundle.self, from: data) }
        catch { throw BackupError.damaged(error.localizedDescription) }
    }

    /// The macros, if there are any and the passphrase is right.
    public func macros(passphrase: String) throws -> [String: MacroBlob] {
        guard let sealed = sealedMacros else { throw BackupError.noMacros }
        guard sealed.kdf == "pbkdf2-hmac-sha256", (1...5_000_000).contains(sealed.iterations), sealed.salt.count >= 8 else { throw BackupError.damaged("the macro seal is not one this Perch understands") }
        let key = try Self.derive(passphrase, salt: sealed.salt, iterations: sealed.iterations)
        do {
            let box = try AES.GCM.SealedBox(combined: sealed.box)
            let plain = try AES.GCM.open(box, using: key, authenticating: Self.header(sealed.salt))
            return try Self.decoder().decode([String: MacroBlob].self, from: plain)
        } catch is CryptoKitError { throw BackupError.wrongPassphrase }
        catch { throw BackupError.damaged(error.localizedDescription) }
    }

    public func data() throws -> Data { try Self.encoder().encode(self) }

    // MARK: Plumbing

    private static func header(_ salt: Data) -> Data { Data("perch-backup/macros/1".utf8) + salt }

    private static func derive(_ passphrase: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let pass = Array(passphrase.utf8)
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.map { Int8(bitPattern: $0) }, pass.count,
                                 saltBytes.bindMemory(to: UInt8.self).baseAddress!, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &out, out.count)
        }
        guard status == kCCSuccess else { throw BackupError.damaged("the passphrase could not be turned into a key") }
        return SymmetricKey(data: out)
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }
    static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

// MARK: - Restoring

/// What putting a backup (or a synced copy) onto this Mac would change, before anything is touched.
public struct RestorePreview: Equatable, Sendable {
    public enum Kind: String, Sendable { case added, changed, removed }
    public struct Entry: Equatable, Sendable, Identifiable {
        public var key: String
        public var kind: Kind
        /// For a keyboard, the key-by-key changes in words. Never includes macro text.
        public var details: [SnapshotChange]
        public var id: String { key }
    }
    public var entries: [Entry]
    public var isEmpty: Bool { entries.isEmpty }
    public func count(_ kind: Kind) -> Int { entries.filter { $0.kind == kind }.count }
}

public enum BackupRestore {
    /// Whether applying `items` removes a missing item from this Mac (device and profile items do; the rest are left alone).
    public static func removesWhenMissing(_ key: String) -> Bool { key.hasPrefix("device/") || key.hasPrefix("profile/") }

    public static func preview(incoming: [String: JSONValue], current: [String: JSONValue],
                               naming: (String) -> SnapshotDiff.Naming = { _ in SnapshotDiff.Naming() }) -> RestorePreview {
        var entries: [RestorePreview.Entry] = []
        for key in Set(incoming.keys).union(current.keys).sorted() {
            switch (current[key], incoming[key]) {
            case (nil, let new?):
                _ = new; entries.append(.init(key: key, kind: .added, details: []))
            case (let old?, let new?) where old != new:
                entries.append(.init(key: key, kind: .changed, details: keyboardDetails(key, old, new, naming)))
            case (_?, nil) where removesWhenMissing(key):
                entries.append(.init(key: key, kind: .removed, details: []))
            default: break
            }
        }
        return RestorePreview(entries: entries)
    }

    private static func keyboardDetails(_ key: String, _ old: JSONValue, _ new: JSONValue, _ naming: (String) -> SnapshotDiff.Naming) -> [SnapshotChange] {
        guard key.hasPrefix("keyboard/"),
              let a = try? old.decoded(KeyboardSyncState.self), let b = try? new.decoded(KeyboardSyncState.self) else { return [] }
        let id = String(key.dropFirst("keyboard/".count))
        let before = DeviceSnapshot(deviceID: id, deviceName: a.name, reason: .manual, keyboard: a.state())
        let after = DeviceSnapshot(deviceID: id, deviceName: b.name, reason: .manual, keyboard: b.state())
        return SnapshotDiff.between(before, after, naming: naming(id))
    }
}

// MARK: - Backup files on disk

public enum BackupFiles {
    public static let fileExtension = "perch"

    /// `perch-backup-2026-10-17-093042-<host>.perch` for a backup asked for, `perch-auto-...` for the daily one.
    public static func name(automatic: Bool, date: Date, host: String, calendar: Calendar = .current) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_AU_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let safe = String(host.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(32))
        return "perch-\(automatic ? "auto" : "backup")-\(f.string(from: date))-\(safe).\(fileExtension)"
    }

    /// `name`, or the same with `-2`, `-3`... before the extension, so a backup never replaces another file.
    public static func unique(_ name: String, exists: (String) -> Bool) -> String {
        guard exists(name) else { return name }
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 2
        while exists("\(stem)-\(n).\(ext)") { n += 1 }
        return "\(stem)-\(n).\(ext)"
    }

    /// Whether a file name is one of the daily automatic ones. Only these are ever pruned.
    public static func isAutomatic(_ name: String) -> Bool { name.hasPrefix("perch-auto-") && name.hasSuffix("." + fileExtension) }

    /// The automatic backups to delete so only the newest `keep` remain. Backups made by hand are never touched.
    public static func toDelete(_ files: [(name: String, date: Date)], keep: Int) -> [String] {
        let automatic = files.filter { isAutomatic($0.name) }.sorted { $0.date > $1.date }
        return automatic.dropFirst(max(keep, 1)).map(\.name)
    }

    /// Whether today already has an automatic backup (so there is one a day at most).
    public static func hasAutomatic(on day: Date, among files: [(name: String, date: Date)], calendar: Calendar = .current) -> Bool {
        files.contains { isAutomatic($0.name) && calendar.isDate($0.date, inSameDayAs: day) }
    }
}
