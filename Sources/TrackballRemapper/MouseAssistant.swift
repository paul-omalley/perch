import AppKit

/// ELECOM's own Mouse Assistant. While it runs it also takes the ELECOM mouse's buttons, so a press does what Perch says and what Mouse Assistant says
/// (with a button mapped to a screenshot, the press was seen to open 1Password's Quick Access as well). It starts itself through a launch agent that
/// is set to run whenever a disk mounts, so it can come back without anyone opening it.
enum MouseAssistant {
    static let bundleIDs = ["jp.co.elecom.MouseAssistant", "jp.co.elecom.MouseAssistantUi"]

    static var running: [NSRunningApplication] { bundleIDs.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } }
    static var isRunning: Bool { !running.isEmpty }

    /// Ask it to quit, the way the Dock's Quit does. If something is still running a moment later, it is told again, firmly.
    static func quit() {
        let apps = running
        apps.forEach { $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            running.forEach { $0.forceTerminate() }
        }
        Log.info("asked ELECOM Mouse Assistant to quit (\(apps.count) process(es))")
    }
}
