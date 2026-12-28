import Foundation

// The audio switcher's runtime: switches defaults, applies a mute from the menu or the page, and keeps listed devices muted as the system
// changes. The decisions are the pure rules in AudioEnforcement; this class reads the system through the AudioHardware seam, performs the
// plans, and remembers its own writes so their echo is not taken for the person. Main thread only, so there are no locks.

/// One device on the Audio settings page: every connected device, then each remembered device that a list still names.
public struct AudioPageRow: Identifiable, Sendable, Equatable {
    public var uid: String
    public var name: String
    public var connected: Bool
    /// For a disconnected device, whether it is listed in that scope (what it has is only known while it is connected).
    public var hasOutput: Bool
    public var hasInput: Bool
    /// `.none` for a disconnected device.
    public var outputMute: MuteControl
    public var inputMute: MuteControl
    public var isHidden: Bool
    public var isMutedOutput: Bool
    public var isMutedInput: Bool
    public var id: String { uid }

    public init(uid: String, name: String, connected: Bool, hasOutput: Bool, hasInput: Bool, outputMute: MuteControl, inputMute: MuteControl,
                isHidden: Bool, isMutedOutput: Bool, isMutedInput: Bool) {
        self.uid = uid; self.name = name; self.connected = connected; self.hasOutput = hasOutput; self.hasInput = hasInput
        self.outputMute = outputMute; self.inputMute = inputMute
        self.isHidden = isHidden; self.isMutedOutput = isMutedOutput; self.isMutedInput = isMutedInput
    }
}

public final class AudioController {
    private let hardware: AudioHardware
    private let stash: AudioStash
    private var settings: AudioSettings
    private let now: () -> Date
    private let after: (TimeInterval, @escaping () -> Void) -> Void
    private let settingsChanged: (AudioSettings) -> Void
    private var echo = AudioEchoGuard()
    private var enforcing = false
    private var changedWhileEnforcing = false
    private var recheckScheduled = false
    /// How long after skipping an echo the re-check runs: just past the echo window, so a late change inside it is not lost.
    private static let recheckDelay = AudioEchoGuard.window + 0.05
    /// A bound on the passes one change can cause, so a system that keeps reporting changes can never hold the main thread.
    private static let maxPasses = 4

    public init(hardware: AudioHardware, stash: AudioStash, settings: AudioSettings, now: @escaping () -> Date = Date.init,
                after: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
                },
                settingsChanged: @escaping (AudioSettings) -> Void) {
        self.hardware = hardware; self.stash = stash; self.settings = settings; self.now = now; self.after = after
        self.settingsChanged = settingsChanged
        hardware.onChange = { [weak self] in self?.enforce() }
        forgetPendingReleasesThatAreListed()
        enforce()
    }

    /// Takes new settings from the config: gives back each key that left a muted list, then keeps the listed ones muted.
    /// Turning the feature or keepMuted off only stops enforcement; nothing is unmuted.
    public func apply(settings new: AudioSettings) {
        let old = settings.clamped, next = new.clamped
        settings = new
        forgetPendingReleasesThatAreListed()
        for (scope, before, after) in [(AudioScope.output, old.mutedOutputs, next.mutedOutputs), (.input, old.mutedInputs, next.mutedInputs)] {
            let kept = Set(after)
            for uid in before where !kept.contains(uid) { _ = release(AudioKey(uid: uid, scope: scope)) }
        }
        enforce()
    }

    public func menuModel() -> AudioMenuModel {
        AudioMenuModel.make(devices: hardware.devices(), defaultOutput: hardware.defaultUID(.output), defaultInput: hardware.defaultUID(.input),
                            settings: settings)
    }

    /// Makes the device the default for the scope, hidden or not. Returns the flash text.
    public func chooseDefault(uid: String, scope: AudioScope) -> String {
        let name = displayName(uid)
        guard hardware.setDefault(uid: uid, scope: scope) else { return Self.couldNotChange(name) }
        return "\(scope == .output ? "Output" : "Input"): \(name)"
    }

    /// Lists or unlists the key in its muted list (through `settingsChanged`), then mutes it now or gives it back. Returns the flash text.
    public func setMuted(_ muted: Bool, uid: String, scope: AudioScope) -> String {
        let name = displayName(uid)
        let key = AudioKey(uid: uid, scope: scope)
        if scope == .input && heldLive == uid { heldLive = nil }
        let device = hardware.devices().first { $0.uid == uid }
        // Only muting needs a control that works. Unmuting a listed device that has none (or lacks the scope, or whose control is ignored or
        // needs Wave Link) just clears the list, so the page's toggle can always switch an entry off; the release path writes nothing for it.
        if let device, muted, !device.has(scope) || !device.muteControl(for: scope).canSilence { return Self.couldNotChange(name) }

        var next = settings
        var list = scope == .output ? settings.clamped.mutedOutputs : settings.clamped.mutedInputs
        if muted { if !list.contains(uid) { list.append(uid) } } else { list.removeAll { $0 == uid } }
        if scope == .output { next.mutedOutputs = list } else { next.mutedInputs = list }
        if next != settings {
            // Stored first, so a config change the callback makes comes back to apply(settings:) as no change.
            settings = next
            forgetPendingReleasesThatAreListed()
            settingsChanged(next)
        }

        let ok: Bool
        if muted {
            guard let device else { return "Muted \(name)" }
            let level = [key: hardware.level(key)]
            let only = scope == .output ? AudioSettings(mutedOutputs: [uid]) : AudioSettings(mutedInputs: [uid])
            ok = perform(AudioEnforcement.mutePlan(devices: [device], levels: level, settings: only), levels: level)
        } else {
            ok = release(key)
        }
        guard ok else {
            if muted { unlistIfControlStopped(key) }
            return Self.couldNotChange(name)
        }
        return muted ? "Muted \(name)" : "Unmuted \(name)"
    }

    /// After a refused mute: a device that ignores the write is found out by the write itself (its control reads as ignored afterwards), and
    /// the key was listed before the write. It is taken off again, so the list never says "muted" for a mic that is still live. A control
    /// that still works (the system merely refused this once) keeps the key listed, to be tried again when the device changes.
    private func unlistIfControlStopped(_ key: AudioKey) {
        let device = hardware.devices().first { $0.uid == key.uid }
        guard let device, device.has(key.scope), !device.muteControl(for: key.scope).canSilence else { return }
        var next = settings
        if key.scope == .output { next.mutedOutputs.removeAll { $0 == key.uid } } else { next.mutedInputs.removeAll { $0 == key.uid } }
        guard next != settings else { return }
        settings = next
        stash.setVolume(nil, for: key)
        settingsChanged(next)
    }

    private var heldLive: String?

    public var defaultInput: String? { hardware.defaultUID(.input) }

    /// Whether a microphone is silent right now, as it reports itself; nil when it is not there or cannot say.
    public func inputMuted(uid: String) -> Bool? { silent(uid: uid, scope: .input) }

    /// One of the audio.* automation commands. `device` is a device's id, its name or the part of a name only one device has; without it
    /// mute, unmute and toggle-mute act on the default device. They act on the microphone unless `scope` is "output".
    public func command(_ verb: String, device: String? = nil, scope: String? = nil) -> Result<AutomationReply, AutomationError> {
        let devices = hardware.devices()
        if verb == "list" {
            return .success(AutomationReply("\(devices.count) audio \(devices.count == 1 ? "device" : "devices")", value: listValue(devices)))
        }
        let on: AudioScope
        if verb == "output" || verb == "input" { on = verb == "output" ? .output : .input }
        else if !["mute", "unmute", "toggle-mute"].contains(verb) { return .failure(AutomationError("Audio has no \"\(verb)\".", kind: .notFound)) }
        else if (scope ?? "").isEmpty || scope?.lowercased() == "input" { on = .input }
        else if scope?.lowercased() == "output" { on = .output }
        else { return .failure(AutomationError("scope is input or output.", kind: .invalid)) }

        let wanted = (device ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = devices.filter { $0.has(on) }
        var found: [AudioDevice]
        if wanted.isEmpty {
            if verb == "output" || verb == "input" { return .failure(AutomationError("audio.\(verb) needs a device.", kind: .invalid)) }
            let current = hardware.defaultUID(on)
            found = pool.filter { $0.uid == current }
            if found.isEmpty { return .failure(AutomationError(on == .output ? "There is no default output." : "There is no default microphone.", kind: .notFound)) }
        } else {
            found = pool.filter { $0.uid == wanted || $0.name.lowercased() == wanted.lowercased() }
            if found.isEmpty { found = pool.filter { $0.name.lowercased().contains(wanted.lowercased()) } }
            if found.isEmpty { return .failure(AutomationError("No \(on == .output ? "output" : "microphone") called \"\(wanted)\".", kind: .notFound)) }
            if found.count > 1 { return .failure(AutomationError("More than one device fits \"\(wanted)\".", kind: .ambiguous)) }
        }
        let uid = found[0].uid

        let message: String
        if verb == "output" || verb == "input" {
            message = chooseDefault(uid: uid, scope: on)
        } else {
            var mute = verb == "mute"
            if verb == "toggle-mute" {
                guard let now = silent(uid: uid, scope: on) else { return .failure(AutomationError("\(found[0].name) does not say whether it is muted.", kind: .failed)) }
                mute = !now
            }
            message = setMuted(mute, uid: uid, scope: on)
        }
        return Self.isFailure(message) ? .failure(AutomationError(message, kind: .failed)) : .success(AutomationReply(message))
    }

    private func listValue(_ devices: [AudioDevice]) -> JSONValue {
        let output = hardware.defaultUID(.output), input = hardware.defaultUID(.input)
        return .object(["devices": .array(devices.map { d in
            var o: [String: JSONValue] = ["uid": .string(d.uid), "name": .string(d.name), "output": .bool(d.hasOutput), "input": .bool(d.hasInput)]
            if d.hasOutput {
                o["defaultOutput"] = .bool(d.uid == output)
                if let m = silent(uid: d.uid, scope: .output) { o["mutedOutput"] = .bool(m) }
            }
            if d.hasInput {
                o["defaultInput"] = .bool(d.uid == input)
                if let m = silent(uid: d.uid, scope: .input) { o["mutedInput"] = .bool(m) }
            }
            return .object(o)
        })])
    }

    private func silent(uid: String, scope: AudioScope) -> Bool? {
        guard let device = hardware.devices().first(where: { $0.uid == uid }), device.has(scope) else { return nil }
        let level = hardware.level(AudioKey(uid: uid, scope: scope))
        switch device.muteControl(for: scope) {
        case .mute: return level.muted
        case .volumeOnly: return level.volume.map { $0 == 0 }
        default: return nil
        }
    }

    /// Mute or unmute a microphone for as long as a button is held. Nothing is saved: the remembered mute list stands, and applies
    /// again once the hold mutes. Returns whether the writes were accepted.
    public func endHold() { heldLive = nil }

    public func holdMute(uid: String, muted: Bool) -> Bool {
        guard let device = hardware.devices().first(where: { $0.uid == uid }), device.has(.input), device.muteControl(for: .input).canSilence else { return false }
        let key = AudioKey(uid: uid, scope: .input)
        heldLive = muted ? nil : uid
        guard muted else { return release(key) }
        let level = [key: hardware.level(key)]
        return perform(AudioEnforcement.mutePlan(devices: [device], levels: level, settings: AudioSettings(mutedInputs: [uid])), levels: level)
    }

    /// The rows for the Audio settings page.
    public func deviceRows() -> [AudioPageRow] {
        let s = settings.clamped
        let hidden = Set(s.hiddenDevices), mutedOut = Set(s.mutedOutputs), mutedIn = Set(s.mutedInputs)
        let devices = hardware.devices()
        var rows = devices.map { d in
            AudioPageRow(uid: d.uid, name: d.name, connected: true, hasOutput: d.hasOutput, hasInput: d.hasInput,
                         outputMute: d.outputMute, inputMute: d.inputMute, isHidden: hidden.contains(d.uid),
                         isMutedOutput: mutedOut.contains(d.uid), isMutedInput: mutedIn.contains(d.uid))
        }
        var seen = Set(devices.map(\.uid))
        for uid in s.mutedOutputs + s.mutedInputs + s.hiddenDevices where seen.insert(uid).inserted {
            rows.append(AudioPageRow(uid: uid, name: stash.name(uid: uid) ?? uid, connected: false,
                                     hasOutput: mutedOut.contains(uid), hasInput: mutedIn.contains(uid), outputMute: .none, inputMute: .none,
                                     isHidden: hidden.contains(uid), isMutedOutput: mutedOut.contains(uid), isMutedInput: mutedIn.contains(uid)))
        }
        return rows
    }

    // MARK: Enforcement

    /// Runs on every change the system reports. A change that arrives while a pass is writing (the echo of Perch's own write) is folded
    /// into one more pass rather than nested.
    private func enforce() {
        if enforcing { changedWhileEnforcing = true; return }
        enforcing = true
        defer { enforcing = false }
        var passes = 0
        repeat {
            changedWhileEnforcing = false
            enforcePass()
            passes += 1
        } while changedWhileEnforcing && passes < Self.maxPasses
    }

    private func enforcePass() {
        let devices = hardware.devices()
        for d in devices where stash.name(uid: d.uid) != d.name { stash.setName(d.name, uid: d.uid) }
        finishPendingReleases(devices)
        guard settings.enabled, settings.keepMuted else { return }
        let s = settings.clamped
        let at = now()
        // Push-to-talk may be speaking through a muted microphone.
        let listed: [AudioScope: Set<String>] = [.output: Set(s.mutedOutputs), .input: Set(s.mutedInputs.filter { $0 != heldLive })]
        var levels: [AudioKey: AudioLevel] = [:]
        var skippedEcho = false
        for d in devices {
            for scope in [AudioScope.output, .input] where d.has(scope) && listed[scope]?.contains(d.uid) == true {
                let key = AudioKey(uid: d.uid, scope: scope)
                if echo.isEcho(key, at: at) { skippedEcho = true; continue }
                levels[key] = hardware.level(key)
            }
        }
        _ = perform(AudioEnforcement.mutePlan(devices: devices, levels: levels, settings: s), levels: levels)
        if skippedEcho { scheduleRecheck() }
    }

    /// A key skipped as an echo was not read, so a real change inside the window (macOS often touches the fallback device's mute more
    /// than once during a switch) would be lost. One re-check, however many keys were skipped, runs once the window has closed.
    private func scheduleRecheck() {
        guard !recheckScheduled else { return }
        recheckScheduled = true
        after(Self.recheckDelay) { [weak self] in
            guard let self else { return }
            self.recheckScheduled = false
            self.enforce()
        }
    }

    /// Gives back, once, each key the person unmuted while its device was unplugged, now that the device is connected again.
    /// This follows an explicit choice, so it runs whether or not enforcement is on.
    private func finishPendingReleases(_ devices: [AudioDevice]) {
        let pending = stash.pendingReleases
        guard !pending.isEmpty else { return }
        let connected = Set(devices.flatMap { d in [AudioScope.output, .input].filter(d.has).map { AudioKey(uid: d.uid, scope: $0) } })
        let due = pending.intersection(connected)
        guard !due.isEmpty else { return }
        // Cleared before the writes, so the passes their echoes cause do not give the same key back again.
        stash.pendingReleases = pending.subtracting(due)
        for key in due.sorted(by: { ($0.uid, $0.scope.rawValue) < ($1.uid, $1.scope.rawValue) }) {
            _ = release(key)
            stash.setVolume(nil, for: key)
        }
    }

    /// A key that is listed again is kept muted, not given back.
    private func forgetPendingReleasesThatAreListed() {
        let pending = stash.pendingReleases
        guard !pending.isEmpty else { return }
        let s = settings.clamped
        let listed = Set(s.mutedOutputs.map { AudioKey(uid: $0, scope: .output) } + s.mutedInputs.map { AudioKey(uid: $0, scope: .input) })
        let kept = pending.subtracting(listed)
        if kept != pending { stash.pendingReleases = kept }
    }

    /// Gives a key back: a real mute is cleared, a volume-only device gets its saved volume while it is still at 0.
    /// A device that is not connected is given back when it next connects (its saved volume is kept until then).
    private func release(_ key: AudioKey) -> Bool {
        guard let device = hardware.devices().first(where: { $0.uid == key.uid }), device.has(key.scope) else {
            stash.pendingReleases.insert(key)
            return true
        }
        let level = hardware.level(key)
        let ok = perform(AudioEnforcement.releasePlan(key: key, device: device, level: level, saved: stash.volume(key)), levels: [key: level])
        if ok { stash.setVolume(nil, for: key) }
        return ok
    }

    /// Performs the plan, noting each write before it is made (its echo can arrive during the write). Before a volume-only mute the
    /// current volume is saved so release can give it back. False when the system refused any write.
    private func perform(_ plan: [AudioAction], levels: [AudioKey: AudioLevel]) -> Bool {
        var ok = true
        for action in plan {
            switch action {
            case let .setMuted(key, muted):
                echo.noteWrite(key, at: now())
                ok = hardware.setMuted(muted, key: key) && ok
            case let .setVolume(key, volume):
                if volume == 0, let current = levels[key]?.volume, current > 0 { stash.setVolume(current, for: key) }
                echo.noteWrite(key, at: now())
                ok = hardware.setVolume(volume, key: key) && ok
            }
        }
        return ok
    }

    private func displayName(_ uid: String) -> String {
        hardware.devices().first { $0.uid == uid }?.name ?? stash.name(uid: uid) ?? uid
    }

    private static let couldNotChangePrefix = "Could not change "
    private static func couldNotChange(_ name: String) -> String { couldNotChangePrefix + name }

    /// Whether the text `chooseDefault` or `setMuted` returned says the change was refused or impossible, so the settings page can show its own
    /// words for it. The two texts are made in this one file, so they cannot drift apart.
    public static func isFailure(_ flash: String) -> Bool { flash.hasPrefix(couldNotChangePrefix) }
}
