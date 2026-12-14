import AppKit
import RemapperCore
import SwiftUI

/// The picture Perch shows in the menu bar. A preference of this Mac, kept in the app's defaults. The monochrome ones are
/// "template" images, so macOS tints them to suit a light or dark menu bar; the colour bird keeps its own colours.
enum MenuBarIcon: String, CaseIterable, Identifiable {
    case bird, birdOnMouse, birdColour, bag, bagColour, mouse, trackball, keyboard
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bird: return "Bird"
        case .birdOnMouse: return "Bird on mouse"
        case .birdColour: return "Colour bird"
        case .bag: return "Zip bag"
        case .bagColour: return "Zip bag (colour)"
        case .mouse: return "Mouse"
        case .trackball: return "Trackball"
        case .keyboard: return "Keyboard"
        }
    }

    private static let key = "menuBarIcon"
    static let didChange = Notification.Name("PerchMenuBarIconDidChange")

    static var saved: MenuBarIcon {
        get { MenuBarIcon(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .bird }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    private var fileName: String? {
        switch self {
        case .bird: return "menubar-bird"
        case .birdOnMouse: return "menubar-bird-on-mouse"
        case .birdColour: return "menubar-bird-colour"
        case .bag: return "menubar-bag"
        case .bagColour: return "menubar-bag-colour"
        default: return nil
        }
    }

    private var symbol: String {
        switch self {
        case .mouse: return "computermouse"
        case .trackball: return "circle.circle.fill"
        case .keyboard: return "keyboard"
        default: return "bird"        // only used if the picture is missing from the app
        }
    }

    /// Both zip bags (mono and colour) have their own picture for Keep Awake: the same bag filled with coffee beans.
    var isBag: Bool { self == .bag || self == .bagColour }

    var isTemplate: Bool { self != .birdColour && self != .bagColour }

    /// The picture at 18 points (it is drawn at four times that, so it stays sharp on any display).
    func image() -> NSImage { image(named: fileName) }

    /// The named picture from the app, at 18 points (or this choice's symbol when the file is missing).
    private func image(named name: String?) -> NSImage {
        if let name, let url = Bundle.main.url(forResource: name, withExtension: "png"), let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = isTemplate
            return image
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Perch") ?? NSImage()
        image.isTemplate = true
        return image
    }
}


/// How the menu bar picture shows that Keep Awake is on. A preference of this Mac.
enum AwakeIconStyle: String, CaseIterable, Identifiable {
    case birdOnCup, cupBadge, filled, beans, none
    var id: String { rawValue }

    var title: String {
        switch self {
        case .birdOnCup: return "Bird on a cup"
        case .cupBadge: return "Cup badge"
        case .filled: return "Solid"
        case .beans: return "Coffee beans"
        case .none: return "No change"
        }
    }

    /// The styles offered for a menu bar picture. The zip bag fills with beans or stays as it is; every other picture takes any style.
    static func offered(for icon: MenuBarIcon) -> [AwakeIconStyle] {
        icon.isBag ? [.beans, .none] : allCases
    }

    private static let key = "menuBarAwakeStyle"
    static var saved: AwakeIconStyle {
        get { AwakeIconStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .birdOnCup }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            NotificationCenter.default.post(name: MenuBarIcon.didChange, object: nil)
        }
    }
}

extension MenuBarIcon {
    /// The amber used for a Keep Awake mark on the colour bird (the monochrome pictures are tinted by macOS instead).
    private static let coffee = NSColor(srgbRed: 0.93, green: 0.55, blue: 0.14, alpha: 1)

    /// The picture with Keep Awake's mark when it is on (or the plain picture when it is off or the style is "No change").
    func image(awake: Bool, style: AwakeIconStyle = AwakeIconStyle.saved) -> NSImage {
        guard awake, style != .none else { return image() }
        // The zip bag has its own full picture: the same bag filled with coffee beans, whichever style is saved (only "No change" keeps it empty).
        if isBag { return image(named: self == .bagColour ? "menubar-bag-beans-colour" : "menubar-bag-beans") }
        let base = image()
        let template = isTemplate
        let size = NSSize(width: 18, height: 18)
        let out = NSImage(size: size, flipped: false) { rect in
            let ink: NSColor = template ? .black : MenuBarIcon.coffee
            switch style {
            case .birdOnCup:
                // The picture sits on the rim of a cup, a little smaller to make room.
                base.draw(in: NSRect(x: 3.5, y: 7.2, width: 11, height: 11), from: .zero, operation: .sourceOver, fraction: 1)
                Self.drawCup(in: NSRect(x: 2.5, y: 0.6, width: 13, height: 8.2), ink: ink)
            case .cupBadge:
                base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
                // Clear a ring around the badge so it reads against the picture, then draw the cup in it.
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: NSRect(x: 7.5, y: -1.5, width: 12, height: 12)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                Self.drawCup(in: NSRect(x: 8.6, y: 0.4, width: 8.8, height: 6.6), ink: ink)
            case .filled:
                ink.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5).fill()
                if template {
                    base.draw(in: rect.insetBy(dx: 2.6, dy: 2.6), from: .zero, operation: .destinationOut, fraction: 1)
                } else {
                    base.draw(in: rect.insetBy(dx: 2.6, dy: 2.6), from: .zero, operation: .sourceOver, fraction: 1)
                }
            case .beans:
                base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: NSRect(x: 7.5, y: -1.5, width: 12, height: 12)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                Self.drawBean(in: NSRect(x: 8.9, y: 0.6, width: 8.2, height: 6.2), ink: ink)
            case .none:
                break
            }
            return true
        }
        out.isTemplate = template
        return out
    }

    /// A single coffee bean (an oval with a curved seam cut through it) fitted into `rect`, tilted a little.
    private static func drawBean(in rect: NSRect, ink: NSColor) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform()
        transform.translateX(by: rect.midX, yBy: rect.midY); transform.rotate(byDegrees: 24); transform.translateX(by: -rect.midX, yBy: -rect.midY)
        transform.concat()
        ink.setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSGraphicsContext.current?.compositingOperation = .clear
        let seam = NSBezierPath()
        seam.lineWidth = max(rect.height * 0.14, 0.8); seam.lineCapStyle = .round
        seam.move(to: NSPoint(x: rect.minX + rect.width * 0.12, y: rect.midY - rect.height * 0.06))
        seam.curve(to: NSPoint(x: rect.maxX - rect.width * 0.12, y: rect.midY + rect.height * 0.06),
                   controlPoint1: NSPoint(x: rect.midX - rect.width * 0.1, y: rect.maxY - rect.height * 0.1), controlPoint2: NSPoint(x: rect.midX + rect.width * 0.1, y: rect.minY + rect.height * 0.1))
        seam.stroke()
    }

    /// A small coffee cup (body, rim and handle) fitted into `rect`.
    private static func drawCup(in rect: NSRect, ink: NSColor) {
        ink.setFill(); ink.setStroke()
        let bodyW = rect.width * 0.76
        let body = NSBezierPath()
        let left = rect.minX, right = rect.minX + bodyW, top = rect.maxY, bottom = rect.minY
        body.move(to: NSPoint(x: left, y: top))
        body.line(to: NSPoint(x: right, y: top))
        body.line(to: NSPoint(x: right - bodyW * 0.1, y: bottom + rect.height * 0.28))
        body.curve(to: NSPoint(x: right - bodyW * 0.32, y: bottom), controlPoint1: NSPoint(x: right - bodyW * 0.14, y: bottom + rect.height * 0.06), controlPoint2: NSPoint(x: right - bodyW * 0.2, y: bottom))
        body.line(to: NSPoint(x: left + bodyW * 0.32, y: bottom))
        body.curve(to: NSPoint(x: left + bodyW * 0.1, y: bottom + rect.height * 0.28), controlPoint1: NSPoint(x: left + bodyW * 0.2, y: bottom), controlPoint2: NSPoint(x: left + bodyW * 0.14, y: bottom + rect.height * 0.06))
        body.close()
        body.fill()
        // The handle.
        let handle = NSBezierPath()
        handle.lineWidth = max(rect.height * 0.17, 1)
        handle.move(to: NSPoint(x: right - 0.2, y: top - rect.height * 0.22))
        handle.curve(to: NSPoint(x: right - bodyW * 0.08, y: bottom + rect.height * 0.4),
                     controlPoint1: NSPoint(x: rect.maxX + 0.6, y: top - rect.height * 0.15), controlPoint2: NSPoint(x: rect.maxX + 0.2, y: bottom + rect.height * 0.4))
        handle.stroke()
    }
}

/// The choices for the menu bar picture and for how it looks while Keep Awake is on, each shown as it will look (Task 15b: two sets of choice cards,
/// each ONE Tab stop with roving focus; the arrows move, Space or Return chooses). Works on any bindings (the Perch Settings page hands it the saved choices).
struct MenuBarIconPicker: View {
    @Binding var icon: MenuBarIcon
    @Binding var awake: AwakeIconStyle
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MaterialChoiceCards(label: "Menu bar picture", ids: MenuBarIcon.allCases, name: { $0.title }, selection: $icon, arrangement: .grid(minimum: 88, maximum: 100), corner: 10) { choice, isSelected in
                VStack(spacing: 6) {
                    Image(nsImage: choice.image())
                        .renderingMode(choice.isTemplate ? .template : .original)
                        .resizable().scaledToFit()
                        .frame(width: 26, height: 26)
                        .foregroundStyle(.material(isSelected ? AutomationPagesMetrics.chosenCardMark : AutomationPagesMetrics.cardText))
                        .frame(width: 58, height: 44)
                        .background(well(isSelected))
                    Text(choice.title).perchFont(.caption).foregroundStyle(Color.material(isSelected ? AutomationPagesMetrics.captionChosen : AutomationPagesMetrics.caption)).lineLimit(2).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("When Keep Awake is on").font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(.material(.onSurfaceVariant)).accessibilityHidden(true)
                MaterialChoiceCards(label: "When Keep Awake is on", ids: AwakeIconStyle.offered(for: icon), name: { "Keep Awake icon: \($0.title)" }, selection: awakeChoice,
                                    arrangement: .grid(minimum: 100, maximum: 120), corner: 10) { style, isSelected in
                    VStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Image(nsImage: icon.image(awake: false)).renderingMode(icon.isTemplate ? .template : .original).resizable().scaledToFit().frame(width: 20, height: 20).opacity(0.45)
                            Image(systemName: "arrow.right").font(.system(size: 8)).foregroundStyle(.perchTertiary)
                            Image(nsImage: icon.image(awake: true, style: style)).renderingMode(icon.isTemplate ? .template : .original).resizable().scaledToFit().frame(width: 26, height: 26)
                        }
                        .foregroundStyle(.material(isSelected ? AutomationPagesMetrics.chosenCardMark : AutomationPagesMetrics.cardText))
                        .frame(width: 92, height: 44)
                        .background(well(isSelected))
                        Text(style.title).perchFont(.caption).foregroundStyle(Color.material(isSelected ? AutomationPagesMetrics.captionChosen : AutomationPagesMetrics.caption)).lineLimit(2).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                }
            }
        }
    }

    /// The Keep Awake choice as shown: the zip bag only has "Coffee beans" and "No change", so any other saved style reads as beans there.
    private var awakeChoice: Binding<AwakeIconStyle> {
        Binding(get: { icon.isBag && awake != .none ? .beans : awake }, set: { awake = $0 })
    }

    /// The well a picture sits in: a tier above the item, with a primary edge when it is the one chosen.
    private func well(_ isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(.material(isSelected ? AutomationPagesMetrics.chosenCard : AutomationPagesMetrics.well))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.material(PerchRoles.accent), lineWidth: 2).opacity(isSelected ? 1 : 0))
    }
}
