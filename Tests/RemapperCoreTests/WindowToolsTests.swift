import Testing
import Foundation
import CoreGraphics
@testable import RemapperCore

@Suite struct WindowToolsTests {
    private func win(_ id: Int, pid: Int32 = 100, app: String = "Safari", title: String = "Home", layer: Int = 0, frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600), minimised: Bool = false) -> OpenWindow {
        OpenWindow(id: id, pid: pid, appName: app, bundleID: "com.example.\(app)", title: title, layer: layer, frame: frame, isMinimised: minimised)
    }

    // MARK: Settings

    @Test func settingsRoundTripAndDefaults() throws {
        var s = WindowToolsSettings(); s.alwaysOnTopKeyCode = 17; s.alwaysOnTopModifiers = ["control", "option"]; s.pinOpacity = 0.6; s.pinSendClicks = true
        #expect(try JSONDecoder().decode(WindowToolsSettings.self, from: JSONEncoder().encode(s)) == s)
        let d = WindowToolsSettings()
        #expect(d.alwaysOnTopKeyCode == nil && d.pinBorder && d.pinOpacity == 1 && !d.pinClickThrough && d.pinHideWhenFront && !d.pinSendClicks)
        #expect(AppConfig.default.windowTools == d)
    }

    @Test func settingsTolerateMissingAndOddKeys() throws {
        #expect(try JSONDecoder().decode(WindowToolsSettings.self, from: Data("{}".utf8)) == WindowToolsSettings())
        let odd = try JSONDecoder().decode(WindowToolsSettings.self, from: Data(#"{"pinOpacity":"x","pinBorder":"yes","alwaysOnTopKeyCode":"k","pinHideWhenFront":false,"somethingNew":1}"#.utf8))
        #expect(odd.pinOpacity == 1 && odd.pinBorder && odd.alwaysOnTopKeyCode == nil && !odd.pinHideWhenFront)
    }

    @Test func settingsClampAndCleanModifiers() {
        var s = WindowToolsSettings(); s.pinOpacity = 0.01; s.alwaysOnTopModifiers = ["Shift", "banana", "control", "control"]
        #expect(s.clamped.pinOpacity == 0.3 && s.clamped.alwaysOnTopModifiers == ["control", "shift"])
        s.pinOpacity = 7; #expect(s.clamped.pinOpacity == 1)
        s.pinOpacity = .nan; #expect(s.clamped.pinOpacity == 1)
    }

    @Test func syncItemRoundTrip() {
        var config = AppConfig.default
        config.windowTools.pinOpacity = 0.5; config.windowTools.alwaysOnTopKeyCode = 3
        let items = SyncItems.items(config: config, registry: [:], keyboards: [:])
        #expect(items["global/windowTools"] != nil && SyncItems.globalKeys.contains("global/windowTools"))
        var other = AppConfig.default
        SyncItems.apply(items, to: &other)
        #expect(other.windowTools == config.windowTools)
        #expect(SyncItems.title("global/windowTools", deviceName: { $0 }) == "Always On Top")
    }

    @Test func configFileWithoutTheNewKeysStillLoads() throws {
        let data = try ConfigStore.encode(AppConfig.default)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object.removeValue(forKey: "windowTools"); object.removeValue(forKey: "workspaces")
        let back = try ConfigStore.decode(JSONSerialization.data(withJSONObject: object))
        #expect(back.windowTools == WindowToolsSettings() && back.workspaces.isEmpty)
    }

    // MARK: Choosing the window

    @Test func choosesTheFrontAppsTopWindow() {
        let list = [win(1, pid: 200, app: "Notes"), win(2, pid: 100), win(3, pid: 100, title: "Other")]
        #expect(PinTarget.choose(windows: list, frontPID: 100, ownPID: 999)?.id == 2)
    }

    @Test func whenPerchIsInFrontItTakesTheTopWindowOfAnythingElse() {
        let list = [win(1, pid: 999, app: "Perch"), win(2, pid: 200, app: "Notes"), win(3, pid: 100)]
        #expect(PinTarget.choose(windows: list, frontPID: 999, ownPID: 999)?.id == 2)
    }

    @Test func neverPinsThingsThatAreNotOrdinaryWindows() {
        let list = [win(1, app: "Dock"), win(2, layer: 25), win(3, minimised: true), win(4, frame: CGRect(x: 0, y: 0, width: 30, height: 30)), win(5, app: "Window Server")]
        #expect(PinTarget.choose(windows: list, frontPID: 100, ownPID: 999) == nil)
        var dialog = win(6); dialog.isStandard = false
        #expect(PinTarget.choose(windows: [dialog], frontPID: 100, ownPID: 999) == nil)
    }

    @Test func frontWindowSkipsPerchAndOverlays() {
        let list = [win(1, pid: 999, app: "Perch"), win(2, layer: 3), win(3, pid: 100), win(4, pid: 200)]
        #expect(PinTarget.frontWindowID(windows: list, ownPID: 999) == 3)
        #expect(PinTarget.frontWindowID(windows: [], ownPID: 999) == nil)
    }

    @Test func aClosedWindowIsGone() {
        #expect(PinTarget.isGone(nil))
        var ghost = win(1); ghost.isOnScreen = false; ghost.alpha = 0
        #expect(PinTarget.isGone(ghost))
        var minimised = win(2); minimised.isOnScreen = false           // off screen but alive: minimised, hidden or on another Space
        #expect(!PinTarget.isGone(minimised))
        #expect(!PinTarget.isGone(win(3)))
    }

    @Test func toggleDecisions() {
        let w = win(7)
        #expect(PinDecision.toggle(target: w, pinned: []) == .pin(w))
        #expect(PinDecision.toggle(target: w, pinned: [7, 8]) == .unpin(7))
        #expect(PinDecision.toggle(target: nil, pinned: [7]) == .nothing("There is no window to pin"))
        #expect(PinDecision.message(for: .pin(w)) == "Pinned Safari, Home")
        #expect(PinDecision.message(for: .unpin(7)) == "Unpinned")
    }

    @Test func namesAndDetails() {
        #expect(PinText.name(of: win(1, app: "Notes", title: "Notes")) == "Notes")
        #expect(PinText.name(of: win(1, app: "Notes", title: "")) == "Notes")
        #expect(PinText.name(of: win(1, app: "Notes", title: String(repeating: "a", count: 60))).hasSuffix("…"))
        #expect(PinText.detail(count: 1) == "1 window" && PinText.detail(count: 2) == "2 windows")
        #expect(PinText.explanation.contains("live copy"))
    }

    // MARK: Geometry

    @Test func copyStartsNoBiggerThanHalfTheDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let big = PinGeometry.initialSize(window: CGSize(width: 1600, height: 1000), display: display)
        #expect(big == CGSize(width: 800, height: 500))
        #expect(PinGeometry.initialSize(window: CGSize(width: 400, height: 300), display: display) == CGSize(width: 400, height: 300))
        #expect(PinGeometry.initialSize(window: .zero, display: display).width > 0)
    }

    @Test func resizeKeepsTheAspectRatio() {
        let old = CGSize(width: 400, height: 300)
        // Dragged wider: the width leads.
        #expect(PinGeometry.fit(proposed: CGSize(width: 600, height: 310), from: old, aspect: 4.0 / 3, limit: .zero) == CGSize(width: 600, height: 450))
        // Dragged taller: the height leads.
        #expect(PinGeometry.fit(proposed: CGSize(width: 410, height: 600), from: old, aspect: 4.0 / 3, limit: .zero) == CGSize(width: 800, height: 600))
        // Never narrower than the minimum.
        #expect(PinGeometry.fit(proposed: CGSize(width: 20, height: 20), from: old, aspect: 2, limit: .zero).width == PinGeometry.minimumWidth)
        // Limited by the display.
        let limited = PinGeometry.fit(proposed: CGSize(width: 3000, height: 300), from: old, aspect: 2, limit: CGSize(width: 1000, height: 400))
        #expect(limited == CGSize(width: 800, height: 400))
        #expect(PinGeometry.fit(proposed: old, from: old, aspect: 0, limit: .zero) == old)
    }

    @Test func copiesCascadeFromTheCorner() {
        let area = CGRect(x: 0, y: 25, width: 1440, height: 800)
        let a = PinGeometry.corner(size: CGSize(width: 400, height: 300), in: area, index: 0)
        let b = PinGeometry.corner(size: CGSize(width: 400, height: 300), in: area, index: 1)
        #expect(a == CGPoint(x: 1024, y: 509))
        #expect(b.x < a.x && b.y < a.y)
        // A copy bigger than the display still starts inside it.
        #expect(PinGeometry.corner(size: CGSize(width: 3000, height: 3000), in: area, index: 0) == CGPoint(x: 0, y: 25))
    }

    @Test func aCopyDraggedAwayStaysReachable() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let f = PinGeometry.keepReachable(CGRect(x: 2000, y: -50, width: 300, height: 200), in: area)
        #expect(f.minX == 940 && f.minY == 0)
        #expect(PinGeometry.keepReachable(CGRect(x: -900, y: 100, width: 300, height: 200), in: area).maxX == 60)
        #expect(PinGeometry.keepReachable(CGRect(x: 100, y: 100, width: 300, height: 200), in: area) == CGRect(x: 100, y: 100, width: 300, height: 200))
    }

    @Test func clickMapsToTheMatchingPointInTheRealWindow() {
        let window = CGRect(x: 200, y: 100, width: 800, height: 600)
        let p = PinGeometry.clickTarget(local: CGPoint(x: 100, y: 75), copySize: CGSize(width: 400, height: 300), window: window)
        #expect(p == CGPoint(x: 400, y: 250))
        #expect(PinGeometry.clickTarget(local: CGPoint(x: 0, y: 0), copySize: CGSize(width: 400, height: 300), window: window) == CGPoint(x: 200, y: 100))
        #expect(PinGeometry.clickTarget(local: CGPoint(x: 401, y: 10), copySize: CGSize(width: 400, height: 300), window: window) == nil)
        #expect(PinGeometry.clickTarget(local: CGPoint(x: 1, y: 1), copySize: .zero, window: window) == nil)
    }

    @Test func copyHidesOnlyWhenItsWindowIsInFront() {
        #expect(!PinGeometry.copyShown(hideWhenFront: true, frontWindowID: 5, pinnedID: 5))
        #expect(PinGeometry.copyShown(hideWhenFront: true, frontWindowID: 6, pinnedID: 5))
        #expect(PinGeometry.copyShown(hideWhenFront: true, frontWindowID: nil, pinnedID: 5))
        #expect(PinGeometry.copyShown(hideWhenFront: false, frontWindowID: 5, pinnedID: 5))
    }

    @Test func aChangeOfProportionsIsNoticed() {
        #expect(PinGeometry.aspectChanged(from: CGSize(width: 800, height: 600), to: CGSize(width: 800, height: 400)))
        #expect(!PinGeometry.aspectChanged(from: CGSize(width: 800, height: 600), to: CGSize(width: 1600, height: 1200)))
        #expect(!PinGeometry.aspectChanged(from: .zero, to: CGSize(width: 1, height: 1)))
    }

    // MARK: Automation

    @Test func alwaysOnTopCommands() {
        #expect(Automation.safety(of: "always-on-top.on") == .safe && Automation.safety(of: "always-on-top.off") == .safe && Automation.safety(of: "always-on-top.toggle") == .safe)
        #expect(Automation.toggles.contains("always-on-top"))
        #expect(Automation.fromArguments(["always-on-top", "toggle"])?.command == "always-on-top.toggle")
        #expect(Automation.fromURL(URL(string: "perch://always-on-top/on")!)?.command == "always-on-top.on")
        #expect(Automation.linkMayRun(AutomationInvocation(command: "always-on-top.toggle"), allowAny: false))
    }

    @Test func stateHasTheAlwaysOnTopFeature() throws {
        let f = AutomationState.Features(keepAwake: .init(on: false), focusDim: .init(on: false), hideDesktop: .init(on: false), mirror: .init(on: false), keystrokes: .init(on: false), cursorRing: .init(on: false), alwaysOnTop: .init(on: true, detail: "2 windows"))
        let json = try JSONEncoder().encode(f)
        let back = try JSONDecoder().decode(AutomationState.Features.self, from: json)
        #expect(back.alwaysOnTop == .init(on: true, detail: "2 windows"))
        // An older server's state has no such key.
        var object = try JSONSerialization.jsonObject(with: json) as! [String: Any]
        object.removeValue(forKey: "alwaysOnTop")
        let old = try JSONDecoder().decode(AutomationState.Features.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(!old.alwaysOnTop.on)
    }

    @Test func buttonActionIsInTheCatalogue() {
        let entry = ActionCatalog.entry("toggleAlwaysOnTop")
        #expect(entry != nil && entry?.category == .windows)
    }
}
