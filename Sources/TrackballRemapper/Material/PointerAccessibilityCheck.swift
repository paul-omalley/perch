import AppKit
import RemapperCore
import SwiftUI

/// The pointer pages' part of `--material-a11y-check` (Task 13 part 2): the real shell on Wheel & Scrolling, Pointer Speed, Effects and the Trackpad
/// (Gestures) page, and the haptic pattern grid, demo data only, drawn in process in a key window that is never on screen (the Trackpad page in its
/// picture mode, so the real pad is never read). It checks what VoiceOver is told (rows' switches and sliders named by their rows, sliders adjustable with
/// their values, the button groups, the gesture list's rows, the haptic cards), that a group (a button group, the gesture list, the haptic grid) is ONE
/// Tab stop, that every Tab stop has a name, and that real keys work: Space on a switch, Space and Return on the primary action (Try it for 15 seconds,
/// into a recording stand-in), Down in the gesture list, the arrows and Space in the haptic grid. Nothing is saved, no device is written. Tab outside a
/// text field is `selectNextKeyView` (see SettingsShellAccessibilityCheck); the other keys are real key events.
@MainActor
enum PointerAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
    private static var tried = 0
    private static var previewed: [EffectKind] = []
    private static var played: [Int] = []

    private static let recording = SettingsActions(
        preview: { PointerAccessibilityCheck.previewed.append($0) }, playHaptic: { PointerAccessibilityCheck.played.append($0) }, sendResolution: {},
        saveOnboard: { _, _ in LogitechService.OnboardOutcome(succeeded: false, lines: []) },
        testSlowPointer: { PointerAccessibilityCheck.tried += 1 }, openConfigFile: {}, revealConfigFile: {}, resetToDefaults: {})

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("pointer pages (Task 13 part 2; the real pages with demo data, real key events):")
        wheel(check: check)
        pointer(check: check)
        for width in [CGFloat(900), 1280] { effects(width: width, check: check) }
        for width in [CGFloat(640), 1280] { trackpad(width: width, check: check) }
        haptics(check: check)
        sectionRing(check: check)
        sectionIcons(check: check)
        TrackpadPictures.active = false
        EffectsTab.initialPage = nil
        return failures
    }

    // MARK: Helpers (as DevicesAccessibilityCheck)

    private static func window(_ view: AnyView, width: CGFloat, height: CGFloat = 1100) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: AnyView(view.perchWindowRoot(scheme: scheme)))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = KeyCapableWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        settle(host, 8)
        return (window, host)
    }

    private static func settle(_ host: NSView?, _ times: Int = 5, _ gap: TimeInterval = 0.08) {
        for _ in 0..<times { host?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(gap)) }
    }

    private static func key(_ window: NSWindow, _ chars: String, _ code: UInt16, function: Bool = false) {
        let flags: NSEvent.ModifierFlags = function ? [.function, .numericPad] : []
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }
    private static func arrow(_ window: NSWindow, _ fn: Int, _ code: UInt16) { key(window, String(UnicodeScalar(UInt32(fn))!), code, function: true) }
    private static func space(_ window: NSWindow) { key(window, " ", 49) }
    private static func enter(_ window: NSWindow) { key(window, "\r", 36) }
    /// Tab: `selectNextKeyView`, or, inside a text field (whose field editor keeps it), a real Tab key, which the field passes on.
    private static func tab(_ window: NSWindow) {
        if window.firstResponder is NSText { key(window, "\t", 48) } else { window.selectNextKeyView(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    }

    private static func nodes(_ host: NSView) -> [MaterialAccessibilityCheck.Node] { MaterialAccessibilityCheck.walk(host, limit: 8000) }
    private static func focused(_ host: NSView) -> String {
        nodes(host).first { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }?.label ?? "-"
    }
    private static func tab(until done: (String) -> Bool, _ window: NSWindow, _ host: NSView, limit: Int = 80) -> Bool {
        for _ in 0..<limit {
            if done(focused(host)) { return true }
            tab(window); settle(host, 1, 0.06)
        }
        return done(focused(host))
    }
    private static func stops(_ window: NSWindow, _ host: NSView, count: Int) -> [String] {
        (0..<count).map { _ in tab(window); settle(host, 1, 0.05); return focused(host) }
    }
    private static func isSwitch(_ n: MaterialAccessibilityCheck.Node) -> Bool { n.subrole == "AXSwitch" || n.role == "AXCheckBox" }

    // MARK: Wheel & Scrolling

    private static func wheel(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.wheel, width: 1280, actions: recording)
        let store = fixture.store
        let (window, host) = window(fixture.view, width: 1280, height: 1400)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        for name in ["Smooth scrolling", "Inertia scrolling", "Also use these on the trackpad", "Stop on click", "Invert vertical direction"] {
            check(all.contains { $0.label == name && isSwitch($0) }, "wheel: the \(name) switch is named by its row")
        }
        for (name, value) in [("Glide", "0.40"), ("Distance per click", "1.0x"), ("Spin sensitivity", "0.70")] {
            check(all.contains { $0.label == name && $0.role == "AXSlider" && ($0.value + $0.valueDescription).contains(value) }, "wheel: the \(name) slider is adjustable and says its value (\(value))")
        }
        check(all.contains { $0.role == "AXGroup" && $0.label == "Wheel direction" }, "wheel: the wheel direction choice is a named group")
        check(all.contains { $0.label == "Preset" && $0.value == "Custom" }, "wheel: the inertia preset menu is named and says its choice")
        check(all.contains { $0.role == "AXButton" && $0.label == "Advanced" && ($0.value == "Hidden" || $0.value == "Shown") }, "wheel: Advanced is a button that says whether it is open")
        check(all.contains { $0.role == "AXButton" && $0.label.hasPrefix("Add an app to don't glide") }, "wheel: the app list's Add App button is named for its list")
        let seen = stops(window, host, count: 70)
        let members = Set(seen.filter { ["Follow macOS", "Natural", "Traditional"].contains($0) })
        check(members.count == 1, "wheel: the wheel direction button group is reached and is one Tab stop (members reached: \(members.sorted()))")
        for name in ["Smooth scrolling", "Glide", "Advanced", "Preset"] { check(seen.contains(name), "wheel: Tab reaches \(name)") }
        // The walk must have found the stops (an empty or stuck walk has no unnamed one either): at least the four named above and the group.
        check(Set(seen).count >= 5 && !seen.contains("-"), "wheel: every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed, \(Set(seen).count) different stops found, at least 5 wanted)")
        let before = store.config.sharedWheel.smoothScroll?.enabled ?? false
        _ = tab(until: { $0 == "Smooth scrolling" }, window, host)
        space(window); settle(host, 4)
        check((store.config.sharedWheel.smoothScroll?.enabled ?? false) != before, "wheel: Space on the Smooth scrolling switch changes it (in memory only)")
    }

    // MARK: Pointer Speed

    private static func pointer(check: (Bool, String) -> Void) {
        tried = 0
        let fixture = MaterialSnapshot.shellFixture(.pointer, width: 900, actions: recording)
        let (window, host) = window(fixture.view, width: 900, height: 900)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(all.contains { $0.label == "Speed while slow" && $0.role == "AXSlider" && $0.value.contains("30") }, "pointer: the slow speed slider is adjustable and says 30%")
        check(all.contains { ($0.label + $0.value).contains("of normal speed while slow") }, "pointer: the gauge's words are read")
        check(all.contains { $0.role == "AXButton" && $0.label == "Try it for 15 seconds" }, "pointer: the primary action is a named button")
        let seen = stops(window, host, count: 30)
        check(Set(seen).count >= 3 && !seen.contains("-"), "pointer: every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed, \(Set(seen).count) different stops found, at least 3 wanted: \(Set(seen).sorted().prefix(8)))")
        let reached = tab(until: { $0 == "Try it for 15 seconds" }, window, host)
        space(window); settle(host, 3)
        check(reached && tried == 1, "pointer: Tab reaches Try it, and Space runs it (\(tried))")
        enter(window); settle(host, 3)
        check(tried == 2, "pointer: Return runs it too (\(tried))")
    }

    // MARK: Effects

    private static func effects(width: CGFloat, check: (Bool, String) -> Void) {
        previewed = []
        let fixture = MaterialSnapshot.shellFixture(.effects, width: width, actions: recording)
        let (window, host) = window(fixture.view, width: width, height: 1500)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        for name in ["Spotlight", "Magnifier", "Cursor ring"] {
            check(all.contains { $0.label == name && isSwitch($0) }, "effects \(Int(width)): the \(name) switch is named")
            check(all.contains { $0.role == "AXButton" && $0.label == "\(name) settings" }, "effects \(Int(width)): \(name)'s Settings button names its effect")
            check(all.contains { $0.role == "AXButton" && $0.label == "Preview \(name)" }, "effects \(Int(width)): \(name)'s Preview button names its effect")
        }
        check(all.contains { $0.role == "AXRadioGroup" && $0.label == "While the button is held" }, "effects \(Int(width)): the hold mode choice is a radio group named for its row (\(all.filter { $0.role == "AXRadioGroup" }.map(\.label)))")
        let seen = stops(window, host, count: 50)
        // The radio group's focus is on its native stand-in (`accessibilityRepresentation`), which the walk cannot see as focused, so that one stop reads
        // "-" here. Prove the "-" is the radio group: Down there changes the hold mode. Every other stop must have a name.
        let radios = all.filter { $0.role == "AXRadioButton" }
        check(radios.contains { $0.label.hasPrefix("Freeze the pointer") } && radios.contains { $0.label.hasPrefix("The pointer moves") },
              "effects \(Int(width)): the hold mode choices are radio buttons named by their words (\(radios.map(\.label)))")
        let cycle = Array(seen.prefix(while: { $0 != "Back to Mouse & keyboard" }))
        let order = ["Spotlight", "Magnifier", "Cursor ring"].flatMap { ["Preview \($0)", "\($0) settings", $0] }
        check(cycle.filter { order.contains($0) } == order, "effects \(Int(width)): every effect row has the same Tab order, Preview, Settings, switch (\(cycle.filter { order.contains($0) }))")
        let store = fixture.store
        let mode = store.config.effects(for: nil).pointerMode
        _ = tab(until: { $0 == "Back to Mouse & keyboard" }, window, host)
        _ = tab(until: { $0 == "-" }, window, host, limit: 6)
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 3)
        check(store.config.effects(for: nil).pointerMode != mode, "effects \(Int(width)): the one stop the walk cannot name is the hold mode radio group (Down there changed the choice)")
        check(cycle.filter { $0 == "-" }.count <= 1, "effects \(Int(width)): every other Tab stop has a name (\(cycle.filter { $0 == "-" }.count) unnamed in one cycle)")
        _ = tab(until: { $0 == "Preview Magnifier" }, window, host)
        space(window); settle(host, 3)
        check(previewed == [.magnifier], "effects \(Int(width)): Space on Preview Magnifier previews it (\(previewed))")
    }

    // MARK: Trackpad (Gestures)

    private static func trackpad(width: CGFloat, check: (Bool, String) -> Void) {
        let w = Int(width)
        let fixture = MaterialSnapshot.shellFixture(.trackpad, width: width, actions: recording)
        let (window, host) = window(fixture.view, width: width, height: 1400)
        defer { window.contentView = nil; window.close(); TrackpadPictures.active = false }
        let names = Set(TrackpadGesture.allCases.map(\.title))
        let all = nodes(host)
        check(all.contains { $0.role == "AXGroup" && $0.label == "Gestures" }, "\(w) trackpad: the gesture list is a group named Gestures")
        let rows = all.filter { $0.role == "AXButton" && names.contains($0.label) }
        check(rows.count >= TrackpadGesture.allCases.count, "\(w) trackpad: every gesture is a button (\(rows.count))")
        check(rows.filter(\.selected).map(\.label) == [TrackpadGesture.threeFingerTap.title], "\(w) trackpad: one row is selected, the chosen gesture")
        check(rows.first { $0.label == TrackpadGesture.threeFingerTap.title }?.value.contains("Notes") == true, "\(w) trackpad: the row says what the gesture does")
        check(all.contains { $0.label == "Action" }, "\(w) trackpad: the editor's Action picker is named")
        check(all.contains { $0.label == "Coast" && isSwitch($0) }, "\(w) trackpad: the Coast switch is named")
        check(all.contains { $0.label == "Trackpad: Watching" || $0.value == "Trackpad: Watching" }, "\(w) trackpad: the status chip says Watching")
        let seen = stops(window, host, count: 70)
        let rowStops = Set(seen.filter { names.contains($0) })
        check(rowStops.count == 1, "\(w) trackpad: the gesture list is one Tab stop (rows reached: \(rowStops.sorted()))")
        check(Set(seen).count >= 4 && !seen.contains("-"), "\(w) trackpad: every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed, \(Set(seen).count) different stops found, at least 4 wanted)")
        let onList = tab(until: { names.contains($0) }, window, host)
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 4)
        let order = TrackpadGesture.Group.allCases.flatMap { g in TrackpadGesture.allCases.filter { $0.group == g } }
        let next = order[(order.firstIndex(of: .threeFingerTap) ?? 0) + 1]
        check(onList && focused(host) == next.title && nodes(host).contains { $0.label == next.title && $0.selected },
              "\(w) trackpad: Down chooses the next gesture and moves focus to it (\(focused(host)))")
    }

    // MARK: Haptic pattern grid

    private static func haptics(check: (Bool, String) -> Void) {
        played = []
        let fixture = MaterialSnapshot.shellFixture(.haptics, width: 640, actions: recording)
        let (window, host) = window(AnyView(fixture.view.environment(\.playHaptic) { PointerAccessibilityCheck.played.append($0) }), width: 520, height: 1000)
        defer { window.contentView = nil; window.close() }
        let titles = Set(HapticPattern.all.map { "\($0.title), pattern \($0.id)" })
        let offered = HapticGridFixture.offered
        let all = nodes(host)
        check(all.contains { $0.role == "AXGroup" && $0.label == "Haptic patterns" }, "haptics: the grid is a group named Haptic patterns")
        let cards = all.filter { $0.role == "AXButton" && titles.contains($0.label) }
        let offeredTitles = Set(offered.map { "\($0.title), pattern \($0.id)" })
        check(offered.count == 16 && cards.count == offered.count && Set(cards.map(\.label)) == offeredTitles,
              "haptics: every offered pattern is a button named with its number, and only those (\(cards.count) of \(offered.count) offered)")
        check(cards.filter(\.selected).map(\.label) == ["Soft thud, pattern 3"], "haptics: only the chosen pattern is selected")
        check(all.contains { $0.role == "AXButton" && $0.label == "Pattern" && $0.value.hasPrefix("Soft thud") }, "haptics: the chooser is a button named Pattern that says the pattern")
        let seen = stops(window, host, count: 12)
        let cardStops = Set(seen.filter { titles.contains($0) })
        check(cardStops == ["Soft thud, pattern 3"], "haptics: the grid is one Tab stop, on the chosen pattern (\(cardStops.sorted()))")
        _ = tab(until: { $0 == "Soft thud, pattern 3" }, window, host)
        arrow(window, NSRightArrowFunctionKey, 124); settle(host, 4)
        check(focused(host) == "Light tap, pattern 4", "haptics: Right moves focus to the next pattern (\(focused(host)))")
        check(played.isEmpty, "haptics: moving with the arrows does not play anything")
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 4)
        check(focused(host).hasPrefix("Angry alert"), "haptics: Down keeps the column into the next group (\(focused(host)))")
        // Back up to Light tap and choose it from the keyboard: Space chooses (and plays) it; Return on another card chooses that one.
        arrow(window, NSUpArrowFunctionKey, 126); settle(host, 4)
        space(window); settle(host, 4)
        let afterSpace = nodes(host).filter { $0.role == "AXButton" && titles.contains($0.label) && $0.selected }.map(\.label)
        check(focused(host) == "Light tap, pattern 4" && afterSpace == ["Light tap, pattern 4"] && played == [4],
              "haptics: Space chooses the focused pattern and plays it (selected \(afterSpace), played \(played))")
        arrow(window, NSLeftArrowFunctionKey, 123); settle(host, 4)
        enter(window); settle(host, 4)
        let afterReturn = nodes(host).filter { $0.role == "AXButton" && titles.contains($0.label) && $0.selected }.map(\.label)
        check(afterReturn == ["Soft thud, pattern 3"] && played == [4, 3], "haptics: Return chooses too (selected \(afterReturn), played \(played))")
        check(nodes(host).contains { $0.label == "Pattern" && $0.value.hasPrefix("Soft thud") }, "haptics: the chooser follows the choice")
    }

    // MARK: A section's focus ring (fix I1)

    /// The list items a section's focus ring probe draws: a section of three (first, middle, last) and a section of one, every item drawn focused.
    static func ringProbe() -> some View {
        VStack(alignment: .leading, spacing: 20) {
            MaterialListSection {
                MaterialListItem(headline: "First", action: {}, forcedState: .focus)
                MaterialListItem(headline: "Middle", action: {}, forcedState: .focus)
                MaterialListItem(headline: "Last", action: {}, forcedState: .focus)
            }
            MaterialListSection {
                MaterialListItem(headline: "Alone", action: {}, forcedState: .focus)
            }
        }
        .frame(width: 300)
        .padding(20)
    }

    /// Draws `ringProbe` and reads the pixels where the ring's band crosses each corner's diagonal (and the middle of each edge): every one must be the
    /// focus ring's colour, so the ring is whole at every corner of every item, whatever its place in its section.
    private static func sectionRing(check: (Bool, String) -> Void) {
        let host = NSHostingView(rootView: AnyView(ringProbe().perchWindowRoot(scheme: scheme)))
        host.frame = NSRect(x: 0, y: 0, width: 340, height: 340)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        settle(host, 6)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { check(false, "ring probe: could not draw"); return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let ring = scheme[PerchRoles.focusRing]
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        func isRing(_ x: CGFloat, _ y: CGFloat) -> Bool {
            guard let c = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) else { return false }
            return abs(c.redComponent - ring.r) < 0.12 && abs(c.greenComponent - ring.g) < 0.12 && abs(c.blueComponent - ring.b) < 0.12
        }
        let h = MaterialListMetrics.minimumHeight(lines: 1), gap = MaterialListMetrics.segmentedGap, w: CGFloat = 300
        let band = MaterialStateLayer.focusRingOffset + MaterialStateLayer.focusRingThickness / 2       // the ring's centre line, in from the edge
        // (name, top of the item, index, count) in host points (the host is flipped: y grows down).
        let items: [(String, CGFloat, Int, Int)] = [("first", 20, 0, 3), ("middle", 20 + h + gap, 1, 3), ("last", 20 + 2 * (h + gap), 2, 3), ("single", 20 + 3 * h + 2 * gap + 20, 0, 1)]
        for (name, top, index, count) in items {
            let corners = MaterialListMetrics.corners(index: index, count: count, selected: false)
            var misses: [String] = []
            for (corner, radius) in [("top", corners.top.radius(forHeight: h)), ("bottom", corners.bottom.radius(forHeight: h))] {
                let r = max(radius - band, 0)
                let d = radius - r * 0.7071                      // the ring's centre line on the corner's diagonal, from the item's corner
                let y = corner == "top" ? top + d : top + h - d
                if !isRing(20 + d, y) { misses.append("\(corner) left") }
                if !isRing(20 + w - d, y) { misses.append("\(corner) right") }
            }
            if !isRing(20 + w / 2, top + band) { misses.append("top edge") }
            if !isRing(20 + w / 2, top + h - band) { misses.append("bottom edge") }
            check(misses.isEmpty, "section ring: the \(name) item's focus ring is whole at all four corners and both edges (missing: \(misses))")
        }
    }

    // MARK: Leading icons in a section (fix I2)

    /// The leading symbols the device and pointer pages put in list items, each as the first item of its own section (where "wifi" came out near
    /// white when sections clipped their items). The icon's strongest pixel must be the item's icon colour (on-surface variant), not washed out.
    private static let icons = ["wifi", "dot.radiowaves.left.and.right", "person.2", "person.crop.circle.badge.checkmark", "scope", "moon.zzz",
                                "computermouse", "hand.raised.slash", "app.dashed", "link"]

    private static func sectionIcons(check: (Bool, String) -> Void) {
        let probe = VStack(alignment: .leading, spacing: 8) {
            ForEach(icons, id: \.self) { name in
                MaterialListSection {
                    MaterialListItem(headline: name, leading: { MaterialListIcon(systemImage: name) })
                    MaterialListItem(headline: "Second")
                }
            }
        }
        .frame(width: 300).padding(20)
        let height = 40 + CGFloat(icons.count) * (2 * MaterialListMetrics.minimumHeight(lines: 1) + MaterialListMetrics.segmentedGap + 8)
        let host = NSHostingView(rootView: AnyView(probe.perchWindowRoot(scheme: scheme)))
        host.frame = NSRect(x: 0, y: 0, width: 340, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        settle(host, 6)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { check(false, "icon probe: could not draw"); return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        let want = scheme[.onSurfaceVariant], container = scheme[MaterialListTier.standard.role]
        let h = MaterialListMetrics.minimumHeight(lines: 1)
        for (i, name) in icons.enumerated() {
            let top = 20 + CGFloat(i) * (2 * h + MaterialListMetrics.segmentedGap + 8)
            // The icon's square: the leading space, then the 24 point icon, centred in the 56 point item.
            var darkest: (l: CGFloat, c: NSColor?) = (2, nil)
            for py in stride(from: top + 16, to: top + 40, by: 0.5) {
                for px in stride(from: 20 + MaterialListMetrics.leadingSpace, to: 20 + MaterialListMetrics.leadingSpace + MaterialListMetrics.iconSize, by: 0.5) {
                    guard let c = rep.colorAt(x: Int(px * scale), y: Int(py * scale))?.usingColorSpace(.sRGB) else { continue }
                    let l = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
                    if l < darkest.l { darkest = (l, c) }
                }
            }
            let c = darkest.c
            let ok = c.map { abs($0.redComponent - want.r) < 0.1 && abs($0.greenComponent - want.g) < 0.1 && abs($0.blueComponent - want.b) < 0.1 } ?? false
            let drawn = c.map { DesignColour(r: $0.redComponent, g: $0.greenComponent, b: $0.blueComponent) }
            let ratio = drawn.map { Contrast.ratio($0, on: container) } ?? 0
            check(ok && ratio >= 3, "section icons: \(name) is drawn in the item's icon colour, \(String(format: "%.1f", ratio)) : 1 on the item")
        }
    }
}
