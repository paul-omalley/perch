import AppKit
import Combine
import RemapperCore
import SwiftUI

// The menu bar panel's window (Task 16): a non-activating `NSPanel` at the status bar level that opens under Perch's status item, on the display that
// holds it (any display, including one with a full-screen app: the panel joins every space and can sit over full-screen windows), placed by the pure
// `MenuPanelPlacement` (kept inside the visible frame and under the notch's safe area).
//
// It becomes key only so the keyboard works; it never activates Perch, so the app in front stays in front, and the window that was key in Perch before
// (the Settings window) is made key again when the panel closes by Escape, the status item or a row. It closes on a click outside it (anywhere: another
// app, another status item, the desktop), Escape at the top level, Perch or another app becoming active, another menu opening in Perch, and a space
// change. Every monitor, observer and timer it installs on opening is removed on every way it closes (`close`), which the check counts. One panel is made
// and reused, so opening and closing quickly cannot leak windows.
//
// While open it reads the state twice a second and redraws only what changed (`MenuPanelHost.update`), so a row that changes while you look at it shows
// the change without losing focus, the scroll position or the page you are on.

final class MenuBarPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: MenuPanelMetrics.width, height: 200), styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: true)
        isFloatingPanel = true      // first: it sets the level to floating
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Perch menu"
        setAccessibilityLabel("Perch menu")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// Escape with no SwiftUI control to take it.
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
final class MenuBarPanelController {
    /// Where the status item is: its frame on screen, the display it is on, and its own window (a click there is the status item's, not an outside click).
    struct Anchor {
        var rect: CGRect
        var screen: MenuPanelPlacement.Screen
        var statusWindow: NSWindow?
    }

    enum CloseReason: String { case escape, statusItem, action, outsideClick, deactivated, otherMenu, spaceChanged, screensChanged }

    let host: MenuPanelHost
    let panel = MenuBarPanel()
    private let hosting: NSHostingView<AnyView>
    private let anchor: () -> Anchor?
    private let readState: () -> MenuPanelState
    private let announce: @MainActor (String) -> Void
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timer: Timer?
    private var sizeWatch: AnyCancellable?
    private weak var previousKey: NSWindow?
    private(set) var isOpen = false
    /// How the panel last closed (for the check).
    private(set) var lastClose: CloseReason?
    /// Told after the panel opens and closes (the status item's highlight).
    var onOpenChanged: (Bool) -> Void = { _ in }
    /// Whether Perch is the active app. The check's process is never active, so it puts its own answer here.
    var appIsActive: () -> Bool = { NSApp.isActive }
    /// Whether a window is on the Space being shown. A real second Space cannot be made in the check's process, so it puts its own answer here.
    var isOnActiveSpace: (NSWindow) -> Bool = { $0.isOnActiveSpace }

    /// Everything installed while open: event monitors, notification observers and the refresh timer. Zero whenever the panel is closed.
    var installedCount: Int { monitors.count + observers.count + (timer == nil ? 0 : 1) }

    init(readState: @escaping () -> MenuPanelState, perform: @escaping (MenuPanelAction) -> Void, anchor: @escaping () -> Anchor?,
         appIcon: @escaping (Int32) -> NSImage? = { NSRunningApplication(processIdentifier: $0)?.icon },
         announce: @escaping @MainActor (String) -> Void = MenuBarPanelController.voiceOverAnnouncement,
         root: ((AnyView) -> AnyView)? = nil) {
        self.readState = readState
        self.anchor = anchor
        self.announce = announce
        host = MenuPanelHost(model: MenuPanelModel.make(readState()), perform: perform, appIcon: appIcon)
        let view = AnyView(MenuPanelView(host: host))
        hosting = NSHostingView(rootView: root?(view) ?? AnyView(view.perchWindowRoot(fillsSurface: false)))
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = MenuPanelMetrics.corner.radius(forHeight: 400)
        hosting.layer?.masksToBounds = true
        panel.contentView = hosting
        panel.onCancel = { [weak self] in self?.host.escape() }
        host.requestClose = { [weak self] byEscape in self?.close(byEscape ? .escape : .action) }
        // The content's size changes when a page opens or a row appears: the panel follows it, keeping its top under the status item.
        sizeWatch = host.$contentSize.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { if self?.isOpen == true { self?.place() } }
        }
    }

    static func voiceOverAnnouncement(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func toggle() { isOpen ? close(.statusItem) : open() }

    func open() {
        guard !isOpen, let where_ = anchor() else { return }
        isOpen = true
        lastClose = nil
        // The panel opens without activating Perch, so read the accent colour again: "System accent" must not show a stale one.
        MaterialTheme.shared.accentMayHaveChanged()
        host.update(MenuPanelModel.make(readState()))
        host.reset()
        host.maxHeight = maxHeight(where_)
        if let key = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isKeyWindow }), key !== panel { previousKey = key }
        hosting.layoutSubtreeIfNeeded()
        place()
        panel.orderFrontRegardless()
        panel.makeKey()
        install()
        onOpenChanged(true)
        announce("Perch menu")
    }

    func close(_ reason: CloseReason) {
        guard isOpen else { return }
        isOpen = false
        lastClose = reason
        uninstall()
        panel.orderOut(nil)
        // Keyboard focus goes back where it was. A close the panel made itself (Escape, the status item, a row) always gives it back; any other close
        // (a space or display change, another Perch menu, a click) gives it back while Perch is still the active app. When another app took over
        // (deactivated, or a click in it) Perch is no longer active and nothing is made key. A window left on another Space (after a space change)
        // is never made key: typing would go somewhere the person cannot see.
        if let previous = previousKey, previous.isVisible, isOnActiveSpace(previous),
           [.escape, .statusItem, .action].contains(reason) || appIsActive() { previous.makeKey() }
        previousKey = nil
        onOpenChanged(false)
        announce("Perch menu closed")
    }

    /// Reads the state again and redraws what changed.
    func refresh() { host.update(MenuPanelModel.make(readState())) }

    // MARK: Placement

    private func maxHeight(_ a: Anchor) -> CGFloat {
        let top = min(a.rect.minY - MenuPanelPlacement.gap, a.screen.visibleFrame.maxY, a.screen.frame.maxY - a.screen.safeAreaTop - MenuPanelPlacement.gap)
        return max(200, top - a.screen.visibleFrame.minY - MenuPanelPlacement.margin)
    }

    private func place() {
        guard let a = anchor() else { return }
        host.maxHeight = maxHeight(a)
        hosting.layoutSubtreeIfNeeded()
        let wanted = host.contentSize == .zero ? hosting.fittingSize : host.contentSize
        let frame = MenuPanelPlacement.frame(size: CGSize(width: MenuPanelMetrics.width, height: wanted.height), anchor: a.rect, screen: a.screen)
        panel.setFrame(frame, display: true)
    }

    // MARK: What is installed while open

    private func install() {
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // A click in another app, another app's status item, the desktop or the menu bar.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close(.outsideClick) }
        }) { monitors.append(global) }
        // A click in one of Perch's own windows other than the panel. The status item's own click is left to it (it toggles the panel).
        if let local = NSEvent.addLocalMonitorForEvents(matching: mouse, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.window === self.panel || (event.window != nil && event.window === self.anchor()?.statusWindow) { return }
                self.close(.outsideClick)
            }
            return event
        }) { monitors.append(local) }
        let app = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        func watch(_ center: NotificationCenter, _ name: Notification.Name, _ reason: CloseReason, unless: ((Notification) -> Bool)? = nil) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if let unless, unless(note) { return }
                    self?.close(reason)
                }
            }
            observers.append((center, token))
        }
        watch(app, NSApplication.didResignActiveNotification, .deactivated)
        watch(app, NSMenu.didBeginTrackingNotification, .otherMenu)
        watch(app, NSApplication.didChangeScreenParametersNotification, .screensChanged)
        watch(workspace, NSWorkspace.activeSpaceDidChangeNotification, .spaceChanged)
        // Another app coming to the front (Command-Tab, a click on its Dock icon). Perch itself coming forward is not a reason.
        watch(workspace, NSWorkspace.didActivateApplicationNotification, .deactivated) { note in
            (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    private func uninstall() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        timer?.invalidate()
        timer = nil
    }
}

extension MenuPanelPlacement.Screen {
    init(_ screen: NSScreen) {
        self.init(frame: screen.frame, visibleFrame: screen.visibleFrame, safeAreaTop: screen.safeAreaInsets.top)
    }
}
