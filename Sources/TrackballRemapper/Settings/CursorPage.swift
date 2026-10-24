import AppKit
import RemapperCore
import SwiftUI

/// The cursor ring: a ring around the pointer that reacts to clicks, and a magnifier that opens while a key is held. It is one setting for the whole Mac.
struct CursorRingSections: View {
    @ObservedObject var store: SettingsStore

    private var ring: RingSettings { store.config.ring }

    private func binding<T>(_ keyPath: WritableKeyPath<RingSettings, T>) -> Binding<T> {
        Binding(get: { store.config.ring[keyPath: keyPath] }, set: { store.config.ring[keyPath: keyPath] = $0 })
    }

    private func colour(_ keyPath: WritableKeyPath<RingSettings, RGBA>) -> Binding<Color> {
        Binding(get: { store.config.ring[keyPath: keyPath].color }, set: { c in store.config.ring[keyPath: keyPath] = store.config.ring[keyPath: keyPath].withColor(c) })
    }

    private func percent(_ keyPath: WritableKeyPath<RingSettings, Double>) -> Binding<Double> {
        Binding(get: { store.config.ring[keyPath: keyPath] * 100 }, set: { store.config.ring[keyPath: keyPath] = $0 / 100 })
    }

    private func presetMenu(_ title: String, _ presets: [(name: String, value: Double)], _ keyPath: WritableKeyPath<RingSettings, Double>) -> some View {
        Menu(title) {
            ForEach(presets, id: \.name) { p in Button(p.name) { store.config.ring[keyPath: keyPath] = p.value } }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    var body: some View {
        Group {
            Section {
                Text("The preview at the foot of this page is the real ring and changes as you do. Move the pointer over it and click with each button to see how the ring reacts; left alone, it presses by itself now and then.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                Toggle("Show the ring around the pointer at all times", isOn: binding(\.alwaysOn))
                    .searchAnchor("ring.always-on")
                Text(ring.alwaysOn ? "The ring is on all the time, so it is not one of the effects that take turns when you double press. Turn this off to put it back in the cycle." : "Off: the ring only appears when it is the effect you have chosen. Turn this on to keep it permanently, as a separate thing from the effects.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                LabeledContent("Shortcut to turn it on and off") {
                    ShortcutRecorder(keyCode: binding(\.toggleKeyCode), modifiers: binding(\.toggleModifiers))
                }
                Text("It can also be turned on and off from the Perch menu bar menu, and from any button (Tools > Turn the ring around the pointer on or off). It is the same on every screen and in full-screen apps, and it travels with Backup & Sync.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            } header: {
                Text("Cursor Ring (the same on every device)")
            }

            Section("Ring look") {
                Picker("Shape", selection: binding(\.shape)) {
                    Text("Square").tag(RingShape.square); Text("Squircle").tag(RingShape.squircle)
                    Text("Rhombus").tag(RingShape.rhombus); Text("Ellipse").tag(RingShape.circle)
                }
                .pickerStyle(.segmented)
                Picker("Line", selection: binding(\.style)) {
                    Text("Solid").tag(RingStyle.solid); Text("Dashed").tag(RingStyle.dashed)
                }
                .pickerStyle(.segmented)
                HStack { SliderRow(title: "Size", value: binding(\.diameter), range: 20...160, step: 1, format: "%.0f pt", anchor: "ring.size", defaultValue: RingSettings().diameter); presetMenu("Presets", RingSettings.sizePresets, \.diameter) }
                HStack { SliderRow(title: "Border weight", value: binding(\.thickness), range: 1...24, step: 0.5, format: "%.1f pt", anchor: "ring.thickness", defaultValue: RingSettings().thickness); presetMenu("Presets", RingSettings.weightPresets, \.thickness) }
                HStack { SliderRow(title: "Glow", value: binding(\.glow), range: 0...40, step: 1, format: ring.glow == 0 ? "none" : "%.0f pt", unit: "pt", anchor: "ring.glow", defaultValue: RingSettings().glow); presetMenu("Presets", RingSettings.glowPresets, \.glow) }
                SliderRow(title: "Opacity", value: percent(\.opacity), range: 10...100, step: 5, format: "%.0f%%", defaultValue: RingSettings().opacity * 100)
                SliderRow(title: "Tint inside the ring", value: percent(\.fill), range: 0...50, step: 1, format: "%.0f%%")
            }

            Section("Ring colour") {
                Toggle("Use the system accent colour", isOn: binding(\.useAccent))
                    .searchAnchor("ring.colour")
                if !ring.useAccent { ColorPicker("Ring colour", selection: colour(\.color), supportsOpacity: false) }
                Toggle("A different colour for the left button", isOn: binding(\.leftClickColorEnabled))
                if ring.leftClickColorEnabled { ColorPicker("Left button colour", selection: colour(\.leftClickColor), supportsOpacity: false) }
                Toggle("A different colour for the right button", isOn: binding(\.rightClickColorEnabled))
                if ring.rightClickColorEnabled { ColorPicker("Right button colour", selection: colour(\.rightClickColor), supportsOpacity: false) }
            }

            Section("Ring clicks") {
                Picker("When a button is down", selection: binding(\.clickBehavior)) {
                    Text("Shrink").tag(ClickBehavior.shrink); Text("Grow").tag(ClickBehavior.grow); Text("Nothing").tag(ClickBehavior.none)
                }
                .pickerStyle(.segmented)
                .searchAnchor("ring.clicks")
                if ring.clickBehavior == .shrink {
                    SliderRow(title: "Shrinks to", value: percent(\.pressedScale), range: 40...100, step: 5, format: "%.0f%%")
                }
                Toggle("Tilt in 3D: the left side dips for the left button, the right side for the right", isOn: binding(\.clickUsesPerspective))
                Toggle("Send out a ripple when a button is let go", isOn: binding(\.ripple))
            }

            Section("Showing and hiding the ring") {
                Picker("Hide the ring", selection: binding(\.hide)) {
                    Text("Never").tag(HideBehavior.never); Text("When the pointer rests").tag(HideBehavior.whenResting)
                    Text("While the pointer moves").tag(HideBehavior.whenMoving)
                }
                .searchAnchor("ring.hide")
                Picker("Beg for attention while the pointer rests", selection: binding(\.attention)) {
                    Text("Never").tag(AttentionBehavior.never); Text("Sometimes").tag(AttentionBehavior.sometimes); Text("Often").tag(AttentionBehavior.often)
                }
                Picker("When it appears", selection: binding(\.pulse)) {
                    Text("Pulse").tag(PulseBehavior.animated); Text("Just appear").tag(PulseBehavior.still)
                }
                .pickerStyle(.segmented)
            }

            Section {
                Toggle("Magnify while a key is held", isOn: binding(\.magnifierEnabled))
                    .searchAnchor("ring.magnifier")
                if ring.magnifierEnabled {
                    Picker("Hold", selection: binding(\.magnifierKey)) {
                        ForEach(MagnifierKey.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text("Any mouse button or key can open it too: in a device's Buttons page, choose \"Cursor ring magnifier\" for it, held or as a toggle. The cursor ring effect (Effects tab) opens this same lens.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    HStack { SliderRow(title: "Lens size", value: binding(\.magnifierLength), range: 120...700, step: 10, format: "%.0f pt"); presetMenu("Presets", [("Small", 200), ("Medium", 310), ("Large", 440)], \.magnifierLength) }
                    HStack { SliderRow(title: "Zoom", value: binding(\.magnifierScale), range: 1.25...8, step: 0.25, format: "%.2fx"); presetMenu("Presets", RingSettings.scalePresets, \.magnifierScale) }
                    Picker("Picture", selection: binding(\.magnifierQuality)) {
                        Text("Crisp (sharp pixels)").tag(MagnifierQuality.crisp); Text("Smooth").tag(MagnifierQuality.smooth)
                    }
                    .pickerStyle(.segmented)
                    Picker("Scroll wheel or two-finger scroll changes the zoom", selection: binding(\.magnifierScrollZoom)) {
                        Text("Never").tag(ScrollZoomMode.off)
                        Text("Only while Shift is held").tag(ScrollZoomMode.withShift)
                        Text("Whenever the lens is open").tag(ScrollZoomMode.whileOpen)
                    }
                }
            } header: {
                Text("Cursor ring magnifier")
            } footer: {
                Text("Hold the key and a lens opens that magnifies the screen under the pointer; let go and it closes. It opens only while the ring is on (shown at all times, or running as the effect you chose), and needs Screen Recording permission. With scroll set to \"Only while Shift is held\", an ordinary two-finger scroll still scrolls the page.")
            }
        }
    }
}

/// A dark canvas with the ring on it: it follows the pointer over the canvas, and reacts to the buttons, so the settings can be tried as they are changed.
struct RingPreview: NSViewRepresentable {
    let settings: RingSettings

    func makeNSView(context: Context) -> RingPreviewView { RingPreviewView(settings: settings) }
    func updateNSView(_ view: RingPreviewView, context: Context) { view.apply(settings) }
}

final class RingPreviewView: NSView {
    private let graphics: RingGraphics
    private var centre: CGPoint?
    /// While nobody is pointing at it the ring presses by itself now and then (left, then right), so the click settings can be seen without a mouse.
    private var demoTimer: Timer?
    private var demoRight = false
    private var hovering = false

    init(settings: RingSettings) {
        var shown = settings; shown.alwaysOn = true
        graphics = RingGraphics(settings: shown)
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = CGColor(gray: 0.13, alpha: 1)
        layer?.addSublayer(graphics.root)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil))
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            demoTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: true) { [weak self] _ in self?.demoPress() }
        }
    }

    deinit { demoTimer?.invalidate() }

    private func demoPress() {
        guard !hovering, window != nil else { return }
        let right = demoRight
        demoRight.toggle()
        graphics.setButtons(left: !right, right: right)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, !self.hovering else { return }
            self.graphics.setButtons(left: false, right: false)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    func apply(_ settings: RingSettings) {
        var shown = settings; shown.alwaysOn = true
        graphics.apply(shown)
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        graphics.setCenter(centre ?? CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private func follow(_ event: NSEvent) {
        centre = convert(event.locationInWindow, from: nil)
        graphics.setCenter(centre!)
    }

    override func mouseMoved(with event: NSEvent) { follow(event) }
    override func mouseDragged(with event: NSEvent) { follow(event) }
    override func rightMouseDragged(with event: NSEvent) { follow(event) }
    override func mouseEntered(with event: NSEvent) { hovering = true; graphics.setButtons(left: false, right: false); follow(event) }
    override func mouseExited(with event: NSEvent) { hovering = false; centre = nil; needsLayout = true; graphics.setButtons(left: false, right: false) }
    override func mouseDown(with event: NSEvent) { follow(event); graphics.setButtons(left: true, right: NSEvent.pressedMouseButtons & 2 != 0) }
    override func mouseUp(with event: NSEvent) { graphics.setButtons(left: false, right: NSEvent.pressedMouseButtons & 2 != 0) }
    override func rightMouseDown(with event: NSEvent) { follow(event); graphics.setButtons(left: NSEvent.pressedMouseButtons & 1 != 0, right: true) }
    override func rightMouseUp(with event: NSEvent) { graphics.setButtons(left: NSEvent.pressedMouseButtons & 1 != 0, right: false) }
}
