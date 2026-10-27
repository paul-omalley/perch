import AppKit
import ApplicationServices
import RemapperCore

// The Mac side of the windows area (docs/cli-api-v2.md section 9): displays and windows read from the window server and the accessibility API, and
// window actions that act on a window the caller chose. Placement goes through WindowManager (the same retry and restore history as the keyboard
// shortcuts); pinning goes through AlwaysOnTopService (a floating live copy).

extension HostBridge {
    /// Built once by the registry (`AutomationModules.all`), which runs before the server starts.
    @MainActor
    func makeWindowsHost() -> WindowsAreaHost {
        let host = MacWindowsHost(bridge: self)
        host.watchDisplays()
        return host
    }
}

/// `_AXUIElementGetWindow`: the CGWindowID of an accessibility window. A private but long-stable call (every window manager on the Mac uses it);
/// when it is not there the window is matched by its frame and title instead.
@_silgen_name("_AXUIElementGetWindow")
private func axGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// What the accessibility API says about one window.
struct AXWindowFacts {
    var element: AXUIElement
    var windowID: Int?
    var title: String
    var minimised: Bool
    var fullscreen: Bool
    var standard: Bool
    var movable: Bool
    var resizable: Bool
    var frame: CGRect?
}

enum AXWindows {
    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func settable(_ element: AXUIElement, _ name: String) -> Bool {
        var result: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &result) == .success && result.boolValue
    }

    /// Every window the app lists (minimised ones included), with what automation needs to know about each.
    static func windows(pid: Int32) -> [AXWindowFacts] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        guard let list = attribute(app, kAXWindowsAttribute as String) as? [AXUIElement] else { return [] }
        return list.map { w in
            var id = CGWindowID(0)
            let known = axGetWindow(w, &id) == .success && id != 0
            let subrole = attribute(w, kAXSubroleAttribute as String) as? String
            return AXWindowFacts(element: w, windowID: known ? Int(id) : nil, title: attribute(w, kAXTitleAttribute as String) as? String ?? "",
                                 minimised: (attribute(w, kAXMinimizedAttribute as String) as? Bool) ?? false,
                                 fullscreen: (attribute(w, "AXFullScreen") as? Bool) ?? false,
                                 standard: subrole == nil || subrole == kAXStandardWindowSubrole as String,
                                 movable: settable(w, kAXPositionAttribute as String), resizable: settable(w, kAXSizeAttribute as String),
                                 frame: WindowManager.frame(of: w))
        }
    }

    /// The accessibility element of one window, by its window-server id (matched by frame and title when the id cannot be read).
    static func element(windowID: Int, pid: Int32, frame: CGRect, title: String) -> AXUIElement? {
        let all = windows(pid: pid)
        if let hit = all.first(where: { $0.windowID == windowID }) { return hit.element }
        let near = all.filter { f in f.windowID == nil && f.frame.map { abs($0.minX - frame.minX) < 2 && abs($0.minY - frame.minY) < 2 && abs($0.width - frame.width) < 2 && abs($0.height - frame.height) < 2 } == true }
        if near.count == 1 { return near[0].element }
        return near.first { !title.isEmpty && $0.title == title }?.element
    }
}

final class MacWindowsHost: WindowsAreaHost, @unchecked Sendable {
    private weak var bridge: HostBridge?
    private var pendingDisplayEvent: DispatchWorkItem?
    private var observer: NSObjectProtocol?

    init(bridge: HostBridge) { self.bridge = bridge }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    var pinMode: String { "liveCopy" }
    /// Titles come from the window server (Screen Recording) or, failing that, from the accessibility API (Accessibility, which window actions need anyway).
    var titlesAvailable: Bool { Permissions.screenRecording || Permissions.accessibility }
    var elevatedWindowMove: Bool? { nil }

    // MARK: Events

    /// `display.changed` when displays are added, removed or rearranged, once for a burst. It carries the displays and nothing else (no titles).
    @MainActor
    func watchDisplays() {
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.pendingDisplayEvent?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, let services = self.bridge?.services else { return }
                services.events.publish("display.changed", WindowsModule.displayChangedData(self.displays()))
            }
            self.pendingDisplayEvent = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }

    // MARK: Reading

    func displays() -> [DisplayRecord] {
        let read: () -> [DisplayRecord] = {
            let screens = NSScreen.screens
            guard let primary = screens.first else { return [] }
            let top = primary.frame.maxY
            func flip(_ r: CGRect) -> WRect { WRect(CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)) }
            return screens.enumerated().map { index, s in
                let number = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
                var id = "m-\(index)"
                var pixels: (Int, Int)?
                if number != 0 {
                    if let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(), let text = CFUUIDCreateString(nil, uuid) as String? {
                        id = DisplayIds.mac(uuid: text)
                    } else {
                        id = DisplayIds.macFallback(vendor: CGDisplayVendorNumber(number), model: CGDisplayModelNumber(number), serial: CGDisplaySerialNumber(number), index: index)
                    }
                    if let mode = CGDisplayCopyDisplayMode(number) { pixels = (mode.pixelWidth, mode.pixelHeight) }
                }
                return DisplayRecord(id: id, name: s.localizedName, main: index == 0, frame: flip(s.frame), usable: flip(s.visibleFrame), scale: Double(s.backingScaleFactor),
                                     pixelsWide: pixels?.0, pixelsHigh: pixels?.1)
            }
        }
        return bridge?.onMain(read) ?? []
    }

    func windows(all: Bool) -> [WindowRecord] {
        let raw = WindowList.current(onScreenOnly: false)
        let trusted = Permissions.accessibility
        let own = getpid()
        var facts: [Int32: [AXWindowFacts]] = [:]
        if trusted {
            for pid in Set(raw.filter { $0.layer == 0 && ($0.isRegularApp || $0.pid == own) }.map(\.pid)) { facts[pid] = AXWindows.windows(pid: pid) }
        }
        var out: [WindowRecord] = []
        for w in raw {
            let ax = facts[w.pid]?.first { $0.windowID == w.id }
            let known = facts[w.pid] != nil
            let minimised = ax?.minimised ?? false
            // A window the accessibility API lists but the window server does not show is a minimised or hidden one: judged by the window server's own flags.
            let standard = ax?.standard ?? true
            let ordinary = w.layer == 0 && (w.isRegularApp || w.pid == own) && w.isBigEnough && w.alpha > 0.05 && !OpenWindow.systemOwners.contains(w.appName)
                && (w.isOnScreen || minimised) && (known ? (ax?.standard ?? w.isOnScreen) : true) && standard
            if !all && !ordinary { continue }
            var title = w.title
            if title.isEmpty, let t = ax?.title { title = t }
            out.append(WindowRecord(id: "w\(w.id)", appName: w.appName, bundleId: w.bundleID, exe: nil, pid: Int(w.pid), title: title, frame: WRect(w.frame), minimised: minimised,
                                    fullscreen: ax?.fullscreen ?? false, ordinary: ordinary, layer: w.layer, canMove: trusted && (ax?.movable ?? !known), canResize: trusted && (ax?.resizable ?? !known), elevated: nil))
        }
        return out
    }

    func frontWindowId() -> String? {
        let own = Int(getpid())
        let list = windows(all: false).filter { !$0.minimised && $0.pid != own }
        if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, Int(front) != own, let w = list.first(where: { $0.pid == Int(front) }) { return w.id }
        return list.first?.id
    }

    func pinnedWindowIds() -> [String] {
        bridge?.onMain { AlwaysOnTopService.shared.pins.map { "w\($0.id)" } } ?? []
    }

    // MARK: Acting

    private func number(_ id: String) -> Int? { WindowIds.normalise(id).flatMap { Int($0.dropFirst()) } }

    private func record(_ id: String) -> WindowRecord? { windows(all: true).first { $0.id == id } }

    /// The accessibility element of a window, or why there is none.
    private func element(_ id: String) -> Result<(AXUIElement, WindowRecord), Failure> {
        guard let r = record(id) else { return .failure(.notFound(kind: "window", ref: id)) }
        guard Permissions.accessibility else {
            return .failure(.permission("accessibility", message: "Perch cannot move windows without Accessibility permission.", pane: "macos:Privacy_Accessibility", hint: "Allow Perch in Privacy and Security, Accessibility."))
        }
        guard let n = number(id), let e = AXWindows.element(windowID: n, pid: Int32(r.pid), frame: r.frame.cg, title: r.title) else {
            return .failure(Failure(.notFound, "Perch could not reach \(r.appName)'s window \(id) through the accessibility API.", details: ["kind": "window", "ref": .string(id)],
                                    hint: "A window on another Space or one that has just closed cannot be moved."))
        }
        return .success((e, r))
    }

    private func onMain<T>(_ work: @escaping () -> T) -> T? { bridge?.onMain(work) }

    func applyLayout(_ layout: String, to windowId: String) -> Result<WindowRecord, Failure> {
        guard let l = WindowLayout(rawValue: layout) else { return .failure(.invalid("Unknown layout \"\(layout)\".", reason: "unknown-layout")) }
        switch element(windowId) {
        case .failure(let f): return .failure(f)
        case .success(let (e, _)):
            guard let message = onMain({ WindowManager.apply(l, to: e) }) else { return .failure(.busy("Perch's main thread did not answer in time.")) }
            if let message { return .failure(Self.failure(forMessage: message)) }
            return after(windowId)
        }
    }

    func place(frame: WRect, windowId: String) -> Result<WindowRecord, Failure> {
        switch element(windowId) {
        case .failure(let f): return .failure(f)
        case .success(let (e, _)):
            guard let message = onMain({ WindowManager.place(frame.cg, on: e) }) else { return .failure(.busy("Perch's main thread did not answer in time.")) }
            if let message { return .failure(Self.failure(forMessage: message)) }
            return after(windowId)
        }
    }

    func minimise(windowId: String) -> Result<WindowRecord, Failure> {
        switch element(windowId) {
        case .failure(let f): return .failure(f)
        case .success(let (e, _)):
            let status = AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            if status != .success { return .failure(Failure(.permissionDenied, "That window cannot be minimised.", details: ["permission": "accessibility"])) }
            return after(windowId)
        }
    }

    func focus(windowId: String) -> Result<WindowRecord, Failure> {
        switch element(windowId) {
        case .failure(let f): return .failure(f)
        case .success(let (e, r)):
            if r.minimised { AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
            NSRunningApplication(processIdentifier: Int32(r.pid))?.activate(options: [.activateAllWindows])
            AXUIElementPerformAction(e, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(e, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            usleep(80_000)
            return after(windowId)
        }
    }

    func pin(windowId: String) -> Result<PinOutcome, Failure> {
        guard let n = number(windowId), let w = WindowList.current(onScreenOnly: false).first(where: { $0.id == n }) else { return .failure(.notFound(kind: "window", ref: windowId)) }
        guard Permissions.screenRecording else {
            return .failure(Failure.permission("screenRecording", message: "Always On Top needs Screen Recording permission to show the live copy.", pane: "macos:Privacy_ScreenCapture",
                                               hint: "Allow Perch in Privacy and Security, Screen Recording."))
        }
        let result: (Bool, String)? = onMain {
            let service = AlwaysOnTopService.shared
            if service.pins.contains(where: { $0.id == n }) { return (false, "") }
            let text = service.pin(w)
            return (service.pins.contains { $0.id == n }, text)
        }
        guard let (ok, text) = result else { return .failure(.busy("Perch's main thread did not answer in time.")) }
        if ok { return .success(PinOutcome(changed: true)) }
        if text.isEmpty { return .success(PinOutcome(changed: false)) }
        return .failure(.invalid(text, reason: "cannot-pin", hint: "Only an ordinary, visible window of another app can be pinned."))
    }

    func unpin(windowId: String) -> Result<PinOutcome, Failure> {
        guard let n = number(windowId) else { return .failure(.notFound(kind: "window", ref: windowId)) }
        let changed: Bool? = onMain {
            let service = AlwaysOnTopService.shared
            guard service.pins.contains(where: { $0.id == n }) else { return false }
            service.unpin(id: n)
            return true
        }
        guard let changed else { return .failure(.busy("Perch's main thread did not answer in time.")) }
        return .success(PinOutcome(changed: changed))
    }

    // MARK: Helpers

    /// The window as the system now has it.
    private func after(_ id: String) -> Result<WindowRecord, Failure> {
        record(id).map { .success($0) } ?? .failure(.notFound(kind: "window", ref: id))
    }

    /// WindowManager speaks in short sentences for the on-screen flash; give each its typed failure.
    static func failure(forMessage message: String) -> Failure {
        switch message {
        case "No previous window size to restore": return Failure(.invalidArgument, message + ".", details: ["reason": "nothing-to-restore"], hint: "Restore works after a layout action on the same window.")
        case "Only one display": return Failure(.invalidArgument, "There is only one display.", details: ["reason": "one-display"])
        case "Could not read that window": return Failure.permission("accessibility", message: "Perch could not read that window's position.", pane: "macos:Privacy_Accessibility")
        default: return Failure(.internal, message)
        }
    }
}
