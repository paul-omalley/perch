import RemapperCore
import SwiftUI

/// Pages of every container and navigation component in every state, drawn by `MaterialSnapshot.runContainers` into pictures for checking. A
/// throwaway view for looking at the components offscreen (the real Components page is Task 9); nothing in the app shows it. Hover, focus and press
/// cannot happen in a window that is never shown, so each cell forces its state (`MaterialForcedState`). Overlays that live in their own window
/// (the menu's list, the tooltip) are drawn in place, from the same views the windows hold.
struct MaterialContainerGallery: View {
    enum Page: String, CaseIterable {
        case bars = "containers-bars", navigation = "containers-navigation", overlays = "containers-overlays"

        var height: CGFloat {
            switch self {
            case .bars: return 3500
            case .navigation: return 1560
            case .overlays: return 3200
            }
        }
    }

    let page: Page
    /// Drawn inside the components gallery page (sized by its content, no padding of its own).
    var embedded = false
    @Environment(\.galleryScale) private var galleryScale
    @Environment(\.dynamicTypeSize) private var textSize

    /// Exactly 40 characters, for the long-title cases.
    static let longTitle = "Keyboard shortcuts and automation macros"

    @State private var search = ""
    @State private var searchTyped = "pointer"
    @State private var rail: String? = "mouse"
    @State private var railTwo: String? = "home"
    @State private var drawer: String? = "mouse"
    @State private var menuChoice = "medium"
    @State private var menuLong = "long"
    @State private var query = "key"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch page {
            case .bars: bars
            case .navigation: navigation
            case .overlays: overlays
            }
        }
        .padding(embedded ? 0 : 24)
        .frame(maxWidth: .infinity, maxHeight: embedded ? nil : .infinity, alignment: .topLeading)
    }

    private func title(_ text: String) -> some View { Text(text).perchFont(.headline).padding(.top, 2) }
    private func caption(_ text: String) -> some View { Text(text).perchFont(.caption).foregroundStyle(Color.perchSecondary) }

    // MARK: Top app bars and search

    private func bar(_ style: MaterialTopAppBarStyle, offset rawOffset: CGFloat, title: String = "Pointer", subtitle: String? = nil, motion: Bool? = nil) -> some View {
        // The offsets in the captions are for the default text size; at a larger one the bar collapses over a longer distance, so the same
        // fraction of the way is shown (half way stays half way).
        let step = PerchTextStep(textSize)
        let defaultRange = MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: subtitle != nil)
        let range = MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: subtitle != nil, step: step)
        let offset = defaultRange > 0 ? rawOffset * range / defaultRange : rawOffset
        return MaterialTopAppBar(title: title, subtitle: subtitle,
                          navigationIcon: MaterialAppBarAction(systemImage: "chevron.backward", label: "Back") {},
                          actions: [MaterialAppBarAction(systemImage: "magnifyingglass", label: "Search") {}, MaterialAppBarAction(systemImage: "ellipsis", label: "More") {}],
                          style: style, scrollOffset: offset, forcedReduceMotion: motion)
    }

    @ViewBuilder private var bars: some View {
        title("Top app bar: small, medium, large, expanded and collapsed (the scroll offset drives it)")
        VStack(alignment: .leading, spacing: 6) {
            caption("small, at rest and scrolled under")
            bar(.small, offset: 0)
            bar(.small, offset: 40, title: "Scrolled", subtitle: "the container turns surface container")
            caption("small, a 40 character title")
            bar(.small, offset: 0, title: Self.longTitle)
            caption("medium: offset 0, 24 (half), 48 (collapsed)")
            bar(.medium, offset: 0, title: "Pointer settings")
            bar(.medium, offset: 24, title: "Pointer settings")
            bar(.medium, offset: 48, title: "Pointer settings")
            caption("large with a subtitle: offset 0, 44 (half), 88 (collapsed)")
            bar(.large, offset: 0, title: "Pointer settings", subtitle: "Speed, acceleration and momentum")
            bar(.large, offset: 44, title: "Pointer settings", subtitle: "Speed, acceleration and momentum")
            bar(.large, offset: 88, title: "Pointer settings", subtitle: "Speed, acceleration and momentum")
            caption("large, a 40 character title (one line; it is cut with an ellipsis when it does not fit)")
            bar(.large, offset: 0, title: Self.longTitle)
            caption("medium, Reduce Motion, 20 points scrolled: it has not switched yet (it switches at half)")
            bar(.medium, offset: 20, title: "Pointer settings", motion: true)
            caption("the same, 30 points scrolled: collapsed, with no cross-fade")
            bar(.medium, offset: 30, title: "Pointer settings", motion: true)
        }

        title("Narrow (544 wide, a 640 window less its rail): a 40 character title at rest, mid-collapse and collapsed")
        VStack(alignment: .leading, spacing: 6) {
            ForEach([MaterialTopAppBarStyle.medium, .large], id: \.self) { style in
                caption("\(style): offsets 0, a third, two thirds, collapsed")
                let range = MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: false)
                ForEach([0, range / 3, range * 2 / 3, range], id: \.self) { offset in
                    bar(style, offset: offset, title: Self.longTitle)
                }
            }
            caption("large with a subtitle, mid-collapse")
            bar(.large, offset: 44, title: Self.longTitle, subtitle: "Speed, acceleration and momentum")
        }
        .frame(width: 544)

        title("Search bar: field, field with text, button; hover, focus, pressed")
        VStack(alignment: .leading, spacing: 12) {
            MaterialSearchBar(text: $search, placeholder: "Search settings, actions and devices").frame(width: 520)
            MaterialSearchBar(text: $searchTyped, placeholder: "Search settings, actions and devices", forcedState: .hover).frame(width: 520)
            MaterialSearchBar(text: $search, placeholder: "Search settings, actions and devices", forcedState: .focus).frame(width: 520)
            MaterialSearchBar(text: $search, placeholder: "Search settings, actions and devices", shortcutHint: "\u{2318}K", onActivate: {}).frame(width: 520)
            MaterialSearchBar(text: $search, placeholder: "Search settings, actions and devices", shortcutHint: "\u{2318}K", onActivate: {}, forcedState: .hover).frame(width: 520)
            MaterialSearchBar(text: $search, placeholder: "Search settings, actions and devices", shortcutHint: "\u{2318}K", onActivate: {}, forcedState: .focus).frame(width: 520)
            MaterialSearchBar(text: $search, placeholder: "Search settings, actions and devices", shortcutHint: "\u{2318}K", onActivate: {}).disabled(true).frame(width: 520)
            MaterialSearchBar(text: $search, placeholder: Self.longTitle + " and then some more to truncate", trailing: [MaterialAppBarAction(systemImage: "mic", label: "Dictate") {}]).frame(width: 520)
        }

        title("Search view (hosts the palette's rows and footer)")
        MaterialSearchView(query: $query, placeholder: "Search settings, actions and devices", takesFocus: false) {
            VStack(spacing: 2) {
                Text("Pages").font(.caption.weight(.semibold)).foregroundStyle(Color.perchSecondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.top, 8)
                MaterialListItem(headline: "Keyboard", supporting: "in Devices", isSelected: true, action: {}, leading: { MaterialListIcon(systemImage: "keyboard") })
                MaterialListItem(headline: Self.longTitle, supporting: "in Automation", action: {}, leading: { MaterialListIcon(systemImage: "bolt") })
                MaterialListItem(headline: "Key tester", supporting: "in Keyboard", action: {}, leading: { MaterialListIcon(systemImage: "keyboard.badge.eye") })
            }
            .padding(8)
        } footer: {
            HStack(spacing: 14) {
                Text("\u{2191}\u{2193} to move").perchFont(.caption).foregroundStyle(Color.perchSecondary)
                Text("\u{21A9} to open").perchFont(.caption).foregroundStyle(Color.perchSecondary)
                Text("esc to close").perchFont(.caption).foregroundStyle(Color.perchSecondary)
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .frame(width: 600)
    }

    // MARK: Navigation

    private static let railItems: [NavigationItem<String>] = [
        NavigationItem(id: "home", title: "Home", systemImage: "house", selectedSystemImage: "house.fill"),
        NavigationItem(id: "mouse", title: "Mouse", systemImage: "computermouse", selectedSystemImage: "computermouse.fill", badge: .dot),
        NavigationItem(id: "keys", title: "Keyboard", systemImage: "keyboard", badge: .count(3)),
        NavigationItem(id: "audio", title: "Audio", systemImage: "speaker.wave.2", isEnabled: false),
        NavigationItem(id: "long", title: "Automation and macros", systemImage: "bolt", badge: .count(1200)),
    ]

    private static let drawerItems: [NavigationItem<String>] = [
        NavigationItem(id: "home", title: "Home", systemImage: "house", selectedSystemImage: "house.fill"),
        NavigationItem(id: "mouse", title: "Mouse", systemImage: "computermouse", selectedSystemImage: "computermouse.fill", badge: .dot, section: "Devices"),
        NavigationItem(id: "keys", title: "Keyboard", systemImage: "keyboard", badge: .count(3), section: "Devices"),
        NavigationItem(id: "audio", title: "Audio", systemImage: "speaker.wave.2", section: "Devices", isEnabled: false),
        NavigationItem(id: "long", title: Self.longTitle, systemImage: "bolt", section: "Tools"),
        NavigationItem(id: "keep", title: "Keep Awake", systemImage: "sun.max", badge: .count(1200), section: "Tools"),
        NavigationItem(id: "perch", title: "Perch Settings", systemImage: "gearshape", section: "Perch"),
    ]

    @ViewBuilder private var navigation: some View {
        title("Navigation rail: chosen, dot badge, count badge, disabled, 999+ badge, long label; states forced on the third and fifth")
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                caption("rest")
                MaterialNavigationRail(items: Self.railItems, selection: $rail).frame(height: 480)
            }
            VStack(alignment: .leading, spacing: 6) {
                caption("hover on Keyboard, focus on the long one")
                MaterialNavigationRail(items: Self.railItems, selection: $rail, forcedStates: ["keys": .hover, "long": .focus]).frame(height: 480)
            }
            VStack(alignment: .leading, spacing: 6) {
                caption("pressed on Home, header slot, Home chosen")
                MaterialNavigationRail(items: Self.railItems, selection: $railTwo, forcedStates: ["home": .press]) {
                    MaterialIconButton(systemImage: "line.3.horizontal", label: "Open navigation") {}
                }.frame(height: 480)
            }
        }
        title("Navigation drawer: sections with headlines and dividers, badges, a disabled item, a 40 character label")
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 6) {
                caption("rest (360 wide)")
                MaterialNavigationDrawer(items: Self.drawerItems, selection: $drawer)    .frame(height: 840)
            }
            VStack(alignment: .leading, spacing: 6) {
                caption("hover on Keyboard, focus on the long label, pressed on Home (280 wide)")
                MaterialNavigationDrawer(items: Self.drawerItems, selection: $drawer, width: 280, forcedStates: ["keys": .hover, "long": .focus, "home": .press]).frame(height: 840)
            }
        }
    }

    // MARK: Overlays

    /// A dialog or a sheet on the page it would cover, under its scrim.
    private func stage<Over: View>(width: CGFloat = 600, height: CGFloat, alignment: Alignment = .center, @ViewBuilder _ over: () -> Over) -> some View {
        ZStack(alignment: alignment) {
            Rectangle().fill(Color.material(.surface))
            VStack(alignment: .leading, spacing: 8) {
                Text("Pointer").perchFont(.title3)
                Text("Speed, acceleration and momentum").perchFont(.callout).foregroundStyle(Color.perchSecondary)
                MaterialListItem(headline: "Keep Awake", supporting: "Stops the Mac sleeping")
                MaterialListItem(headline: "Mirror", supporting: "Show the camera")
            }
            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(Color.material(MaterialScrimMetrics.role).opacity(MaterialScrimMetrics.opacity))
            over()
        }
        .frame(width: width * galleryScale, height: height * galleryScale)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private static let menuItems: [MaterialMenuItem<String>] = [
        MaterialMenuItem(id: "slow", title: "Slow", systemImage: "tortoise"),
        MaterialMenuItem(id: "medium", title: "Medium", systemImage: "gauge.with.dots.needle.50percent", supporting: "The default"),
        MaterialMenuItem(id: "fast", title: "Fast", systemImage: "hare"),
        MaterialMenuItem(id: "turbo", title: "Turbo", systemImage: "bolt", isEnabled: false),
        MaterialMenuItem(id: "long", title: "Keyboard shortcuts and automation macros"),
    ]

    @ViewBuilder private var overlays: some View {
        title("Dialog: plain, with an icon, destructive (Cancel is the default), a 40 character title, focus on Confirm")
        VStack(alignment: .leading, spacing: 20) {
            stage(height: 280) {
                MaterialDialog(title: "Reset pointer settings?", message: "Speed, acceleration and momentum go back to how Perch ships them. Your other settings stay as they are.",
                               confirm: MaterialDialogAction("Reset"), dismiss: MaterialDialogAction("Cancel"), forcedFocus: .confirm, takesFocus: false)
            }
            stage(height: 280) {
                MaterialDialog(title: "Forget this mouse?", message: "Its buttons, gestures and photo go too. You can undo this for ten seconds.", systemImage: "trash",
                               confirm: MaterialDialogAction("Forget"), dismiss: MaterialDialogAction("Cancel"), isDestructive: true, forcedFocus: .dismiss, takesFocus: false)
            }
        }
        VStack(alignment: .leading, spacing: 20) {
            stage(height: 280) {
                MaterialDialog(title: Self.longTitle, message: "A dialog with a title that is exactly forty characters long, to see it wrap.",
                               confirm: MaterialDialogAction("OK"), takesFocus: false)
            }
            stage(height: 280) {
                MaterialDialog(title: "Backed up", message: "Your settings are saved.", confirm: MaterialDialogAction("OK"), forcedFocus: nil, takesFocus: false)
            }
        }

        title("Snackbar: message, Undo, close button, two lines, a 40 character message; the action in hover, focus, pressed")
        VStack(alignment: .leading, spacing: 12) {
            MaterialSnackbar(message: "Backed up")
            MaterialSnackbar(message: "Deleted Coding", systemImage: "trash", action: .undo {})
            MaterialSnackbar(message: "Deleted Coding", action: .undo {}, forcedActionState: .hover)
            MaterialSnackbar(message: "Deleted Coding", action: .undo {}, showsDismiss: true, forcedActionState: .focus)
            MaterialSnackbar(message: "Deleted Coding", action: .undo {}, showsDismiss: true, forcedActionState: .press)
            MaterialSnackbar(message: Self.longTitle)
            MaterialSnackbar(message: "Keep Awake restored (until 6 pm). It will turn itself off when you close the lid, then wake the display again.",
                             systemImage: "sun.max", action: SnackbarAction(title: "Turn off") {}, showsDismiss: true)
        }.frame(width: 520)

        title("Menu: the button (rest, hover, focus, open, disabled) and the list")
        HStack(alignment: .top, spacing: 14) {
            MaterialMenu(label: "Pointer speed", items: Self.menuItems, selection: $menuChoice, width: 150 * galleryScale)
            MaterialMenu(label: "Pointer speed", items: Self.menuItems, selection: $menuChoice, width: 150 * galleryScale, forcedState: .hover)
            MaterialMenu(label: "Pointer speed", items: Self.menuItems, selection: $menuChoice, width: 150 * galleryScale, forcedState: .focus)
            MaterialMenu(label: "Pointer speed", items: Self.menuItems, selection: $menuChoice, width: 150 * galleryScale, forcedOpen: true)
            MaterialMenu(label: "Pointer speed", items: Self.menuItems, selection: $menuChoice, width: 150 * galleryScale).disabled(true)
        }
        HStack(alignment: .top, spacing: 14) {
            MaterialMenu(label: "Shortcut set", items: Self.menuItems, selection: $menuLong, width: 260 * galleryScale)
        }
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 4) {
                caption("chosen: Medium; keyboard highlight on Fast")
                MaterialMenuPopup(items: Self.menuItems, selection: "medium", label: "Pointer speed", forcedHighlight: 2, forcedKeyboard: true, takesFocus: false)
                    .frame(width: 280 * galleryScale, height: (5 * 46 + 30) * galleryScale)
                    .padding(MaterialMenuPopupMetrics.shadowInset)
            }
            VStack(alignment: .leading, spacing: 4) {
                caption("pointer hover on Slow; nothing chosen")
                MaterialMenuPopup(items: Array(Self.menuItems.prefix(3)), selection: nil, label: "Pointer speed", forcedHighlight: 0, forcedKeyboard: false, takesFocus: false)
                    .frame(width: 220 * galleryScale, height: (3 * 46 + 36) * galleryScale)
                    .padding(MaterialMenuPopupMetrics.shadowInset)
            }
        }

        title("Tooltip: short and long")
        HStack(alignment: .top, spacing: 20) {
            MaterialTooltipBubble(text: "Open settings")
            MaterialTooltipBubble(text: "Turns Keep Awake on for as long as the display stays on, and off again when you close the lid.", width: MaterialTooltipMetrics.maxWidth)
        }
        .frame(height: 70 * galleryScale, alignment: .topLeading)

        title("Sheet: centred, side, bottom (each over its page and scrim)")
        HStack(alignment: .top, spacing: 20) {
            stage(width: 500, height: 360) {
                MaterialSheet(title: "Edit Home tiles", kind: .centred, onClose: {}, takesFocus: false) { sheetBody }
                    .frame(width: 440 * galleryScale)
            }
            stage(width: 500, height: 360, alignment: .trailing) {
                MaterialSheet(title: Self.longTitle, kind: .side, onClose: {}, takesFocus: false) { sheetBody }
                    .frame(width: 280 * galleryScale)
            }
        }
        stage(width: 600, height: 340, alignment: .bottom) {
            MaterialSheet(title: "Quick actions", kind: .bottom, onClose: {}, takesFocus: false) { sheetBody }
                .frame(width: 480 * galleryScale, height: 230 * galleryScale)
        }
    }

    private var sheetBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose which tiles show on Home.").perchFont(.callout).foregroundStyle(Color.perchSecondary)
            MaterialListItem(headline: "Keep Awake", supporting: "Stops the Mac sleeping", leading: { MaterialListIcon(systemImage: "sun.max") })
            MaterialListItem(headline: "Mirror", supporting: "Show the camera", leading: { MaterialListIcon(systemImage: "camera") })
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
    }
}
