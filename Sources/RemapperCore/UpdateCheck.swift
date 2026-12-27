import Foundation

/// Reads GitHub's release list for the update check. Mac releases are tagged "v1.2.3"; Windows ones end "-windows".
public enum UpdateCheck {
    public struct Release: Equatable, Sendable {
        public var version: String
        public var assets: [String: URL]
    }

    private struct Item: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?
    }

    /// The newest published Mac release, or nil. Drafts and pre-releases do not count.
    public static func latestMac(_ data: Data) -> Release? {
        guard let items = try? JSONDecoder().decode([Item].self, from: data) else { return nil }
        var best: Release?
        for item in items where item.draft != true && item.prerelease != true && item.tag_name.hasPrefix("v") {
            let version = String(item.tag_name.dropFirst())
            guard numbers(version) != nil, best.map({ isNewer(version, than: $0.version) }) ?? true else { continue }
            let assets = Dictionary((item.assets ?? []).map { ($0.name, $0.browser_download_url) }, uniquingKeysWith: { a, _ in a })
            best = Release(version: version, assets: assets)
        }
        return best
    }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }
    }

    public static func isNewer(_ version: String, than other: String) -> Bool {
        guard let a = numbers(version), let b = numbers(other) else { return false }
        return a.lexicographicallyPrecedes(b) == false && a != b
    }

    /// The expected hash of `file` from a `shasum -a 256` listing.
    public static func sha256(of file: String, in listing: String) -> String? {
        for line in listing.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, parts[0].count == 64 else { continue }
            if parts[1].drop(while: { $0 == "*" }) == file[...] { return parts[0].lowercased() }
        }
        return nil
    }
}
