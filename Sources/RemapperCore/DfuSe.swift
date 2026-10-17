import Foundation

/// STMicroelectronics' "DfuSe": the USB firmware-update protocol the built-in bootloader of STM32 chips speaks (the chip in
/// Keychron's Q Max boards). The bootloader lives in the chip's ROM and cannot be erased, so a bad flash can always be
/// recovered by putting the keyboard back into this mode. This file is the protocol and the checks around it; moving bytes over
/// USB is the job of a `DFUTransport`.
public enum DFU {
    /// What STM32's own bootloader appears as on USB.
    public static let stmVendorID = 0x0483
    public static let stmProductID = 0xDF11

    enum Request {
        static let download: UInt8 = 1, upload: UInt8 = 2, getStatus: UInt8 = 3, clearStatus: UInt8 = 4, abort: UInt8 = 6
    }

    public enum State: UInt8, Sendable {
        case appIdle = 0, appDetach, idle, downloadSync, downloadBusy, downloadIdle, manifestSync, manifest, manifestWaitReset, uploadIdle, error
    }

    public struct Status: Equatable, Sendable {
        public var code: UInt8
        public var pollMilliseconds: Int
        public var state: State?
    }

    /// The six bytes of a GETSTATUS reply.
    public static func status(from bytes: [UInt8]) -> Status? {
        guard bytes.count >= 6 else { return nil }
        return Status(code: bytes[0], pollMilliseconds: Int(bytes[1]) | Int(bytes[2]) << 8 | Int(bytes[3]) << 16, state: State(rawValue: bytes[4]))
    }

    /// USB DFU 1.1's status codes (section 6.1.2).
    static func message(forStatus code: UInt8) -> String {
        switch code {
        case 0x01: return "the file is not meant for this device"
        case 0x02: return "the file failed a check at the device"
        case 0x03: return "the chip could not write"
        case 0x04: return "the chip could not erase"
        case 0x05: return "the chip found memory that was not erased"
        case 0x06: return "programming failed"
        case 0x07: return "the chip's own verification failed"
        case 0x08: return "that address is not allowed (a read-protected chip refuses to be read)"
        case 0x09: return "the chip said it was not finished"
        case 0x0A: return "the chip reported a firmware fault"
        case 0x0B: return "the chip reported a vendor-specific error"
        case 0x0C: return "the USB connection was reset"
        case 0x0D: return "the chip was reset by a power drop"
        case 0x0E: return "an unknown error"
        case 0x0F: return "the chip stalled a request"
        default: return "error code \(code)"
        }
    }
}

public struct DFUError: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Class requests to the DFU interface of a device in update mode.
public protocol DFUTransport: AnyObject {
    func out(_ request: UInt8, value: UInt16, data: [UInt8]) throws
    func `in`(_ request: UInt8, value: UInt16, length: Int) throws -> [UInt8]
}

// MARK: - Memory layout

/// What the bootloader says about the memory it can write, from its interface name, e.g.
/// `@Internal Flash  /0x08000000/064*0002Kg` (64 pages of 2 KiB from 0x08000000, readable, erasable and writable).
public struct DfuSeMemory: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        public var start: UInt32
        public var pageSize: Int
        public var pages: Int
        public var readable: Bool, erasable: Bool, writable: Bool
        /// Where the segment stops. Parsing refuses a segment that would run past the end of the 32-bit address space.
        public var end: UInt32 { start &+ UInt32(truncatingIfNeeded: pageSize &* pages) }
    }

    public var name: String
    public var segments: [Segment]

    public func segment(containing address: UInt32) -> Segment? { segments.first { address >= $0.start && address < $0.end } }
    public var totalBytes: Int { segments.map { $0.pageSize &* $0.pages }.reduce(0, &+) }

    /// Nil if the text is not a layout (a device that is not a DfuSe one).
    public static func parse(_ text: String) -> DfuSeMemory? {
        guard text.hasPrefix("@") else { return nil }
        let parts = text.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 3, parts.count % 2 == 1 else { return nil }
        var segments: [Segment] = []
        var index = 1
        while index + 1 < parts.count {
            let addressText = parts[index].lowercased()
            guard let address = UInt32(addressText.hasPrefix("0x") ? String(addressText.dropFirst(2)) : addressText, radix: 16) else { return nil }
            var cursor = address
            for spec in parts[index + 1].split(separator: ",") {
                // "064*0002Kg": 64 pages of 2 KiB, with the type letter g = readable + erasable + writable.
                let s = spec.trimmingCharacters(in: .whitespaces)
                guard let match = try? NSRegularExpression(pattern: #"^(\d+)\*\s*(\d+)\s*([BKM ]?)\s*([a-g])$"#).firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                      let count = Int(s[Range(match.range(at: 1), in: s)!]), let size = Int(s[Range(match.range(at: 2), in: s)!]),
                      let letter = s[Range(match.range(at: 4), in: s)!].unicodeScalars.first else { return nil }
                let unit = s[Range(match.range(at: 3), in: s)!]
                let flags = Int(letter.value) - Int(("a" as Unicode.Scalar).value) + 1           // a = 1 ... g = 7: bit 0 read, bit 1 erase, bit 2 write
                let (bytes, over1) = size.multipliedReportingOverflow(by: unit == "K" ? 1024 : unit == "M" ? 1024 * 1024 : 1)
                let (total, over2) = bytes.multipliedReportingOverflow(by: count)
                // A segment must be real and must end inside the 32-bit address space.
                guard count > 0, bytes > 0, !over1, !over2, UInt64(cursor) + UInt64(total) < 0x1_0000_0000 else { return nil }
                segments.append(Segment(start: cursor, pageSize: bytes, pages: count, readable: flags & 1 != 0, erasable: flags & 2 != 0, writable: flags & 4 != 0))
                cursor += UInt32(total)
            }
            index += 2
        }
        return segments.isEmpty ? nil : DfuSeMemory(name: parts[0], segments: segments)
    }
}

// MARK: - The file

public enum FirmwareImageCheck {
    /// Reasons a file should not be flashed at `base`. Empty means it looks like a plain STM32 firmware image that fits.
    public static func problems(in image: [UInt8], base: UInt32, memory: DfuSeMemory) -> [String] {
        var out: [String] = []
        if image.count < 4096 { out.append("The file is only \(image.count) bytes, far too small to be a keyboard's firmware.") }
        if image.starts(with: Array("UF2\n".utf8)) { out.append("This is a UF2 file, a different format. Perch writes raw .bin firmware for STM32 keyboards.") }
        if image.first == 0x3A { out.append("This looks like an Intel HEX file. Perch writes raw .bin firmware.") }
        if image.starts(with: [0x7F, 0x45, 0x4C, 0x46]) { out.append("This is an ELF file. Perch writes raw .bin firmware.") }
        guard memory.segment(containing: base) != nil else { return out + ["The keyboard's memory does not start at \(String(format: "0x%08X", base))."] }
        // Every byte must land in writable, erasable memory.
        var address = base
        let end = UInt64(base) + UInt64(image.count)
        while UInt64(address) < end {
            guard let seg = memory.segment(containing: address), seg.writable, seg.erasable else {
                out.append(String(format: "The file does not fit in the keyboard's writable memory (it runs past 0x%08X).", address)); break
            }
            address = seg.end
        }
        if image.count >= 8 {
            let sp = UInt32(image[0]) | UInt32(image[1]) << 8 | UInt32(image[2]) << 16 | UInt32(image[3]) << 24
            let reset = UInt32(image[4]) | UInt32(image[5]) << 8 | UInt32(image[6]) << 16 | UInt32(image[7]) << 24
            if !(0x2000_0000..<0x3000_0000).contains(sp) { out.append("The file does not start like an STM32 program (its first value is not a RAM address).") }
            if reset & 1 == 0 || memory.segment(containing: reset & ~1) == nil { out.append("The file's start address is not inside the keyboard's flash, so it is not for this chip.") }
        }
        return out
    }
}

// MARK: - Flashing

/// Writes a firmware image to a keyboard sitting in STM32's bootloader. Every step is checked before the next, an image is
/// read back and compared before the keyboard is told to start it, and a dry run does everything except write.
public final class DfuSeFlasher {
    public enum Phase: Equatable, Sendable { case checking, erasing, writing, verifying, starting }

    private let transport: DFUTransport
    private let transferSize: Int
    public let memory: DfuSeMemory
    private let pause: (Int) -> Void

    public init(transport: DFUTransport, transferSize: Int, memory: DfuSeMemory, pause: @escaping (Int) -> Void = { usleep(UInt32(max($0, 1)) * 1000) }) {
        self.transport = transport; self.transferSize = transferSize; self.memory = memory; self.pause = pause
    }

    // MARK: Primitives

    private func status() throws -> DFU.Status {
        guard let s = DFU.status(from: try transport.in(DFU.Request.getStatus, value: 0, length: 6)) else { throw DFUError("The keyboard's update mode gave an answer Perch could not read.") }
        return s
    }

    /// Bring the device to the idle state, clearing a previous error.
    public func prepare() throws {
        for _ in 0..<6 {
            let s = try statusToleratingStall()
            switch s.state {
            case .idle?: if s.code == 0 { return } else { try transport.out(DFU.Request.clearStatus, value: 0, data: []) }
            case .error?: try transport.out(DFU.Request.clearStatus, value: 0, data: [])
            case .downloadIdle?, .uploadIdle?, .downloadSync?: try transport.out(DFU.Request.abort, value: 0, data: [])
            case .downloadBusy?: pause(max(s.pollMilliseconds, 5))
            default: try transport.out(DFU.Request.abort, value: 0, data: [])
            }
        }
        throw DFUError("The keyboard's update mode would not settle. Unplug it, put it back into update mode and try again.")
    }

    /// GETSTATUS, tried up to three times: some STM32L4 bootloaders report too short a poll time and stall the pipe if asked
    /// too soon (dfu-util works around it the same way).
    private func statusToleratingStall() throws -> DFU.Status {
        var failure: Error = DFUError("The bootloader did not answer.")
        for _ in 0..<3 {
            do { return try status() } catch { failure = error; pause(20) }
        }
        throw failure
    }

    /// Send one download request and wait until the device has finished it and is waiting for the next.
    private func download(block: UInt16, _ data: [UInt8]) throws {
        try transport.out(DFU.Request.download, value: block, data: data)
        for _ in 0..<2000 {
            let s = try statusToleratingStall()
            if s.code != 0 { throw DFUError("The keyboard stopped the update: \(DFU.message(forStatus: s.code)).") }
            switch s.state {
            case .downloadBusy?, .downloadSync?: pause(max(s.pollMilliseconds, 1))
            case .downloadIdle?: return
            default: throw DFUError("The keyboard's update mode answered in a way Perch did not expect (state \(s.state.map { "\($0)" } ?? "unknown")), so it stopped. Nothing further was written.")
            }
        }
        throw DFUError("The keyboard took too long to answer.")
    }

    private func command(_ code: UInt8, _ address: UInt32) throws {
        try download(block: 0, [code, UInt8(address & 0xFF), UInt8((address >> 8) & 0xFF), UInt8((address >> 16) & 0xFF), UInt8(address >> 24)])
    }

    private func abortToIdle() throws {
        try transport.out(DFU.Request.abort, value: 0, data: [])
        let s = try statusToleratingStall()
        if s.state != .idle { throw DFUError("The keyboard would not return to its idle state.") }
    }

    // MARK: Whole jobs

    /// Read `count` bytes starting at `base` (the keyboard's flash can be read back unless it is protected).
    public func read(from base: UInt32, count: Int) throws -> [UInt8] {
        try command(0x21, base)
        try abortToIdle()
        var out: [UInt8] = []
        var block: UInt16 = 2
        while out.count < count {
            let chunk = try transport.in(DFU.Request.upload, value: block, length: min(transferSize, count - out.count))
            if chunk.isEmpty { throw DFUError("The keyboard stopped sending its memory part way through reading it.") }
            out += chunk; block += 1
        }
        try abortToIdle()
        return Array(out.prefix(count))
    }

    public struct Plan: Equatable, Sendable {
        public var erasePages: Int
        public var chunks: Int
        public var bytes: Int
    }

    /// Everything that can be checked without writing: the file against the keyboard's memory, and that its flash can be read.
    public func check(image: [UInt8], base: UInt32) throws -> (plan: Plan, currentStart: [UInt8]) {
        let problems = FirmwareImageCheck.problems(in: image, base: base, memory: memory)
        if let first = problems.first { throw DFUError(first) }
        try prepare()
        let current = try read(from: base, count: min(64, image.count))
        return (Plan(erasePages: pages(image.count, base).count, chunks: (image.count + transferSize - 1) / transferSize, bytes: image.count), current)
    }

    private func pages(_ length: Int, _ base: UInt32) -> [UInt32] {
        var out: [UInt32] = []
        var address = base
        let end = UInt64(base) + UInt64(length)
        while UInt64(address) < end, let seg = memory.segment(containing: address) {
            let page = seg.start + UInt32((Int(address - seg.start) / seg.pageSize) * seg.pageSize)
            out.append(page)
            address = page + UInt32(seg.pageSize)
        }
        return out
    }

    /// Leave update mode and run whatever firmware is already in the keyboard, writing nothing.
    public func startExistingFirmware(at base: UInt32) throws {
        try prepare()
        try command(0x21, base)
        try? transport.out(DFU.Request.download, value: 0, data: [])
        _ = try? status()
    }

    /// Erase what the image covers, write it, read it back and compare, and only then tell the keyboard to start it.
    public func flash(image: [UInt8], base: UInt32, progress: ((Phase, Double) -> Void)? = nil) throws {
        progress?(.checking, 0)
        let problems = FirmwareImageCheck.problems(in: image, base: base, memory: memory)
        if let first = problems.first { throw DFUError(first) }
        try prepare()
        let erase = pages(image.count, base)
        for (i, page) in erase.enumerated() {
            progress?(.erasing, Double(i) / Double(erase.count))
            try command(0x41, page)
        }
        var offset = 0
        while offset < image.count {
            progress?(.writing, Double(offset) / Double(image.count))
            let chunk = Array(image[offset..<min(offset + transferSize, image.count)])
            try command(0x21, base + UInt32(offset))
            try download(block: 2, chunk)
            offset += chunk.count
        }
        progress?(.verifying, 0)
        let back = try read(from: base, count: image.count)
        guard back == image else {
            let firstDifference = zip(back, image).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(back.count, image.count)
            throw DFUError(String(format: "The firmware did not read back the same (first difference at byte %d). The keyboard has NOT been started on it and is still in update mode: run Check, then write the firmware again.", firstDifference))
        }
        progress?(.starting, 1)
        try command(0x21, base)
        // A zero-length download makes the chip start the program; it then resets, so an answer may never come.
        try? transport.out(DFU.Request.download, value: 0, data: [])
        _ = try? status()
    }
}

// MARK: - Reading the device's descriptors

public struct DFUInterfaceInfo: Equatable, Sendable {
    public struct Alternate: Equatable, Sendable { public var setting: Int; public var nameIndex: Int }
    public var interface: Int
    public var alternates: [Alternate]
    /// How many bytes one download or upload request can carry.
    public var transferSize: Int
}

public enum DFUDescriptors {
    /// The DFU interface (class 0xFE, subclass 1) in a configuration descriptor, with its alternate settings and the
    /// DFU functional descriptor's transfer size. Each alternate setting is a different memory (the first is the main flash).
    public static func parse(configuration bytes: [UInt8]) -> DFUInterfaceInfo? {
        var i = 0
        var interface: Int?
        var alternates: [DFUInterfaceInfo.Alternate] = []
        var transfer: Int?
        while i + 2 <= bytes.count {
            let length = Int(bytes[i]), type = bytes[i + 1]
            guard length >= 2, i + length <= bytes.count else { break }
            if type == 0x04, length >= 9, bytes[i + 5] == 0xFE, bytes[i + 6] == 0x01, bytes[i + 7] == 0x02 {        // DFU class, subclass 1, protocol 2 (DFU mode)
                if interface == nil { interface = Int(bytes[i + 2]) }
                if Int(bytes[i + 2]) == interface { alternates.append(.init(setting: Int(bytes[i + 3]), nameIndex: Int(bytes[i + 8]))) }
            } else if type == 0x21, length >= 9 {
                // bcdDFUVersion 0x011A is DfuSe, ST's extension; plain DFU 1.1 (0x0110) has no address commands.
                if Int(bytes[i + 7]) | Int(bytes[i + 8]) << 8 == 0x011A { transfer = Int(bytes[i + 5]) | Int(bytes[i + 6]) << 8 }
            }
            i += length
        }
        guard let interface, !alternates.isEmpty, let transfer, transfer > 0 else { return nil }
        return DFUInterfaceInfo(interface: interface, alternates: alternates, transferSize: transfer)
    }

    /// The text of a USB string descriptor (UTF-16, after a two-byte header).
    public static func string(from descriptor: [UInt8]) -> String? {
        guard descriptor.count >= 2, descriptor[1] == 0x03 else { return nil }
        let end = min(Int(descriptor[0]), descriptor.count)
        guard end > 2 else { return nil }
        let units = stride(from: 2, to: end - 1, by: 2).map { UInt16(descriptor[$0]) | UInt16(descriptor[$0 + 1]) << 8 }
        return String(decoding: units, as: UTF16.self)
    }
}

