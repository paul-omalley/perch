import AppKit
import SwiftUI

/// The picture Perch shows in the menu bar. A preference of this Mac, kept in the app's defaults. The monochrome ones are
/// "template" images, so macOS tints them to suit a light or dark menu bar; the colour bird keeps its own colours.
enum MenuBarIcon: String, CaseIterable, Identifiable {
    case bird, birdOnMouse, birdColour, mouse, trackball, keyboard
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bird: return "Bird"
        case .birdOnMouse: return "Bird on mouse"
        case .birdColour: return "Colour bird"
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

    var isTemplate: Bool { self != .birdColour }

    /// The picture at 18 points (it is drawn at four times that, so it stays sharp on any display).
    func image() -> NSImage {
        if let name = fileName, let url = Bundle.main.url(forResource: name, withExtension: "png"), let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = isTemplate
            return image
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Perch") ?? NSImage()
        image.isTemplate = true
        return image
    }
}

/// A row of choices for the menu bar picture, each shown as it will look.
struct MenuBarIconPicker: View {
    @State private var chosen = MenuBarIcon.saved

    var body: some View {
        HStack(spacing: 10) {
            ForEach(MenuBarIcon.allCases) { icon in
                Button {
                    chosen = icon
                    MenuBarIcon.saved = icon
                } label: {
                    VStack(spacing: 6) {
                        Image(nsImage: icon.image())
                            .renderingMode(icon.isTemplate ? .template : .original)
                            .resizable().scaledToFit()
                            .frame(width: 26, height: 26)
                            .foregroundStyle(.primary)
                            .frame(width: 58, height: 44)
                            .background(.quaternary.opacity(chosen == icon ? 0.7 : 0.3), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(chosen == icon ? Color.accentColor : .clear, lineWidth: 2))
                        Text(icon.title).perchFont(.caption).foregroundStyle(chosen == icon ? .primary : .secondary)
                    }
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(icon.title)
                .accessibilityAddTraits(chosen == icon ? .isSelected : [])
            }
        }
    }
}
