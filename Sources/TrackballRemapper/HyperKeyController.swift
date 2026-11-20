import AppKit
import CoreGraphics
import Foundation
import IOKit
import RemapperCore

// The Hyper key, made to work. Two halves:
//
//   1. `hidutil` maps the chosen physical key to F19 on every keyboard (the mapping is per keyboard, so each one is read, changed and written back with
//      the entries it already had; see `HyperKeyHID`). Nothing is written unless the feature is on, and Perch's own entries are taken away again when it
//      is turned off, when Perch quits and (for a crash) at the next launch.
//   2. Perch's event tap (Engine.tapEvent) hands F19 to `handle`, which turns it into Left Command, Option, Control and Shift held down, as real
//      modifier key events (so mouse clicks and every app see them), and lets them go again when F19 is released.
//
// What is pure (the settings, the entries, the parse of what hidutil prints, the plan, the hold and tap rules) is in RemapperCore and tested there;
// this file does the system calls. Docs: docs/hyper-key.md.

/// Runs `/usr/bin/hidutil`. A protocol so a check can stand a fake in its place: nothing in a test or a check ever runs the real tool.
protocol HIDUtilRunning: Sendable {
    /// `nil` when the tool could not be run or did not finish in time.
    func run(_ arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String)?
}

struct SystemHIDUtil: HIDUtilRunning {
    func run(_ arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        // Read as it arrives so a full pipe cannot stall the tool, then wait for it to end.
        var data = Data()
        let reader = DispatchQueue(label: "perch.hyperkey.read")
        let readDone = DispatchSemaphore(value: 0)
        reader.async { data = pipe.fileHandleForReading.readDataToEndOfFile(); readDone.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        _ = readDone.wait(timeout: .now() + 1)
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// Toggles the Mac's real Caps Lock state, the keyboard light included. A protocol so a check can stand a fake in its place: nothing in a test or a
/// check ever toggles the real state.
protocol CapsLockToggling {
    /// Flips Caps Lock. The state it was set to (true is on), or nil when it could not be read or changed.
    @discardableResult func toggle() -> Bool?
}

/// Caps Lock through IOKit: the HID system's modifier lock state, read and then set the other way. Setting it (and not posting a Caps Lock key) is what
/// makes the driver light or put out the keyboard's Caps Lock light. A connection is opened for the call and closed again; a tap is rare.
struct SystemCapsLock: CapsLockToggling {
    @discardableResult func toggle() -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(connect) }
        var on = false
        guard IOHIDGetModifierLockState(connect, Int32(kIOHIDCapsLockState), &on) == KERN_SUCCESS else { return nil }
        guard IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), !on) == KERN_SUCCESS else { return nil }
        return !on
    }
}

/// Posts a key event: what the Hyper key does for the modifiers, Escape and a tap shortcut. A protocol so a check can record instead of posting.
protocol HyperKeyPosting {
    func post(keyCode: Int, flags: CGEventFlags, down: Bool, modifierKey: Bool)
}

struct SystemKeyPoster: HyperKeyPosting {
    func post(keyCode: Int, flags: CGEventFlags, down: Bool, modifierKey: Bool) {
        ActionRunner.postKey(keyCode: keyCode, flags: flags, down: down, modifierKey: modifierKey)
    }
}

/// Where the Hyper key stands, for the settings page.
enum HyperKeyStatus: Equatable {
    case off
    case working
    case active(keyboards: Int)
    case notActive
    case failed(String)

    /// The words the page shows.
    var text: String {
        switch self {
        case .off, .notActive: return "Not active"
        case .working: return "Working on it"
        case .active: return "Active"
        case .failed(let reason): return "Could not apply: \(reason)"
        }
    }
}

final class HyperKeyController: ObservableObject {
    static let shared = HyperKeyController()

    @Published private(set) var status: HyperKeyStatus = .off

    private(set) var settings = HyperKeySettings()
    private var machine = HyperKeyMachine(tapAction: .nothing)
    /// Whether the trigger key is being handled. On from when the feature is turned on until it is turned off or Perch quits.
    private(set) var isRouting = false
    private var runner: HIDUtilRunning
    private var capsLock: CapsLockToggling
    private var keys: HyperKeyPosting
    /// One thing at a time: reading, changing and reading back never overlap.
    private let queue = DispatchQueue(label: "perch.hyperkey.hidutil")
    private var generation = 0
    private var observers: [NSObjectProtocol] = []
    private var hotplug = KeyboardHotplug()
    private var debounce: DispatchWorkItem?

    static let timeout: TimeInterval = 3

    init(runner: HIDUtilRunning = SystemHIDUtil(), capsLock: CapsLockToggling = SystemCapsLock(), keys: HyperKeyPosting = SystemKeyPoster()) {
        self.runner = runner
        self.capsLock = capsLock
        self.keys = keys
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.releaseHeld() })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.releaseHeld()
            self?.reapplySoon(reason: "the Mac woke")
        })
        hotplug.onKeyboardAdded = { [weak self] in self?.reapplySoon(reason: "a keyboard was connected") }
    }

    /// For the check: a fake in place of `hidutil`.
    func useRunner(_ r: HIDUtilRunning) { runner = r }

    /// What the tap does, from the settings: which tap action counts (Caps Lock only while Caps Lock is the key) and whether a shortcut is set.
    func configureTap(_ new: HyperKeySettings) {
        settings = new
        machine.tapAction = new.effectiveTapAction
        machine.shortcutConfigured = new.hasTapShortcut
    }

    // MARK: Settings

    /// Called at launch and whenever the setting changes (main thread). Turning it on or changing the key remaps the keyboards; turning it off takes
    /// Perch's entries away (and at launch with it off, any a crash left behind).
    func apply(_ new: HyperKeySettings, launching: Bool = false) {
        let changed = new != settings
        configureTap(new)
        if !new.enabled {
            releaseHeld()
            isRouting = false
            hotplug.stop()
            if changed || launching { cleanUp(quietIfNothing: launching) } else { status = .off }
            return
        }
        isRouting = true
        hotplug.start()
        if changed || launching { sync(source: new.source) }
    }

    /// The Mac woke or a keyboard came: map again (a keyboard attached since is new to `hidutil`, which only changes what is attached now).
    func reapplySoon(reason: String) {
        guard settings.enabled else { return }
        debounce?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.settings.enabled else { return }
            Log.info("hyper key: mapping again, \(reason)")
            self.sync(source: self.settings.source, quiet: true)
        }
        debounce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    /// Quit: let go of anything held and take the mapping off, now, because nothing runs after this. Waits at most a few seconds.
    func shutdown() {
        releaseHeld()
        isRouting = false
        debounce?.cancel()
        hotplug.stop()
        generation += 1
        let done = DispatchSemaphore(value: 0)
        let runner = runner
        queue.async {
            Self.perform(source: nil, runner: runner, label: "quit")
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2 * Self.timeout + 1)
    }

    // MARK: The mapping (background)

    private func sync(source: HyperSource, quiet: Bool = false) {
        generation += 1
        let mine = generation
        if !quiet { status = .working }
        let runner = runner
        queue.async { [weak self] in
            let outcome = Self.perform(source: source, runner: runner, label: "apply \(source.title)")
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }
                self.status = outcome
            }
        }
    }

    private func cleanUp(quietIfNothing: Bool) {
        generation += 1
        let mine = generation
        let runner = runner
        status = quietIfNothing ? .off : .working
        queue.async { [weak self] in
            let outcome = Self.perform(source: nil, runner: runner, label: "remove")
            DispatchQueue.main.async {
                guard let self, self.generation == mine else { return }
                if case .failed = outcome { self.status = outcome } else { self.status = .off }
            }
        }
    }

    /// Reads every keyboard's mapping, writes the ones that need it, reads again to confirm. `source` nil takes Perch's entries away.
    @discardableResult
    static func perform(source: HyperSource?, runner: HIDUtilRunning, label: String) -> HyperKeyStatus {
        func read() -> (mappings: [String: [[String: Int]]], keyboards: [HIDKeyboardService])? {
            guard let got = runner.run(["property", "--matching", HyperKeyHID.keyboardMatching, "--get", "UserKeyMapping"], timeout: timeout), got.status == 0,
                  let list = runner.run(["list"], timeout: timeout), list.status == 0 else { return nil }
            let mappings = HyperKeyHID.parseMappings(got.output)
            let keyboards = HyperKeyHID.parseKeyboards(list.output)
            if mappings.isEmpty, !got.output.contains("UserKeyMapping") { Log.info("hyper key: hidutil printed something unexpected, read as no mappings: \(got.output.prefix(200))") }
            return (mappings, keyboards)
        }
        guard let before = read() else {
            Log.info("hyper key \(label): hidutil could not be read")
            return source == nil ? .off : .failed("hidutil did not answer")
        }
        let changes = HyperKeyHID.plan(source: source, mappings: before.mappings, keyboards: before.keyboards)
        var errors: [String] = []
        for change in changes {
            let result = runner.run(["property", "--matching", change.matching, "--set", HyperKeyHID.setArgument(change.mapping)], timeout: timeout)
            if result == nil || result?.status != 0 { errors.append(result.map { String($0.output.prefix(80)) } ?? "hidutil timed out") }
        }
        guard let after = read() else { return source == nil ? .off : .failed("hidutil did not answer") }
        let remaining = HyperKeyHID.plan(source: source, mappings: after.mappings, keyboards: after.keyboards)
        let count = HyperKeyHID.mappable(after.keyboards, mappings: after.mappings).count
        Log.info("hyper key \(label): \(changes.count) keyboard group(s) changed, \(remaining.count) not as wanted, \(count) keyboard(s) seen")
        if source == nil { return remaining.isEmpty ? .off : .failed("a keyboard still has Perch's mapping") }
        if !remaining.isEmpty { return .failed(errors.first ?? "a keyboard did not take the change") }
        if count == 0 { return .failed("no keyboard was found") }
        return .active(keyboards: count)
    }

    // MARK: The tap

    /// What the event tap asks of every event while Hyper is on. True swallows the event. Never called for an event Perch posted.
    func tapEvent(type: CGEventType, event: CGEvent) -> Bool {
        guard isRouting else { return false }
        switch type {
        case .keyDown, .keyUp:
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let swallowed = handle(keyCode: code, isDown: type == .keyDown, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
            if !swallowed { stampHyper(on: event) }
            return swallowed
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if machine.isHeld { _ = run(machine.handle(.otherKeyDown)) }
            stampHyper(on: event)
            return false
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            stampHyper(on: event)
            return false
        default:
            return false
        }
    }

    /// Modifiers Perch posts are not part of the state the keyboard hardware stamps on its own keys, so a real key pressed while Hyper is held
    /// arrives with no modifiers at all (the key watcher showed R with flags 0x100). The four are added to the event here, which the tap then
    /// hands on, so Hyper+R is seen as Command+Option+Control+Shift+R by whatever receives it.
    private func stampHyper(on event: CGEvent) {
        guard machine.isHeld else { return }
        event.flags.formUnion([.maskCommand, .maskAlternate, .maskControl, .maskShift])
    }

    /// The trigger key (F19) goes to the state machine and is swallowed; any other key while Hyper is held is a chord and is let through. True swallows.
    func handle(keyCode: Int, isDown: Bool, isRepeat: Bool) -> Bool {
        guard keyCode == HyperKeyMapping.triggerKeyCode else {
            if machine.isHeld { _ = run(machine.handle(isDown ? .otherKeyDown : .otherKeyUp)) }
            return false
        }
        return run(machine.handle(isDown ? .triggerDown : .triggerUp))
    }

    /// The system disabled the tap (it was too slow, or the user did something): the key-up may never arrive, so let go of the modifiers.
    func tapWasDisabled() { releaseHeld() }

    /// Lets go of anything held (sleep, a lost tap, quitting, turning it off).
    func releaseHeld() {
        if machine.isHeld { Log.info("hyper key: letting go of the held modifiers") }
        _ = run(machine.handle(.reset))
    }

    var isHeld: Bool { machine.isHeld }

    // MARK: Posting

    private static let modifierKeys: [(code: Int, flag: CGEventFlags)] = [(55, .maskCommand), (58, .maskAlternate), (59, .maskControl), (56, .maskShift)]

    /// Does what the machine said; true when the event is to be swallowed.
    @discardableResult
    private func run(_ outputs: [HyperKeyOutput]) -> Bool {
        var swallowed = false
        for output in outputs {
            switch output {
            case .swallow: swallowed = true
            case .modifiersDown: Self.post(down: true, with: keys)
            case .modifiersUp: Self.post(down: false, with: keys)
            case .tapEscape:
                keys.post(keyCode: 53, flags: [], down: true, modifierKey: false)
                keys.post(keyCode: 53, flags: [], down: false, modifierKey: false)
            case .tapCapsLock:
                let state = capsLock.toggle()
                Log.info("hyper key: tapped, Caps Lock is \(state.map { $0 ? "on" : "off" } ?? "unchanged (could not be set)")")
            case .tapShortcut:
                // The Hyper modifiers are already up (the machine puts them first), so the shortcut carries only its own.
                guard let code = settings.tapKeyCode else { break }
                let flags = ActionRunner.flags(for: settings.tapModifiers)
                keys.post(keyCode: code, flags: flags, down: true, modifierKey: false)
                keys.post(keyCode: code, flags: flags, down: false, modifierKey: false)
            }
        }
        return swallowed
    }

    /// Command, Option, Control and Shift going down (each with the flags of those before it) or up (the reverse order, the flags falling away).
    static func post(down: Bool, with keys: HyperKeyPosting) {
        var flags: CGEventFlags = []
        if down {
            for key in modifierKeys {
                flags.insert(key.flag)
                keys.post(keyCode: key.code, flags: flags, down: true, modifierKey: true)
            }
        } else {
            flags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
            for key in modifierKeys.reversed() {
                flags.remove(key.flag)
                keys.post(keyCode: key.code, flags: flags, down: false, modifierKey: true)
            }
        }
    }

    // MARK: What the page says

    /// Karabiner-Elements remaps keys by taking over the keyboard before `hidutil` does, so a rule of its own for the same key fights this one.
    static var karabinerRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { ($0.bundleIdentifier ?? "").hasPrefix("org.pqrs.Karabiner") || ($0.localizedName ?? "").hasPrefix("Karabiner") }
    }
}

/// Tells the controller when a keyboard is connected, so it can be given the mapping too (`hidutil` only changes the keyboards attached when it runs).
/// A plain IOKit notification on HID devices: it opens nothing and needs no permission.
final class KeyboardHotplug {
    var onKeyboardAdded: (() -> Void)?
    private var port: IONotificationPortRef?
    private var iterator: io_iterator_t = 0

    func start() {
        guard port == nil else { return }
        let port = IONotificationPortCreate(kIOMainPortDefault)
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("IOHIDDevice"), { info, iterator in
            // Drain the iterator (that re-arms it); the first batch, at start-up, is the keyboards that are already here and needs no second mapping.
            var any = false
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service); any = true }
            guard any, let info else { return }
            Unmanaged<KeyboardHotplug>.fromOpaque(info).takeUnretainedValue().fire()
        }, context, &iterator)
        guard result == KERN_SUCCESS else { IONotificationPortDestroy(port); return }
        self.port = port
        armed = false
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
        armed = true
    }

    private var armed = false
    fileprivate func fire() { if armed { onKeyboardAdded?() } }

    func stop() {
        if iterator != 0 { IOObjectRelease(iterator); iterator = 0 }
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    deinit { stop() }
}
