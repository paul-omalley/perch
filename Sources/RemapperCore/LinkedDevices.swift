import Foundation

/// A page inside one device's workspace. Everything on it is for one device (or, for a keyboard with a trackball, for
/// the keyboard or the ball: see `LinkedDevices.target`).
public enum DevicePage: String, CaseIterable, Identifiable, Sendable {
    case settings, buttons, effects
    /// A keyboard's pages.
    case keys, macros, menus
    /// A Vial keyboard's own settings (from its definition), and its tap dance, combo, key override and alt repeat slots.
    case vialSettings, dynamicEntries
    /// Vial's standard QMK settings (auto shift, tap-hold, combo term and so on), for those the keyboard reports.
    case vialAdvanced
    /// Tests that watch the keyboard: the matrix tester of a Vial or VIA keyboard.
    case keyTester
    /// Every device has a history of its settings.
    case history
    /// The trackpad's gestures and what each does.
    case trackpad
    /// Battery, speed tests and key use.
    case health
    /// Which firmware a keyboard runs, and updating it where Perch can.
    case firmware
    /// The same two pages for the trackball of a keyboard that has one, which keeps its own settings and history.
    case trackballHealth, trackballHistory

    public var id: String { rawValue }
}

/// One group of pages in the sidebar.
public struct WorkspaceSection: Equatable, Sendable {
    /// The heading, or nil for the device's own name.
    public var heading: String?
    public var pages: [DevicePage]
}

/// Keyboards with a trackball built in (the Keyball61), which Perch shows as one device. The keyboard (`kbd-5957-0100`)
/// and its ball (`usb-5957-0100`, a mouse with the same USB IDs) stay two kinds, so bindings and settings are stored and
/// synced exactly as before and the engine still names the ball's mouse events after the mouse kind. Only what the
/// window shows is joined: one card on Home, one entry in the sidebar, the keyboard's pages with a "Trackball" group
/// of the mouse pages after them. The boards are listed in `VIADefinition.boardsWithPointer`.
public enum LinkedDevices {
    /// The mouse kind of a keyboard that has a trackball built in.
    public static func trackball(of keyboard: DeviceKind) -> DeviceKind? {
        guard keyboard.isKeyboard, let ids = usbIDs(of: keyboard, prefix: "kbd-"),
              VIADefinition.hasPointingDevice(vendorID: ids.vendorID, productID: ids.productID) else { return nil }
        return DeviceKind.custom(vendorID: ids.vendorID, productID: ids.productID)
    }

    /// The keyboard kind of a mouse that is really a keyboard's trackball.
    public static func keyboard(of mouse: DeviceKind) -> DeviceKind? {
        guard !mouse.isKeyboard, let ids = usbIDs(of: mouse, prefix: "usb-"),
              VIADefinition.hasPointingDevice(vendorID: ids.vendorID, productID: ids.productID) else { return nil }
        return DeviceKind.keyboard(vendorID: ids.vendorID, productID: ids.productID)
    }

    /// The kinds that make up one device on Home: the device itself, then its trackball if it has one.
    public static func parts(of kind: DeviceKind) -> [DeviceKind] {
        [kind] + (trackball(of: kind).map { [$0] } ?? [])
    }

    /// The devices to list on Home: a trackball is left out when its keyboard is in the list, since the keyboard's
    /// card stands for both. On its own (no keyboard found) it is listed as the mouse it is.
    public static func homeDevices(_ kinds: [DeviceKind]) -> [DeviceKind] {
        let present = Set(kinds)
        return kinds.filter { kind in keyboard(of: kind).map { !present.contains($0) } ?? true }
    }

    /// Whether a device is connected: a keyboard with a trackball counts when either half is.
    public static func isConnected(_ kind: DeviceKind, among connected: Set<DeviceKind>) -> Bool {
        parts(of: kind).contains { connected.contains($0) }
    }

    /// The pages in the sidebar for a device. A keyboard with a trackball gets its mouse pages in a second group.
    public static func sections(for kind: DeviceKind, keyboardHasMenus: Bool, vialSettings: Bool = false, dynamicEntries: Bool = false, vialAdvanced: Bool = false) -> [WorkspaceSection] {
        if kind.isTrackpad { return [WorkspaceSection(heading: nil, pages: [.trackpad, .effects])] }
        guard kind.isKeyboard else {
            return [WorkspaceSection(heading: nil, pages: [.settings, .buttons, .effects, .health, .history])]
        }
        // Lighting and settings only if the keyboard's definition has menus Perch can show.
        var keyboardPages: [DevicePage] = [.keys, .macros]
        if dynamicEntries { keyboardPages.append(.dynamicEntries) }
        if vialSettings { keyboardPages.append(.vialSettings) }
        if vialAdvanced { keyboardPages.append(.vialAdvanced) }
        if keyboardHasMenus { keyboardPages.append(.menus) }
        keyboardPages += [.keyTester, .firmware, .health, .history]
        var sections = [WorkspaceSection(heading: nil, pages: keyboardPages)]
        if trackball(of: kind) != nil {
            sections.append(WorkspaceSection(heading: trackballHeading, pages: [.settings, .buttons, .effects, .trackballHealth, .trackballHistory]))
        }
        return sections
    }

    /// Every page a device has, in sidebar order.
    public static func pages(for kind: DeviceKind, keyboardHasMenus: Bool, vialSettings: Bool = false, dynamicEntries: Bool = false, vialAdvanced: Bool = false) -> [DevicePage] {
        sections(for: kind, keyboardHasMenus: keyboardHasMenus, vialSettings: vialSettings, dynamicEntries: dynamicEntries, vialAdvanced: vialAdvanced).flatMap(\.pages)
    }

    public static let trackballHeading = "Trackball"

    /// The device a page works on. On a keyboard with a trackball the mouse pages work on the ball's mouse kind (its
    /// bindings, per-app profiles and settings), and the rest on the keyboard. Everywhere else it is the device itself.
    public static func target(of page: DevicePage, in kind: DeviceKind) -> DeviceKind {
        guard let ball = trackball(of: kind) else { return kind }
        switch page {
        case .settings, .buttons, .effects, .trackballHealth, .trackballHistory: return ball
        default: return kind
        }
    }

    /// Whether a page of this device is about its trackball.
    public static func isTrackballPage(_ page: DevicePage, in kind: DeviceKind) -> Bool {
        let target = target(of: page, in: kind)
        return target != kind
    }

    private static func usbIDs(of kind: DeviceKind, prefix: String) -> (vendorID: Int, productID: Int)? {
        guard kind.rawValue.hasPrefix(prefix) else { return nil }
        let parts = kind.rawValue.dropFirst(prefix.count).split(separator: "-")
        guard parts.count == 2, let v = Int(parts[0], radix: 16), let p = Int(parts[1], radix: 16) else { return nil }
        return (v, p)
    }
}
