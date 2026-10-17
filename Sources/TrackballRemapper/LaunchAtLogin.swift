import ServiceManagement

/// Start at login, through the system's own login-item list (System Settings > General >
/// Login Items). The system is the source of truth, so nothing is stored in our config and
/// switching it off in System Settings is respected.
enum LaunchAtLogin {
    enum State { case on, off, needsApproval, unavailable }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        case .notRegistered, .notFound: return .off     // .notFound is what a never-registered app reports
        @unknown default: return .unavailable
        }
    }

    /// Returns an error message to show, or nil on success.
    @discardableResult
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            Log.info("launch at login: \(enabled ? "registered" : "unregistered") (\(state))")
            return nil
        } catch {
            Log.info("launch at login failed: \(error.localizedDescription)")
            return error.localizedDescription
        }
    }

    static func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}
