import CoreGraphics
import Foundation

/// An **active, head-inserted** event tap at the HID level, the same shape as
/// ELECOM's own agent. It can swallow events (return `true` from `handler`) so
/// the original button click or pointer motion never reaches apps.
///
/// Callbacks run on the main run loop, so keep `handler` fast: no I/O and no
/// permission checks in here.
final class EventTap {
    /// Return true to swallow the event.
    var handler: ((CGEventType, CGEvent) -> Bool)?
    /// The system disabled the tap (too slow, or user input): a held key's release may never arrive, so whatever was holding something lets go.
    var onDisabled: (() -> Void)?

    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool {
        guard let port else { return false }
        return CGEvent.tapIsEnabled(tap: port)
    }

    static let watchedTypes: [CGEventType] = [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp,
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .keyDown, .keyUp,
        .scrollWheel,
    ]

    /// Returns false when the tap could not be created, which is what happens
    /// until Accessibility is granted.
    @discardableResult
    func start() -> Bool {
        if port != nil { return true }
        var mask: CGEventMask = 0
        for type in EventTap.watchedTypes { mask |= CGEventMask(1) << CGEventMask(type.rawValue) }

        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                return Unmanaged<EventTap>.fromOpaque(userInfo).takeUnretainedValue()
                    .handle(type: type, event: event)
            },
            userInfo: context
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        self.source = source
        Log.info("event tap started")
        return true
    }

    func stop() {
        if source != nil { onDisabled?() }       // the tap is going away: anything it was holding down is let go
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        port = nil
        source = nil
    }

    /// The system disables a slow tap. Called from a health timer as well as from
    /// the disabled-by-timeout event, because the event can be missed.
    func ensureEnabled() {
        guard let port else { return }
        if !CGEvent.tapIsEnabled(tap: port) {
            CGEvent.tapEnable(tap: port, enable: true)
            Log.info("event tap was disabled; re-enabled")
        }
    }

    // Load meter: an 8000 Hz mouse sends a lot of events through here. If Perch ever gets in the
    // way, the log says how busy this was.
    private var statEvents = 0
    private var statTicks: UInt64 = 0
    private var statStart = ProcessInfo.processInfo.systemUptime
    private static let timebase: mach_timebase_info_data_t = {
        var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t
    }()

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let began = mach_absolute_time()
        defer {
            statEvents += 1
            statTicks += mach_absolute_time() - began
            let now = ProcessInfo.processInfo.systemUptime
            if now - statStart >= 10 {
                let seconds = now - statStart
                let busy = Double(statTicks) * Double(Self.timebase.numer) / Double(Self.timebase.denom) / 1e9 / seconds
                if Double(statEvents) / seconds > 1500 {
                    Log.info(String(format: "event tap load: %.0f events/s, %.1f%% of the main thread", Double(statEvents) / seconds, busy * 100))
                }
                statEvents = 0; statTicks = 0; statStart = now
            }
        }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Log.info("event tap disabled by system (\(type == .tapDisabledByTimeout ? "timeout" : "user input")); re-enabling")
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            onDisabled?()
            return Unmanaged.passUnretained(event)
        }
        if handler?(type, event) == true { return nil }
        return Unmanaged.passUnretained(event)
    }
}
