import AppKit
import RemapperCore
import SwiftUI

/// The gallery and palette-style part of `--material-a11y-check` (see MaterialAccessibilityCheck): the same in-process, offscreen, nothing-on-screen
/// rules, and the same Full Keyboard Access note (the Tab stop counts hold either way; the check never changes the setting).
///
/// What the gallery adds that a person can reach with the keyboard or VoiceOver, held here:
///   - the Palette style control on the Appearance page (one Tab stop, two labelled buttons, one selected, a press changes the choice);
///   - the hidden shortcut to the gallery (no Tab stop, nothing in the accessibility tree: only its key combination is live);
///   - the gallery itself: every control in it that VoiceOver can reach is labelled, in the default and the largest text size;
///   - Reduce Motion, which the pictures force, really reaches the components (a pressed icon button draws a different shape with and without it);
///   - Dynamic Type reaches the text (the same label is wider at a larger step) and is held to the cap.
@MainActor
enum MaterialGalleryAccessibilityCheck {
    typealias Node = MaterialAccessibilityCheck.Node

    private static var scheme: MaterialScheme { MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false) }

    private static func settle(_ host: NSView?, _ times: Int = 5, _ gap: TimeInterval = 0.08) {
        for _ in 0..<times { host?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(gap)) }
    }

    /// A view hosted offscreen at a width, with the accessibility tree switched on by the caller's `run` (see MaterialAccessibilityCheck.run).
    private static func host<V: View>(_ view: V, width: CGFloat, height: CGFloat = 400, textSize: DynamicTypeSize = .large) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: AnyView(view.perchWindowRoot(scheme: scheme).dynamicTypeSize(textSize)))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        settle(host)
        return (window, host)
    }

    private static func picture<V: View>(_ view: V, width: CGFloat = 120, height: CGFloat = 90) -> Data? {
        let (window, host) = Self.host(view.padding(10), width: width, height: height)
        defer { window.contentView = nil; window.close() }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// Roles a person can operate or hear as a control.
    private static let controlRoles: Set<String> = [
        NSAccessibility.Role.button.rawValue, NSAccessibility.Role.checkBox.rawValue, NSAccessibility.Role.radioButton.rawValue,
        NSAccessibility.Role.slider.rawValue, NSAccessibility.Role.textField.rawValue, NSAccessibility.Role.popUpButton.rawValue,
        NSAccessibility.Role.incrementor.rawValue,
    ]

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("gallery, palette style and Dynamic Type (Task 9):")
        paletteStyleChecks(check: check)
        shortcutChecks(check: check)
        galleryTreeChecks(check: check)
        reduceMotionChecks(check: check)
        dynamicTypeChecks(check: check)
        return failures
    }

    // MARK: Palette style

    private final class Choice: ObservableObject { @Published var style = PaletteStyle.vivid }

    private static func paletteStyleChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("palette style control (on a throwaway binding, never the saved choice):")
        let stops = MaterialAccessibilityCheck.tabStops(PaletteStyleGroup(selected: .constant(.vivid)))
        check(stops == 1, "the Vivid and Soft group is \(stops) Tab stop (wanted 1: roving focus)")

        let choice = Choice()
        struct Live: View { @ObservedObject var c: Choice; var body: some View { PaletteStyleGroup(selected: Binding(get: { c.style }, set: { c.style = $0 })) } }
        let (window, host) = Self.host(Live(c: choice), width: 300, height: 80)
        defer { window.contentView = nil; window.close() }
        func nodes() -> [Node] { MaterialAccessibilityCheck.walk(host) }
        check(nodes().contains { $0.label == "Palette style" }, "the group is a labelled container (\"Palette style\")")
        for l in ["Vivid", "Soft"] { check(nodes().filter { $0.label == l }.count == 1, "exactly one element is labelled \"\(l)\"") }
        check(nodes().first { $0.label == "Vivid" }?.selected == true && nodes().first { $0.label == "Soft" }?.selected == false, "Vivid (the default) reports selected, Soft does not")
        if let soft = nodes().first(where: { $0.label == "Soft" }) {
            _ = MaterialAccessibilityCheck.performPress(soft)
            settle(host)
            check(choice.style == .soft, "press \"Soft\": the choice is now \(choice.style.rawValue) (wanted soft)")
            check(nodes().first { $0.label == "Soft" }?.selected == true && nodes().first { $0.label == "Vivid" }?.selected == false, "\"Soft\" now reports selected, \"Vivid\" does not")
        } else {
            check(false, "press \"Soft\": no element")
        }
    }

    // MARK: The hidden shortcut

    private static func shortcutChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("the hidden gallery shortcut:")
        let stops = MaterialAccessibilityCheck.tabStops(MaterialGalleryShortcut {})
        check(stops == 0, "the hidden shortcut is \(stops) Tab stops (wanted 0)")
        let (window, host) = Self.host(HStack { MaterialGalleryShortcut {}; Text("Visible") }, width: 200, height: 60)
        defer { window.contentView = nil; window.close() }
        let nodes = MaterialAccessibilityCheck.walk(host)
        check(!nodes.contains { $0.label == "Components gallery" }, "VoiceOver finds nothing called \"Components gallery\" (the shortcut is not in the tree)")
    }

    // MARK: The gallery tree

    /// Every control in the gallery sections that holds controls has a name, at the default and at the largest text size. (The tree is read in two
    /// halves so it stays under the walk's limit; unlabelled means no label at all, since SwiftUI gives a decorative element none.)
    private static func galleryTreeChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("gallery controls are all named:")
        for (size, name) in [(DynamicTypeSize.large, "default text"), (.accessibility5, "largest text")] {
            for section in [MaterialGalleryContent.Section.buttons, .selection, .fields, .lists] {
                let width = MaterialGalleryContent.layoutWidth(forTextSize: size)
                let (window, host) = Self.host(MaterialGalleryContent(section: section, seed: .perchGreen).padding(24).frame(width: width, alignment: .topLeading),
                                               width: width, height: 20000, textSize: size)
                let nodes = MaterialAccessibilityCheck.walk(host, limit: 4000)
                let controls = nodes.filter { controlRoles.contains($0.role) }
                let unnamed = controls.filter { $0.label == "-" || $0.label.isEmpty }
                check(!controls.isEmpty, "\(section.rawValue), \(name): \(controls.count) controls found in the tree")
                check(unnamed.isEmpty, "\(section.rawValue), \(name): every control is named (\(unnamed.count) without a name)")
                window.contentView = nil; window.close()
            }
        }
    }

    // MARK: Reduce Motion reaches the components

    private static func reduceMotionChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("Reduce Motion, as the pictures force it:")
        func pressed(_ reduce: Bool?) -> Data? {
            picture(MaterialIconButton(systemImage: "heart.fill", label: "Favourite", style: .filled, shape: .round, forcedState: .press) {}
                .environment(\.materialReduceMotionOverride, reduce))
        }
        // A pressed icon button morphs to a squarer shape; with Reduce Motion it does not, so the pictures differ.
        check(pressed(true) != nil && pressed(true) != pressed(false), "a pressed icon button draws a different shape with Reduce Motion forced on")
        check(pressed(nil) == pressed(false), "with nothing forced the system setting decides (it is off here, so the same picture as forced off)")
    }

    // MARK: Dynamic Type reaches the text

    private static func dynamicTypeChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("Dynamic Type through the one font path:")
        func width(_ size: DynamicTypeSize) -> CGFloat {
            let h = NSHostingView(rootView: Text("Pointer speed and momentum").perchFont(.body).fixedSize().perchWindowRoot(scheme: scheme).dynamicTypeSize(size))
            return h.fittingSize.width
        }
        let base = width(.large), bigger = width(.accessibility1), cap = width(.accessibility2), beyond = width(.accessibility5), small = width(.xSmall)
        check(bigger > base * 1.5, "perchFont text is \(String(format: "%.1f", bigger / base)) times wider at accessibility1 (wanted more than 1.5)")
        check(abs(cap - bigger) < 0.5, "accessibility2 is held to accessibility1 (the largest laid out)")
        check(abs(beyond - bigger) < 0.5, "accessibility5 is held to the same (\(String(format: "%.1f", beyond)) against \(String(format: "%.1f", cap)))")
        check(small <= base && small > base * 0.8, "xSmall is a little narrower, and held by the 12 point floor (\(String(format: "%.1f", small / base)) of the default)")
    }
}
