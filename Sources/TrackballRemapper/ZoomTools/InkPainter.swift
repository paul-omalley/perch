import AppKit
import RemapperCore

/// Paints the drawing model: strokes, shapes and text. The context is expected to be in the overlay's own coordinates (top left origin, y down),
/// the same as the model's points, so the screen, the saved picture and the clipboard all come from one routine.
enum InkPainter {
    static func paint(items: [DrawItem], inProgress: Stroke?, pendingText: TextNote?, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for item in items {
            switch item {
            case .stroke(let s): paint(s, in: ctx)
            case .text(let t): paint(t, caret: false, in: ctx)
            }
        }
        if let s = inProgress { paint(s, in: ctx) }
        if let t = pendingText { paint(t, caret: true, in: ctx) }
        ctx.restoreGState()
    }

    static func cgColour(_ c: RGBA) -> CGColor { CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a) }

    static func paint(_ s: Stroke, in ctx: CGContext) {
        guard let first = s.points.first else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let colour = cgColour(s.colour)
        ctx.setStrokeColor(colour); ctx.setFillColor(colour)
        ctx.setLineWidth(CGFloat(s.width))
        ctx.setLineCap(s.isHighlighter ? .square : .round); ctx.setLineJoin(.round)
        switch s.kind {
        case .freehand:
            if s.points.count == 1 {
                let r = CGFloat(s.width) / 2
                ctx.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
                return
            }
            ctx.addPath(smoothPath(s.points)); ctx.strokePath()
        case .line:
            guard let last = s.points.last else { return }
            ctx.move(to: first); ctx.addLine(to: last); ctx.strokePath()
        case .rectangle:
            guard let last = s.points.last else { return }
            ctx.stroke(ShapeGeometry.rect(from: first, to: last))
        case .ellipse:
            guard let last = s.points.last else { return }
            ctx.strokeEllipse(in: ShapeGeometry.rect(from: first, to: last))
        case .arrow:
            guard let last = s.points.last else { return }
            let head = ShapeGeometry.arrowHead(tail: first, tip: last, width: s.width)
            ctx.move(to: first); ctx.addLine(to: last)
            ctx.move(to: head.left); ctx.addLine(to: last); ctx.addLine(to: head.right)
            ctx.strokePath()
        }
    }

    /// A freehand path through the points, rounded off by curving between their midpoints.
    static func smoothPath(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count < 3 { for p in pts.dropFirst() { path.addLine(to: p) }; return path }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: pts[i])
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }

    static func font(size: Double) -> NSFont { NSFont.systemFont(ofSize: CGFloat(size), weight: .semibold) }

    static func paint(_ t: TextNote, caret: Bool, in ctx: CGContext) {
        let colour = NSColor(srgbRed: t.colour.r, green: t.colour.g, blue: t.colour.b, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [.font: font(size: t.size), .foregroundColor: colour]
        let string = NSAttributedString(string: t.text, attributes: attributes)
        let size = string.size()
        ctx.saveGState()
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        if !t.text.isEmpty { string.draw(at: t.origin) }
        if caret {
            let height = max(font(size: t.size).ascender - font(size: t.size).descender, CGFloat(t.size))
            let x = t.origin.x + size.width + 1
            ctx.setFillColor(colour.cgColor)
            ctx.fill(CGRect(x: x, y: t.origin.y, width: max(2, CGFloat(t.size) / 16), height: height))
        }
        NSGraphicsContext.current = previous
        ctx.restoreGState()
    }
}
