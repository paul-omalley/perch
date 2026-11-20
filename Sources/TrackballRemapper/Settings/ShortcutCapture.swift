import AppKit
import CoreGraphics
import Foundation
import RemapperCore

/// What the shortcut editors use to record a key combination. While it is running it owns the keyboard: the key that finishes it is swallowed
/// so it neither types nor starts anything else.
///
/// It uses an active event tap (session level, at the head, key down only) when it can be made, which is what lets it catch a combination another
/// app has registered as a global hotkey (Hyper+R, say) before that app is told about it. A tap needs Accessibility, which Perch already asks for;
/// without it the capture falls back to a local key monitor, which only ever sees keys that reach Perch's own window.
///
/// A tap that swallows every key down must never be left running, so it stops when Esc is pressed, when a key is captured, when Perch stops being the
/// active app, when the system disables it, and after 30 seconds. Call `stop()` when the view goes away. Main thread only.
final class ShortcutCapture {
    /// Called once with the key and its modifiers, or with `nil` for a cancel (Esc, losing focus, the system taking the tap away).
    typealias Completion = (_ keyCode: Int?, _ modifiers: [String]) -> Void

    private(set) var isRunning = false
    /// Whether the tap (rather than the local monitor) is doing the capturing. For the settings page's hint and the checks.
    private(set) var usesTap = false

    private var completion: Completion?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var timeout: DispatchWorkItem?
    /// Set the moment a key is taken, so key repeats that are already in flight are swallowed without being taken again.
    private var finished = false

    /// How long recording may go on with nothing pressed.
    static let timeLimit: TimeInterval = 30

    /// False only in the accessibility check, which records on the local key monitor: a real tap would swallow the real key presses while it ran.
    nonisolated(unsafe) static var tapAllowed = true

    deinit { teardown() }

    func start(_ completion: @escaping Completion) {
        stop()
        self.completion = completion
        isRunning = true
        finished = false
        if !(Self.tapAllowed && startTap()) { startMonitor() }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.finish(keyCode: nil, modifiers: [])
        }
        let item = DispatchWorkItem { [weak self] in self?.finish(keyCode: nil, modifiers: []) }
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeLimit, execute: item)
    }

    /// Stops without calling the completion.
    func stop() {
        completion = nil
        teardown()
    }

    // MARK: Ending

    private func finish(keyCode: Int?, modifiers: [String]) {
        guard isRunning else { return }
        let done = completion
        completion = nil
        teardown()
        done?(keyCode, modifiers)
    }

    private func teardown() {
        isRunning = false
        usesTap = false
        timeout?.cancel(); timeout = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        source = nil; port = nil
    }

    // MARK: The tap

    private func startTap() -> Bool {
        let mask = CGEventMask(1) << CGEventMask(CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                return Unmanaged<ShortcutCapture>.fromOpaque(info).takeUnretainedValue().handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port; self.source = source
        usesTap = true
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // The system took the tap away. Give the keyboard back rather than fight for it.
            DispatchQueue.main.async { [weak self] in self?.finish(keyCode: nil, modifiers: []) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown, isRunning else { return Unmanaged.passUnretained(event) }
        // A key Perch posted itself (a macro running while the editor is open) is not what the person pressed.
        if ActionRunner.isOurs(event) { return Unmanaged.passUnretained(event) }
        if finished || event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
        finished = true
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let names = KeyNames.modifierNames(from: event.flags)
        DispatchQueue.main.async { [weak self] in self?.deliver(code, names) }
        return nil
    }

    // MARK: The fallback

    private func startMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRunning else { return event }
            self.deliver(Int(event.keyCode), KeyNames.modifierNames(from: event.modifierFlags))
            return nil                                             // swallowed, so it does not also type
        }
    }

    private func deliver(_ code: Int, _ names: [String]) {
        if code == 53 { finish(keyCode: nil, modifiers: []) } else { finish(keyCode: code, modifiers: names) }
    }
}
