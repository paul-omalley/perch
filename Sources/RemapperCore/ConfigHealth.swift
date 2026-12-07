import Foundation

/// Whether a saved config file can be trusted, for `perch doctor` (docs/cli-api-v2.md section 11.1, check `config.valid`). Pure: it takes the file's bytes.
/// The Windows app runs the same checks with the same wording (`ConfigHealth.cs`): the file reads, its version is one this Perch knows, and no value is outside
/// the range the settings accept (a hand-edited file can hold one; Perch holds it inside the range when it uses it).
public enum ConfigHealth {
    /// The newest config version this Perch reads.
    public static let currentVersion = 2

    /// What is wrong with the file, in plain words; empty when it is fine. `nil` data means there is no file yet, which is fine: Perch writes one on first run.
    public static func problems(in data: Data?) -> [String] {
        guard let data else { return [] }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return ["The config file is empty."] }
        let config: AppConfig
        do { config = try ConfigStore.decode(data) } catch { return ["The config file could not be read: \(reason(error))."] }
        var out: [String] = []
        if config.version > currentVersion { out.append("The config file is from a newer Perch (version \(config.version); this one reads up to \(currentVersion)).") }
        else if config.version < 1 { out.append("The config file has an unknown version (\(config.version)).") }
        func check<T: Equatable>(_ name: String, _ value: T, _ clamped: T) {
            if value != clamped { out.append("The \"\(name)\" settings have a value out of range. Perch holds it inside the limit when it uses it.") }
        }
        check("ring", config.ring, config.ring.clamped)
        check("keystrokes", config.keystrokes, config.keystrokes.clamped)
        check("keepAwake", config.keepAwake, config.keepAwake.clamped)
        check("desktop", config.desktop, config.desktop.clamped)
        check("mirror", config.mirror, config.mirror.clamped)
        check("audio", config.audio, config.audio.clamped)
        check("pointerTools", config.pointerTools, config.pointerTools.clamped)
        check("windowTools", config.windowTools, config.windowTools.clamped)
        check("zoomTools", config.zoomTools, config.zoomTools.clamped)
        check("teleprompter", config.teleprompter, config.teleprompter.clamped)
        return out
    }

    /// A decoding error in a few words.
    static func reason(_ error: Error) -> String {
        func path(_ c: DecodingError.Context) -> String { c.codingPath.map(\.stringValue).joined(separator: ".") }
        switch error as? DecodingError {
        case .dataCorrupted?: return "it is not valid JSON"
        case .keyNotFound(let key, let c)?: return "\"\(key.stringValue)\" is missing" + (path(c).isEmpty ? "" : " in \(path(c))")
        case .typeMismatch(_, let c)?, .valueNotFound(_, let c)?: return "\"\(path(c))\" has the wrong kind of value"
        default: return "it could not be decoded"
        }
    }
}
