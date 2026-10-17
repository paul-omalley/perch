import Foundation
import Security

/// The sync password and the backup passphrase live in the Keychain, never in a settings file, a backup or a log.
///
/// macOS asks permission when an app it has not seen before reads an item, and an app signed ad hoc (as Perch is, with no certificate)
/// looks like a new app after every update. So Perch asks as little as it can:
/// - "Is one saved?" is answered from the item's attributes, which never need permission, and nothing reads a secret at launch or just
///   to draw a page.
/// - A secret is read only when something needs it (a sync round, a backup that includes macros), and at most once per launch (then
///   kept in memory).
/// - After an update, choosing **Always Allow** once per item stops it until the next update. Signing Perch with a stable certificate
///   (`scripts/make-dev-cert.sh`, once) stops it for updates too.
enum Keychain {
    private static let service = "Perch"
    private static var cache: [String: String] = [:]

    /// A test copy of Perch (one pointed at its own data folder with PERCH_REGISTRY_DIR) must never touch your real items: macOS would
    /// ask permission for each test build. It gets items of its own, named with a suffix (PERCH_KEYCHAIN_SUFFIX, or "-isolated").
    private static let suffix: String = {
        let env = ProcessInfo.processInfo.environment
        return env["PERCH_KEYCHAIN_SUFFIX"] ?? (env["PERCH_REGISTRY_DIR"] != nil ? "-isolated" : "")
    }()

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account + suffix]
    }

    /// Whether an item is saved. Looks at its attributes only, so it never asks for permission.
    static func exists(_ account: String) -> Bool {
        if cache[account] != nil { return true }
        var q = query(account)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }

    /// The secret itself. May ask permission the first time a new build of Perch reads an item (choose Always Allow).
    static func read(_ account: String) -> String? {
        if let cached = cache[account] { return cached }
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let value = String(data: data, encoding: .utf8) else { return nil }
        cache[account] = value
        return value
    }

    @discardableResult
    static func write(_ value: String, account: String) -> Bool {
        let data = Data(value.utf8)
        if SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess {
            cache[account] = value
            return true
        }
        var add = query(account)
        add[kSecValueData as String] = data
        let ok = SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        if ok { cache[account] = value }
        return ok
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
        cache[account] = nil
    }
}
