import Foundation
import RemapperCore
import SwiftUI

/// What Search can find, built from the hand-kept catalogue (`SearchCatalog`: every page and about seventy settings) and from what exists right
/// now: the automation commands, the saved workspaces and the known devices with their pages. The matching and ranking are in RemapperCore.
@MainActor
enum SearchIndex {
    static func build(store: SettingsStore) -> [SearchEntry] {
        var entries = SearchCatalog.all
        entries += SearchCatalog.commandEntries()
        entries += SearchCatalog.sceneEntries(store.config.scenes)
        entries += SearchCatalog.deskKvmEntries(store.config.deskKvm.presets)
        entries += SearchCatalog.workspaceEntries(store.config.workspaces)
        entries += deviceEntries(store.knownDevices, connected: { store.isConnected($0) })
        return entries
    }

    /// A device, each of its pages, and (for a mouse) where its pointer resolution is.
    static func deviceEntries(_ devices: [DeviceKind], connected: (DeviceKind) -> Bool) -> [SearchEntry] {
        var out: [SearchEntry] = []
        for kind in devices {
            let symbol = kind.isKeyboard ? "keyboard" : (kind.isTrackpad ? "hand.tap" : "computermouse")
            let family = kind.isKeyboard ? "keyboard" : (kind.isTrackpad ? "trackpad" : "mouse")
            out.append(SearchEntry(id: "device:\(kind.rawValue)", title: kind.title, keywords: [family, "device"], breadcrumb: [SearchCatalog.devices],
                                   destination: .device(kind.rawValue, page: nil), kind: .device, symbol: symbol))
            for section in SettingsPage.sections(for: kind) {
                for page in section.pages {
                    out.append(SearchEntry(id: "device:\(kind.rawValue):\(page.rawValue)", title: "\(kind.title): \(page.title)", keywords: [family, page.title],
                                           breadcrumb: [SearchCatalog.devices, kind.title], destination: .device(kind.rawValue, page: page.rawValue),
                                           kind: .device, symbol: page.symbol))
                }
            }
            // Where the pointer resolution is, only for the mice that are here (the general entry covers the rest).
            if !kind.isKeyboard, !kind.isTrackpad, connected(kind) {
                out.append(SearchEntry(id: "device:\(kind.rawValue):dpi", title: "\(kind.title): pointer resolution", keywords: ["dpi", "cpi", "sensitivity", "pointer speed"],
                                       breadcrumb: [SearchCatalog.devices, kind.title, "Settings"], destination: .device(kind.rawValue, page: "settings"),
                                       anchor: "device.dpi", kind: .device, symbol: "computermouse"))
            }
        }
        return out
    }
}

// MARK: - Going to a result

extension SettingsNavigation {
    /// Opens a Presenting page and scrolls to a row on it.
    @MainActor func openPresenting(_ page: PresentingPage, anchor: String) {
        openPresenting(page)
        SearchFocus.shared.jump(to: anchor)
    }

    /// Opens the place a result names. A command is not a place: the palette runs it instead.
    func route(_ destination: SearchDestination) {
        switch destination {
        case .home: goLanding()
        case .hub(let name): if let hub = HomeHub(rawValue: name) { openHub(hub) }
        case .page(let name): openPage(named: name)
        case .device(let raw, let pageName):
            let kind = DeviceKind(raw)
            open(kind)
            if let pageName, let p = SettingsPage(rawValue: pageName) { page = p }
        case .command: break
        }
    }

    private func openPage(named name: String) {
        switch name {
        case "effects": openEffects()
        case "pointer": openPointer()
        case "wheel": openWheel()
        case "macros": openMacros()
        case "backup": openBackup()
        case "keystrokes": openKeystrokes()
        case "automation": openAutomation()
        case "keyTester": openKeyTester()
        case "typingTest": openTypingTest()
        case "perchSettings": openPerchSettings()
        case "keepAwake": openPresenting(.keepAwake)
        case "desktop": openPresenting(.desktop)
        case "mirror": openPresenting(.mirror)
        case "pointerTools": openPresenting(.pointerTools)
        case "alwaysOnTop": openPresenting(.alwaysOnTop)
        case "scenes": openPresenting(.scenes)
        case "workspaces": openPresenting(.workspaces)
        case "zoomDraw": openPresenting(.zoomDraw)
        case "teleprompter": openPresenting(.teleprompter)
        case "talkTimer": openPresenting(.talkTimer)
        case "deskKvm": openPresenting(.deskKvm)
        case "audio": openPresenting(.audio)
        case "keyboard": openPresenting(.keyboard)
        default: break
        }
    }
}

// MARK: - What was chosen lately

/// The recent choices, kept in the app's preferences (a line of ids). In the photographing modes nothing is saved, so a picture never
/// changes the real preferences.
@MainActor
enum SearchRecentsStore {
    private static let key = "searchRecents"
    /// In the photographing modes a few made-up recents, so the empty palette is not bare.
    private static var memory = SearchRecents(ids: ["setting:ring.size", "page:mirror", "command:keep-awake.toggle"])
    private static var saves: Bool { !HomeDemo.active }

    static var recents: SearchRecents {
        get { saves ? SearchRecents(encoded: UserDefaults.standard.string(forKey: key)) : memory }
        set { if saves { UserDefaults.standard.set(newValue.encoded, forKey: key) } else { memory = newValue } }
    }

    static func record(_ id: String) {
        var r = recents
        r.record(id)
        recents = r
    }
}
