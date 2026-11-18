import AppKit
import RemapperCore
import SwiftUI

/// Loads ELECOM's device images from the app bundle. They are copied there by the build
/// script from the installed Mouse Assistant, for this personal app only.
enum VendorArt {
    /// Where else to look when the bundle has no copy: the repository's `Resources/VendorArt`. Set only by the offscreen pictures and the accessibility
    /// check (`VendorArt.useRepositoryArt()`), because a debug build (`swift build`) has no app bundle, so without it the pictures fell back to the generic
    /// drawing and the pins' places on the real artwork could not be seen. Empty in the app.
    nonisolated(unsafe) static var pictureFolders: [URL] = []

    /// For pictures and checks run from the repository: find the device art in `Resources/VendorArt` beside the working directory.
    static func useRepositoryArt() {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/VendorArt")
        if FileManager.default.fileExists(atPath: folder.path) { pictureFolders = [folder] }
    }

    static func image(named name: String) -> NSImage? {
        if name.hasPrefix("/") { return NSImage(contentsOfFile: name) }
        if name.isEmpty { return nil }
        if let bundled = Bundle.main.url(forResource: name, withExtension: "png").flatMap({ NSImage(contentsOf: $0) }) { return bundled }
        for folder in pictureFolders {
            if let image = NSImage(contentsOf: folder.appendingPathComponent("\(name).png")) { return image }
        }
        return nil
    }

    private static var croppedCache: [String: NSImage] = [:]

    /// The picture cut down to the part worth showing (the vendor images carry a lot of empty margin).
    static func cropped(for layout: DeviceLayout) -> NSImage? {
        // A mouse Perch registered: its own photo, uncropped, if it has one.
        if layout.imageName.isEmpty { return layout.photoPath.flatMap { NSImage(contentsOfFile: $0) } }
        if let cached = croppedCache[layout.imageName] { return cached }
        guard let image = self.image(named: layout.imageName),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let rect = CGRect(x: layout.crop.minX * w, y: layout.crop.minY * h, width: layout.crop.width * w, height: layout.crop.height * h)
        guard let piece = cg.cropping(to: rect.integral) else { return image }
        let result = NSImage(cgImage: piece, size: NSSize(width: piece.width, height: piece.height))
        croppedCache[layout.imageName] = result
        return result
    }
}

/// The mouse with a pin on every control. The artwork is content (it keeps its own look); the pins are Material badges over it.
struct MouseDiagram: View {
    let layout: DeviceLayout
    @ObservedObject var store: SettingsStore
    /// The control chosen in the list. The diagram only reflects it.
    let selected: Trigger
    /// A photo's pins are dragged into place while this is on.
    @State private var arranging = false
    @State private var arrangeInitialised = false
    /// Pin positions (fractions of the picture) while one is being dragged.
    @State private var live: [Trigger: CGPoint] = [:]

    var body: some View {
        GeometryReader { geo in
            if let image = VendorArt.image(named: layout.imageName) {
                artwork(image, in: geo.size)
            } else {
                drawing(in: geo.size)
            }
        }
        .overlay(alignment: .topTrailing) { arrangeControls }
        .onAppear {
            guard !arrangeInitialised else { return }
            arrangeInitialised = true
            arranging = layout.arrangeableKind != nil && !layout.pinsPlaced
        }
    }

    /// For a mouse with a photo of its own: drag the pins onto the right spots, then press Done. Arranging is the stage's one action while it is on,
    /// so Done is filled; Arrange Pins is tonal (a secondary action on a page whose work is in the list).
    @ViewBuilder private var arrangeControls: some View {
        if layout.arrangeableKind != nil {
            VStack(alignment: .trailing, spacing: 6) {
                MaterialButton(title: arranging ? "Done" : "Arrange Pins", systemImage: arranging ? "checkmark" : "hand.draw",
                               style: arranging ? .filled : .tonal) { if arranging { commitPins() }; arranging.toggle() }
                if arranging {
                    Text("Drag each pin onto its button on the photo.")
                        .perchFont(.caption).foregroundStyle(.material(.onSurfaceVariant))
                        .multilineTextAlignment(.trailing).frame(maxWidth: 180)
                }
            }
            .padding(12)
        }
    }

    /// Saves where every pin is now, so the arrangement counts as placed.
    private func commitPins() {
        guard let kind = layout.arrangeableKind else { return }
        var all: [String: [Double]] = [:]
        for c in layout.controls {
            let f = live[c.trigger] ?? c.pinFraction
            all[DeviceTraits.pinKey(kind: "\(c.trigger.kind)", value: c.trigger.value)] = [Double(f.x), Double(f.y)]
        }
        store.update(kind) { $0.pins = all }
        live = [:]
    }

    // MARK: ELECOM artwork

    private func artwork(_ image: NSImage, in available: CGSize) -> some View {
        let crop = layout.crop
        let imgW = image.size.width, imgH = image.size.height
        let scale = min(available.width / (crop.width * imgW), available.height / (crop.height * imgH))
        let frameW = crop.width * imgW * scale, frameH = crop.height * imgH * scale

        return ZStack(alignment: .topLeading) {
            Image(nsImage: image)
                .resizable()
                .frame(width: imgW * scale, height: imgH * scale)
                .offset(x: -crop.minX * imgW * scale, y: -crop.minY * imgH * scale)
                .frame(width: frameW, height: frameH, alignment: .topLeading)
                .clipped()
                .materialElevation(12)     // the artwork stands on the stage
                // The picture is drawn larger than its cropped frame, and clipping does not
                // clip hit testing, so left alone it sat over the menus above it and took their clicks.
                .allowsHitTesting(false)

            pins(place: { f in
                CGPoint(x: (f.x - crop.minX) / crop.width * frameW,
                        y: (f.y - crop.minY) / crop.height * frameH)
            }, drawn: { _ in nil }, unplace: { p in
                CGPoint(x: min(max(crop.minX + p.x / frameW * crop.width, 0), 1),
                        y: min(max(crop.minY + p.y / frameH * crop.height, 0), 1))
            })
        }
        .frame(width: frameW, height: frameH)
        .coordinateSpace(name: "mouse-art")
        .position(x: available.width / 2, y: available.height / 2)
    }

    // MARK: Fallback drawing (if the artwork is not in the bundle)

    private func drawing(in available: CGSize) -> some View {
        let symmetric = layout.illustration == .symmetricMouse
        let ratio = symmetric ? 1 / GamingMouseIllustration.aspect : 1.45
        let side = min(available.width, available.height / ratio)
        let w = side, h = side * ratio
        return ZStack(alignment: .topLeading) {
            Group {
                if symmetric { GamingMouseIllustration(label: layout.imageName.isEmpty ? nil : "PRO X2") } else { MouseIllustration() }
            }
            .frame(width: w, height: h).allowsHitTesting(false)
            pins(place: { f in CGPoint(x: f.x * w, y: f.y * h) }, drawn: { $0.drawnPosition }, unplace: nil)
        }
        .frame(width: w, height: h)
        .position(x: available.width / 2, y: available.height / 2)
    }

    // MARK: Pins

    /// `place` turns a fraction of the picture into a point in the frame. `drawn` gives a
    /// control's position in the fallback drawing, or nil to use the artwork's positions.
    private func pins(place: @escaping (CGPoint) -> CGPoint,
                      drawn: @escaping (ControlSpec) -> CGPoint?,
                      unplace: ((CGPoint) -> CGPoint)?) -> some View {
        func target(_ c: ControlSpec) -> CGPoint { place(drawn(c) ?? c.artFraction) }
        func pin(_ c: ControlSpec) -> CGPoint {
            if let f = live[c.trigger] { return place(f) }
            return drawn(c).map(place) ?? place(c.pinFraction)
        }

        return ZStack(alignment: .topLeading) {
            // Lines from called-out pins to the real spots, under the pins.
            ForEach(layout.controls.filter { $0.showsPin && $0.isCalledOut }) { c in
                Path { path in
                    path.move(to: pin(c))
                    path.addLine(to: target(c))
                }
                .stroke(.material(DeviceMaterialMetrics.pinRing), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Path { path in
                    path.move(to: pin(c))
                    path.addLine(to: target(c))
                }
                .stroke(.material(DeviceMaterialMetrics.calloutLine), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                Circle()
                    .fill(.material(DeviceMaterialMetrics.calloutLine))
                    .overlay { Circle().strokeBorder(.material(DeviceMaterialMetrics.pinRing), lineWidth: 1.5) }
                    .frame(width: 7, height: 7)
                    .position(target(c))
            }
            .allowsHitTesting(false)

            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(layout.controls.filter(\.showsPin)) { c in
                      ZStack(alignment: .topLeading) {
                        PinView(control: c,
                                size: c.isWheel ? layout.wheelPin : layout.buttonPin,
                                isSelected: selected == c.trigger,
                                isCustom: store.config.isCustomised(c.trigger, in: store.scope),
                                summary: store.config.row(for: c.trigger, in: store.scope).summary(macros: store.config.macroList))
                        .position(pin(c))
                        dragHandle(c, pin: pin(c), unplace: unplace)
                      }
                    }
                }
            }
        }
    }
}

extension MouseDiagram {
    /// While arranging, a pin follows the pointer; the drag lands where it is let go.
    @ViewBuilder fileprivate func dragHandle(_ c: ControlSpec, pin: CGPoint, unplace: ((CGPoint) -> CGPoint)?) -> some View {
        if arranging, let unplace {
            let size = (c.isWheel ? layout.wheelPin : layout.buttonPin) + 8
            Circle().fill(Color.white.opacity(0.001))
                .frame(width: size, height: size)
                .position(pin)
                .gesture(DragGesture(coordinateSpace: .named("mouse-art"))
                    .onChanged { live[c.trigger] = unplace($0.location) }
                    .onEnded { live[c.trigger] = unplace($0.location) })
        }
    }
}

/// A marker on the picture. It only shows state: the list beside the picture is where a
/// control is chosen, and the pin for the chosen one lights up. Pins take no clicks, so they
/// can never get in the way of the controls around them.
///
/// Material (Task 13): a solid badge in the control's tone (standard, changed, or the chosen one in primary and a little larger), ringed in the surface
/// colour so it stands off a dark or a light photo, with a soft shadow. (They were Liquid Glass, which Material has no place for.)
private struct PinView: View {
    let control: ControlSpec
    let size: CGFloat
    let isSelected: Bool
    let isCustom: Bool     // has something other than its default
    let summary: String

    @MaterialReduceMotion private var reduceMotion

    private var tone: ControlBadgeTone { isSelected ? .selected : (isCustom ? .changed : .standard) }

    var body: some View {
        glyph
            .font(.system(size: size * 0.43, weight: .semibold))
            .foregroundStyle(.material(tone.content))
            .frame(width: size, height: size)
            .background(Circle().fill(.material(tone.container)))
            .overlay { Circle().strokeBorder(.material(DeviceMaterialMetrics.pinRing), lineWidth: DeviceMaterialMetrics.pinRingWidth) }
            .materialElevation(isSelected ? 6 : 1)
            .scaleEffect(isSelected ? DeviceMaterialMetrics.selectedPinScale : 1)
            .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: isSelected)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(control.name)
            .accessibilityValue(summary)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var glyph: some View {
        if let label = control.label { Text(label) }
        else if let symbol = control.symbol { Image(systemName: symbol) }
    }
}
