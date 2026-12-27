import AppKit
import SwiftUI
import RemapperCore

/// Push-to-talk and push-to-mute on the default microphone, from a held button or shortcut, and the MIC LIVE / MUTED pill.
/// While talk is held a remembered name of the microphone lets a crash be put right (muted) at the next start.
@MainActor
final class MicService {
    static let shared = MicService()
    private static let markerKey = "micLeftLive"

    private var hold = MicHold()
    private var mic: String?            // the microphone the holds are about: a change of default mid-hold does not move them
    private var timer: Timer?
    private var pill: NSPanel?
    private var pillLabel: NSTextField?
    private var pillWanted = false
    private var recoveryTries = 20
    private var ticks = 0
    private var talkKey: (Int?, [String]) = (nil, [])
    private var muteKey: (Int?, [String]) = (nil, [])
    private var started = false

    func apply(_ settings: AudioSettings) {
        start()
        // Registering again would lose the release of a shortcut that is being held, so only a change does it.
        if talkKey.0 != settings.talkKeyCode || talkKey.1 != settings.talkModifiers {
            up("talk key")
            talkKey = (settings.talkKeyCode, settings.talkModifiers)
            GlobalHotKey.talk.register(keyCode: settings.talkKeyCode, modifiers: settings.talkModifiers)
        }
        if muteKey.0 != settings.muteKeyCode || muteKey.1 != settings.muteModifiers {
            up("mute key")
            muteKey = (settings.muteKeyCode, settings.muteModifiers)
            GlobalHotKey.micMute.register(keyCode: settings.muteKeyCode, modifiers: settings.muteModifiers)
        }
        pillWanted = settings.micPill
        showPill()
        if pillWanted || UserDefaults.standard.string(forKey: Self.markerKey) != nil { run() }
    }

    private func start() {
        guard !started else { return }
        started = true
        GlobalHotKey.talk.onPress = { MainActor.assumeIsolated { MicService.shared.down(.talk, holder: "talk key") } }
        GlobalHotKey.talk.onRelease = { MainActor.assumeIsolated { MicService.shared.up("talk key") } }
        GlobalHotKey.micMute.onPress = { MainActor.assumeIsolated { MicService.shared.down(.mute, holder: "mute key") } }
        GlobalHotKey.micMute.onRelease = { MainActor.assumeIsolated { MicService.shared.up("mute key") } }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { MicService.shared.abort() } }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MicService.shared.abort() }
        }
    }

    private var defaultMic: String? { AudioRuntime.controller?.defaultInput }

    func down(_ kind: MicHoldKind, holder: String) {
        if !hold.holding {
            let now = defaultMic
            if now != mic { hold.forget() }
            mic = now
        }
        guard let mic else { flash("No microphone to mute"); return }
        set(hold.down(kind, holder: holder, currentlyMuted: AudioRuntime.controller?.inputMuted(uid: mic) ?? true, now: CACurrentMediaTime()))
        run()
    }

    func up(_ holder: String) { set(hold.up(holder: holder)) }

    /// The release will not come.
    func abort() { set(hold.abort()) }

    /// A device went away: if a button is held, its release may have gone with it.
    func deviceLost() { if hold.holding { abort() } }

    private func set(_ muted: Bool?) {
        guard let muted, let mic else { return }
        // The marker means "a held push-to-talk has this microphone live". Restoring one that was live before is not that.
        let talking = !muted && hold.holding
        if talking { UserDefaults.standard.set(mic, forKey: Self.markerKey) }
        let ok = AudioRuntime.controller?.holdMute(uid: mic, muted: muted) ?? false
        if !hold.holding { AudioRuntime.controller?.endHold() }
        if ok && !talking && UserDefaults.standard.string(forKey: Self.markerKey) == mic { UserDefaults.standard.removeObject(forKey: Self.markerKey) }
        if !ok { flash(muted ? "Could not mute the microphone. It may still be live." : "Could not unmute the microphone") }
        showPill()
    }

    /// A short message by the menu bar icon; the app delegate sets it.
    var flash: (String) -> Void = { _ in }

    private func run() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { MicService.shared.tick() } }
    }

    private func tick() {
        set(hold.tick(now: CACurrentMediaTime()))
        if !hold.holding, let left = UserDefaults.standard.string(forKey: Self.markerKey) {
            // Kept until it works (Wave Link may start late, the microphone may be unplugged): every tick at first, then every 5 seconds.
            recoveryTries -= 1
            ticks += 1
            if (recoveryTries > 0 || ticks % 10 == 0) && AudioRuntime.controller?.holdMute(uid: left, muted: true) == true {
                UserDefaults.standard.removeObject(forKey: Self.markerKey)
            }
        }
        showPill()
        if !hold.holding && pill == nil && UserDefaults.standard.string(forKey: Self.markerKey) == nil {
            timer?.invalidate()
            timer = nil
        }
    }

    private func showPill() {
        guard pillWanted else { pill?.orderOut(nil); pill = nil; return }
        if pill == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 110, height: 28), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .statusBar
            panel.hidesOnDeactivate = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.sharingType = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let label = NSTextField(labelWithString: "")
            label.alignment = .center
            label.font = .boldSystemFont(ofSize: 13)
            label.textColor = .white
            label.frame = NSRect(x: 0, y: 5, width: 110, height: 18)
            let body = NSView(frame: NSRect(x: 0, y: 0, width: 110, height: 28))
            body.wantsLayer = true
            body.layer?.cornerRadius = 14
            body.addSubview(label)
            panel.contentView = body
            pill = panel
            pillLabel = label
            panel.orderFrontRegardless()
        }
        // What the microphone itself reports, not what Perch asked for.
        let uid = hold.holding ? mic : defaultMic
        let muted = uid.flatMap { AudioRuntime.controller?.inputMuted(uid: $0) }
        pillLabel?.stringValue = muted == true ? "MUTED" : muted == false ? "MIC LIVE" : "NO MIC"
        pill?.contentView?.layer?.backgroundColor = (muted == false ? NSColor.systemRed : NSColor.darkGray).cgColor
        if let frame = NSScreen.main?.visibleFrame { pill?.setFrameOrigin(NSPoint(x: frame.maxX - 126, y: frame.maxY - 44)) }
    }
}
