import Foundation
import Testing
@testable import RemapperCore

/// A stand-in for an STM32 in its ROM bootloader: 128 pages of 2 KiB from 0x08000000, with the same state machine.
final class FakeSTM32: DFUTransport {
    var flash = [UInt8](repeating: 0xFF, count: 128 * 2048)
    let base: UInt32 = 0x0800_0000
    var state = DFU.State.idle
    var statusCode: UInt8 = 0
    var pointer: UInt32 = 0x0800_0000
    var busyOnce = false
    var log: [String] = []
    var started = false
    var failWriteAfter: Int?          // refuse to program once this many blocks have been written
    var corruptWrites = false         // silently store the wrong byte, so only a read-back catches it
    var protected = false
    var stallNextStatus = 0           // fail this many GETSTATUS requests with a stall, like some STM32L4 bootloaders do
    var brokenDownloadState = false   // answer a finished download with "idle" instead of "download idle"
    var outOfOrder: [String] = []     // requests the real state machine would reject
    private var writes = 0
    var erased: [UInt32] = []

    func out(_ request: UInt8, value: UInt16, data: [UInt8]) throws {
        switch request {
        case DFU.Request.clearStatus: statusCode = 0; state = .idle; log.append("clear")
        case DFU.Request.abort: state = .idle; log.append("abort")
        case DFU.Request.download:
            if value == 0 && data.isEmpty { started = true; state = .manifest; log.append("leave"); return }
            if value == 0 {
                let address = data.count == 5 ? UInt32(data[1]) | UInt32(data[2]) << 8 | UInt32(data[3]) << 16 | UInt32(data[4]) << 24 : 0
                switch data[0] {
                case 0x21: pointer = address; log.append(String(format: "set 0x%08X", address))
                case 0x41:
                    let page = (address - base) / 2048
                    for i in 0..<2048 { flash[Int(page) * 2048 + i] = 0xFF }
                    erased.append(address); log.append(String(format: "erase 0x%08X", address))
                default: statusCode = 0x0F
                }
            } else {
                writes += 1
                if let limit = failWriteAfter, writes > limit { statusCode = 0x06; state = .error; return }
                let at = Int(pointer - base) + (Int(value) - 2) * 2048
                for (i, b) in data.enumerated() { flash[at + i] = corruptWrites && at + i == 100 ? b ^ 0x01 : b }
                log.append("write \(data.count)")
            }
            state = .downloadBusy; busyOnce = true
        default: break
        }
    }

    func `in`(_ request: UInt8, value: UInt16, length: Int) throws -> [UInt8] {
        switch request {
        case DFU.Request.getStatus:
            if stallNextStatus > 0 { stallNextStatus -= 1; throw DFUError("stalled") }
            if state == .downloadBusy, busyOnce { busyOnce = false; return [statusCode, 1, 0, 0, state.rawValue, 0] }
            if state == .downloadBusy { state = brokenDownloadState ? .idle : .downloadIdle }
            return [statusCode, 1, 0, 0, state.rawValue, 0]
        case DFU.Request.upload:
            if state != .idle && state != .uploadIdle { outOfOrder.append("upload in state \(state)"); statusCode = 0x0F; state = .error; return [] }
            if protected { statusCode = 0x08; state = .error; return [] }
            state = .uploadIdle
            let at = Int(pointer - base) + (Int(value) - 2) * 2048
            return Array(flash[at..<min(at + length, flash.count)])
        default: return []
        }
    }
}

@Suite("DfuSe flashing")
struct DfuSeTests {
    private let memory = DfuSeMemory.parse("@Internal Flash  /0x08000000/128*0002Kg")!

    /// A plausible firmware: a RAM stack pointer, a Thumb reset vector inside flash, then filler.
    private func image(bytes: Int = 9000) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: bytes)
        data.replaceSubrange(0..<8, with: [0x00, 0x04, 0x00, 0x20, 0x1D, 0x81, 0x00, 0x08])
        for i in 8..<bytes { data[i] = UInt8(truncatingIfNeeded: i &* 31 &+ 7) }
        return data
    }

    private func flasher(_ device: FakeSTM32) -> DfuSeFlasher { DfuSeFlasher(transport: device, transferSize: 2048, memory: memory, pause: { _ in }) }

    @Test func theLayoutStringIsUnderstood() {
        #expect(memory.segments.count == 1 && memory.segments[0].pageSize == 2048 && memory.segments[0].pages == 128)
        #expect(memory.segments[0].readable && memory.segments[0].erasable && memory.segments[0].writable)
        #expect(memory.totalBytes == 256 * 1024)
        let mixed = DfuSeMemory.parse("@Internal Flash  /0x08000000/04*016Kg,01*064Kg,07*128Kg")
        #expect(mixed?.segments.map(\.pageSize) == [16384, 65536, 131072])
        #expect(mixed?.segments[1].start == 0x0801_0000)
        #expect(DfuSeMemory.parse("@Option Bytes  /0x1FFF7800/01*040 e")?.segments.first?.writable == true)
        #expect(DfuSeMemory.parse("not a layout") == nil)
    }

    @Test func aStatusReplyIsRead() {
        let s = DFU.status(from: [0, 0x10, 0x01, 0, 4, 0])
        #expect(s?.pollMilliseconds == 0x110 && s?.state == .downloadBusy && s?.code == 0)
        #expect(DFU.status(from: [0, 1]) == nil)
    }

    @Test func aFirmwareFileIsFlashedReadBackAndStarted() throws {
        let device = FakeSTM32(), file = image()
        try flasher(device).flash(image: file, base: 0x0800_0000)
        #expect(Array(device.flash[0..<file.count]) == file)
        #expect(device.started)
        #expect(device.erased == [0x0800_0000, 0x0800_0800, 0x0800_1000, 0x0800_1800, 0x0800_2000])       // 9000 bytes: five pages, no more
        #expect(device.flash[file.count...].allSatisfy { $0 == 0xFF } || device.flash[(5 * 2048)...].allSatisfy { $0 == 0xFF })
        #expect(device.log.last == "leave")
    }

    @Test func nothingBeyondTheImageIsErased() throws {
        let device = FakeSTM32()
        for i in 0..<device.flash.count { device.flash[i] = 0xAA }
        try flasher(device).flash(image: image(bytes: 4096), base: 0x0800_0000)
        #expect(device.erased.count == 2)
        #expect(device.flash[(2 * 2048)...].allSatisfy { $0 == 0xAA })                       // later pages untouched
    }

    @Test func aFailedWriteStopsBeforeTheKeyboardIsStarted() {
        let device = FakeSTM32(); device.failWriteAfter = 2
        #expect(throws: DFUError.self) { try flasher(device).flash(image: image(), base: 0x0800_0000) }
        #expect(!device.started)
    }

    @Test func aWriteThatDoesNotReadBackIsCaughtAndNotStarted() {
        let device = FakeSTM32(); device.corruptWrites = true
        do { try flasher(device).flash(image: image(), base: 0x0800_0000); Issue.record("should have failed") }
        catch let error as DFUError { #expect(error.message.contains("did not read back the same") && error.message.contains("NOT been started")) }
        catch { Issue.record("wrong error \(error)") }
        #expect(!device.started)
    }

    @Test func aDryRunReadsButNeverWrites() throws {
        let device = FakeSTM32()
        for i in 0..<64 { device.flash[i] = UInt8(i) }
        let before = device.flash
        let (plan, current) = try flasher(device).check(image: image(), base: 0x0800_0000)
        #expect(plan == DfuSeFlasher.Plan(erasePages: 5, chunks: 5, bytes: 9000))
        #expect(current == Array(before[0..<64]))
        #expect(device.flash == before && device.erased.isEmpty && !device.started)
        #expect(!device.log.contains { $0.hasPrefix("write") || $0.hasPrefix("erase") || $0 == "leave" })
    }

    @Test func aProtectedChipCannotBeCheckedOrFlashed() {
        let device = FakeSTM32(); device.protected = true
        #expect(throws: DFUError.self) { _ = try flasher(device).check(image: image(), base: 0x0800_0000) }
    }

    @Test func aLeftOverErrorIsClearedFirst() throws {
        let device = FakeSTM32(); device.state = .error; device.statusCode = 0x0E
        try flasher(device).prepare()
        #expect(device.state == .idle && device.statusCode == 0)
    }

    @Test func theWrongKindOfFileIsRefusedBeforeAnythingHappens() {
        func problems(_ data: [UInt8]) -> [String] { FirmwareImageCheck.problems(in: data, base: 0x0800_0000, memory: memory) }
        #expect(problems(image()).isEmpty)
        #expect(problems(Array("UF2\n".utf8) + [UInt8](repeating: 0, count: 8000)).contains { $0.contains("UF2") })
        #expect(problems([UInt8](repeating: 0xFF, count: 9000)).contains { $0.contains("STM32") })                  // blank: no stack pointer
        #expect(!problems([UInt8](repeating: 0, count: 100)).isEmpty)                                              // too small
        #expect(problems(image(bytes: 300 * 1024)).contains { $0.contains("does not fit") })
        var badReset = image(); badReset[4] = 0x1C                                                                  // even address: not Thumb
        #expect(!problems(badReset).isEmpty)
        let device = FakeSTM32()
        #expect(throws: DFUError.self) { try flasher(device).flash(image: image(bytes: 300 * 1024), base: 0x0800_0000) }
        #expect(device.log.isEmpty)                                                                                 // nothing was sent
    }

    @Test func buildDatesAndTheDowngradeGuard() {
        let installed = FirmwareBuild.parseKeychron("v1.0.5 2025-03-14-09:30:00")
        #expect(installed.version == "1.0.5" && installed.date != nil)
        let at: (Double) -> Date = { installed.date!.addingTimeInterval($0) }
        // Exact: from the date inside the file.
        #expect(FirmwareAge.exact(fileBuilt: at(86_400 * 30), installed: installed) == .newer)
        #expect(FirmwareAge.exact(fileBuilt: at(-86_400 * 130), installed: installed) == .older)
        #expect(FirmwareAge.exact(fileBuilt: at(-3600), installed: installed) == .older)              // an hour older is still older
        #expect(FirmwareAge.exact(fileBuilt: at(20), installed: installed) == .same)
        #expect(FirmwareAge.exact(fileBuilt: nil, installed: installed) == .unknown)
        // Rough: from a publish date, only a clear day or more counts as newer.
        #expect(FirmwareAge.rough(fileDate: at(86_400 * 3), installed: installed) == .newer)
        #expect(FirmwareAge.rough(fileDate: at(-3600), installed: installed) == .uncertain)
        #expect(FirmwareAge.rough(fileDate: at(-86_400 * 3), installed: installed) == .older)
        #expect(FirmwareAge.newer.needsOverride == false && FirmwareAge.same.needsOverride == false)
        #expect([FirmwareAge.older, .uncertain, .unknown].allSatisfy { $0.needsOverride })
        #expect(FirmwareBuild.parseKeychron("v1.0.0").date == nil)
    }

    @Test func aFirmwareFileCarriesItsOwnBuildDate() {
        var image = [UInt8](repeating: 0xFF, count: 5000)
        image.replaceSubrange(300..<319, with: Array("2024-11-09-10:47:01".utf8))
        image.replaceSubrange(900..<919, with: Array("2024-11-09-10:41:22".utf8))
        image.replaceSubrange(2000..<2019, with: Array("1999-01-01-00:00:00".utf8))             // not plausible
        let date = FirmwareBuild.embeddedDate(in: image)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(date == calendar.date(from: DateComponents(year: 2024, month: 11, day: 9, hour: 10, minute: 47, second: 1)))
        #expect(FirmwareBuild.embeddedDate(in: [UInt8](repeating: 0, count: 100)) == nil)
    }

    @Test func versionsAreReadTheWayQwertyKeysAndVIAWriteThem() {
        // VIA's version value: 0x00000105 is 1.0.5.
        #expect(QMKFirmwareVersions.format(0x105) == "1.0.5")
        #expect(QMKFirmwareVersions.standard(from: VIA.pad([0x02, 0x04, 0, 0, 0x01, 0x05])) == "1.0.5")
        #expect(QMKFirmwareVersions.standard(from: VIA.pad([0x02, 0x04, 0, 0, 0, 0])) == nil)
        let reply = VIA.pad([0x08, 66, 100, 3, 0, 0, 0x01, 0x05, 0, 0, 0x01, 0x04, 0, 0, 0x01, 0x04])
        #expect(QMKFirmwareVersions.alice(from: reply) == ["1.0.5", "1.0.4", "1.0.4"])
        #expect(QMKFirmwareVersions.describe(["1.0.5", "1.0.4", "1.0.4"]) == "Host v1.0.5 · Left half v1.0.4 · Right half v1.0.4")
        #expect(QMKFirmwareVersions.alice(from: VIA.pad([0xFF])) == nil)
    }

    @Test func keychronsDFUInfoNamesTheChipAndBootloader() {
        let chip = Array("STM32L432".utf8)
        let reply = VIA.pad([0xA7, 0x02, 0, 1, UInt8(chip.count)] + chip + [2, 1, 1])
        let info = Keychron.dfuInfo(from: reply)
        #expect(info?.chip == "STM32L432" && info?.bootloader == .stm32)
        #expect(Keychron.dfuInfo(from: VIA.pad([0xFF, 0x02])) == nil)
        #expect(VIA.bootloaderJump().prefix(2) == [0x0B, 0])
    }

    @Test func theBootloadersDescriptorsGiveItsInterfaceAndTransferSize() {
        // A configuration with one DFU interface and four alternate settings (flash, option bytes, OTP, device feature), like an STM32's.
        var config: [UInt8] = [0x09, 0x02, 0x00, 0x00, 0x01, 0x01, 0x00, 0xC0, 0x32]
        for (alt, name) in [(0, 4), (1, 5), (2, 6), (3, 3)] { config += [0x09, 0x04, 0x00, UInt8(alt), 0x00, 0xFE, 0x01, 0x02, UInt8(name)] }
        config += [0x09, 0x21, 0x0B, 0xFF, 0x00, 0x00, 0x08, 0x1A, 0x01]
        let info = DFUDescriptors.parse(configuration: config)
        #expect(info?.interface == 0 && info?.transferSize == 2048)
        #expect(info?.alternates.map(\.setting) == [0, 1, 2, 3] && info?.alternates.first?.nameIndex == 4)
        #expect(DFUDescriptors.parse(configuration: [0x09, 0x02, 0x09, 0x00, 0x01, 0x01, 0x00, 0xC0, 0x32]) == nil)         // no DFU interface
    }

    @Test func aStringDescriptorIsDecoded() {
        let text = "@Internal Flash  /0x08000000/128*0002Kg"
        let utf16 = Array(text.utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        let descriptor = [UInt8(2 + utf16.count), 0x03] + utf16
        #expect(DFUDescriptors.string(from: descriptor) == text)
        #expect(DfuSeMemory.parse(DFUDescriptors.string(from: descriptor) ?? "")?.totalBytes == 256 * 1024)
        #expect(DFUDescriptors.string(from: [2, 3]) == nil)
    }

    @Test func leavingUpdateModeWritesNothing() throws {
        let device = FakeSTM32(), before = device.flash
        try flasher(device).startExistingFirmware(at: 0x0800_0000)
        #expect(device.started && device.flash == before && device.erased.isEmpty)
    }

    @Test func aStalledStatusRequestIsRetriedLikeDfuUtilDoes() throws {
        let device = FakeSTM32(); device.stallNextStatus = 2
        try flasher(device).flash(image: image(bytes: 4096), base: 0x0800_0000)
        #expect(device.started && device.outOfOrder.isEmpty)
        let stubborn = FakeSTM32(); stubborn.stallNextStatus = 50
        #expect(throws: DFUError.self) { try flasher(stubborn).flash(image: image(bytes: 4096), base: 0x0800_0000) }
        #expect(!stubborn.started)
    }

    @Test func aDeviceThatAnswersInAnUnexpectedStateStopsTheUpdate() {
        let device = FakeSTM32(); device.brokenDownloadState = true
        do { try flasher(device).flash(image: image(), base: 0x0800_0000); Issue.record("should have stopped") }
        catch let error as DFUError { #expect(error.message.contains("did not expect")) }
        catch { Issue.record("wrong error \(error)") }
        #expect(!device.started)
    }

    @Test func readingFollowsTheOrderTheBootloaderRequires() throws {
        let device = FakeSTM32()
        _ = try flasher(device).read(from: 0x0800_0000, count: 5000)
        #expect(device.outOfOrder.isEmpty)
    }

    @Test func statusCodesFollowTheDFUSpecification() {
        #expect(DFU.message(forStatus: 0x03) == "the chip could not write")
        #expect(DFU.message(forStatus: 0x04) == "the chip could not erase")
        #expect(DFU.message(forStatus: 0x06) == "programming failed")
        #expect(DFU.message(forStatus: 0x08).contains("not allowed"))
        #expect(DFU.message(forStatus: 0x0F).contains("stalled"))
    }

    @Test func aHostileLayoutStringCannotOverflow() {
        #expect(DfuSeMemory.parse("@Flash /0x08000000/99999999999999999999*0002Kg") == nil)
        #expect(DfuSeMemory.parse("@Flash /0xFFFFF000/10*0002Kg") == nil)                       // runs past the end of the address space
        #expect(DfuSeMemory.parse("@Flash /0x08000000/9223372036854775807*9223372036854775807Kg") == nil)
        #expect(DfuSeMemory.parse("@Flash /0x08000000/128*0002Kg") != nil)
    }

    @Test func onlyADfuSeInterfaceInDfuModeIsAccepted() {
        func config(protocolByte: UInt8, version: [UInt8]) -> [UInt8] {
            [0x09, 0x02, 0x00, 0x00, 0x01, 0x01, 0x00, 0xC0, 0x32,
             0x09, 0x04, 0x00, 0x00, 0x00, 0xFE, 0x01, protocolByte, 0x04,
             0x09, 0x21, 0x0B, 0xFF, 0x00, 0x00, 0x08] + version
        }
        #expect(DFUDescriptors.parse(configuration: config(protocolByte: 0x02, version: [0x1A, 0x01])) != nil)
        #expect(DFUDescriptors.parse(configuration: config(protocolByte: 0x01, version: [0x1A, 0x01])) == nil)        // runtime mode, not DFU mode
        #expect(DFUDescriptors.parse(configuration: config(protocolByte: 0x02, version: [0x10, 0x01])) == nil)        // plain DFU 1.1: no address commands
    }

    @Test func aFailureAfterErasingIsDistinguishableFromOneBefore() {
        let early = FakeSTM32()
        var phases: [DfuSeFlasher.Phase] = []
        #expect(throws: DFUError.self) { try flasher(early).flash(image: [UInt8](repeating: 0xFF, count: 9000), base: 0x0800_0000) { p, _ in phases.append(p) } }
        #expect(!phases.contains(.erasing))                                       // refused by the file check before any erase
        let late = FakeSTM32(); late.failWriteAfter = 1
        phases = []
        #expect(throws: DFUError.self) { try flasher(late).flash(image: image(), base: 0x0800_0000) { p, _ in phases.append(p) } }
        #expect(phases.contains(.erasing) && !phases.contains(.starting))
    }
}
