import Foundation

/// Decides whether this run of Perch may sync at all. Test, demo and scratch runs must never reach the person's server with
/// the person's saved sync settings: one did, and sent made-up settings that the real Perch then received. A run is "scratch"
/// when it sets any `PERCH_*` variable or is pointed at another config file, and a scratch run may only sync if it also has
/// its own `PERCH_REGISTRY_DIR`, because the sync settings and record live there, so it cannot see the real ones.
public enum SyncGuard {
    public static func isAllowed(environment: [String: String], arguments: [String]) -> Bool {
        if let dir = environment["PERCH_REGISTRY_DIR"], !dir.isEmpty { return true }
        if environment.keys.contains(where: { $0.hasPrefix("PERCH_") }) { return false }
        if arguments.contains(where: { $0 == "--config-file" || $0.hasPrefix("--config-file=") }) { return false }
        let plain: Set<String> = ["--stdout", "--probe", "--settings"]
        if arguments.dropFirst().contains(where: { $0.hasPrefix("--") && !plain.contains($0) }) { return false }
        return true
    }
}
