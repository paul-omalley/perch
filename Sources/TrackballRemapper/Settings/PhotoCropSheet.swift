import AppKit
import RemapperCore
import SwiftUI

/// Drag a box around the mouse; only that part is kept.
struct PhotoCropSheet: View {
    let data: Data
    /// The cropped PNG, or nil if cancelled.
    let done: (Data?) -> Void

    @State private var selection: CGRect?          // in the displayed image's own coordinates (0...1)
    @State private var dragStart: CGPoint?

    private var image: NSImage? { NSImage(data: data) }

    var body: some View {
        VStack(spacing: 12) {
            Text("Only that part is kept. Drag again to redo it.").perchFont(.caption).foregroundStyle(.perchSecondary)
            if let image {
                GeometryReader { geo in
                    let fit = fitted(image.size, in: geo.size)
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: image).resizable().frame(width: fit.width, height: fit.height)
                        if let selection {
                            let r = CGRect(x: selection.minX * fit.width, y: selection.minY * fit.height,
                                           width: selection.width * fit.width, height: selection.height * fit.height)
                            Rectangle().fill(.black.opacity(0.45)).frame(width: fit.width, height: fit.height)
                                .reverseMask { Rectangle().frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY) }
                            Rectangle().strokeBorder(Color.material(PerchRoles.accent), lineWidth: 2)
                                .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                        }
                    }
                    .frame(width: fit.width, height: fit.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4)
                        .onChanged { v in
                            let a = clamp(CGPoint(x: v.startLocation.x / fit.width, y: v.startLocation.y / fit.height))
                            let b = clamp(CGPoint(x: v.location.x / fit.width, y: v.location.y / fit.height))
                            selection = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                        })
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .frame(minHeight: 340)
            }
            HStack {
                MaterialButton(title: "Cancel", style: .text) { done(nil) }
                Spacer()
                MaterialButton(title: "Use Whole Photo", style: .tonal) { done(data) }
                MaterialButton(title: "Use This Crop", style: .filled) { done(cropped()) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection.map { $0.width < 0.03 || $0.height < 0.03 } ?? true)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
        .frame(width: 520, height: 470)       // the sheet around it adds the 64 point title row
    }

    private func clamp(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1)) }

    private func fitted(_ size: CGSize, in box: CGSize) -> CGSize {
        let s = min(box.width / size.width, box.height / size.height, 1.5)
        return CGSize(width: size.width * s, height: size.height * s)
    }

    private func cropped() -> Data? {
        guard let selection, let cg = PhotoPrep.cgImage(data) else { return data }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let rect = CGRect(x: selection.minX * w, y: selection.minY * h, width: selection.width * w, height: selection.height * h).integral
        guard let piece = cg.cropping(to: rect) else { return data }
        return PhotoPrep.png(piece)
    }
}

private extension View {
    /// Cuts the shape out of this view (everything else stays).
    func reverseMask<M: View>(@ViewBuilder _ mask: () -> M) -> some View {
        self.mask {
            Rectangle().overlay(alignment: .topLeading) { mask().blendMode(.destinationOut) }.compositingGroup()
        }
    }
}
