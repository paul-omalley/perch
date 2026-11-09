import Foundation

/// Takes secrets out of text before it leaves the app (docs/cli-api-v2.md section 9.1, "Diagnostics"): the log tail, a sync error, anything that might carry a URL with a
/// password. Pure, and the same rules on both platforms (the conformance cases pin the output). A match becomes `***`.
public enum SecretFilter {
    public struct Result: Equatable, Sendable {
        public var text: String
        public var redactions: Int
    }

    private static func make(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern, options: []) }

    /// The user and password of a URL: `https://user:pw@host/` becomes `https://***@host/`.
    private static let urlUserinfo = make(#"([A-Za-z][A-Za-z0-9+.\-]*://)[^/\s@"']+@"#)
    /// `Bearer abc` and `Basic abc`.
    private static let scheme = make(#"\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]{6,}"#)
    /// A JSON web token.
    private static let jwt = make(#"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{3,}"#)
    /// `token=abc`, `"password": "abc"`, `Authorization: abc`, `headers=abc` and the like. Group 1 keeps the name and the separator.
    private static let pair = make(#"(?i)(\b(?:access[_-]?token|auth[_-]?token|token|password|passwd|passphrase|secret|api[_-]?key|apikey|authorization|headers?)["']?\s*[=:]\s*)("[^"]*"|'[^']*'|[^\s&;,"')}\]]+)"#)
    /// Thirty-two or more hex digits in a row: a token, a key, a hash of one.
    private static let hex = make(#"\b[0-9A-Fa-f]{32,}\b"#)

    /// The text with every secret replaced. `known` are exact values to remove wherever they appear (the automation token), if long enough to be a secret.
    public static func redact(_ text: String, known: [String] = []) -> Result {
        var s = text
        var count = 0
        func apply(_ re: NSRegularExpression, _ template: String) {
            let range = NSRange(s.startIndex..., in: s)
            let n = re.numberOfMatches(in: s, range: range)
            if n > 0 { count += n; s = re.stringByReplacingMatches(in: s, range: range, withTemplate: template) }
        }
        for k in known where k.count >= 8 {
            let n = s.components(separatedBy: k).count - 1
            if n > 0 { count += n; s = s.replacingOccurrences(of: k, with: "***") }
        }
        apply(urlUserinfo, "$1***@")
        apply(scheme, "$1 ***")
        apply(jwt, "***")
        apply(pair, "$1***")
        apply(hex, "***")
        // Query parameters of a URL that carry a secret were handled by `pair` (`?token=x`).
        return Result(text: s, redactions: count)
    }

    /// Only the host (and port) of an address or a name: no user, no password, no path, no query. Anything that is not an address is returned trimmed.
    public static func hostOnly(_ address: String) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed), let host = comps.host, !host.isEmpty else {
            // Not a URL: drop anything after a slash and anything before an @.
            var t = trimmed
            if let at = t.lastIndex(of: "@") { t = String(t[t.index(after: at)...]) }
            if let slash = t.firstIndex(of: "/") { t = String(t[..<slash]) }
            return t
        }
        if let port = comps.port { return "\(host):\(port)" }
        return host
    }
}
