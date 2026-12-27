import CoreGraphics
import Foundation

// The menu bar panel (Task 16), as plain values. `MenuPanelState` is what the panel shows, read from the services by the app; `MenuPanelModel.make`
// turns it into sections of rows, each with a stable id, in the order the old `NSMenu` had them (docs/material.md has the inventory the tests check);
// `MenuPanelNavigation` is which drill-in page is open (call C2: a submenu is a page with a Back row; Escape goes back one level, then closes);
// `MenuPanelFocus` moves keyboard focus through the rows; `MenuPanelPlacement` works out where the panel goes under its status item. The panel only
// draws these and hands a row's `MenuPanelAction` back to the app.

// MARK: - What the panel shows

public struct MenuPanelState: Equatable, Sendable {
    public struct Device: Equatable, Sendable {
        public var id: String, title: String, symbol: String
        public init(id: String, title: String, symbol: String) { self.id = id; self.title = title; self.symbol = symbol }
    }
    public struct LogitechDevice: Equatable, Sendable {
        public var id: String, name: String, symbol: String, batteryPercent: Int?, charging: Bool
        public init(id: String, name: String, symbol: String, batteryPercent: Int?, charging: Bool) {
            self.id = id; self.name = name; self.symbol = symbol; self.batteryPercent = batteryPercent; self.charging = charging
        }
    }
    public struct Named: Equatable, Sendable {
        public var id: String, name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }
    public struct OpenApp: Equatable, Sendable {
        public var pid: Int32, name: String
        public init(pid: Int32, name: String) { self.pid = pid; self.name = name }
    }

    // What is connected.
    public var devices: [Device] = []
    public var logitech: [LogitechDevice] = []
    /// Options+ is running and a Logitech device is connected.
    public var optionsPlusWarning = false
    /// ELECOM Mouse Assistant is running and an ELECOM mouse is connected.
    public var mouseAssistantWarning = false
    public var pendingMice: [Named] = []

    // Perch's own switches and tools.
    public var enabled = true
    public var hasMacros = false
    public var macrosRunning = false
    public var scenes: [Named] = []
    public var activeSceneID: String?
    public var activeSceneName: String?
    public var workspaces: [Named] = []
    public var workspaceRunning = false
    public var pinOn = false
    /// "2 windows": what the Pin row says while on.
    public var pinDetail = ""
    public var pinCount = 0
    public var zoomShowing = false
    public var drawShowing = false
    public var liveDraw = LiveDrawMode.off
    public var coversOn = false
    public var curtainOn = false
    public var coverShortcut: String?
    public var curtainShortcut: String?
    public var liveShortcut: String?
    public var liveThroughShortcut: String?
    public var breakRunning = false
    public var breakMinutes = 10
    /// The chosen shortcuts, already written out ("⌃⌥Z"); nil when none is set.
    public var zoomShortcut: String?
    public var drawShortcut: String?
    public var breakShortcut: String?
    // The teleprompter.
    public var teleprompterShowing = false
    public var teleprompterRunning = false
    public var teleprompterMode: TeleprompterMode = .manual
    /// The open script's title; nil when none is open.
    public var teleprompterScript: String?
    public var teleprompterShowShortcut: String?
    public var teleprompterPlayShortcut: String?
    // Talk Timer.
    public var talkTimer: TalkTimerStatus = .idle
    public var talkTimerMinutes: Int = 30
    // Desk KVM.
    public var deskKvmPresets: [Named] = []
    public var deskKvmMonitorCount: Int = 0

    // Presenting.
    public var ringOn = false
    public var keystrokesOn = false
    public var keepAwakeOn = false
    /// What Keep Awake says while on ("On for 1:05:09").
    public var keepAwakeStatus = ""
    public var keepAwakeDisplaySleep = false
    public var openApps: [OpenApp] = []
    public var audio = AudioMenuModel()
    public var hideDesktop = false
    public var focusDim = false
    public var mirror = false

    // Permissions and the Advanced page.
    public var accessibilityGranted = true
    public var inputMonitoringGranted = true
    /// "granted", "denied" and so on (`Permissions.describe`).
    public var inputMonitoringState = "granted"
    public var screenRecordingGranted = true
    public var tapRunning = true
    public var hidOpen = false
    public var hidInterfaces = 0
    public var hidSummaries: [String] = []
    /// Apps that also take the buttons and are running, other than ELECOM Mouse Assistant (which has its own Quit row).
    public var conflicts: [String] = []
    public var mouseAssistantRunning = false
    public var slowPointerPercent = 50
    public var slowPointerOn = false
    public var probing = false

    public init() {}
}

// MARK: - What a row does

public enum MenuPanelAction: Equatable, Sendable {
    case setUpNewMouse, quitMouseAssistant
    case toggleEnabled, stopAllMacros, toggleScene(String), exitScene, openScenes, runWorkspace(String), openWorkspaces, togglePin, unpinAll
    case toggleZoom, toggleDraw, toggleCovers, editCovers, toggleCurtain, toggleLiveDraw, toggleLiveThrough, toggleBreak, startBreak(minutes: Int)
    case toggleTeleprompter, toggleTeleprompterPlay
    case startTalkTimer(Int?), stopTalkTimer, pauseTalkTimer, resumeTalkTimer, adjustTalkTimer(Int), openTalkTimer
    case runDeskKvmPreset(String), deskKvmBrightness(Int), openDeskKvm
    case toggleRing, toggleKeystrokes
    case keepAwakeFor(minutes: Int), keepAwakeUntil, keepAwakeWhileOpen(pid: Int32), toggleKeepAwakeDisplaySleep, toggleKeepAwake
    case chooseAudio(uid: String, scope: AudioScope), setAudioMuted(uid: String, scope: AudioScope, muted: Bool)
    case toggleHideDesktop, toggleFocusDim, toggleMirror
    case openSettings, openPermissions
    case toggleSlowPointer, previewEffect(EffectKind), toggleProbe, openConfig, reloadConfig, openLogs
    case quit

    /// Whether the panel closes when this runs. Switching something on or off (and choosing a sound device) leaves it open, so the row shows the new
    /// state; anything that opens a window, asks a question, starts a tool on the screen or acts on another app's window closes it first, as the menu did.
    public var closesPanel: Bool {
        switch self {
        case .toggleEnabled, .toggleScene, .exitScene, .toggleRing, .toggleKeystrokes, .toggleHideDesktop, .toggleFocusDim, .toggleMirror, .toggleKeepAwakeDisplaySleep,
             .chooseAudio, .setAudioMuted, .toggleSlowPointer, .toggleProbe, .stopAllMacros, .toggleTeleprompter, .toggleTeleprompterPlay,
             .startTalkTimer, .stopTalkTimer, .pauseTalkTimer, .resumeTalkTimer, .adjustTalkTimer, .runDeskKvmPreset, .deskKvmBrightness:
            return false
        default:
            return true
        }
    }

    /// Zoom, Draw and the break start a quarter of a second after the panel has closed, as they did after the menu closed, so the display under the
    /// pointer is the one in use.
    public var startsAfterClosing: Bool {
        switch self {
        case .toggleZoom, .toggleDraw, .toggleCovers, .editCovers, .toggleCurtain, .toggleLiveDraw, .toggleLiveThrough, .toggleBreak, .startBreak: return true
        default: return false
        }
    }
}

// MARK: - Rows and sections

public struct MenuPanelRow: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// Something on or off (the old checkmark items).
        case toggle(Bool)
        /// One of a group, chosen or not (a sound device).
        case choice(Bool)
        case action
        /// A drill-in page.
        case page([MenuPanelSection])
        /// Words only: not focusable, does nothing.
        case info
        /// A page's first row: goes back up one level. Its title is the page's.
        case back

        public var name: String {
            switch self {
            case .toggle: return "toggle"
            case .choice: return "choice"
            case .action: return "action"
            case .page: return "page"
            case .info: return "info"
            case .back: return "back"
            }
        }
        public var isPage: Bool { if case .page = self { return true } else { return false } }
        /// Information rows are never focusable.
        public var isInteractive: Bool { self != .info }
    }

    public var id: String
    public var title: String
    public var systemImage: String?
    public var kind: Kind
    public var isEnabled = true
    /// A keyboard shortcut, already written out ("⌘,").
    public var shortcutHint: String?
    /// A second line: what a page row is set to ("On for 1:05:09", the output in use).
    public var detail: String?
    /// The old tooltip: VoiceOver's hint, the pointer's help tag.
    public var help: String?
    /// A warning row (the words and icon use the warning colour).
    public var isWarning = false
    /// The process whose app icon this row shows (Keep Awake's app rows).
    public var appIcon: Int32?
    /// What the row does; nil for information, pages and Back.
    public var action: MenuPanelAction?

    public init(id: String, title: String, systemImage: String? = nil, kind: Kind, isEnabled: Bool = true, shortcutHint: String? = nil, detail: String? = nil,
                help: String? = nil, isWarning: Bool = false, appIcon: Int32? = nil, action: MenuPanelAction? = nil) {
        self.id = id; self.title = title; self.systemImage = systemImage; self.kind = kind; self.isEnabled = isEnabled; self.shortcutHint = shortcutHint
        self.detail = detail; self.help = help; self.isWarning = isWarning; self.appIcon = appIcon; self.action = action
    }

    /// A page row's sections (empty for any other row).
    public var pageSections: [MenuPanelSection] { if case .page(let s) = kind { return s } else { return [] } }
    /// A page row's rows, in order.
    public var pageRows: [MenuPanelRow] { pageSections.flatMap(\.rows) }
}

public struct MenuPanelSection: Equatable, Sendable, Identifiable {
    public var id: String
    /// Shown above the rows, and the name VoiceOver gives the group (a set of choices is named for what is being chosen).
    public var title: String?
    public var rows: [MenuPanelRow]
    public init(id: String, title: String? = nil, rows: [MenuPanelRow]) { self.id = id; self.title = title; self.rows = rows }
}

public struct MenuPanelModel: Equatable, Sendable {
    public var sections: [MenuPanelSection]
    public init(sections: [MenuPanelSection]) { self.sections = sections }

    /// The ids of the rows at the top level, in order.
    public var topRowIDs: [String] { sections.flatMap { $0.rows.map(\.id) } }

    public func section(id: String) -> MenuPanelSection? { sections.first { $0.id == id } }

    /// A row anywhere, pages included.
    public func row(id: String) -> MenuPanelRow? { Self.find(id, in: sections) }

    /// Every row id, pages included.
    public var allRowIDs: [String] {
        func ids(_ s: [MenuPanelSection]) -> [String] { s.flatMap { $0.rows.flatMap { [$0.id] + ids($0.pageSections) } } }
        return ids(sections)
    }

    /// What activating the row does: nothing for a disabled row, information, a page (pages open instead) or a row that is not there.
    public func activate(_ id: String) -> MenuPanelAction? {
        guard let row = row(id: id), row.isEnabled else { return nil }
        return row.action
    }

    private static func find(_ id: String, in sections: [MenuPanelSection]) -> MenuPanelRow? {
        for s in sections {
            for r in s.rows {
                if r.id == id { return r }
                if let deeper = find(id, in: r.pageSections) { return deeper }
            }
        }
        return nil
    }
}

// MARK: - Building it

extension MenuPanelModel {
    public static let keepAwakeDisplaySleepHelp = "On: the screen can dim, sleep or show the screen saver while the Mac stays awake. Off: the screen stays awake too."
    public static let volumeOnlyMuteHelp = "This device has no mute switch, so Perch turns its volume down to 0."
    public static let breakLengths = [5, 10, 15, 20, 30]

    public static func make(_ s: MenuPanelState) -> MenuPanelModel {
        var out: [MenuPanelSection] = [MenuPanelSection(id: "header", rows: [MenuPanelRow(id: "header", title: "Perch", kind: .info)])]

        // What is connected, with battery where the device reports it.
        var devices: [MenuPanelRow] = []
        if s.devices.isEmpty && s.logitech.isEmpty {
            devices.append(MenuPanelRow(id: "devices.none", title: "No devices connected", systemImage: "computermouse", kind: .info))
        }
        for d in s.devices { devices.append(MenuPanelRow(id: "devices.device.\(d.id)", title: d.title, systemImage: d.symbol, kind: .info)) }
        for d in s.logitech {
            var title = d.name
            if let pct = d.batteryPercent { title += "  \(pct)%\(d.charging ? " (charging)" : "")" }
            devices.append(MenuPanelRow(id: "devices.logitech.\(d.id)", title: title, systemImage: d.symbol, kind: .info))
        }
        if s.optionsPlusWarning, !s.logitech.isEmpty {
            devices.append(MenuPanelRow(id: "devices.optionsPlus", title: "Warning: Logi Options+ is running", systemImage: "exclamationmark.triangle", kind: .info, isWarning: true))
        }
        if s.mouseAssistantWarning {
            devices.append(MenuPanelRow(id: "devices.quitMouseAssistant", title: "ELECOM Mouse Assistant is running: quit it", systemImage: "exclamationmark.triangle.fill",
                                        kind: .action, isWarning: true, action: .quitMouseAssistant))
        }
        for m in s.pendingMice {
            devices.append(MenuPanelRow(id: "devices.pending.\(m.id)", title: "New mouse found: \(m.name). Set up…", systemImage: "sparkles", kind: .action, action: .setUpNewMouse))
        }
        out.append(MenuPanelSection(id: "devices", title: "Devices", rows: devices))

        // Perch's own switch and tools.
        var controls = [MenuPanelRow(id: "enabled", title: "Enabled", systemImage: "power.circle", kind: .toggle(s.enabled), action: .toggleEnabled)]
        if s.hasMacros {
            controls.append(MenuPanelRow(id: "macros.stopAll", title: "Stop all macros", systemImage: "stop.circle", kind: .action, isEnabled: s.macrosRunning, action: .stopAllMacros))
        }
        controls.append(MenuPanelRow(id: "scenes", title: "Scenes", systemImage: "sparkles", kind: .page(scenesPage(s)), detail: s.activeSceneName))
        controls.append(MenuPanelRow(id: "workspaces", title: "Workspaces", systemImage: "rectangle.3.group", kind: .page(workspacesPage(s))))
        controls.append(MenuPanelRow(id: "pin", title: s.pinOn ? "Always On Top: \(s.pinDetail)" : "Pin the front window on top", systemImage: "pin",
                                     kind: .toggle(s.pinOn), help: PinText.explanation, action: .togglePin))
        if s.pinCount > 1 {
            controls.append(MenuPanelRow(id: "pin.unpinAll", title: "Unpin all \(s.pinCount) windows", systemImage: "pin.slash", kind: .action, action: .unpinAll))
        }
        controls.append(MenuPanelRow(id: "zoom", title: "Zoom and Draw", systemImage: "plus.magnifyingglass", kind: .page(zoomPage(s))))
        controls.append(MenuPanelRow(id: "teleprompter", title: "Teleprompter", systemImage: "text.alignleft", kind: .page(teleprompterPage(s)),
                                     detail: s.teleprompterShowing ? "\(s.teleprompterRunning ? "Running" : "Paused") in \(s.teleprompterMode.title)" : nil))
        out.append(MenuPanelSection(id: "controls", rows: controls))

        // The presenting tools.
        var presenting = [
            MenuPanelRow(id: "ring", title: "Cursor ring", systemImage: "circle.dashed", kind: .toggle(s.ringOn), action: .toggleRing),
            MenuPanelRow(id: "keystrokes", title: "Keystrokes", systemImage: "keyboard", kind: .toggle(s.keystrokesOn), action: .toggleKeystrokes),
            MenuPanelRow(id: "keepAwake", title: s.keepAwakeOn ? "Keep Awake: on" : "Keep Awake", systemImage: "cup.and.saucer", kind: .page(keepAwakePage(s)),
                         detail: s.keepAwakeOn ? s.keepAwakeStatus : nil),
        ]
        presenting += audioRows(s.audio)
        presenting += [
            MenuPanelRow(id: "hideDesktop", title: "Hide Desktop", systemImage: "rectangle.dashed", kind: .toggle(s.hideDesktop), action: .toggleHideDesktop),
            MenuPanelRow(id: "focusDim", title: "Focus Dim", systemImage: "moon", kind: .toggle(s.focusDim), action: .toggleFocusDim),
            MenuPanelRow(id: "mirror", title: "Mirror", systemImage: "person.crop.circle", kind: .toggle(s.mirror), action: .toggleMirror),
            MenuPanelRow(id: "talkTimer", title: "Talk Timer", systemImage: "stopwatch", kind: .page(talkTimerPage(s)),
                         detail: s.talkTimer.isActive ? s.talkTimer.displayText : nil),
            MenuPanelRow(id: "deskKvm", title: "Desk KVM", systemImage: "display.2", kind: .page(deskKvmPage(s)),
                         detail: s.deskKvmMonitorCount > 0 ? "\(s.deskKvmMonitorCount) \(s.deskKvmMonitorCount == 1 ? "monitor" : "monitors")" : nil),
        ]
        out.append(MenuPanelSection(id: "presenting", title: "Presenting", rows: presenting))

        // Only when something needs attention.
        if !s.accessibilityGranted || !s.inputMonitoringGranted || !s.tapRunning {
            var attention: [MenuPanelRow] = []
            if !s.accessibilityGranted {
                attention.append(MenuPanelRow(id: "permissions.accessibility", title: "Accessibility permission needed", systemImage: "exclamationmark.triangle", kind: .info, isWarning: true))
            }
            if !s.inputMonitoringGranted {
                attention.append(MenuPanelRow(id: "permissions.inputMonitoring", title: "Input Monitoring permission needed", systemImage: "exclamationmark.triangle", kind: .info, isWarning: true))
            }
            attention.append(MenuPanelRow(id: "permissions.open", title: "Permissions…", systemImage: "lock.shield", kind: .action, action: .openPermissions))
            out.append(MenuPanelSection(id: "attention", title: "Needs attention", rows: attention))
        }

        out.append(MenuPanelSection(id: "more", rows: [MenuPanelRow(id: "advanced", title: "Advanced", systemImage: "wrench.and.screwdriver", kind: .page(advancedPage(s)))]))
        out.append(MenuPanelSection(id: "app", rows: [
            MenuPanelRow(id: "settings", title: "Settings…", systemImage: "gearshape", kind: .action, shortcutHint: "⌘,", action: .openSettings),
            MenuPanelRow(id: "quit", title: "Quit Perch", systemImage: "power", kind: .action, action: .quit),
        ]))
        return MenuPanelModel(sections: out)
    }

    private static func scenesPage(_ s: MenuPanelState) -> [MenuPanelSection] {
        if s.scenes.isEmpty {
            return [MenuPanelSection(id: "scenes.list", rows: [
                MenuPanelRow(id: "scenes.none", title: "No scenes yet", kind: .info),
                MenuPanelRow(id: "scenes.create", title: "Create one in Settings…", systemImage: "plus", kind: .action, action: .openScenes),
            ])]
        }
        var sections: [MenuPanelSection] = []
        if let name = s.activeSceneName {
            sections.append(MenuPanelSection(id: "scenes.active", rows: [
                MenuPanelRow(id: "scenes.exit", title: "Exit \(name) & restore", systemImage: "arrow.counterclockwise", kind: .action, action: .exitScene),
            ]))
        }
        let toggles = s.scenes.map { sc in
            let isOn = s.activeSceneID?.caseInsensitiveCompare(sc.id) == .orderedSame
            return MenuPanelRow(id: "scenes.toggle.\(sc.id)", title: sc.name, systemImage: "sparkles", kind: .toggle(isOn), action: .toggleScene(sc.id))
        }
        sections.append(MenuPanelSection(id: "scenes.list", rows: toggles))
        sections.append(MenuPanelSection(id: "scenes.more", rows: [
            MenuPanelRow(id: "scenes.edit", title: "Manage scenes…", systemImage: "pencil", kind: .action, action: .openScenes),
        ]))
        return sections
    }

    private static func workspacesPage(_ s: MenuPanelState) -> [MenuPanelSection] {
        if s.workspaces.isEmpty {
            return [MenuPanelSection(id: "workspaces.list", rows: [
                MenuPanelRow(id: "workspaces.none", title: "No workspaces yet", kind: .info),
                MenuPanelRow(id: "workspaces.create", title: "Create one in Settings…", systemImage: "plus", kind: .action, action: .openWorkspaces),
            ])]
        }
        let runs = s.workspaces.map { w in
            MenuPanelRow(id: "workspaces.run.\(w.id)", title: w.name, systemImage: "play", kind: .action, isEnabled: !s.workspaceRunning, action: .runWorkspace(w.id))
        }
        return [MenuPanelSection(id: "workspaces.list", rows: runs),
                MenuPanelSection(id: "workspaces.more", rows: [MenuPanelRow(id: "workspaces.edit", title: "Edit workspaces…", systemImage: "pencil", kind: .action, action: .openWorkspaces)])]
    }

    private static func zoomPage(_ s: MenuPanelState) -> [MenuPanelSection] {
        var rows = [
            MenuPanelRow(id: "zoom.zoom", title: "Zoom the screen", systemImage: "plus.magnifyingglass", kind: .toggle(s.zoomShowing), shortcutHint: s.zoomShortcut, action: .toggleZoom),
            MenuPanelRow(id: "zoom.draw", title: "Draw on the screen", systemImage: "pencil.tip", kind: .toggle(s.drawShowing), shortcutHint: s.drawShortcut, action: .toggleDraw),
            MenuPanelRow(id: "zoom.live", title: "Live draw", systemImage: "pencil.and.outline", kind: .toggle(s.liveDraw != .off), shortcutHint: s.liveShortcut, action: .toggleLiveDraw),
            MenuPanelRow(id: "zoom.through", title: s.liveDraw == .clickThrough ? "Live draw: draw again" : "Live draw: click through", systemImage: "cursorarrow.rays",
                         kind: .action, shortcutHint: s.liveThroughShortcut, action: .toggleLiveThrough),
            MenuPanelRow(id: "zoom.cover", title: "Cover boxes", systemImage: "eye.slash", kind: .toggle(s.coversOn), shortcutHint: s.coverShortcut, action: .toggleCovers),
            MenuPanelRow(id: "zoom.coverEdit", title: "Edit cover boxes", systemImage: "rectangle.dashed", kind: .action, shortcutHint: nil, action: .editCovers),
            MenuPanelRow(id: "zoom.curtain", title: "Privacy curtain", systemImage: "rectangle.fill", kind: .toggle(s.curtainOn), shortcutHint: s.curtainShortcut, action: .toggleCurtain),
            MenuPanelRow(id: "zoom.break", title: s.breakRunning ? "End the break timer" : "Start a break (\(s.breakMinutes) minutes)", systemImage: "timer",
                         kind: .toggle(s.breakRunning), shortcutHint: s.breakShortcut, action: .toggleBreak),
        ]
        if !s.breakRunning {
            let lengths = breakLengths.map { MenuPanelRow(id: "zoom.breakFor.\($0)", title: "\($0) minutes", kind: .action, action: .startBreak(minutes: $0)) }
            rows.append(MenuPanelRow(id: "zoom.breakFor", title: "Start a break for", systemImage: "hourglass", kind: .page([MenuPanelSection(id: "zoom.breakFor.list", rows: lengths)])))
        }
        return [MenuPanelSection(id: "zoom.tools", rows: rows)]
    }

    /// The teleprompter: the open script, show or hide, play or pause, and the mode. Play needs a script.
    private static func teleprompterPage(_ s: MenuPanelState) -> [MenuPanelSection] {
        let rows = [
            MenuPanelRow(id: "teleprompter.script", title: s.teleprompterScript ?? "No script open", systemImage: "doc.text", kind: .info),
            MenuPanelRow(id: "teleprompter.show", title: "Show the teleprompter", systemImage: "macwindow", kind: .toggle(s.teleprompterShowing),
                         shortcutHint: s.teleprompterShowShortcut, action: .toggleTeleprompter),
            MenuPanelRow(id: "teleprompter.play", title: s.teleprompterRunning ? "Pause the script" : "Play the script", systemImage: "playpause",
                         kind: .toggle(s.teleprompterRunning), isEnabled: s.teleprompterScript != nil, shortcutHint: s.teleprompterPlayShortcut,
                         action: .toggleTeleprompterPlay),
            MenuPanelRow(id: "teleprompter.mode", title: "Mode: \(s.teleprompterMode.title)", systemImage: "dial.medium", kind: .info),
        ]
        return [MenuPanelSection(id: "teleprompter.controls", rows: rows)]
    }

    private static func talkTimerPage(_ s: MenuPanelState) -> [MenuPanelSection] {
        var sections: [MenuPanelSection] = []
        if s.talkTimer.isActive {
            var rows: [MenuPanelRow] = [
                MenuPanelRow(id: "talkTimer.status", title: s.talkTimer.displayText, systemImage: "stopwatch", kind: .info),
            ]
            if s.talkTimer.phase == .running {
                rows.append(MenuPanelRow(id: "talkTimer.pause", title: "Pause", systemImage: "pause.fill", kind: .action, action: .pauseTalkTimer))
            } else if s.talkTimer.phase == .paused {
                rows.append(MenuPanelRow(id: "talkTimer.resume", title: "Resume", systemImage: "play.fill", kind: .action, action: .resumeTalkTimer))
            }
            rows.append(MenuPanelRow(id: "talkTimer.add1", title: "+1 min", systemImage: "plus", kind: .action, action: .adjustTalkTimer(1)))
            rows.append(MenuPanelRow(id: "talkTimer.add5", title: "+5 min", systemImage: "plus", kind: .action, action: .adjustTalkTimer(5)))
            rows.append(MenuPanelRow(id: "talkTimer.sub1", title: "-1 min", systemImage: "minus", kind: .action, action: .adjustTalkTimer(-1)))
            rows.append(MenuPanelRow(id: "talkTimer.stop", title: "Stop", systemImage: "stop.fill", kind: .action, action: .stopTalkTimer))
            sections.append(MenuPanelSection(id: "talkTimer.active", rows: rows))
        } else {
            var rows: [MenuPanelRow] = [
                MenuPanelRow(id: "talkTimer.start", title: "Start (\(s.talkTimerMinutes) min)", systemImage: "play.fill", kind: .action, action: .startTalkTimer(s.talkTimerMinutes)),
            ]
            for m in TalkTimerSettings.presets {
                rows.append(MenuPanelRow(id: "talkTimer.preset.\(m)", title: "\(m) min", systemImage: "stopwatch", kind: .action, action: .startTalkTimer(m)))
            }
            sections.append(MenuPanelSection(id: "talkTimer.presets", title: "Quick start", rows: rows))
        }
        sections.append(MenuPanelSection(id: "talkTimer.more", rows: [
            MenuPanelRow(id: "talkTimer.settings", title: "Talk Timer settings…", systemImage: "gearshape", kind: .action, action: .openTalkTimer),
        ]))
        return sections
    }

    private static func deskKvmPage(_ s: MenuPanelState) -> [MenuPanelSection] {
        var sections: [MenuPanelSection] = []
        if s.deskKvmPresets.isEmpty {
            sections.append(MenuPanelSection(id: "deskKvm.presets", title: "Presets", rows: [
                MenuPanelRow(id: "deskKvm.none", title: "No presets yet", systemImage: "display.2", kind: .info),
            ]))
        } else {
            let rows = s.deskKvmPresets.map { p in
                MenuPanelRow(id: "deskKvm.preset.\(p.id)", title: p.name, systemImage: "display.2", kind: .action, action: .runDeskKvmPreset(p.id))
            }
            sections.append(MenuPanelSection(id: "deskKvm.presets", title: "Presets", rows: rows))
        }
        let brightnessRows = [100, 75, 50, 25].map { level in
            MenuPanelRow(id: "deskKvm.brightness.\(level)", title: "Brightness \(level)%", systemImage: "sun.max", kind: .action, action: .deskKvmBrightness(level))
        }
        sections.append(MenuPanelSection(id: "deskKvm.brightness", title: "Quick brightness", rows: brightnessRows))
        sections.append(MenuPanelSection(id: "deskKvm.more", rows: [
            MenuPanelRow(id: "deskKvm.settings", title: "Desk KVM settings…", systemImage: "gearshape", kind: .action, action: .openDeskKvm),
        ]))
        return sections
    }

    private static func keepAwakePage(_ s: MenuPanelState) -> [MenuPanelSection] {
        let durations = KeepAwakeSettings.durationChoices.map {
            MenuPanelRow(id: "keepAwake.for.\($0)", title: KeepAwakeSettings.title(minutes: $0), kind: .action, action: .keepAwakeFor(minutes: $0))
        }
        let apps: [MenuPanelRow] = s.openApps.isEmpty
            ? [MenuPanelRow(id: "keepAwake.whileOpen.none", title: "No apps are open", kind: .info)]
            : s.openApps.map { MenuPanelRow(id: "keepAwake.whileOpen.\($0.pid)", title: $0.name, systemImage: "app", kind: .action, appIcon: $0.pid, action: .keepAwakeWhileOpen(pid: $0.pid)) }
        var last = [MenuPanelRow(id: "keepAwake.displaySleep", title: "Let the display sleep", systemImage: "display", kind: .toggle(s.keepAwakeDisplaySleep),
                                 help: keepAwakeDisplaySleepHelp, action: .toggleKeepAwakeDisplaySleep)]
        if s.keepAwakeOn { last.append(MenuPanelRow(id: "keepAwake.status", title: s.keepAwakeStatus, systemImage: "clock", kind: .info)) }
        last.append(MenuPanelRow(id: "keepAwake.toggle", title: s.keepAwakeOn ? "Turn off" : "Until turned off", systemImage: s.keepAwakeOn ? "stop.circle" : "infinity",
                                 kind: .action, action: .toggleKeepAwake))
        return [
            MenuPanelSection(id: "keepAwake.durations", title: "Keep the Mac awake for", rows: durations),
            MenuPanelSection(id: "keepAwake.other", rows: [
                MenuPanelRow(id: "keepAwake.until", title: "Until a time…", systemImage: "calendar.badge.clock", kind: .action, action: .keepAwakeUntil),
                MenuPanelRow(id: "keepAwake.whileOpen", title: "While an app is open", systemImage: "app.badge", kind: .page([MenuPanelSection(id: "keepAwake.apps", title: "Open apps", rows: apps)])),
            ]),
            MenuPanelSection(id: "keepAwake.more", rows: last),
        ]
    }

    /// The Output Device and Input Device pages, or nothing when Audio lists nothing (the old menu left both out then).
    private static func audioRows(_ a: AudioMenuModel) -> [MenuPanelRow] {
        guard !a.outputs.isEmpty || !a.inputs.isEmpty || a.hiddenDefaultOutput != nil || a.hiddenDefaultInput != nil else { return [] }
        func page(_ scope: AudioScope, title: String, group: String, symbol: String, rows: [AudioMenuRow], hidden: String?) -> MenuPanelRow {
            let key = "audio.\(scope.rawValue)"
            var choices: [MenuPanelRow] = []
            if let hidden { choices.append(MenuPanelRow(id: "\(key).hiddenDefault", title: "Now: \(hidden) (hidden)", systemImage: "eye.slash", kind: .info)) }
            if rows.isEmpty && hidden == nil { choices.append(MenuPanelRow(id: "\(key).none", title: "No devices", systemImage: "speaker.slash", kind: .info)) }
            for r in rows {
                choices.append(MenuPanelRow(id: "\(key).device.\(r.uid)", title: r.title, kind: .choice(r.isDefault), action: .chooseAudio(uid: r.uid, scope: scope)))
            }
            var sections = [MenuPanelSection(id: "\(key).devices", title: group, rows: choices)]
            let mutes = rows.filter { $0.muteControl.canSilence }.map { r in
                MenuPanelRow(id: "\(key).mute.\(r.uid)", title: "Mute \(r.title)", systemImage: scope == .output ? "speaker.slash" : "mic.slash", kind: .toggle(r.isMuted),
                             help: r.muteControl == .volumeOnly ? volumeOnlyMuteHelp : nil, action: .setAudioMuted(uid: r.uid, scope: scope, muted: !r.isMuted))
            }
            if !mutes.isEmpty { sections.append(MenuPanelSection(id: "\(key).mutes", title: "Mute", rows: mutes)) }
            let inUse = rows.first(where: \.isDefault)?.title ?? hidden.map { "\($0) (hidden)" }
            return MenuPanelRow(id: key, title: title, systemImage: symbol, kind: .page(sections), detail: inUse)
        }
        return [page(.output, title: "Output Device", group: "Output device", symbol: "speaker.wave.2", rows: a.outputs, hidden: a.hiddenDefaultOutput),
                page(.input, title: "Input Device", group: "Input device", symbol: "mic", rows: a.inputs, hidden: a.hiddenDefaultInput)]
    }

    private static func advancedPage(_ s: MenuPanelState) -> [MenuPanelSection] {
        var status = [
            MenuPanelRow(id: "advanced.accessibility", title: "Accessibility: " + (s.accessibilityGranted ? "granted" : "not granted"), kind: .info),
            MenuPanelRow(id: "advanced.inputMonitoring", title: "Input Monitoring: " + s.inputMonitoringState, kind: .info),
            MenuPanelRow(id: "advanced.screenRecording", title: "Screen Recording: " + (s.screenRecordingGranted ? "granted" : "not granted"), kind: .info),
            MenuPanelRow(id: "advanced.tap", title: "Event tap: " + (s.tapRunning ? "running" : "not running"), kind: .info),
            MenuPanelRow(id: "advanced.hid", title: "ELECOM HID: " + (s.hidOpen ? "open, \(s.hidInterfaces) interface(s)" : "not open"), kind: .info),
        ]
        for (i, d) in s.hidSummaries.enumerated() { status.append(MenuPanelRow(id: "advanced.hid.\(i)", title: d, systemImage: "arrow.turn.down.right", kind: .info)) }
        for (i, c) in s.conflicts.enumerated() {
            status.append(MenuPanelRow(id: "advanced.conflict.\(i)", title: "Warning: \(c) is running", systemImage: "exclamationmark.triangle", kind: .info, isWarning: true))
        }
        if s.mouseAssistantRunning {
            status.append(MenuPanelRow(id: "advanced.quitMouseAssistant", title: "Quit ELECOM Mouse Assistant (it also takes the buttons)", systemImage: "exclamationmark.triangle.fill",
                                       kind: .action, isWarning: true, action: .quitMouseAssistant))
        }
        let effects = EffectKind.allCases.map {
            MenuPanelRow(id: "advanced.preview.\($0.rawValue)", title: $0.rawValue.capitalized, kind: .action, action: .previewEffect($0))
        }
        return [
            MenuPanelSection(id: "advanced.status", title: "Status", rows: status),
            MenuPanelSection(id: "advanced.try", rows: [
                MenuPanelRow(id: "advanced.slowPointer", title: "Try slow pointer (\(s.slowPointerPercent)%)", systemImage: "tortoise", kind: .toggle(s.slowPointerOn), action: .toggleSlowPointer),
                MenuPanelRow(id: "advanced.preview", title: "Preview effect (3 s)", systemImage: "sparkle.magnifyingglass", kind: .page([MenuPanelSection(id: "advanced.preview.list", rows: effects)])),
            ]),
            MenuPanelSection(id: "advanced.files", rows: [
                MenuPanelRow(id: "advanced.probe", title: "Probe mode (log raw reports, no remapping)", systemImage: "waveform.path.ecg", kind: .toggle(s.probing), action: .toggleProbe),
                MenuPanelRow(id: "advanced.openConfig", title: "Open config file", systemImage: "doc.text", kind: .action, action: .openConfig),
                MenuPanelRow(id: "advanced.reloadConfig", title: "Reload config", systemImage: "arrow.clockwise", kind: .action, action: .reloadConfig),
                MenuPanelRow(id: "advanced.openLogs", title: "Open log folder", systemImage: "folder", kind: .action, action: .openLogs),
            ]),
        ]
    }
}

// MARK: - Pages

/// Which page is open: the ids of the page rows from the top down (empty at the top level).
public struct MenuPanelNavigation: Equatable, Sendable {
    public private(set) var path: [String] = []
    /// For each open page, the rows the keyboard could reach on the level it was opened from (to find a neighbour if its row goes).
    private var openedAmong: [[String]] = []
    public init() {}

    public enum Escape: Equatable, Sendable {
        /// Went up one level; `focus` is the row that had opened the page.
        case back(focus: String)
        case close
    }

    /// The page row at the end of the path.
    public func pageRow(in model: MenuPanelModel) -> MenuPanelRow? { path.last.flatMap { model.row(id: $0) } }

    /// What the panel shows now: the top level, or the open page with its Back row first.
    public func sections(in model: MenuPanelModel) -> [MenuPanelSection] {
        guard let row = pageRow(in: model) else { return model.sections }
        let back = MenuPanelRow(id: "back", title: row.title, systemImage: "chevron.backward", kind: .back)
        return [MenuPanelSection(id: "back", rows: [back])] + row.pageSections
    }

    /// Opens a page row that is on the page shown now. Returns whether it did.
    public mutating func open(_ id: String, in model: MenuPanelModel) -> Bool {
        let shown = sections(in: model)
        guard let row = shown.flatMap(\.rows).first(where: { $0.id == id }), row.kind.isPage, row.isEnabled else { return false }
        openedAmong.append(MenuPanelFocus.stops(in: shown))
        path.append(id)
        return true
    }

    /// Where focus goes when a page opens: its Back row (at the top level, the first row there is).
    public func focusOnOpen(in model: MenuPanelModel) -> String? { path.isEmpty ? MenuPanelFocus.stops(in: model.sections).first : "back" }

    /// Up one level. Returns the row that had opened the page, for focus to go back to (nil at the top level).
    public mutating func back() -> String? {
        _ = openedAmong.popLast()
        return path.popLast()
    }

    public mutating func escape() -> Escape {
        if let id = back() { return .back(focus: id) }
        return .close
    }

    /// After the state changed: a page that is no longer there (a break started while its lengths were open) falls back to the nearest page that still
    /// is. Returns where focus should go when the page changed (the row that opened the page that went, or its nearest neighbour), nil when nothing changed.
    public mutating func reconcile(with model: MenuPanelModel) -> String? {
        var kept = 0
        var level = model.sections
        for id in path {
            guard let row = level.flatMap(\.rows).first(where: { $0.id == id }), row.kind.isPage else { break }
            kept += 1
            level = row.pageSections
        }
        guard kept < path.count else { return nil }
        let gone = path[kept], among = openedAmong[kept]
        path.removeLast(path.count - kept)
        openedAmong.removeLast(openedAmong.count - kept)
        return MenuPanelFocus.survivor(gone, before: among, after: MenuPanelFocus.stops(in: sections(in: model)))
    }
}

// MARK: - Keyboard focus

public enum MenuPanelFocus {
    public enum Step: Sendable { case next, previous, first, last }

    /// The rows the keyboard can reach, in order: not information, not disabled.
    public static func stops(in sections: [MenuPanelSection]) -> [String] {
        sections.flatMap(\.rows).filter { $0.kind.isInteractive && $0.isEnabled }.map(\.id)
    }

    /// Up and Down wrap round, as a menu does; Home and End go to the ends.
    public static func move(from id: String?, _ step: Step, in sections: [MenuPanelSection]) -> String? {
        let ids = stops(in: sections)
        guard !ids.isEmpty else { return nil }
        guard let id, let i = ids.firstIndex(of: id) else { return step == .last || step == .previous ? ids.last : ids.first }
        switch step {
        case .next: return ids[(i + 1) % ids.count]
        case .previous: return ids[(i - 1 + ids.count) % ids.count]
        case .first: return ids.first
        case .last: return ids.last
        }
    }

    /// After the rows changed: the focused row if it is still there, else the nearest one before it that is, else the first.
    public static func survivor(_ focused: String?, before: [String], after: [String]) -> String? {
        guard let focused else { return nil }
        if after.contains(focused) { return focused }
        guard let i = before.firstIndex(of: focused) else { return after.first }
        for earlier in before[..<i].reversed() where after.contains(earlier) { return earlier }
        return after.first
    }
}

// MARK: - Where the panel goes

public enum MenuPanelPlacement {
    /// A display, in AppKit's global coordinates (origin at the bottom left of the main display, y up).
    public struct Screen: Equatable, Sendable {
        public var frame: CGRect
        public var visibleFrame: CGRect
        /// The safe area's top inset (the notch's height on a display that has one).
        public var safeAreaTop: CGFloat
        public init(frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat) { self.frame = frame; self.visibleFrame = visibleFrame; self.safeAreaTop = safeAreaTop }
    }

    /// The space between the status item and the panel, as a menu's (`MaterialMenuMetrics.anchorGap`).
    public static let gap: CGFloat = MaterialMenuMetrics.anchorGap
    /// The least space kept from the edges of the display.
    public static let margin: CGFloat = MaterialMenuMetrics.screenMargin

    /// The display that holds the status item: the one its middle is on, else the one it overlaps most, else the first.
    public static func screen(for anchor: CGRect, among screens: [Screen]) -> Screen? {
        let middle = CGPoint(x: anchor.midX, y: anchor.midY)
        if let s = screens.first(where: { $0.frame.contains(middle) }) { return s }
        return screens.max { $0.frame.intersection(anchor).area < $1.frame.intersection(anchor).area } ?? screens.first
    }

    /// The panel's frame: its top edge just under the status item (and under the menu bar, the notch's safe area and the visible frame's top), its left
    /// edge at the item's left, kept inside the display's visible frame; shortened (it scrolls) or narrowed when the display is too small.
    public static func frame(size: CGSize, anchor: CGRect, screen: Screen) -> CGRect {
        let visible = screen.visibleFrame
        let top = min(anchor.minY - gap, visible.maxY, screen.frame.maxY - screen.safeAreaTop - gap)
        let width = min(size.width, visible.width - 2 * margin)
        let height = min(size.height, top - (visible.minY + margin))
        let x = min(max(anchor.minX, visible.minX + margin), visible.maxX - margin - width)
        return CGRect(x: x, y: top - height, width: width, height: height)
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
