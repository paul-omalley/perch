import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import RemapperCore

/// Listens to the keyboard while the Macros page is recording, and turns what was pressed into steps when it stops.
///
/// It uses an event tap, so it can hear keys other apps would take (Command+Space opens Spotlight, and an ordinary window never
/// sees it), and it swallows what it hears, so recording never types into anything. That needs the Accessibility permission Perch
/// already asks for; without it, it falls back to listening inside Perch's own window only.
///
/// Nothing is kept anywhere except in memory while recording, and it is thrown away when recording stops (the steps it produces are
/// the only thing that leaves). It stops by itself after two minutes. While a password field has the focus, macOS turns on secure
/// input and keys are not shown to anything but that field; the recording pauses itself and says so, and records nothing then.
@MainActor
final class MacroRecordingSession: ObservableObject {
    /// Recording ends by itself after this long.
    static let maxSeconds = 120

    @Published private(set) var isRecording = false
    /// A password field (or an app's Secure Keyboard Entry) has the keyboard, so nothing is being recorded.
    @Published private(set) var isPaused = false
    @Published private(set) var secondsLeft = MacroRecordingSession.maxSeconds
    /// How many key presses and releases have been heard so far. Only a number: what was pressed is not shown while recording.
    @Published private(set) var heard = 0
    /// False when it could only listen inside Perch's own window (no Accessibility permission).
    @Published private(set) var hearsEverything = true

    /// Called when the two minutes are up. The page then takes the steps with `finish`.
    var onTimeUp: (() -> Void)?

    private var recorder = MacroRecorder()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var monitor: Any?
    private var timer: Timer?
    private var startedAt: TimeInterval = 0

    // MARK: Start and stop

    func start() {
        guard !isRecording else { return }
        recorder = MacroRecorder()
        heard = 0
        secondsLeft = Self.maxSeconds
        isPaused = IsSecureEventInputEnabled()
        startedAt = ProcessInfo.processInfo.systemUptime
        hearsEverything = startTap()
        if !hearsEverything { startMonitor() }
        isRecording = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Stop listening and hand back what was recorded, as steps. Nothing is kept.
    @discardableResult
    func finish(keepTiming: Bool) -> [MacroStep] {
        guard isRecording else { return [] }
        let steps = recorder.macroSteps(keepTiming: keepTiming)
        stopListening()
        return steps
    }

    /// Stop and throw away what was recorded.
    func cancel() {
        guard isRecording else { return }
        stopListening()
    }

    private func stopListening() {
        timer?.invalidate(); timer = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        source = nil; port = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recorder = MacroRecorder()
        heard = 0
        isRecording = false
        isPaused = false
    }

    private func tick() {
        guard isRecording else { return }
        let paused = IsSecureEventInputEnabled()
        if paused != isPaused { isPaused = paused }
        let left = max(Self.maxSeconds - Int(ProcessInfo.processInfo.systemUptime - startedAt), 0)
        if left != secondsLeft { secondsLeft = left }
        if left == 0 { onTimeUp?() }
    }

    // MARK: Listening

    private func startTap() -> Bool {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
        var mask: CGEventMask = 0
        for type in types { mask |= CGEventMask(1) << CGEventMask(type.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let session = Unmanaged<MacroRecordingSession>.fromOpaque(refcon).takeUnretainedValue()
            let swallow = MainActor.assumeIsolated { session.heard(type: type, event: event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        // Ahead of Perch's own tap (also at the HID level, inserted earlier), so a key bound to something is recorded, not run.
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port; self.source = source
        return true
    }

    private func startMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            let code = Int(event.keyCode), flags = UInt(event.modifierFlags.rawValue)
            let type: CGEventType = event.type == .keyDown ? .keyDown : (event.type == .keyUp ? .keyUp : .flagsChanged)
            let repeated = event.type != .flagsChanged && event.isARepeat
            let swallow = MainActor.assumeIsolated { self.record(keyCode: code, type: type, flags: flags, repeated: repeated) }
            return swallow ? nil : event
        }
    }

    /// An event from the tap. True means swallow it.
    private func heard(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        guard !ActionRunner.isOurs(event) else { return false }          // a macro being tested is not part of the recording
        return record(keyCode: Int(event.getIntegerValueField(.keyboardEventKeycode)), type: type, flags: UInt(event.flags.rawValue),
                      repeated: type != .flagsChanged && event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
    }

    /// The device-dependent bit each modifier key sets in the flags, by USB usage (left and right keys have their own).
    private static let modifierBits: [UInt16: UInt] = [0xE0: 0x1, 0xE4: 0x2000, 0xE1: 0x2, 0xE5: 0x4, 0xE2: 0x20, 0xE6: 0x40, 0xE3: 0x8, 0xE7: 0x10]

    private func record(keyCode: Int, type: CGEventType, flags: UInt, repeated: Bool) -> Bool {
        guard isRecording, !isPaused, !IsSecureEventInputEnabled(), let usage = MacKeys.usage(forMacKeyCode: UInt16(clamping: keyCode)) else { return false }
        let time = ProcessInfo.processInfo.systemUptime - startedAt
        let before = recorder.events.count
        switch type {
        case .keyDown where !repeated: recorder.record(usage: usage, isDown: true, at: time)
        case .keyUp: recorder.record(usage: usage, isDown: false, at: time)
        case .flagsChanged:
            if usage == 0x39 { recorder.record(usage: usage, isDown: flags & UInt(CGEventFlags.maskAlphaShift.rawValue) != 0, at: time) }
            else if let bit = Self.modifierBits[usage] { recorder.record(usage: usage, isDown: flags & bit != 0, at: time) }
        default: break
        }
        if recorder.events.count != before { heard = recorder.events.count }
        // Each press or release can come with a wait, so this is as many as a macro's steps can hold. Past it the page takes
        // what there is, so a recording left running cannot grow without end.
        if recorder.events.count >= MacroLimits.maxSteps / 2 { onTimeUp?() }
        return true
    }
}
