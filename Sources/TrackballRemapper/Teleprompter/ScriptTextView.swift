import AppKit
import RemapperCore

/// The script itself: the blocks laid out once with TextKit, then drawn scrolled so the reading position sits on the read-along line, a third of
/// the way down. Only the visible lines are drawn each frame, so a 10,000 word script scrolls as smoothly as a short one. Headings are drawn as
/// dividers, directions dimmed, and the whole text can be flipped for a mirror. It takes no events: the window's view handles the mouse and keys.
final class ScriptTextView: NSView {
    struct Style: Equatable {
        var fontSize: Double = 56
        var lineSpacing: Double = 1.4
        var sideMargin: Double = 40
        var text = TeleprompterSettings.defaultTextColor
        var mirror = false
        var guideBand = true

        init() {}
        init(_ s: TeleprompterSettings) {
            fontSize = s.fontSize; lineSpacing = s.lineSpacing; sideMargin = s.sideMargin
            text = s.textColor; mirror = s.mirror; guideBand = s.guideBand
        }

        /// The parts that change the layout (the rest only change how it is drawn).
        var layoutKey: [Double] { [fontSize, lineSpacing, sideMargin, text.r, text.g, text.b] }
    }

    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    /// The cue badges: where each is in the text, and its colour.
    private var badges: [(range: NSRange, colour: NSColor)] = []
    private let container = NSTextContainer()
    private var blocks: [ScriptBlock] = []
    private var style = Style()
    /// The character offset of each spoken word, and of each heading, in the laid-out text.
    private var wordStarts: [Int] = []
    private var headingStarts: [Int] = []
    private var headingTops: [CGFloat] = []
    private var laidOutWidth: CGFloat = -1

    /// Where each spoken word's line is, for the scroll maths.
    private(set) var map = ScrollLineMap.empty

    /// The reading position (a fractional spoken-word index).
    var position: Double = 0 { didSet { if position != oldValue { needsDisplay = true } } }

    var lineHeight: CGFloat { CGFloat(style.fontSize * style.lineSpacing) }
    var readLineY: CGFloat { (bounds.height / 3).rounded() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Content

    func setBlocks(_ new: [ScriptBlock]) {
        blocks = new
        rebuildText()
    }

    func setStyle(_ new: Style) {
        guard new != style else { return }
        let relayout = new.layoutKey != style.layoutKey
        style = new
        if relayout { rebuildText() } else { needsDisplay = true }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        // Only a width change lays the text out again; any change redraws, because the read-along line (a third of the height) moves
        // with the height and the layer would otherwise be stretched from its old contents.
        if textWidth != laidOutWidth { layout(width: textWidth) } else { needsDisplay = true }
    }

    private var textWidth: CGFloat { max(bounds.width - 2 * CGFloat(style.sideMargin), 60).rounded() }

    private func rebuildText() {
        let fs = CGFloat(style.fontSize)
        let colour = NSColor(srgbRed: style.text.r, green: style.text.g, blue: style.text.b, alpha: 1)
        func paragraph(lineHeight: CGFloat, before: CGFloat, after: CGFloat) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = lineHeight; p.maximumLineHeight = lineHeight
            p.paragraphSpacingBefore = before; p.paragraphSpacing = after
            p.lineBreakMode = .byWordWrapping
            return p
        }
        let spokenAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fs, weight: .medium), .foregroundColor: colour,
            .paragraphStyle: paragraph(lineHeight: lineHeight, before: 0, after: fs * 0.45),
        ]
        let headingSize = max(fs * 0.45, 13)
        let headingAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: headingSize, weight: .semibold), .foregroundColor: colour.withAlphaComponent(0.55),
            .paragraphStyle: paragraph(lineHeight: headingSize * 1.5, before: fs * 0.7, after: fs * 0.25), .kern: 0.6,
        ]
        let directionSize = max(fs * 0.6, 12)
        let italic = NSFontManager.shared.convert(NSFont.systemFont(ofSize: directionSize), toHaveTrait: .italicFontMask)
        let directionAttrs: [NSAttributedString.Key: Any] = [
            .font: italic, .foregroundColor: colour.withAlphaComponent(0.42),
            .paragraphStyle: paragraph(lineHeight: directionSize * 1.4, before: 0, after: fs * 0.35),
        ]

        let out = NSMutableAttributedString()
        var length = 0
        var words: [Int] = []
        var headings: [Int] = []
        badges = []
        func append(_ text: String, _ attrs: [NSAttributedString.Key: Any]) {
            if length > 0 { out.append(NSAttributedString(string: "\n", attributes: attrs)); length += 1 }
            out.append(NSAttributedString(string: text, attributes: attrs))
            length += (text as NSString).length
        }
        for block in blocks {
            switch block {
            case .heading(_, let text):
                headings.append(length + (length > 0 ? 1 : 0))
                append(text.uppercased(), headingAttrs)
            case .direction(let text):
                if let cue = CueKind.of(text) {
                    let colour: NSColor = cue == .pause ? .systemOrange : cue == .demo ? .systemPurple : .systemBlue
                    if length > 0 { out.append(NSAttributedString(string: "\n", attributes: directionAttrs)); length += 1 }
                    let label = "\u{2007}\(text.uppercased())\u{2007}"
                    var badge = directionAttrs
                    badge[.font] = NSFont.systemFont(ofSize: directionSize, weight: .bold)
                    badge[.foregroundColor] = NSColor.black
                    out.append(NSAttributedString(string: label, attributes: badge))
                    badges.append((NSRange(location: length, length: (label as NSString).length), colour))
                    length += (label as NSString).length
                } else {
                    append("[\(text)]", directionAttrs)
                }
            case .spoken(let text):
                // The words are joined with single spaces, so word i here is word i of `ScriptStats.spokenWords`.
                let parts = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                guard !parts.isEmpty else { continue }
                var at = length + (length > 0 ? 1 : 0)
                for w in parts { words.append(at); at += (w as NSString).length + 1 }
                append(parts.joined(separator: " "), spokenAttrs)
            }
        }
        storage.setAttributedString(out)
        wordStarts = words
        headingStarts = headings
        laidOutWidth = -1
        layout(width: textWidth)
    }

    private func layout(width: CGFloat) {
        // Not sized yet: wait for the first real width rather than laying a long script out in a 60 point column.
        guard bounds.width > 0 else { laidOutWidth = -1; map = .empty; headingTops = []; return }
        laidOutWidth = width
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: container)

        // Every line fragment once, in order, then each word and heading matched to its line with one walk.
        var lines: [(chars: NSRange, rect: CGRect)] = []
        let all = layoutManager.glyphRange(for: container)
        layoutManager.enumerateLineFragments(forGlyphRange: all) { rect, _, _, glyphs, _ in
            lines.append((self.layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil), rect))
        }
        func walk(_ starts: [Int], _ value: (CGRect) -> CGFloat) -> [CGFloat] {
            var out: [CGFloat] = []
            out.reserveCapacity(starts.count)
            var li = 0
            for s in starts {
                while li + 1 < lines.count, s >= NSMaxRange(lines[li].chars) { li += 1 }
                if lines.isEmpty { break }
                out.append(value(lines[li].rect))
            }
            return out
        }
        let ys = walk(wordStarts) { $0.midY }.map(Double.init)
        headingTops = walk(headingStarts) { $0.minY }
        let lastLine = ys.last ?? 0
        map = ScrollLineMap(wordYs: ys, endY: lastLine + Double(lineHeight))
        needsDisplay = true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard !map.lines.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let colour = NSColor(srgbRed: style.text.r, green: style.text.g, blue: style.text.b, alpha: 1)
        let offset = CGFloat(map.y(at: position)) - readLineY
        if style.guideBand {
            colour.withAlphaComponent(0.1).setFill()
            CGRect(x: 0, y: readLineY - lineHeight / 2, width: bounds.width, height: lineHeight).fill()
        }
        ctx.saveGState()
        if style.mirror {
            ctx.translateBy(x: bounds.width, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        let origin = CGPoint(x: CGFloat(style.sideMargin), y: -offset)
        let visible = CGRect(x: 0, y: offset, width: container.size.width, height: bounds.height)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
        for badge in badges {
            let range = layoutManager.glyphRange(forCharacterRange: badge.range, actualCharacterRange: nil)
            guard NSIntersectionRange(range, glyphs).length > 0 else { continue }
            layoutManager.enumerateEnclosingRects(forGlyphRange: range, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let pill = rect.offsetBy(dx: origin.x, dy: origin.y)
                badge.colour.setFill()
                NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
            }
        }
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)
        colour.withAlphaComponent(0.25).setFill()
        for top in headingTops where top >= offset - 20 && top <= offset + bounds.height + 20 {
            CGRect(x: origin.x, y: top - offset - 6, width: min(container.size.width, 120), height: 1).fill()
        }
        ctx.restoreGState()
    }

    // MARK: Moving by lines

    /// The position `lines` lines (fractional, negative for up) away from the current one.
    func position(movedBy lines: CGFloat) -> Double {
        map.position(atY: map.y(at: position) + Double(lines * lineHeight))
    }

    /// The position after the content is dragged by `points` (positive pulls the text down, towards the start).
    func position(scrolledBy points: CGFloat) -> Double {
        map.position(atY: map.y(at: position) - Double(points))
    }
}
