import Foundation

// How the app's audio stash names an AudioKey in UserDefaults. Pure, so the encoding is tested here; the stash itself lives in the app.

public enum AudioStashCoding {
    /// "uid|output" or "uid|input". The scope is always the last part, so a UID that itself contains "|" still decodes.
    public static func string(for key: AudioKey) -> String {
        "\(key.uid)|\(key.scope.rawValue)"
    }

    /// The key a `string(for:)` value names, or `nil` for anything else (an empty UID, a missing or unknown scope).
    public static func key(from string: String) -> AudioKey? {
        guard let bar = string.lastIndex(of: "|") else { return nil }
        let uid = String(string[..<bar])
        guard !uid.isEmpty, let scope = AudioScope(rawValue: String(string[string.index(after: bar)...])) else { return nil }
        return AudioKey(uid: uid, scope: scope)
    }
}
