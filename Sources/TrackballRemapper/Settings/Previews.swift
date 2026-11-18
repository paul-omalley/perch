import AppKit
import RemapperCore
import SwiftUI

// Live previews: the real thing drawn small, changing as the settings change, so a person does not have to press Try and then look at the
// screen. The ring uses the real `RingGraphics` and the key caps the real `KeyCapsView` (see CursorPage and KeystrokesPage); these are the ones
// that had no preview: Find my pointer, Mirror and the Draw pen. None of them needs a permission or a camera.

// MARK: - A mock screen

/// A small desktop to put things on: a soft wallpaper and two sample windows, so a dim or a ring reads against something.
private struct MockDesktop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.22, green: 0.36, blue: 0.62), Color(red: 0.44, green: 0.30, blue: 0.62)], startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { g in
                sampleWindow(width: g.size.width * 0.46, height: g.size.height * 0.62)
                    .position(x: g.size.width * 0.30, y: g.size.height * 0.46)
                sampleWindow(width: g.size.width * 0.40, height: g.size.height * 0.5)
                    .position(x: g.size.width * 0.70, y: g.size.height * 0.56)
            }
        }
    }

    private func sampleWindow(width: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(.white.opacity(0.55)).frame(width: 4, height: 4) } }
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5).fill(.black.opacity(0.14)).frame(width: width * (i == 3 ? 0.5 : 0.82), height: 3)
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(Color.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// The frame every preview sits in: a caption, and the picture in a rounded, clipped box (Material: the large corner, the outline variant, the supporting
/// colour for the caption).
private struct PreviewFrame<Content: View>: View {
    let caption: String
    @ViewBuilder var content: Content
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialCorner.large.radius(forHeight: 120), style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            content
                .clipShape(shape)
                .overlay(shape.strokeBorder(material.color(.outlineVariant), lineWidth: 1))
            Text(caption).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Find my pointer

/// What the double-tap shows: the screen dims except a circle around the pointer. The circle is drawn at the size it will be on a screen about
/// 900 points tall, so "Circle size" and "How dark" can be judged as they are moved.
struct FindMyPointerPreview: View {
    let radius: Double
    let dim: Double
    static let referenceScreenHeight = 900.0

    var body: some View {
        PreviewFrame(caption: "A sample screen. Tap the key twice and the real one looks like this, with the circle on the pointer.") {
            MockDesktop()
                .frame(height: 150)
                .overlay {
                    GeometryReader { g in
                        let scale = g.size.height / Self.referenceScreenHeight
                        let r = CGFloat(radius) * scale
                        let centre = CGPoint(x: g.size.width * 0.58, y: g.size.height * 0.5)
                        Canvas { context, size in
                            var path = Path(CGRect(origin: .zero, size: size))
                            path.addEllipse(in: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
                            context.fill(path, with: .color(.black.opacity(dim)), style: FillStyle(eoFill: true))
                            context.stroke(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)),
                                           with: .color(.white.opacity(0.35)), lineWidth: 0.75)
                        }
                        Image(systemName: "cursorarrow").font(.system(size: 17, weight: .regular)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 1.5)
                            .position(x: centre.x + 5, y: centre.y + 7)
                    }
                }
        }
    }
}

// MARK: - Mirror

/// A path for one of the ring shapes, stretched to fill a rectangle (so the Ellipse follows the proportions).
struct RingShapeOutline: Shape {
    let shape: RingShape
    func path(in rect: CGRect) -> Path {
        let unit = RingGraphics.path(shape, radius: 1)
        let t = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: rect.width / 2, y: rect.height / 2)
        return Path(unit.copy(using: [t]) ?? unit)
    }
}

/// The Mirror's window with a sample picture in it: the shape, proportions, border, shadow, opacity, flip, and the brightness, contrast and
/// colour, all as they are set. The picture is a drawing (a person and a lamp on the right, so a flip can be seen), not a camera.
struct MirrorPreview: View {
    let settings: MirrorSettings
    /// False when a dock draws the frame and the caption around it (the Material dock on the Mirror page).
    var framed = true
    @Environment(\.material) private var material

    private var s: MirrorSettings { settings.clamped }
    /// 100 to 600 points of window shown as 84 to 160 points here (and never taller than the box), so the size can be felt without the preview taking over the page.
    private var displayWidth: CGFloat {
        let wanted = CGFloat(84 + (s.size - 100) / 500 * 76)
        return min(wanted, 104 * CGFloat(s.aspect.ratio))
    }
    private var displayHeight: CGFloat { displayWidth / CGFloat(s.aspect.ratio) }
    private var scale: CGFloat { displayWidth / CGFloat(s.size) }

    var body: some View {
        let outline = RingShapeOutline(shape: s.shape)
        if framed {
            PreviewFrame(caption: "A sample picture, not your camera. It changes as you move the controls.") { canvas(outline) }
                .perchAnimation(PerchMotion.state, value: s.shape)
        } else {
            canvas(outline).perchAnimation(PerchMotion.state, value: s.shape)
        }
    }

    private func canvas(_ outline: RingShapeOutline) -> some View {
        ZStack {
            material.color(.surfaceContainerHighest)
            ZStack {
                LinearGradient(colors: [Color(red: 0.96, green: 0.80, blue: 0.62), Color(red: 0.72, green: 0.52, blue: 0.46)], startPoint: .top, endPoint: .bottom)
                GeometryReader { g in
                    Image(systemName: "person.fill").font(.system(size: g.size.height * 0.62)).foregroundStyle(Color(red: 0.30, green: 0.22, blue: 0.24))
                        .position(x: g.size.width * 0.44, y: g.size.height * 0.74)
                    Image(systemName: "lamp.desk.fill").font(.system(size: g.size.height * 0.26)).foregroundStyle(Color(red: 1.0, green: 0.92, blue: 0.55))
                        .position(x: g.size.width * 0.86, y: g.size.height * 0.30)
                }
                .scaleEffect(x: s.flipped ? -1 : 1, y: 1)
            }
            .brightness(s.brightness)
            .contrast(s.contrast)
            .saturation(s.saturation)
            .frame(width: displayWidth, height: displayHeight)
            .clipShape(outline)
            .overlay { if s.borderWidth > 0 { outline.stroke(s.borderColor.color, lineWidth: max(1, CGFloat(s.borderWidth) * scale * 1.6)) } }
            .shadow(color: .black.opacity(s.shadow ? 0.45 : 0), radius: s.shadow ? 7 : 0, y: s.shadow ? 3 : 0)
            .opacity(s.opacity)
        }
        .frame(height: 124)
    }
}

// MARK: - The pen

/// A sample of what Draw puts down: a pen stroke and a highlighter stroke, at the real width and the chosen colour and strength.
struct PenPreview: View {
    let colour: RGBA
    let width: Double
    let highlighterOpacity: Double

    var body: some View {
        PreviewFrame(caption: "A sample board. The pen is drawn at its real width; hold Shift with a colour key for the highlighter.") {
            Canvas { context, size in
                let pen = Path { p in
                    p.move(to: CGPoint(x: size.width * 0.07, y: size.height * 0.62))
                    p.addCurve(to: CGPoint(x: size.width * 0.52, y: size.height * 0.45),
                               control1: CGPoint(x: size.width * 0.17, y: size.height * 0.10), control2: CGPoint(x: size.width * 0.30, y: size.height * 0.95))
                    p.addCurve(to: CGPoint(x: size.width * 0.93, y: size.height * 0.34),
                               control1: CGPoint(x: size.width * 0.66, y: size.height * 0.05), control2: CGPoint(x: size.width * 0.80, y: size.height * 0.70))
                }
                let marker = Path { p in
                    p.move(to: CGPoint(x: size.width * 0.12, y: size.height * 0.84))
                    p.addLine(to: CGPoint(x: size.width * 0.84, y: size.height * 0.84))
                }
                let c = Color(red: colour.r, green: colour.g, blue: colour.b)
                context.stroke(marker, with: .color(c.opacity(highlighterOpacity)),
                               style: StrokeStyle(lineWidth: CGFloat(width * DrawingBoard.highlighterWidthFactor), lineCap: .butt))
                context.stroke(pen, with: .color(c), style: StrokeStyle(lineWidth: CGFloat(width), lineCap: .round, lineJoin: .round))
            }
            .frame(height: 110)
            .background(Color(red: 0.10, green: 0.11, blue: 0.12))
        }
    }
}

// MARK: - A preview that stays in view

/// Keeps a preview at the foot of a page while its settings scroll above it, so a slider far down the page can be judged against the picture.
private struct PreviewDock<Dock: View>: ViewModifier {
    let dock: Dock
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            dock
                .padding(.horizontal, 20).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background { Rectangle().fill(reduceTransparency ? Color.perchSolidSurface : Color(nsColor: .windowBackgroundColor)) }
                .overlay(alignment: .top) { Divider() }
        }
    }
}

extension View {
    /// Pins a live preview to the foot of the page.
    func previewDock<Dock: View>(@ViewBuilder _ dock: () -> Dock) -> some View { modifier(PreviewDock(dock: dock())) }
}
