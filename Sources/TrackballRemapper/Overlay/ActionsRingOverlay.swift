import AppKit
import RemapperCore
import SwiftUI

/// The Actions Ring on screen: a click-through window at the ring's centre that draws the disc, the bubbles and the highlight (ActionsRingView).
/// The engine says what the ring is now (`update`) at pointer-move rate; the picture is only touched when the slots, the place or the highlight
/// change. It never takes focus or activates Perch, and `update(nil)` (the ring closing by any path: release, cancel, reset, a display change, quit)
/// takes the window off the screen at once. No timer runs, open or closed.
@MainActor
final class ActionsRingOverlay {
    /// The words for a slot (see `ActionsRingSlotWords`). Set by the app, which knows the macros a slot may name.
    var words: (ActionSpec) -> String = { action in ActionsRingSlotWords.words(for: action) { $0.summary(macros: []) } }

    private var window: OverlayWindow?
    private let model = ActionsRingModel()
    private var shownSpec: ActionsRingSpec?
    private var shownCentre: CGPoint?

    func update(_ session: ActionsRingSession?) {
        guard let session else { hide(); return }
        if window == nil || shownSpec != session.spec || shownCentre != session.centre {
            show(session)
        }
        guard model.highlighted != session.highlighted else { return }
        model.highlighted = session.highlighted
        announce(session)
    }

    func hide() {
        guard let window else { return }
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        self.window = nil
        shownSpec = nil
        shownCentre = nil
        model.highlighted = nil
    }

    private func show(_ session: ActionsRingSession) {
        let geometry = session.geometry
        let side = ActionsRingView.side(geometry)
        model.set(words: session.spec.slots.map(words), geometry: geometry)
        model.highlighted = session.highlighted
        let frame = CGRect(x: session.centre.x - side / 2, y: session.centre.y - side / 2, width: side, height: side)
        let fresh = window == nil
        if fresh {
            let screen = OverlaySession.screen(containing: session.centre) ?? NSScreen.main ?? NSScreen.screens[0]
            let w = OverlayWindow(screen: screen)
            let host = NSHostingView(rootView: ActionsRingView(model: model).perchWindowRoot(fillsSurface: false))
            host.sizingOptions = []
            w.contentView = host
            window = w
        }
        window?.setFrame(frame, display: true)
        shownSpec = session.spec
        shownCentre = session.centre
        guard fresh, let window else { return }
        window.orderFrontRegardless()
        // It fades in; with Reduce Motion it is simply there. It never scales or springs on the way in.
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.alphaValue = 1
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.1
                window.animator().alphaValue = 1
            }
        }
    }

    /// A slot change is spoken without moving focus: VoiceOver reads the slot's words.
    private func announce(_ session: ActionsRingSession) {
        guard let slot = session.highlighted, model.words.indices.contains(slot) else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: model.words[slot], .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

/// What the ring view draws: each slot's words, the ring's geometry and the highlighted slot. Published only when one of them changes.
@MainActor
final class ActionsRingModel: ObservableObject {
    @Published private(set) var words: [String] = []
    @Published private(set) var geometry = ActionsRingGeometry(slotCount: 0)
    @Published var highlighted: Int?

    init(words: [String] = [], highlighted: Int? = nil) {
        set(words: words, geometry: ActionsRingGeometry(slotCount: words.count))
        self.highlighted = highlighted
    }

    func set(words: [String], geometry: ActionsRingGeometry) {
        if self.words != words { self.words = words }
        if self.geometry != geometry { self.geometry = geometry }
    }
}

/// The ring itself, in a square `side(_:)` points across with the ring's centre in its middle: the translucent disc, the faint circle the bubbles sit
/// on, a bubble per slot with its words, the highlighted bubble on the primary container with a primary outline, a short primary line from the
/// centre towards it, and the centre dot. Colours are roles only (ActionsRingMaterial), checked in ActionsRingMaterialTests.
struct ActionsRingView: View {
    @ObservedObject var model: ActionsRingModel
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    /// Room for the disc and a highlighted bubble's outline.
    static func side(_ geometry: ActionsRingGeometry) -> CGFloat {
        CGFloat(ActionsRingMaterial.discRadius(geometry) * 2 + 4)
    }

    private var diameter: CGFloat { CGFloat(ActionsRingMaterial.bubbleDiameter) }

    var body: some View {
        let g = model.geometry
        let side = Self.side(g)
        let c = CGPoint(x: side / 2, y: side / 2)
        ZStack {
            Circle()
                .fill(.material(ActionsRingMaterial.scrim).opacity(ActionsRingMaterial.scrimOpacity))
                .frame(width: CGFloat(ActionsRingMaterial.discRadius(g) * 2), height: CGFloat(ActionsRingMaterial.discRadius(g) * 2))
                .position(c)
            Circle()
                .stroke(.material(ActionsRingMaterial.ring), lineWidth: 1.5)
                .frame(width: CGFloat(g.radius * 2), height: CGFloat(g.radius * 2))
                .position(c)
            if let h = model.highlighted, h < g.slotCount {
                pointer(towards: g.bubbleCentre(h), from: c, radius: CGFloat(g.radius))
            }
            Circle()
                .fill(.material(ActionsRingMaterial.centreDot))
                .frame(width: CGFloat(ActionsRingMaterial.centreDotDiameter), height: CGFloat(ActionsRingMaterial.centreDotDiameter))
                .position(c)
            ForEach(Array(model.words.enumerated()), id: \.offset) { slot, words in
                let offset = g.bubbleCentre(slot)
                // AppKit's y points up, SwiftUI's down.
                bubble(words, highlighted: model.highlighted == slot)
                    .position(x: c.x + offset.x, y: c.y - offset.y)
            }
        }
        .frame(width: side, height: side)
        .perchAnimation(value: model.highlighted)
        .accessibilityHidden(true)      // spoken by announcement (ActionsRingOverlay), never focused
    }

    /// A short line from just outside the centre dot towards the highlighted bubble, so the choice reads as a direction as well as a colour.
    private func pointer(towards offset: CGPoint, from c: CGPoint, radius: CGFloat) -> some View {
        let length = hypot(offset.x, offset.y)
        let ux = length > 0 ? offset.x / length : 0, uy = length > 0 ? offset.y / length : 0
        let start = CGFloat(ActionsRingMaterial.centreDotDiameter / 2 + 4)
        let end = radius - diameter / 2 - 8
        return Path { p in
            p.move(to: CGPoint(x: c.x + ux * start, y: c.y - uy * start))
            p.addLine(to: CGPoint(x: c.x + ux * end, y: c.y - uy * end))
        }
        .stroke(.material(ActionsRingMaterial.highlightMark), style: StrokeStyle(lineWidth: CGFloat(ActionsRingMaterial.highlightOutlineWidth), lineCap: .round))
    }

    private func bubble(_ words: String, highlighted: Bool) -> some View {
        let roles = ActionsRingMaterial.bubble(highlighted: highlighted)
        return ZStack {
            Circle().fill(.material(roles.container))
            Text(words)
                .font(interfaceFont.face.font(size: CGFloat(ActionsRingMaterial.labelSize), weight: 600))
                .foregroundStyle(.material(roles.content))
                .multilineTextAlignment(.center)
                .lineLimit(ActionsRingMaterial.labelLines)
                .truncationMode(.tail)
                .frame(width: diameter - 12)
            if highlighted {
                Circle()
                    .strokeBorder(.material(ActionsRingMaterial.highlightMark), lineWidth: CGFloat(ActionsRingMaterial.highlightOutlineWidth))
                    .frame(width: diameter + 8, height: diameter + 8)
            }
        }
        .frame(width: diameter, height: diameter)
        // A little lift on the highlighted bubble; none with Reduce Motion (it changes colour and outline only).
        .scaleEffect(highlighted && !reduceMotion ? 1.06 : 1)
    }
}
