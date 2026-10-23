import Foundation

/// What a Vial keyboard's definition holds beyond a VIA one: the settings pages, the Ergohaven extras and the firmware's name.
/// Stage 1 only reads and keeps them; the pages that use them come later.
public struct VialExtras: Equatable, Sendable {
    public struct Firmware: Equatable, Sendable {
        public let name: String
        public let version: String
        public init(name: String, version: String) { self.name = name; self.version = version }
    }

    /// One control of a settings page. Its value is a QMK setting, read with `Vial.requestSetting`.
    public struct SettingField: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// One bit of the setting, and the layout option it is tied to, if any.
            case boolean(bit: Int, layoutOption: Int?)
            case select(variants: [String])
            case integer(min: Int, max: Int, width: Int)
        }
        public let title: String
        public let qsid: Int
        public let kind: Kind
        /// A width the definition gave a boolean or a choice (an integer's is in its kind).
        public let declaredWidth: Int?
        public init(title: String, qsid: Int, kind: Kind, declaredWidth: Int? = nil) { self.title = title; self.qsid = qsid; self.kind = kind; self.declaredWidth = declaredWidth }

        /// How many bytes the field's own value takes: 1 unless the definition says more (up to 4).
        public var byteWidth: Int {
            if case .integer(_, _, let w) = kind { return min(max(w, 1), 4) }
            return min(max(declaredWidth ?? 1, 1), 4)
        }
    }

    public struct SettingsGroup: Equatable, Sendable {
        public let name: String
        public let fields: [SettingField]
        public init(name: String, fields: [SettingField]) { self.name = name; self.fields = fields }
    }

    /// Ergohaven's own block (its Entropy app reads it).
    public struct Entropy: Equatable, Sendable {
        public var batteryHalves = false
        public var liveFeatures: [String] = []
        public var firmwareUpdateAsset: String?
        public init(batteryHalves: Bool = false, liveFeatures: [String] = [], firmwareUpdateAsset: String? = nil) {
            self.batteryHalves = batteryHalves; self.liveFeatures = liveFeatures; self.firmwareUpdateAsset = firmwareUpdateAsset
        }
    }

    public var manufacturer: String?
    public var firmware: Firmware?
    public var lighting: String?
    public var settings: [SettingsGroup] = []
    public var entropy: Entropy?
    public init() {}

    /// How many bytes a setting takes on the wire. Several fields can share one (booleans by bit), and the widest of them decides.
    public func byteWidth(ofQSID qsid: Int) -> Int {
        settings.flatMap(\.fields).filter { $0.qsid == qsid }.map(\.byteWidth).max() ?? 1
    }

    /// Every setting id the pages use, once each, in page order.
    public var settingIDs: [Int] {
        var seen = Set<Int>()
        return settings.flatMap(\.fields).map(\.qsid).filter { seen.insert($0).inserted }
    }

    /// "RMK 0.2.0", or whatever of that the keyboard says.
    public var firmwareText: String? {
        guard let f = firmware else { return nil }
        return [f.name, f.version].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// A Vial keyboard's definition: the VIA definition Perch draws from, plus the Vial extras.
public struct VialDefinition: Sendable {
    public enum Failure: Error, Equatable, LocalizedError {
        case notCompressed, wouldNotDecompress, notADefinition
        public var errorDescription: String? {
            switch self {
            case .notCompressed: return "The keyboard's definition is not in the format Perch expects."
            case .wouldNotDecompress: return "The keyboard's definition could not be unpacked."
            case .notADefinition: return "The keyboard's definition could not be read."
            }
        }
    }

    public let definition: VIADefinition
    public let extras: VialExtras
    /// The decompressed JSON, exactly as the keyboard stored it (this is what gets cached).
    public let json: Data

    /// From the compressed bytes read off the keyboard.
    public static func parse(compressed: [UInt8]) throws -> VialDefinition {
        guard compressed.starts(with: Vial.xzMagic) else { throw Failure.notCompressed }
        guard let json = Vial.decompress(compressed) else { throw Failure.wouldNotDecompress }
        return try parse(json: json)
    }

    public static func parse(json: Data) throws -> VialDefinition {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let definition = try? VIADefinition.decodeAny(json) else { throw Failure.notADefinition }
        return VialDefinition(definition: definition, extras: extras(in: root), json: json)
    }

    private static func extras(in root: [String: Any]) -> VialExtras {
        var out = VialExtras()
        out.manufacturer = root["manufacturer"] as? String
        out.lighting = root["lighting"] as? String
        if let f = root["firmware"] as? [String: Any], let name = f["name"] as? String {
            out.firmware = VialExtras.Firmware(name: name, version: (f["version"] as? String) ?? (root["firmwareVersion"] as? String) ?? "")
        } else if let version = root["firmwareVersion"] as? String {
            out.firmware = VialExtras.Firmware(name: "", version: version)
        }
        if let e = root["entropy"] as? [String: Any] {
            var entropy = VialExtras.Entropy()
            entropy.batteryHalves = (e["batteryHalves"] as? Bool) ?? false
            entropy.liveFeatures = (e["liveFeatures"] as? [String]) ?? []
            entropy.firmwareUpdateAsset = (e["firmwareUpdate"] as? [String: Any])?["asset"] as? String
            out.entropy = entropy
        }
        for case let group as [String: Any] in (root["settings"] as? [Any]) ?? [] {
            guard let name = group["name"] as? String else { continue }
            let fields = ((group["fields"] as? [Any]) ?? []).compactMap { ($0 as? [String: Any]).flatMap(field(from:)) }
            out.settings.append(VialExtras.SettingsGroup(name: name, fields: fields))
        }
        return out
    }

    private static func field(from f: [String: Any]) -> VialExtras.SettingField? {
        func int(_ key: String) -> Int? { (f[key] as? NSNumber)?.intValue }
        guard let type = f["type"] as? String, let qsid = int("qsid") else { return nil }
        let title = (f["title"] as? String) ?? ""
        switch type {
        case "boolean":
            return .init(title: title, qsid: qsid, kind: .boolean(bit: int("bit") ?? 0, layoutOption: int("layoutOption")), declaredWidth: int("width"))
        case "select":
            guard let variants = f["variants"] as? [String] else { return nil }
            return .init(title: title, qsid: qsid, kind: .select(variants: variants), declaredWidth: int("width"))
        case "integer":
            guard let lo = int("min"), let hi = int("max") else { return nil }
            return .init(title: title, qsid: qsid, kind: .integer(min: lo, max: hi, width: int("width") ?? 1))
        default:
            return nil
        }
    }
}
