import AppKit
import ApplicationServices
import IOKit.hid

/// The three macOS permissions this app can need, and how to ask for them.
///
/// - Accessibility: the active event tap (swallowing buttons, freezing the
///   pointer) and posting key events.
/// - Input Monitoring: reading raw HID reports. macOS refuses to open the device
///   without it (confirmed on the first run), even though ELECOM's own agent seems
///   to manage without a visible grant.
/// - Screen Recording: only the magnifier, which snapshots the screen.
enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }

    static var inputMonitoring: IOHIDAccessType { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) }

    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func requestInputMonitoring() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    /// What to tell someone when a tool that takes a picture of the screen cannot start for want of Screen Recording.
    static func screenRecordingNeeded(for feature: String) -> String {
        "\(feature) needs Screen Recording permission, to take a picture of the display. Turn it on for Perch in System Settings, Privacy & Security, Screen Recording. Nothing is recorded or saved."
    }

    static func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }

    enum Pane: String {
        case accessibility = "Privacy_Accessibility"
        case inputMonitoring = "Privacy_ListenEvent"
        case screenRecording = "Privacy_ScreenCapture"
    }

    static func openSettings(_ pane: Pane) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)")!
        NSWorkspace.shared.open(url)
    }

    static func describe(_ access: IOHIDAccessType) -> String {
        switch access {
        case kIOHIDAccessTypeGranted: return "Granted"
        case kIOHIDAccessTypeDenied: return "Denied"
        default: return "Not asked yet"
        }
    }
}
