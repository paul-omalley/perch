import AppKit
import ScreenCaptureKit
import RemapperCore

/// `--window-tools-check <prefix>`: exercise Always On Top and Workspaces without touching anyone's windows, write `<prefix>-report.txt` and
/// `<prefix>-pin.png` (the floating copy), then quit (testing; launch with `open -n -a` so Perch's Screen Recording and Accessibility permissions apply).
///
/// The windows it pins and moves belong to a throwaway second copy of this program (`--check-window-host`) that it starts for the purpose, so the
/// check is as it would be with another app, and no window of anyone else is touched. The workspace half also works on a made-up window list.
enum WindowToolsCheck {
    @MainActor static func run(prefix: String) async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        var report: [String] = []
        func say(_ s: String) { report.append(s); Log.info("window tools check: \(s)") }
        defer { try? report.joined(separator: "\n").write(toFile: prefix + "-report.txt", atomically: true, encoding: .utf8) }

        say("Screen Recording: \(Permissions.screenRecording ? "granted" : "NOT granted"); Accessibility: \(Permissions.accessibility ? "granted" : "NOT granted")")
        let displays = WindowList.displays()
        say("displays: \(displays.map { "\($0.name) usable \(NSStringFromRect($0.usable))" })")

        // MARK: A window in another process
        let statusPath = prefix + "-host.txt"
        try? FileManager.default.removeItem(atPath: statusPath)
        let host = Process()
        host.executableURL = Bundle.main.executableURL
        host.arguments = ["--check-window-host", "45", statusPath]
        do { try host.run() } catch { say("FAIL: could not start the helper process: \(error.localizedDescription)"); return }
        defer { if host.isRunning { host.terminate() } }
        var listed: OpenWindow?
        for _ in 0..<40 {
            listed = WindowList.current().first { $0.pid == host.processIdentifier && $0.title == "Perch check window" }
            if listed != nil { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard let window = listed else { say("FAIL: the helper's window never appeared in the window list"); return }
        say("helper process \(host.processIdentifier), window #\(window.id) at \(NSStringFromRect(window.frame)); pinnable by the normal rule: \(PinTarget.isPinnable(window, ownPID: getpid()) ? "yes" : "NO")")
        func hostClicks() -> Int { Int((try? String(contentsOfFile: statusPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0 }

        // MARK: Always On Top
        var tools = WindowToolsSettings()
        tools.pinHideWhenFront = false
        tools.pinSendClicks = true
        tools.pinOpacity = 0.9
        let service = AlwaysOnTopService.shared
        service.apply(tools)
        if Permissions.screenRecording {
            let text = service.pin(window)
            say("pin: \(text); pinned count \(service.count), detail \"\(service.detail)\"")
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            let frames = service.frameCount(windowID: window.id)
            say("live copy: \(frames) frames after 2.5 s \(frames > 20 ? "PASS" : "FAIL"); showing: \(service.isShowing(windowID: window.id))")
            if let panel = service.panels.first {
                say("copy panel: \(NSStringFromRect(panel.frame)), level \(panel.level.rawValue), opacity \(panel.alphaValue), joins all spaces: \(panel.collectionBehavior.contains(.canJoinAllSpaces)), over full screen: \(panel.collectionBehavior.contains(.fullScreenAuxiliary))")
                say("copy keeps the window's shape: \(String(format: "%.3f", panel.frame.width / panel.frame.height)) vs window \(String(format: "%.3f", window.frame.width / window.frame.height))")
                say(await saveWindowImage(id: panel.windowNumber, to: prefix + "-pin.png") ? "saved \(prefix)-pin.png" : "could not save a picture of the copy")

                // A click on the copy should reach the real window, in the other process, at the matching point.
                let before = hostClicks()
                service.simulateClick(windowID: window.id, local: CGPoint(x: panel.frame.width / 2, y: panel.frame.height / 2))
                try? await Task.sleep(nanoseconds: 700_000_000)
                let after = hostClicks()
                say("click forwarding: \(service.forwardedEvents) events posted to the other process; its window's click count went \(before) -> \(after) \(after > before ? "PASS" : "NOT CONFIRMED (that app ignored the posted click)")")

                // Covered by an opaque window: the copy must keep updating.
                let cover = makeWindow(title: "Perch cover", frame: WindowList.appKitFrame(window.frame), colour: NSColor(srgbRed: 0.8, green: 0.1, blue: 0.1, alpha: 1))
                cover.orderFrontRegardless()
                try? await Task.sleep(nanoseconds: 800_000_000)
                let f1 = service.frameCount(windowID: window.id)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                let f2 = service.frameCount(windowID: window.id)
                say("covered by another window: frames \(f1) -> \(f2) \(f2 > f1 ? "PASS (the copy keeps updating)" : "FAIL")")
                _ = await saveWindowImage(id: panel.windowNumber, to: prefix + "-pin-covered.png")
                cover.close()

                say("resize rule: a drag to 500 x 100 becomes \(PinGeometry.fit(proposed: CGSize(width: 500, height: 100), from: panel.frame.size, aspect: window.frame.width / window.frame.height, limit: .zero))")
            }

            // MARK: Workspaces: placing that window through Accessibility, and the copy following its new shape
            if Permissions.accessibility {
                let mine = RunningAppInfo(bundleID: Bundle.main.bundleIdentifier, name: "Perch helper", pid: host.processIdentifier)
                let wanted = WorkspaceFrame(x: 0.3, y: 0.2, w: 0.3, h: 0.6)
                let item = WorkspaceItem(appName: "Perch helper", mac: WorkspaceMacApp(bundleID: mine.bundleID ?? ""), titleContains: "check window",
                                         display: WorkspaceDisplayRef(index: 0, name: displays.first?.name ?? ""), frame: wanted, launchIfClosed: false)
                let ws = Workspace(name: "Self check", items: [item, WorkspaceItem(appName: "Foo", frame: wanted)])
                let outcomes = await WorkspaceService.perform(plan: WorkspacePlan.make(workspace: ws, running: [mine]), displays: displays)
                try? await Task.sleep(nanoseconds: 900_000_000)
                let expected = WorkspaceLayout.resolve(item: item, displays: displays)?.rect ?? .zero
                let now = WindowList.current().first { $0.id == window.id }?.frame ?? .zero
                let ok = abs(now.minX - expected.minX) <= 2 && abs(now.minY - expected.minY) <= 2 && abs(now.width - expected.width) <= 2 && abs(now.height - expected.height) <= 2
                say("placement through Accessibility: asked for \(NSStringFromRect(expected)), the window is now \(NSStringFromRect(now)) \(ok ? "PASS" : "FAIL"); \(WorkspaceSummary.text(outcomes))")
                if let panel = service.panels.first {
                    say("the copy followed the new shape: \(String(format: "%.3f", panel.frame.width / panel.frame.height)) vs window \(String(format: "%.3f", now.width / max(now.height, 1)))")
                    _ = await saveWindowImage(id: panel.windowNumber, to: prefix + "-pin-placed.png")
                }
                let other = WorkspaceItem(appName: "Perch helper", mac: item.mac, titleContains: "no such window", display: item.display, frame: wanted, launchIfClosed: false)
                let miss = await WorkspaceService.perform(plan: WorkspacePlan.make(workspace: Workspace(name: "x", items: [other]), running: [mine]), displays: displays)
                say("a title that matches no window: \(WorkspaceSummary.text(miss))")
            } else {
                say("placement test skipped: no Accessibility permission for this build")
            }

            // MARK: Unpinning and forgetting
            service.unpin(id: window.id)
            say("unpin: pinned count \(service.count) \(service.count == 0 ? "PASS" : "FAIL")")
            _ = service.pin(window)
            host.terminate()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            say("the real window's app quit: pinned count \(service.count) \(service.count == 0 ? "PASS (the copy was forgotten)" : "FAIL")")
        } else {
            say("pinning skipped: no Screen Recording permission for this build")
        }
        service.unpinAll()
        service.apply(WindowToolsSettings())

        // MARK: Workspaces (a made-up window list; nothing is run)
        let ownPID = getpid()
        let fake: [OpenWindow] = [
            fakeWindow(1, "Safari", "com.apple.Safari", "Start Page", CGRect(x: 40, y: 60, width: 900, height: 700)),
            fakeWindow(2, "Mail", "com.apple.mail", "Inbox", CGRect(x: 980, y: 80, width: 700, height: 600)),
            fakeWindow(3, "Perch", Bundle.main.bundleIdentifier ?? "com.paulomalley.TrackballRemapper", "Perch", CGRect(x: 100, y: 100, width: 800, height: 600), pid: ownPID),
            fakeWindow(4, "Dock", nil, "", CGRect(x: 0, y: 800, width: 1440, height: 100)),
            fakeWindow(5, "Notes", "com.apple.Notes", "", CGRect(x: 10, y: 10, width: 500, height: 400)),
            fakeWindow(6, "Finder", "com.apple.finder", "Downloads", CGRect(x: 10, y: 10, width: 60, height: 40)),
            fakeWindow(7, "Safari", "com.apple.Safari", "Docs", CGRect(x: 60, y: 80, width: 900, height: 700)),
        ]
        let candidates = WorkspaceCapture.candidates(from: fake, ownPID: ownPID, ownBundleID: Bundle.main.bundleIdentifier)
        say("capture filter: \(fake.count) windows in the list, \(candidates.count) offered: \(candidates.map { "\($0.appName) (\($0.title))" })")
        let workspace = Workspace(name: WorkspaceNames.suggested(existing: []), items: WorkspaceCapture.makeItems(from: candidates, displays: displays))
        say("captured \"\(workspace.name)\": \(workspace.summary)")
        for item in workspace.items {
            let place = WorkspaceLayout.resolve(item: item, displays: displays)
            say("  \(item.appName)\(item.titleContains.map { " [\($0)]" } ?? ""): \(item.frame?.words ?? "no place") on \(item.display?.name ?? "?") -> \(place.map { NSStringFromRect($0.rect) } ?? "nowhere")\(place?.usedFallback == true ? " (fallback display)" : "")")
        }
        let json = (try? JSONEncoder().encode(workspace)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        say("JSON round trip: \((try? JSONDecoder().decode(Workspace.self, from: Data(json.utf8))) == workspace ? "PASS" : "FAIL")")
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { RunningAppInfo(bundleID: $0.bundleIdentifier, name: $0.localizedName ?? "", pid: $0.processIdentifier) }
        say("plan against the apps open now: \(WorkspacePlan.make(workspace: workspace, running: running).map { "\($0.item.appName): \($0.action)" })")
        say("summary wording: \(WorkspaceSummary.text([.init(itemName: "A", kind: .launched), .init(itemName: "B", kind: .moved), .init(itemName: "Foo", kind: .skipped, note: "Foo has no Mac app")]))")
        if let first = workspace.items.first {
            let small = DisplayInfo(name: "Small", index: 0, frame: CGRect(x: 0, y: 0, width: 1024, height: 768), usable: CGRect(x: 0, y: 25, width: 1024, height: 743), isMain: true)
            say("the first item on a 1024 x 768 display: \(WorkspaceLayout.resolve(item: first, displays: [small]).map { NSStringFromRect($0.rect) } ?? "nowhere")")
        }
        say("done")
    }

    // MARK: The helper process

    /// `--check-window-host <seconds> <status file>`: one window with a changing number, which writes how many clicks it has had to the status file.
    /// Quits after the time is up (or when asked to).
    @MainActor static func runHost(seconds: Double, statusPath: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let frame = CGRect(x: screen.visibleFrame.minX + 120, y: screen.visibleFrame.midY - 120, width: 640, height: 400)
        let w = makeWindow(title: "Perch check window", frame: frame, colour: NSColor(srgbRed: 0.10, green: 0.45, blue: 0.85, alpha: 1))
        let view = w.contentView as? CheckContentView
        view?.onClick = { count in try? String(count).write(toFile: statusPath, atomically: true, encoding: .utf8) }
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in view?.tick() }
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in NSApp.terminate(nil) }
        app.run()
    }

    // MARK: Helpers

    @MainActor static func makeWindow(title: String, frame: CGRect, colour: NSColor) -> NSWindow {
        let w = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        let view = CheckContentView(frame: CGRect(origin: .zero, size: frame.size))
        view.colour = colour
        w.contentView = view
        w.setFrame(frame, display: true)
        w.orderFrontRegardless()
        return w
    }

    private static func fakeWindow(_ id: Int, _ app: String, _ bundle: String?, _ title: String, _ frame: CGRect, pid: Int32 = 4242) -> OpenWindow {
        OpenWindow(id: id, pid: pid, appName: app, bundleID: bundle, title: title, layer: 0, frame: frame)
    }

    /// A picture of one window (by its number), as the compositor shows it.
    @MainActor static func saveWindowImage(id: Int, to path: String) async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let window = content.windows.first(where: { Int($0.windowID) == id }) else { return false }
            let config = SCStreamConfiguration()
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            config.width = Int((window.frame.width * scale).rounded()); config.height = Int((window.frame.height * scale).rounded())
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
            guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
            try png.write(to: URL(fileURLWithPath: path))
            return true
        } catch {
            Log.info("window tools check: picture failed: \(error.localizedDescription)")
            return false
        }
    }
}

/// The check's window: a colour, a changing number so a live copy is plainly live, and a count of the clicks it receives.
final class CheckContentView: NSView {
    var colour = NSColor.systemBlue
    var onClick: ((Int) -> Void)?
    private(set) var clicks = 0
    private var ticks = 0
    private var lastClick = CGPoint.zero

    func tick() { ticks += 1; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { clicks += 1; lastClick = convert(event.locationInWindow, from: nil); needsDisplay = true; onClick?(clicks) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        colour.setFill(); bounds.fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 54, weight: .bold), .foregroundColor: NSColor.white]
        "Perch check window".draw(at: CGPoint(x: 28, y: bounds.height - 90), withAttributes: attrs)
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 40, weight: .medium), .foregroundColor: NSColor.white]
        "tick \(ticks)   clicks \(clicks)".draw(at: CGPoint(x: 28, y: bounds.height / 2 - 20), withAttributes: small)
        NSColor.white.withAlphaComponent(0.5).setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 12, dy: 12)); path.lineWidth = 3; path.stroke()
        if clicks > 0 { NSColor.yellow.setFill(); NSBezierPath(ovalIn: CGRect(x: lastClick.x - 10, y: lastClick.y - 10, width: 20, height: 20)).fill() }
    }
}
