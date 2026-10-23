import Compression
import Foundation

/// The Vial protocol: VIA's raw-HID command set plus a `0xFE` prefix (see docs/vial.md). This file builds the requests and
/// reads the replies and nothing else, so it is all unit tested against recorded replies. Sending is the caller's job.
///
/// A reply to a `0xFE` command does not echo the command bytes the way a VIA reply does: its data starts at byte 0.
/// Whoever sends them must take the next report as the answer (`isVialRequest`).
public enum Vial {
    public static let prefix: UInt8 = 0xFE
    /// A definition block is this many bytes of the compressed definition.
    public static let blockSize = 32
    /// Larger than any real definition: a size beyond this is a keyboard that is not answering as Vial.
    public static let maxDefinitionSize = 1 << 20
    /// How long the unlock may take before Perch gives up on it (seconds).
    public static let unlockTimeout: TimeInterval = 60

    public enum Command {
        public static let keyboardID: UInt8 = 0x00
        public static let definitionSize: UInt8 = 0x01
        public static let definitionBlock: UInt8 = 0x02
        public static let unlockStatus: UInt8 = 0x05
        public static let unlockStart: UInt8 = 0x06
        public static let unlockPoll: UInt8 = 0x07
        public static let lock: UInt8 = 0x08
        public static let settingsGet: UInt8 = 0x0A
        public static let settingsSet: UInt8 = 0x0B
        public static let dynamicEntry: UInt8 = 0x0D
    }

    /// The `0xFE` commands that change the keyboard: start the unlock, lock, set a QMK setting.
    public static let writeCommands: Set<UInt8> = [Command.unlockStart, Command.lock, 0x0B]
    /// The `0xFE 0x0D` sub-commands that write a dynamic entry (tap dance, combo, key override, alternate repeat).
    public static let dynamicEntryWrites: Set<UInt8> = [0x02, 0x04, 0x06, 0x08]
    /// VIA commands that change the keyboard: set value, set keycode, custom set and save, bootloader, macro writes, buffer write, set encoder.
    public static let viaWriteCommands: Set<UInt8> = [0x03, 0x05, 0x07, 0x09, 0x0B, 0x0F, 0x10, 0x13, 0x15]

    // MARK: Requests

    public static func requestKeyboardID() -> [UInt8] { VIA.pad([prefix, Command.keyboardID]) }
    public static func requestDefinitionSize() -> [UInt8] { VIA.pad([prefix, Command.definitionSize]) }
    public static func requestDefinitionBlock(_ block: Int) -> [UInt8] {
        let n = UInt32(truncatingIfNeeded: block)
        return VIA.pad([prefix, Command.definitionBlock, UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8((n >> 24) & 0xFF)])
    }
    public static func requestUnlockStatus() -> [UInt8] { VIA.pad([prefix, Command.unlockStatus]) }
    /// WRITE: start the unlock. The person then holds the listed keys on the keyboard.
    public static func startUnlock() -> [UInt8] { VIA.pad([prefix, Command.unlockStart]) }
    public static func requestUnlockPoll() -> [UInt8] { VIA.pad([prefix, Command.unlockPoll]) }
    /// WRITE: lock the keyboard again.
    public static func lock() -> [UInt8] { VIA.pad([prefix, Command.lock]) }
    public static func requestDynamicEntryCounts() -> [UInt8] { VIA.pad([prefix, Command.dynamicEntry, 0x00]) }
    public static func requestSetting(qsid: Int) -> [UInt8] {
        VIA.pad([prefix, Command.settingsGet, UInt8(qsid & 0xFF), UInt8((qsid >> 8) & 0xFF)])
    }

    /// WRITE: set a QMK setting. The value follows the setting id from byte 4, little-endian, `width` bytes wide (as Vial's firmware
    /// reads it: `qmk_settings_set(qsid, &msg[4], length - 4)`).
    public static func setSetting(qsid: Int, value: UInt32, width: Int) -> [UInt8] {
        let w = min(max(width, 1), 4)
        return VIA.pad([prefix, Command.settingsSet, UInt8(qsid & 0xFF), UInt8((qsid >> 8) & 0xFF)] + (0..<w).map { UInt8((value >> (8 * UInt32($0))) & 0xFF) })
    }

    /// A settings write is accepted when the status byte is 0, or when the keyboard echoes the request back (RMK's own settings do that).
    public static func settingWriteAccepted(reply: [UInt8], request: [UInt8]) -> Bool {
        guard let first = reply.first else { return false }
        return first == 0 || (reply.count >= request.count && Array(reply.prefix(request.count)) == request)
    }

    /// WRITE: set a dynamic entry (tap dance, combo, key override, alternate repeat). The entry bytes follow the index from byte 4.
    public static func setDynamicEntry(_ kind: VialDynamicKind, index: Int, bytes: [UInt8]) -> [UInt8] {
        VIA.pad([prefix, Command.dynamicEntry, kind.setOp, UInt8(index & 0xFF)] + bytes)
    }

    public static func requestDynamicEntry(_ kind: VialDynamicKind, index: Int) -> [UInt8] {
        VIA.pad([prefix, Command.dynamicEntry, kind.getOp, UInt8(index & 0xFF)])
    }

    /// The entry bytes of a get reply (status 0 in byte 0, the entry from byte 1).
    public static func dynamicEntryBytes(from reply: [UInt8], kind: VialDynamicKind) -> [UInt8]? {
        guard reply.count > kind.entrySize, reply[0] == 0 else { return nil }
        return Array(reply[1...kind.entrySize])
    }

    /// A dynamic entry write is accepted when its status byte is 0.
    public static func dynamicWriteAccepted(reply: [UInt8]) -> Bool { reply.first == 0 }

    /// Is this request one whose reply does not echo the command (every `0xFE` command)?
    public static func isVialRequest(_ request: [UInt8]) -> Bool { request.first == prefix }

    /// Does this request change the keyboard in any way, including the unlock and the lock? Read-only checks refuse every one of these.
    public static func isWrite(_ request: [UInt8]) -> Bool {
        guard let first = request.first else { return false }
        if first != prefix { return viaWriteCommands.contains(first) }
        guard request.count >= 2 else { return false }
        return writeCommands.contains(request[1]) || (request[1] == Command.dynamicEntry && request.count >= 3 && dynamicEntryWrites.contains(request[2]))
    }

    /// Does this request change the keyboard's keys or settings? A locked Vial keyboard refuses these, so Perch does not send them.
    /// The unlock and the lock themselves are not among them.
    public static func changesConfiguration(_ request: [UInt8]) -> Bool {
        isWrite(request) && !(request.count >= 2 && request[0] == prefix && (request[1] == Command.unlockStart || request[1] == Command.lock))
    }

    /// What Perch knows of a keyboard's lock.
    public enum LockState: Equatable, Sendable { case unknown, locked, unlocked }

    /// Should this request be held back? Only a Vial keyboard that is known to be locked refuses changes: a plain VIA keyboard (`state` nil) never does,
    /// and one whose lock could not be read is left to decide for itself. Reads, the unlock and the lock always go through.
    public static func refuses(_ request: [UInt8], whileLock state: LockState?) -> Bool {
        state == .locked && changesConfiguration(request)
    }

    // MARK: Replies

    /// Who the keyboard says it is: the Vial protocol version and its 64-bit keyboard id.
    public struct Identity: Equatable, Sendable {
        public let protocolVersion: Int
        public let keyboardID: UInt64
        public init(protocolVersion: Int, keyboardID: UInt64) { self.protocolVersion = protocolVersion; self.keyboardID = keyboardID }
        /// The id as the 16 lower-case hex digits Vial's tools show (bytes in the order the keyboard sent them, as a number).
        public var keyboardIDText: String { String(format: "%016llx", keyboardID) }
    }

    /// A VIA keyboard that does not know the command answers with `0xFF` first (or echoes the request), which this refuses.
    public static func identity(from reply: [UInt8]) -> Identity? {
        guard reply.count >= 12 else { return nil }
        let proto = UInt32(reply[0]) | UInt32(reply[1]) << 8 | UInt32(reply[2]) << 16 | UInt32(reply[3]) << 24
        guard (1...127).contains(proto) else { return nil }
        var id: UInt64 = 0
        for i in 0..<8 { id |= UInt64(reply[4 + i]) << (8 * UInt64(i)) }
        guard id != 0 else { return nil }
        return Identity(protocolVersion: Int(proto), keyboardID: id)
    }

    /// The size in bytes of the keyboard's compressed definition.
    public static func definitionSize(from reply: [UInt8]) -> Int? {
        guard reply.count >= 4 else { return nil }
        let size = Int(UInt32(reply[0]) | UInt32(reply[1]) << 8 | UInt32(reply[2]) << 16 | UInt32(reply[3]) << 24)
        return (1...maxDefinitionSize).contains(size) ? size : nil
    }

    public static func blockCount(forSize size: Int) -> Int { (size + blockSize - 1) / blockSize }

    /// The `size` bytes of the compressed definition, from the replies to blocks 0, 1, 2...; nil if any block is short or missing.
    public static func assembleDefinition(blocks: [[UInt8]], size: Int) -> [UInt8]? {
        guard blocks.count >= blockCount(forSize: size), blocks.allSatisfy({ $0.count >= blockSize }) else { return nil }
        return Array(blocks.flatMap { $0.prefix(blockSize) }.prefix(size))
    }

    /// One key the person holds to unlock, as its place in the matrix.
    public struct UnlockKey: Equatable, Hashable, Sendable {
        public let row: Int
        public let col: Int
        public init(row: Int, col: Int) { self.row = row; self.col = col }
    }

    /// The answer to the unlock status question: locked or not, whether an unlock is under way, and the keys to hold.
    public struct UnlockStatus: Equatable, Sendable {
        public let unlocked: Bool
        public let inProgress: Bool
        public let keys: [UnlockKey]
        public init(unlocked: Bool, inProgress: Bool, keys: [UnlockKey]) { self.unlocked = unlocked; self.inProgress = inProgress; self.keys = keys }
    }

    /// Byte 0 unlocked, byte 1 in progress, then (row, column) pairs until `0xFF`.
    public static func unlockStatus(from reply: [UInt8]) -> UnlockStatus? {
        guard reply.count >= 2 else { return nil }
        var keys: [UnlockKey] = []
        var i = 2
        while i + 1 < reply.count, reply[i] != 0xFF, keys.count < 15 {
            keys.append(UnlockKey(row: Int(reply[i]), col: Int(reply[i + 1]))); i += 2
        }
        return UnlockStatus(unlocked: reply[0] == 1, inProgress: reply[1] == 1, keys: keys)
    }

    /// The answer to an unlock poll: the same two flags, then the firmware's hold counter. Vial's own firmware counts down from 50
    /// while the keys are held; Perch shows it as progress but does not depend on its exact meaning.
    public struct UnlockPoll: Equatable, Sendable {
        public let unlocked: Bool
        public let inProgress: Bool
        public let counter: Int
        public init(unlocked: Bool, inProgress: Bool, counter: Int) { self.unlocked = unlocked; self.inProgress = inProgress; self.counter = counter }
    }

    public static func unlockPoll(from reply: [UInt8]) -> UnlockPoll? {
        guard reply.count >= 3 else { return nil }
        return UnlockPoll(unlocked: reply[0] == 1, inProgress: reply[1] == 1, counter: Int(reply[2]))
    }

    /// How many of each dynamic entry the keyboard has, and its feature bits.
    public struct DynamicCounts: Equatable, Sendable {
        public let tapDance: Int, combos: Int, keyOverrides: Int, altRepeat: Int, featureBits: Int
        public init(tapDance: Int, combos: Int, keyOverrides: Int, altRepeat: Int, featureBits: Int) {
            self.tapDance = tapDance; self.combos = combos; self.keyOverrides = keyOverrides; self.altRepeat = altRepeat; self.featureBits = featureBits
        }
    }

    public static func dynamicEntryCounts(from reply: [UInt8]) -> DynamicCounts? {
        guard reply.count >= 5 else { return nil }
        return DynamicCounts(tapDance: Int(reply[0]), combos: Int(reply[1]), keyOverrides: Int(reply[2]), altRepeat: Int(reply[3]), featureBits: Int(reply[4]))
    }

    /// A QMK setting read: status 0 is "ok", then the value, little-endian.
    public struct SettingReply: Equatable, Sendable {
        public let status: Int
        public let bytes: [UInt8]
        public var isOK: Bool { status == 0 }
        /// The value as a number, `width` bytes wide (1, 2 or 4).
        public func value(width: Int) -> UInt32? {
            guard isOK, (1...4).contains(width), bytes.count >= width else { return nil }
            return (0..<width).reduce(UInt32(0)) { $0 | UInt32(bytes[$1]) << (8 * UInt32($1)) }
        }
    }

    public static func setting(from reply: [UInt8]) -> SettingReply? {
        guard reply.count >= 5 else { return nil }
        return SettingReply(status: Int(reply[0]), bytes: Array(reply[1..<5]))
    }

    // MARK: The compressed definition

    /// The first six bytes of an .xz file.
    public static let xzMagic: [UInt8] = [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]

    /// Decompress a definition. Apple's Compression framework reads the .xz container as it is (checked against a real keyboard's
    /// definition), so there is no decoder of our own. Nil for anything that is not a sound xz stream.
    public static func decompress(_ compressed: [UInt8]) -> Data? {
        guard compressed.starts(with: xzMagic) else { return nil }
        guard let out = try? (Data(compressed) as NSData).decompressed(using: .lzma) as Data, !out.isEmpty, out.count <= 4 << 20 else { return nil }
        return out
    }
}
