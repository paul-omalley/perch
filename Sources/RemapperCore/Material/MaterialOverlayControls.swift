import CoreGraphics
import Foundation

// The Material 3 Expressive dialog, menu, tooltip, search bar and view, and sheet as numbers and rules: sizes, colours, the keys each one
// answers, where a popup goes on a screen, how type-to-select matches, which way focus is trapped, and which form an inspector takes at a
// given width. The drawing is in Sources/TrackballRemapper/Material/ (MaterialDialog, MaterialMenu, MaterialTooltip, MaterialSearchBar,
// MaterialSheet).
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66), tokens/versions/latest/sass:
//       _md-comp-dialog.scss             container surface-container-high, corner extra large, elevation level 3, headline headline small
//                                        on-surface, supporting text body medium on-surface-variant, actions label large primary, icon
//                                        24 secondary, divider 1 outline;
//       _md-comp-scrim.scss              the scrim: the scrim colour at 0.32;
//       _md-comp-menus.scss and _md-comp-menus-standard.scss  the Expressive menu: container surface-container-low, corner large, elevation
//                                        level 2, items 44 tall with 16 leading and trailing space, 8 above and below, 12 between icon and
//                                        label, icons 20, 2 between items, first and last items medium corners and the inner ones extra
//                                        small, a selected item tertiary-container with on-tertiary-container, label label large
//                                        on-surface, supporting text body small on-surface-variant, hover layer on-surface;
//       _md-comp-outlined-menu-button.scss  the menu's anchor: 40 tall, full shape, 1 outline, label label large primary, trailing icon 18;
//       _md-comp-plain-tooltip.scss      container inverse-surface, text body small inverse-on-surface, corner extra small;
//       _md-comp-search-bar.scss and _md-comp-search-view.scss  the bar: 56 tall, full shape, surface-container-high, elevation level 3,
//                                        16 leading and trailing space, icon 24, 16 between icon and text, input body large on-surface,
//                                        supporting text body large on-surface-variant; the docked view: surface-container-high, corner
//                                        extra large, header 56, divider outline, results 2 below the bar;
//       _md-comp-sheet-side.scss, _md-comp-sheet-bottom.scss, _md-comp-sheet-floating.scss  the sheets: side container surface-container-low
//                                        with the start corners large, bottom surface-container-low with the top corners extra large and a
//                                        32 by 4 drag handle at 0.4 opacity, floating surface-container-low with extra large corners;
//       _md-sys-elevation.scss           levels 0 to 5 are 0, 1, 3, 6, 8 and 12 points.
//   - Compose Material3, github.com/androidx/androidx at androidx-main c623b7e (2026-11-18),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/: AlertDialog.kt (a dialog is 280 to 560 wide, padded 24,
//     16 under its title, 24 under its text, 8 between actions), Menu.kt (a menu item is 112 to 280 wide, the menu 8 from the screen
//     edges) and Tooltip.kt (a plain tooltip is at most 200 wide).
//
// Perch's own calls (each is recorded in the task report): Return activates a dialog's DEFAULT button, which is Confirm unless the dialog is
// destructive, when it is Cancel (Apple's rule that the safe choice is the default; Space still presses a focused Confirm); Escape cancels,
// and in a dialog with no Cancel it presses the one button; type-to-select forgets what was typed after one second; the menu container's
// 4 point padding (so the items' 12 point corners sit concentric in the container's 16); the tooltip's 8 by 4 padding, 4 point gap and half
// second delay; the side sheet's default 360 width and the centred sheet's 640 (Material's docked side sheet is 256); a supporting pane's 360;
// that an inspector is a supporting pane from the expanded width (840) and a side sheet below it (the design spec).
// MaterialContainerTests checks every number and that every text pairing here holds 4.5 : 1 in every scheme.

// MARK: - Elevation and scrim

public enum MaterialElevation {
    /// Material's elevation levels 0 to 5 in points.
    public static let levels: [CGFloat] = [0, 1, 3, 6, 8, 12]
    public static func points(level: Int) -> CGFloat { levels[min(max(level, 0), levels.count - 1)] }
}

public enum MaterialScrimMetrics {
    public static let role: MaterialRole = .scrim
    /// The scrim behind a dialog or sheet.
    public static let opacity = 0.32
}

// MARK: - Keeping focus inside a dialog or sheet

/// Where focus can be in a modal layer: on one of its own elements, or on a guard, an invisible stop at each end that sends focus back in
/// (so Tab and Shift-Tab go round the layer and never reach the page behind it).
public enum MaterialFocusSlot: Hashable, Sendable {
    case startGuard, element(Int), endGuard
}

public enum MaterialFocusTrap {
    /// The element focus should be sent to when it lands on `slot`, or nil when it is already on an element. The end guard sends it to the
    /// first element (Tab went past the last); the start guard to the last (Shift-Tab went before the first), or, when the layer does not know
    /// how many elements it has (a sheet's arbitrary content), to the first.
    public static func redirect(from slot: MaterialFocusSlot, elementCount: Int?) -> Int? {
        switch slot {
        case .element: return nil
        case .endGuard: return 0
        case .startGuard: return max(0, (elementCount ?? 1) - 1)
        }
    }

    /// The element Tab (or Shift-Tab) reaches from `index`, going round, for a layer whose elements are all known.
    public static func next(from index: Int?, count: Int, backward: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let index, (0..<count).contains(index) else { return backward ? count - 1 : 0 }
        return (index + (backward ? -1 : 1) + count) % count
    }
}

// MARK: - Dialog

public enum MaterialDialogButton: Hashable, Sendable { case dismiss, confirm }

public enum MaterialDialogMetrics {
    public static let minWidth: CGFloat = 280
    public static let maxWidth: CGFloat = 560
    public static let padding: CGFloat = 24
    public static let iconSize: CGFloat = 24
    public static let iconBottomSpace: CGFloat = 16
    public static let titleBottomSpace: CGFloat = 16
    public static let bodyBottomSpace: CGFloat = 24
    public static let actionSpace: CGFloat = 8
    public static let corner: MaterialCorner = .extraLarge
    /// Level 3.
    public static let elevation: CGFloat = 6
    public static let titleRole: MaterialTypeRole = .headlineSmall
    public static let messageRole: MaterialTypeRole = .bodyMedium
    public static let actionRole: MaterialTypeRole = .labelLarge

    public static let container: MaterialRole = .surfaceContainerHigh
    public static let title: MaterialRole = .onSurface
    public static let message: MaterialRole = .onSurfaceVariant
    public static let icon: MaterialRole = .secondary
    /// An action's label (Material's primary); a destructive confirm is drawn by `MaterialButton`'s destructive text style instead.
    public static let action: MaterialRole = .primary
    /// The edge a dialog keeps with Increase Contrast, so it stays apart from the scrim and the page.
    public static let strongEdge: MaterialRole = .outline

    /// The width of a dialog in `available` points: as wide as its content wants, between 280 and 560, and no wider than the room.
    public static func width(content: CGFloat, available: CGFloat) -> CGFloat {
        min(max(content, minWidth), maxWidth, max(available - 2 * 24, min(minWidth, available)))
    }

    /// Perch's own: the least height a dialog's message is allowed before it scrolls inside the dialog (13 lines of body medium, 20 points each).
    public static let minMessageHeight: CGFloat = 260
    /// Perch's own: the most height a dialog's message takes before it scrolls: 60 percent of the screen's usable height (never under `minMessageHeight`), so the
    /// title and the buttons stay on the screen with it. The first version capped it at 260 for every dialog, which hid the end of the keyboard-layout question
    /// (14 changed keys, then the warning), the one question whose whole point is that nothing is a surprise (review I3). That question is 22 lines, 440 points,
    /// and fits a screen as short as 740 points of usable height.
    public static func maxMessageHeight(screenHeight: CGFloat) -> CGFloat { max(minMessageHeight, (screenHeight * 0.6).rounded()) }
    /// Body medium's line height and a rough count of its characters across the widest dialog's text (560 less 2 x 24 padding is 512 points;
    /// 7 points a character). An estimate is enough here: it only decides whether the message gets a scroll view.
    private static let messageLineHeight: CGFloat = 20
    private static let messageCharactersPerLine = 70

    /// How many lines a message takes at the widest dialog: each paragraph at least one line, long ones wrapping.
    public static func estimatedMessageLines(_ message: String) -> Int {
        message.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, Int((Double($1.count) / Double(messageCharactersPerLine)).rounded(.up))) }
    }

    /// Whether a message is long enough to need a scroll view on a screen whose usable height is `screenHeight` (its estimated height passes the cap).
    public static func scrollsMessage(_ message: String, screenHeight: CGFloat) -> Bool {
        CGFloat(estimatedMessageLines(message)) * messageLineHeight > maxMessageHeight(screenHeight: screenHeight)
    }
}

/// Where the keyboard moves a dialog's scrolling message (a long message is a Tab stop and answers these keys itself).
public enum MaterialDialogScroll {
    public enum Key: Hashable, Sendable { case down, up, pageDown, pageUp, home, end }

    /// One line is 20 points (body medium); a page is the viewport less one line, so the line it ended on is the first of the next page.
    public static let lineHeight: CGFloat = 20

    /// The new scroll offset (top of the viewport in the content, 0 at the top) after `key`, kept inside the content.
    public static func target(_ key: Key, offset: CGFloat, viewport: CGFloat, content: CGFloat) -> CGFloat {
        let last = max(0, content - viewport)
        let page = max(lineHeight, viewport - lineHeight)
        let wanted: CGFloat
        switch key {
        case .down: wanted = offset + lineHeight
        case .up: wanted = offset - lineHeight
        case .pageDown: wanted = offset + page
        case .pageUp: wanted = offset - page
        case .home: wanted = 0
        case .end: wanted = last
        }
        return min(max(0, wanted), last)
    }
}

/// The keys a dialog answers.
public enum MaterialDialogLogic {
    public enum Key: Hashable, Sendable { case escape, `return`, space }
    public enum Outcome: Equatable, Sendable { case press(MaterialDialogButton), ignore }

    /// The buttons in the order they are drawn and tabbed through.
    public static func buttons(hasDismiss: Bool) -> [MaterialDialogButton] { hasDismiss ? [.dismiss, .confirm] : [.confirm] }

    /// The button Return presses, and the one that has focus when the dialog opens: Confirm, unless the dialog is destructive and has a Cancel.
    public static func defaultButton(isDestructive: Bool, hasDismiss: Bool) -> MaterialDialogButton {
        isDestructive && hasDismiss ? .dismiss : .confirm
    }

    /// What a key does. Escape cancels (presses the one button when there is no Cancel); Return presses the default whatever has focus;
    /// Space presses the focused button.
    public static func outcome(for key: Key, focused: MaterialDialogButton?, isDestructive: Bool, hasDismiss: Bool) -> Outcome {
        switch key {
        case .escape: return .press(hasDismiss ? .dismiss : .confirm)
        case .return: return .press(defaultButton(isDestructive: isDestructive, hasDismiss: hasDismiss))
        case .space: return focused.map { .press($0) } ?? .ignore
        }
    }

    /// The index in `buttons(hasDismiss:)` of a button.
    public static func index(of button: MaterialDialogButton, hasDismiss: Bool) -> Int? { buttons(hasDismiss: hasDismiss).firstIndex(of: button) }
}

// MARK: - Menu

public enum MaterialMenuMetrics {
    public static let itemHeight: CGFloat = 44
    public static let itemLeadingSpace: CGFloat = 16
    public static let itemTrailingSpace: CGFloat = 16
    public static let itemVerticalSpace: CGFloat = 8
    public static let itemBetweenSpace: CGFloat = 12
    public static let iconSize: CGFloat = 20
    public static let itemGap: CGFloat = 2
    /// Perch's own: 4, so the 12 point item corners sit concentric inside the container's 16.
    public static let containerPadding: CGFloat = 4
    public static let containerCorner: MaterialCorner = .large
    /// Level 2.
    public static let elevation: CGFloat = 3
    public static let minWidth: CGFloat = 112
    public static let maxWidth: CGFloat = 280
    /// How far the menu keeps from the edge of the screen, and from its anchor.
    public static let screenMargin: CGFloat = 8
    public static let anchorGap: CGFloat = 4
    public static let labelRole: MaterialTypeRole = .labelLarge
    public static let supportingRole: MaterialTypeRole = .bodySmall

    // The anchor (an outlined menu button).
    public static let anchorHeight: CGFloat = 40
    public static let anchorTrailingIconSize: CGFloat = 18
    public static let anchorOutlineWidth: CGFloat = 1
    public static let anchorLabelRole: MaterialTypeRole = .labelLarge
    public static let anchorCorner: MaterialCorner = .full

    public static let container: MaterialRole = .surfaceContainerLow

    /// An item's corners: medium at the outer ends of the menu, extra small where items meet, and medium all round when selected or alone.
    public struct Corners: Equatable, Sendable { public let top: MaterialCorner; public let bottom: MaterialCorner }
    public static func corners(index: Int, count: Int, selected: Bool) -> Corners {
        if selected || count <= 1 { return Corners(top: .medium, bottom: .medium) }
        return Corners(top: index == 0 ? .medium : .extraSmall, bottom: index == count - 1 ? .medium : .extraSmall)
    }

    public struct ItemColours: Equatable, Sendable {
        public let container: MaterialRole?
        public let label: MaterialRole
        public let icon: MaterialRole
        public let supporting: MaterialRole
        /// The state layer, at `MaterialInteraction.layerOpacity`.
        public let layer: MaterialRole
    }

    public static func itemColours(selected: Bool) -> ItemColours {
        selected ? ItemColours(container: .tertiaryContainer, label: .onTertiaryContainer, icon: .onTertiaryContainer,
                               supporting: .onTertiaryContainer, layer: .onTertiaryContainer)
                 : ItemColours(container: nil, label: .onSurface, icon: .onSurfaceVariant, supporting: .onSurfaceVariant, layer: .onSurface)
    }

    public struct AnchorColours: Equatable, Sendable {
        public let label: MaterialPaint
        public let icon: MaterialPaint
        public let outline: MaterialPaint
        public let layer: MaterialRole
    }

    /// The anchor's colours. The outline is `outline`, and `primary` while focused or open (Material Web); Increase Contrast keeps it at 1.5 points
    /// elsewhere.
    public static func anchorColours(interaction: MaterialInteraction, open: Bool, disabled: Bool) -> AnchorColours {
        if disabled {
            return AnchorColours(label: MaterialPaint(.onSurface, MaterialPaint.disabledContent), icon: MaterialPaint(.onSurface, MaterialPaint.disabledContent),
                                 outline: MaterialPaint(.onSurface, MaterialPaint.disabledContainer), layer: .primary)
        }
        let edge: MaterialRole = interaction == .focused || open ? .primary : .outline
        return AnchorColours(label: MaterialPaint(.primary), icon: MaterialPaint(.primary), outline: MaterialPaint(edge), layer: .primary)
    }

    /// The width a menu is drawn at: its widest item, at least the anchor and 112, and at most 280 (or the anchor, if that is wider).
    public static func width(content: CGFloat, anchor: CGFloat) -> CGFloat {
        max(min(max(content, minWidth), maxWidth), anchor)
    }
}

/// What the keys do in a menu.
public enum MaterialMenuLogic {
    public enum Key: Hashable, Sendable { case up, down, home, end, `return`, space, escape, tab }
    public enum Action: Equatable, Sendable {
        case highlight(Int), choose(Int), close, ignore
    }

    /// The item highlighted when the menu opens: the chosen one if it can be, otherwise the first enabled one.
    public static func initialHighlight(selected: Int?, enabled: [Bool]) -> Int? { MaterialRadioLogic.tabStop(selected: selected, enabled: enabled) }

    /// What a key does with the highlight where it is. Arrows and Home and End move it (wrapping, skipping disabled items); Return and Space
    /// choose it; Escape and Tab close the menu.
    public static func action(for key: Key, highlight: Int?, enabled: [Bool]) -> Action {
        func move(_ step: MaterialButtonGroupLogic.Step) -> Action {
            MaterialButtonGroupLogic.focus(from: highlight, step: step, enabled: enabled).map { .highlight($0) } ?? .ignore
        }
        switch key {
        case .down: return move(.next)
        case .up: return move(.previous)
        case .home: return move(.first)
        case .end: return move(.last)
        case .return, .space:
            guard let highlight, enabled.indices.contains(highlight), enabled[highlight] else { return .ignore }
            return .choose(highlight)
        case .escape, .tab: return .close
        }
    }
}

/// Type-to-select: typing letters moves the highlight to the next enabled item whose title starts with them. Typed quickly the letters add
/// up ("ne" finds "New"); typing the same letter again steps through the items that start with it; a pause of a second starts afresh.
public struct MaterialTypeAhead: Equatable, Sendable {
    /// How long a pause forgets what was typed (Perch's own; the system's own is about the same).
    public static let resetInterval: TimeInterval = 1.0

    public private(set) var buffer = ""
    private var lastTyped: TimeInterval?

    public init() {}

    /// Whether something typed less than a second before `now` is still being remembered (so a space is part of the word, not a choice).
    public func isActive(now: TimeInterval) -> Bool {
        guard !buffer.isEmpty, let lastTyped else { return false }
        return now - lastTyped <= Self.resetInterval
    }

    /// Whether `characters` count as typing for type-to-select at `now`: printable characters, and a space while a word is being typed.
    public func isTypeable(_ characters: String, now: TimeInterval) -> Bool {
        guard let first = characters.unicodeScalars.first else { return false }
        if characters == " " { return isActive(now: now) }
        return !CharacterSet.controlCharacters.contains(first) && !CharacterSet.whitespacesAndNewlines.contains(first)
            && !(0xF700...0xF8FF).contains(first.value)       // the function keys and arrows AppKit reports as private use characters
    }

    /// Adds typed characters at `now` (seconds, any monotonic clock) and returns what has been typed.
    @discardableResult
    public mutating func type(_ characters: String, now: TimeInterval) -> String {
        if let lastTyped, now - lastTyped > Self.resetInterval { buffer = "" }
        buffer += characters
        lastTyped = now
        return buffer
    }

    public mutating func reset() { buffer = ""; lastTyped = nil }

    private static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// The item `buffer` selects, searching from `current`. A buffer of one letter (or the same letter repeated) steps to the next item that
    /// starts with it after `current`; a longer one keeps `current` if it still matches, else the first item that matches from `current` on,
    /// wrapping. Disabled items are skipped. nil when nothing matches.
    public static func match(buffer: String, titles: [String], enabled: [Bool], from current: Int?) -> Int? {
        let typed = fold(buffer)
        guard let first = typed.first, !titles.isEmpty, titles.count == enabled.count else { return nil }
        let repeated = typed.allSatisfy { $0 == first }
        let needle = repeated ? String(first) : typed
        let count = titles.count
        // From where to look: a repeated letter starts after the current item, a longer word at it, and with no current item at the first.
        let origin: Int
        if let current, (0..<count).contains(current) { origin = current + (repeated ? 1 : 0) } else { origin = 0 }
        for step in 0..<count {
            let i = (origin + step) % count
            if enabled[i], fold(titles[i]).hasPrefix(needle) { return i }
        }
        return nil
    }
}

/// Where a popup (a menu or a tooltip) goes. Everything here is in one space where y grows downward; the AppKit side converts.
public enum MaterialPopupPlacement {
    public struct Result: Equatable, Sendable {
        public let frame: CGRect
        /// True when it opens above its anchor because there was no room below.
        public let opensUpward: Bool
    }

    /// The frame for a popup of `size` anchored to `anchor` on a `screen`: below the anchor, left edges together; flipped above when it does not
    /// fit below and does fit above; when it fits neither, on the side with more room and shortened to fit (the caller scrolls); shifted left to
    /// stay on the screen, and never narrower than the anchor or wider than the screen less its margins.
    public static func frame(anchor: CGRect, size: CGSize, screen: CGRect, gap: CGFloat = MaterialMenuMetrics.anchorGap,
                             margin: CGFloat = MaterialMenuMetrics.screenMargin) -> Result {
        let usable = screen.insetBy(dx: margin, dy: margin)
        let width = min(max(size.width, anchor.width), usable.width)
        let below = usable.maxY - (anchor.maxY + gap)
        let above = (anchor.minY - gap) - usable.minY
        let up: Bool
        var height = size.height
        if height <= below { up = false } else if height <= above { up = true } else {
            up = above > below
            height = max(0, up ? above : below)
        }
        let y = up ? anchor.minY - gap - height : anchor.maxY + gap
        var x = anchor.minX
        if x + width > usable.maxX { x = usable.maxX - width }
        if x < usable.minX { x = usable.minX }
        return Result(frame: CGRect(x: x, y: y, width: width, height: height), opensUpward: up)
    }

    /// The same for AppKit's screen space, where y grows UPWARD from the bottom of the primary screen: `anchor` and `screen` are in that space and
    /// so is the frame returned. (It flips into the downward space `frame` works in and back.)
    public static func frameYUp(anchor: CGRect, size: CGSize, screen: CGRect, gap: CGFloat = MaterialMenuMetrics.anchorGap,
                                margin: CGFloat = MaterialMenuMetrics.screenMargin) -> Result {
        let flippedScreen = CGRect(x: screen.minX, y: 0, width: screen.width, height: screen.height)
        let flippedAnchor = CGRect(x: anchor.minX, y: screen.maxY - anchor.maxY, width: anchor.width, height: anchor.height)
        let down = frame(anchor: flippedAnchor, size: size, screen: flippedScreen, gap: gap, margin: margin)
        let f = down.frame
        return Result(frame: CGRect(x: f.minX, y: screen.maxY - f.maxY, width: f.width, height: f.height), opensUpward: down.opensUpward)
    }
}

// MARK: - Tooltip

public enum MaterialTooltipMetrics {
    public static let corner: MaterialCorner = .extraSmall
    public static let maxWidth: CGFloat = 200
    /// Perch's own.
    public static let horizontalPadding: CGFloat = 8
    public static let verticalPadding: CGFloat = 4
    public static let minHeight: CGFloat = 24
    public static let anchorGap: CGFloat = 4
    /// How long the pointer (or focus) rests before a tooltip shows (Perch's own).
    public static let showDelay: TimeInterval = 0.5
    public static let textRole: MaterialTypeRole = .bodySmall

    public static let container: MaterialRole = .inverseSurface
    public static let text: MaterialRole = .inverseOnSurface
}

public enum MaterialTooltipLogic {
    /// Whether the tooltip should be showing: the pointer is over the control or it has keyboard focus, and nothing has dismissed it (a press, a key,
    /// Escape) since it arrived.
    public static func shouldShow(hovering: Bool, focused: Bool, dismissed: Bool, hasText: Bool) -> Bool {
        hasText && (hovering || focused) && !dismissed
    }
}

// MARK: - Search

public enum MaterialSearchMetrics {
    public static let barHeight: CGFloat = 56
    public static let barCorner: MaterialCorner = .full
    /// Level 3.
    public static let barElevation: CGFloat = 6
    public static let leadingSpace: CGFloat = 16
    public static let trailingSpace: CGFloat = 16
    public static let iconSize: CGFloat = 24
    public static let iconTextSpace: CGFloat = 16
    public static let textRole: MaterialTypeRole = .bodyLarge
    public static let minWidth: CGFloat = 360
    public static let maxWidth: CGFloat = 720

    public static let viewHeaderHeight: CGFloat = 56
    public static let viewCorner: MaterialCorner = .extraLarge
    /// Level 3.
    public static let viewElevation: CGFloat = 6
    public static let viewDividerWidth: CGFloat = 1

    public static let barContainer: MaterialRole = .surfaceContainerHigh
    public static let viewContainer: MaterialRole = .surfaceContainerHigh
    public static let input: MaterialRole = .onSurface
    public static let supporting: MaterialRole = .onSurfaceVariant
    public static let leadingIcon: MaterialRole = .onSurface
    public static let trailingIcon: MaterialRole = .onSurfaceVariant
    public static let divider: MaterialRole = .outline
    public static let layer: MaterialRole = .onSurface

    /// The width of a docked search view in `available` points: up to 720, and 16 short of the room each side.
    public static func viewWidth(available: CGFloat) -> CGFloat { min(maxWidth, max(0, available - 32)) }
}

// MARK: - Sheets

/// The shapes a sheet takes.
public enum MaterialSheetKind: CaseIterable, Hashable, Sendable {
    /// From the trailing edge, full height: the inspector at narrow widths.
    case side
    /// A raised panel in the middle, over a scrim: what a native sheet was.
    case centred
    /// From the bottom edge, with a drag handle.
    case bottom
}

public enum MaterialSheetMetrics {
    /// Material's docked side sheet is 256; Perch's default is wider, because the inspector holds controls (Perch's own).
    public static let sideDockedWidth: CGFloat = 256
    public static let sideWidth: CGFloat = 360
    public static let centredMaxWidth: CGFloat = 640
    public static let bottomMaxWidth: CGFloat = 640
    public static let supportingPaneWidth: CGFloat = 360
    public static let handleWidth: CGFloat = 32
    public static let handleHeight: CGFloat = 4
    public static let handleOpacity = 0.4
    public static let headerHeight: CGFloat = 64
    public static let padding: CGFloat = 24
    public static let titleRole: MaterialTypeRole = .titleLarge
    /// Level 1 for the side and bottom sheets, level 3 for a centred one (it is a dialog's container).
    public static func elevation(kind: MaterialSheetKind) -> CGFloat { kind == .centred ? MaterialElevation.points(level: 3) : MaterialElevation.points(level: 1) }

    public static func container(kind: MaterialSheetKind) -> MaterialRole { kind == .centred ? PerchRoles.sheet : .surfaceContainerLow }

    /// The sheet's corners: the side sheet's two leading corners large, the bottom sheet's two top corners extra large, a centred sheet's all four
    /// extra large.
    public struct Corners: Equatable, Sendable {
        public let topLeading: MaterialCorner, bottomLeading: MaterialCorner, bottomTrailing: MaterialCorner, topTrailing: MaterialCorner
    }
    public static func corners(kind: MaterialSheetKind) -> Corners {
        switch kind {
        case .side: return Corners(topLeading: .large, bottomLeading: .large, bottomTrailing: .none, topTrailing: .none)
        case .bottom: return Corners(topLeading: .extraLarge, bottomLeading: .none, bottomTrailing: .none, topTrailing: .extraLarge)
        case .centred: return Corners(topLeading: .extraLarge, bottomLeading: .extraLarge, bottomTrailing: .extraLarge, topTrailing: .extraLarge)
        }
    }

    /// The sheet's width in `available` points for a requested `width` (nil for the kind's own): never wider than the room less a 56 point
    /// strip of scrim, and never under 256.
    public static func width(kind: MaterialSheetKind, requested: CGFloat?, available: CGFloat) -> CGFloat {
        let wanted: CGFloat
        switch kind {
        case .side: wanted = requested ?? sideWidth
        case .centred: wanted = requested ?? centredMaxWidth
        case .bottom: wanted = requested ?? bottomMaxWidth
        }
        if kind == .bottom || kind == .centred { return min(wanted, max(0, available - 2 * 24)) }
        return min(max(wanted, sideDockedWidth), max(sideDockedWidth, available - 56))
    }

    /// The keys a sheet answers: only Escape, which closes it (a sheet has no default button).
    public static let closesOnEscape = true
}

/// The two forms of an inspector, the detail you edit beside a page: a supporting pane beside the content from the expanded width up, a side
/// sheet over the content below it (the design spec).
public enum MaterialInspectorPresentation: CaseIterable, Hashable, Sendable {
    case supportingPane, sideSheet

    public static func forWidth(_ width: CGFloat) -> MaterialInspectorPresentation {
        MaterialSizeClass.forWidth(width) >= .expanded ? .supportingPane : .sideSheet
    }
}
