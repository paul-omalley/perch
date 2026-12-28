import AppKit
import RemapperCore
import SwiftUI

/// Pictures of the Material look, made without starting Perch: `TrackballRemapper --material-snapshot <folder>` (handled at the top
/// of main.swift, before anything else runs) draws a few pages offscreen and writes them as PNGs, then exits.
///
/// What it never does: start the engine, the event tap, a HID manager or any service; read or write the configuration file (the
/// pages get a throwaway `SettingsStore` built in memory from the defaults, with no `onChange`, so an edit could not be saved even if
/// one happened); write the log (`Log.writesToFile` is turned off first, because the log ignores a HOME override); write to
/// UserDefaults (the font and colour stores are only read, and the font is forced so the saved choice does not matter); or show a
/// window (the pages are drawn in a borderless window that is never ordered on screen, and the app is a prohibited, Dock-less process).
///
/// Each picture is drawn with an explicit scheme (light or dark, standard or high contrast, the Perch green seed), a width, and
/// optionally the largest Dynamic Type size, through `perchWindowRoot(scheme:)`, the same root the real windows use.
@MainActor
enum MaterialSnapshot {
    struct Variant {
        var dark: Bool
        var contrast: MaterialContrast = .standard
        var width: CGFloat
        var height: CGFloat
        var largestText = false
        /// The palette style the scheme is made with (the gallery draws both).
        var style: PaletteStyle = .vivid
        /// Reduce Motion on: the components draw as they do when the person has asked for no motion.
        var reduceMotion = false
        /// 0 means "as tall as the content is" (measured), for the gallery, whose sections have no fixed height.
        var fitsHeight: Bool { height <= 0 }

        var suffix: String {
            "\(dark ? "dark" : "light")\(contrast == .high ? "-high" : "")\(style == .soft ? "-soft" : "")\(reduceMotion ? "-reducemotion" : "")-\(Int(width))\(largestText ? "-largetext" : "")"
        }
    }

    /// The pages pictured: Home, a Form page (Keep Awake), Perch Settings (it holds the Appearance, Colour and Font sections), and a
    /// sheet (the Home Edit sheet, drawn on the sheet surface).
    private enum Subject: String, CaseIterable {
        case home, keepAwake = "keep-awake", appearance, sheet = "sheet-home-edit"

        var height: CGFloat {
            switch self {
            case .home: return 800
            case .keepAwake: return 900
            case .appearance: return 2300
            case .sheet: return 760
            }
        }
    }

    /// Draws every picture into `folder` and returns the process exit status (0 when every PNG was written).
    static func run(into folder: URL, fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system          // the default face (Roboto Flex), whatever this Mac has saved
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        // The other bundled faces, so the font picker's samples are drawn in themselves (from the same folder as Roboto Flex).
        if let folder = fontFile?.deletingLastPathComponent(),
           let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            registerFaces(in: files)
        }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }

        var variants: [(Subject, Variant)] = []
        for subject in Subject.allCases {
            for dark in [false, true] {
                let widths: [CGFloat] = subject == .sheet ? [640] : [640, 1280]
                for width in widths { variants.append((subject, Variant(dark: dark, width: width, height: subject.height))) }
                variants.append((subject, Variant(dark: dark, width: 640, height: subject.height, largestText: true)))
            }
        }
        for subject in [Subject.home, .keepAwake] {
            for dark in [false, true] { variants.append((subject, Variant(dark: dark, contrast: .high, width: 640, height: subject.height))) }
        }

        var failures = 0
        for (subject, variant) in variants {
            let url = folder.appendingPathComponent("\(subject.rawValue)-\(variant.suffix).png")
            if write(view(for: subject), variant: variant, sheet: subject == .sheet, to: url) { print(url.path) } else { failures += 1 }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }

    /// Draws the button pages (`MaterialButtonGallery`) into `folder`: light and dark, at standard contrast and with Increase Contrast, one
    /// picture per page. Same rules as `run`: nothing starts, nothing is read or written outside `folder`.
    static func runButtons(into folder: URL, fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        var failures = 0
        for page in MaterialButtonGallery.Page.allCases {
            for dark in [false, true] {
                for contrast in [MaterialContrast.standard, .high] {
                    let variant = Variant(dark: dark, contrast: contrast, width: 1100, height: page.height)
                    let url = folder.appendingPathComponent("\(page.rawValue)-\(variant.suffix).png")
                    if write(MaterialButtonGallery(page: page), variant: variant, to: url) { print(url.path) } else { failures += 1 }
                }
            }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }

    /// Draws the selection, input, list and progress pages (`MaterialInputGallery`) into `folder`: light and dark, at standard contrast and with
    /// Increase Contrast, one picture per page. Same rules as `run`: nothing starts, nothing is read or written outside `folder`.
    static func runInputs(into folder: URL, fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        var failures = 0
        for page in MaterialInputGallery.Page.allCases {
            for dark in [false, true] {
                for contrast in [MaterialContrast.standard, .high] {
                    let variant = Variant(dark: dark, contrast: contrast, width: 1100, height: page.height)
                    let url = folder.appendingPathComponent("\(page.rawValue)-\(variant.suffix).png")
                    if write(MaterialInputGallery(page: page), variant: variant, to: url) { print(url.path) } else { failures += 1 }
                }
            }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }

    /// Draws the container and navigation pages (`MaterialContainerGallery`) into `folder`: light and dark, at standard contrast and with Increase
    /// Contrast, one picture per page. Same rules as `run`: nothing starts, nothing is read or written outside `folder`.
    static func runContainers(into folder: URL, fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        var failures = 0
        for page in MaterialContainerGallery.Page.allCases {
            for dark in [false, true] {
                for contrast in [MaterialContrast.standard, .high] {
                    let variant = Variant(dark: dark, contrast: contrast, width: 1100, height: page.height)
                    let url = folder.appendingPathComponent("\(page.rawValue)-\(variant.suffix).png")
                    if write(MaterialContainerGallery(page: page), variant: variant, to: url) { print(url.path) } else { failures += 1 }
                }
            }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }

    /// One picture of the components gallery: a section, in a look.
    struct GalleryShot {
        let section: MaterialGalleryContent.Section
        let variant: Variant
        var fileName: String { "gallery-\(section.rawValue)-\(variant.suffix).png" }
    }

    /// The pictures of the gallery matrix, in the order they are drawn. Every section is drawn in
    ///   - light and dark, at standard contrast and with Increase Contrast, at the default text size and the largest (Vivid);
    ///   - the Soft palette, light and dark, at the default text size and the largest, at standard contrast;
    ///   - Reduce Motion on, light, standard contrast, default text size.
    /// Width is the width the gallery lays out at for the text size (`MaterialGalleryContent.layoutWidth`) plus its padding; height is measured.
    static func galleryMatrix(sections: [MaterialGalleryContent.Section]) -> [GalleryShot] {
        func width(largest: Bool) -> CGFloat { MaterialGalleryContent.layoutWidth(forTextSize: largest ? .accessibility5 : .large).rounded() + 48 }
        var shots: [GalleryShot] = []
        for section in sections {
            for dark in [false, true] {
                for contrast in [MaterialContrast.standard, .high] {
                    for largest in [false, true] {
                        shots.append(GalleryShot(section: section, variant: Variant(dark: dark, contrast: contrast, width: width(largest: largest), height: 0, largestText: largest)))
                    }
                }
                for largest in [false, true] {
                    shots.append(GalleryShot(section: section, variant: Variant(dark: dark, width: width(largest: largest), height: 0, largestText: largest, style: .soft)))
                }
            }
            shots.append(GalleryShot(section: section, variant: Variant(dark: false, width: width(largest: false), height: 0, reduceMotion: true)))
        }
        return shots
    }

    /// Draws the components gallery (`MaterialGalleryContent`, one picture per section per look, see `galleryMatrix`) into `folder` and prints each path.
    /// `only` names the sections to draw (all when empty). Same rules as `run`: nothing starts, nothing is read or written outside `folder`.
    static func runGallery(into folder: URL, fontFile: URL?, only: [String]) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        if let fonts = fontFile?.deletingLastPathComponent(), let files = try? FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil) {
            registerFaces(in: files)
        }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        let sections = MaterialGalleryContent.Section.allCases.filter { only.isEmpty || only.contains($0.rawValue) }
        if sections.isEmpty { print("no section is called any of: \(only.joined(separator: ", ")); the sections are \(MaterialGalleryContent.Section.allCases.map(\.rawValue).joined(separator: ", "))"); return 1 }
        var failures = 0
        for shot in galleryMatrix(sections: sections) {
            let url = folder.appendingPathComponent(shot.fileName)
            let view = MaterialGalleryContent(section: shot.section, seed: .perchGreen).padding(24)
            if write(view, variant: shot.variant, to: url) { print(url.path) } else { failures += 1 }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }

    /// The screens `--material-snapshot-shell` draws: the real shell (`SettingsShell`) with demo data, at each width.
    enum ShellScreen: String, CaseIterable {
        case home, presenting = "hub-presenting", keepAwake = "keep-awake", keepAwakeScrolled = "keep-awake-scrolled", buttons, buttonsSheet = "buttons-sidesheet",
             buttonsPaneHidden = "buttons-pane-hidden", mx4Buttons = "mx4-buttons", search, gallery,
             // MX4 Task 19: the MX Master 4's haptic panel (0x1A0) bound to the default Actions Ring, its editor in the pane (in the side sheet below 900).
             ringEditor = "ring-editor",
             // The gesture editor in each style: a mouse's (the MX Master 4's haptic panel on Window navigation) and a trackball's (the IST Pro's fourth control).
             gestureMouse = "gesture-mouse", gestureBall = "gesture-ball",
             // Home with the demo data (`HomeDemo.pictures`): many devices, tiles lit, two attention cards; paused; and no quick actions chosen.
             homeDemo = "home-demo", homePaused = "home-paused", homeEmpty = "home-empty",
             // Task 13 (device pages): Home and Your devices with a new mouse found (the tonal new-device card), a device's Settings page (the MX Master 3S
             // with demo status), the IST Pro's Settings page, and the mouse set-up form (in a stand-in for its sheet).
             homePending = "home-pending", devices, deviceSettings = "device-settings", mx4Settings = "mx4-settings", istProSettings = "istpro-settings", mouseSetup = "mouse-setup",
             // The shared action picker and parameter editor as the Trackpad page's gesture popover (a native form) and the Macros page's step editor
             // (a plain stack) draw them: native, with their own titles (Task 13 fix I1).
             sharedEditors = "shared-editors",
             // Task 13 part 2 (pointer pages): Wheel & Scrolling (smooth scrolling and inertia switched on, so every item shows), Pointer Speed, the shared
             // Effects page, a device's Effects page (with its slow pointer), the cursor ring's page (with its pinned preview) and the magnifier's, the
             // Trackpad page (demo state: watching, two fingers, Coast on, one gesture set; the real pad is never read), and the haptic pattern grid.
             wheel, pointer, effects, effectsDevice = "effects-device", effectsRing = "effects-ring", effectsMagnifier = "effects-magnifier", trackpad, haptics,
             // Fix I1: a section of three and a section of one, every item drawn focused, so the focus ring is seen whole at the first, middle, last and only item.
             listFocus = "list-focus",
             // Task 13 part 3 (the device system pages), all with made-up state (`SystemPagesDemo`): nothing is read from a keyboard or a mouse and nothing is
             // written. Firmware: a newer file chosen (ready), an older file with its doubts, in update mode and checked, flashing, failed, finished, a
             // keyboard Perch does not flash, no keyboard on the cable, and Perch reading it.
             firmware, firmwareDoubt = "firmware-doubt", firmwareWrite = "firmware-write", firmwareFlashing = "firmware-flashing", firmwareFailed = "firmware-failed",
             firmwareFinished = "firmware-finished", firmwareOther = "firmware-other", firmwareUnavailable = "firmware-unavailable", firmwareChecking = "firmware-checking",
             // Health: a mouse with a month of battery and a report rate result, a low battery and a failed test, nothing yet, a test under way, a keyboard with key
             // use counted (heatmap, ranked keys, a switch that types twice), with nothing counted yet, and with key use off.
             health, healthLow = "health-low", healthEmpty = "health-empty", healthTesting = "health-testing", healthKeyboard = "health-keyboard",
             healthKeyboardEmpty = "health-keyboard-empty", healthKeyboardOff = "health-keyboard-off",
             // History: a keyboard with snapshots (one chosen), a mouse with snapshots, a restore that read back clean, nothing saved, and a keyboard off its cable.
             history, historyFocus = "history-focus", historyList = "history-list", historyRestored = "history-restored", historyEmpty = "history-empty", historyOffline = "history-offline",
             // Task 14 (the presenting pages), all with made-up state (`PresentingPagesDemo`): nothing starts a camera, overlay, sound, pin, workspace run or audio change.
             awake, awakeOff = "awake-off", desktop, mirror, mirrorNoCamera = "mirror-nocamera", pointerTools = "pointer-tools", pin, pinPermission = "pin-permission",
             zoom, zoomPermission = "zoom-permission", keystrokes, workspaces, workspacesOrder = "workspaces-order", workspacesRunning = "workspaces-running",
             workspacesEmpty = "workspaces-empty", workspacesPermission = "workspaces-permission", workspaceCapture = "workspace-capture", workspaceAdd = "workspace-add",
             workspaceRedesign = "workspace-redesign", workspaceAddApp = "workspace-addapp", audio, audioEmpty = "audio-empty", audioUnavailable = "audio-unavailable",
             // The Keyboard page (the Hyper key): on, with Karabiner running; failed, with a binding on the key and no Accessibility; off.
             hyper, hyperFailed = "hyper-failed", hyperOff = "hyper-off",
             hyperCapsLock = "hyper-capslock", hyperCapsLockStale = "hyper-capslock-stale", hyperShortcut = "hyper-shortcut",
             // Task 15a (the keyboard pages), all on pretend keyboards (`KeyboardPagesDemo`): nothing is sent to any hardware and nothing is written.
             kbKeys = "kb-keys", kbKeysLocked = "kb-keys-locked", kbKeysAlice = "kb-keys-alice", kbKeysOffline = "kb-keys-offline", kbKeysUnplugged = "kb-keys-unplugged",
             kbKeysReading = "kb-keys-reading", kbPicker = "kb-picker", kbSettings = "kb-settings", kbAdvanced = "kb-advanced", kbCombos = "kb-combos",
             kbComboEditor = "kb-combo-editor", kbLighting = "kb-lighting", kbLightingConfig = "kb-lighting-config", kbLightingKeychron = "kb-lighting-keychron",
             kbMacros = "kb-macros", kbMacrosNone = "kb-macros-none", kbTester = "kb-tester", keyTester = "key-tester", keyTesterPermission = "key-tester-permission",
             // Task 15b (the app's own pages), all with made-up state (`AutomationPagesDemo`): nothing reaches the automation server, the Keychain, a backup
             // file, the sync server, login items, a saved preference or System Settings.
             automation, automationOff = "automation-off", backup, backupNew = "backup-new", backupFailed = "backup-failed", backupConflicts = "backup-conflicts",
             backupConnection = "backup-connection", backupFirstSync = "backup-firstsync", backupConflictSheet = "backup-conflict-sheet", backupRestore = "backup-restore",
             perchSettings = "perch-settings", perchSettingsMissing = "perch-settings-missing",
             // Task 15b part 2: Macros (three macros; one playing with Accessibility off; none), the Typing Test (under way; finished, with a history) and the
             // Welcome window (in a stand-in for its own window, 540 wide; also with Accessibility not yet allowed and Logi Options+ running).
             macros, macrosRunning = "macros-running", macrosEmpty = "macros-empty", typing, typingResults = "typing-results", welcome, welcomeMissing = "welcome-missing"

        /// The system pages that are also pictured in the Soft palette (the spot-check of the second palette style).
        var wantsSoft: Bool { isHome || self == .mx4Settings || self == .kbKeys || self == .kbLighting || self == .kbMacros || self == .firmware || self == .firmwareFinished || self == .history || self == .historyFocus || self == .awake || self == .workspaces || self == .audio
            || self == .automation || self == .backup || self == .perchSettings || self == .macros || self == .typingResults }
        /// The app's own pages' scene (Task 15b), if this is one.
        var automationScene: AutomationPagesDemo.Scene? { AutomationPagesDemo.Scene(rawValue: rawValue) }
        /// The presenting pages' scene, if this is one.
        var presentingScene: PresentingPagesDemo.Scene? { PresentingPagesDemo.Scene(rawValue: rawValue) }
        /// The keyboard pages' scene, if this is one.
        var keyboardScene: KeyboardPagesDemo.Scene? { KeyboardPagesDemo.Scene(rawValue: rawValue) }
        /// Drawn on its own at its own size (a sheet's stand-in), at the first width only.
        var isStandIn: Bool { presentingScene?.isSheet == true || keyboardScene?.isSheet == true || automationScene?.isSheet == true }
        var isHome: Bool { self == .home || self == .homeDemo || self == .homePaused || self == .homeEmpty || self == .homePending }
        /// The demo mouse that has just been plugged in (not set up): nothing about it is saved or sent anywhere.
        static let pendingMouse = DetectedMouse(vendorID: 0x1234, productID: 0xABCD, name: "Rodent 3 Pro", maker: "Acme", buttonCount: 6, hasScrollWheel: true, transport: "USB")
    }

    /// The widths every shell screen is drawn at: the least window (640, medium: the rail), 900 (expanded: the expanded rail and, on the Buttons page,
    /// the supporting pane), 1280 (large: still the expanded rail, with the pane) and 1700 (extra large: the drawer).
    static let shellWidths: [CGFloat] = [640, 900, 1280, 1700]

    /// Builds the shell on one screen with a throwaway store: the MX Master 3S connected (with a battery), the default buttons, nothing saved.
    static func shellView(_ screen: ShellScreen, width: CGFloat) -> AnyView { shellFixture(screen, width: width).view }

    /// The shell on one screen with its navigation and store, for the pictures and for the shell's keyboard check.
    /// `actions` nil is `inertActions` (a default argument is worked out outside the main actor, so it cannot name the main-actor static itself).
    static func shellFixture(_ screen: ShellScreen, width: CGFloat, actions: SettingsActions? = nil) -> (view: AnyView, nav: SettingsNavigation, store: SettingsStore) {
        let actions = actions ?? inertActions
        let store = SettingsStore(config: .default)       // in memory only: no file behind it, no onChange to save through
        store.connectedDevices = [.mxMaster3S, .mxMaster4, .istPro]
        store.logitechStatuses = [LogitechDeviceStatus(id: "demo", kind: .mxMaster3S, name: "MX Master 3S", connection: "Connected over Bolt", batteryPercent: 82),
                                  LogitechDeviceStatus(id: "demo4", kind: .mxMaster4, name: "MX Master 4", modelID: 0xB042, connection: "Connected over Bluetooth", batteryPercent: 60)]
        SettingsNavigation.initialGeneral = false
        SettingsNavigation.initialPresenting = nil
        SettingsNavigation.initialGallery = false
        let nav = SettingsNavigation()
        SearchPaletteHost.pictureQuery = nil
        HomeDemo.pictures = nil
        EffectsTab.initialPage = nil
        TrackpadPictures.active = false
        SystemPagesPictures.reset()
        PresentingPictures.reset()
        KeyboardPictures.reset()
        if let scene = screen.keyboardScene {
            KeyboardPagesDemo.apply(scene, store: store, nav: nav)
            if scene.isSheet { return (KeyboardPagesDemo.sheetView(scene).view, nav, store) }
            return (AnyView(SettingsShell(store: store, nav: nav, actions: actions, initialWidth: width)), nav, store)
        }
        AutomationPictures.reset()
        if let scene = screen.automationScene {
            AutomationPagesDemo.apply(scene, store: store, nav: nav)
            if scene.isSheet { return (AutomationPagesDemo.sheetView(scene).view, nav, store) }
            return (AnyView(SettingsShell(store: store, nav: nav, actions: actions, initialWidth: width)), nav, store)
        }
        if let scene = screen.presentingScene {
            PresentingPagesDemo.apply(scene, to: store)
            if scene.isSheet {
                let sheet = PresentingPagesDemo.sheetView(scene, store: store)
                return (sheet.view, nav, store)
            }
            if let page = scene.page { let hub: HomeHub
                switch page {
                case .keyboard, .pointerTools: hub = .input
                case .keepAwake, .desktop, .alwaysOnTop, .workspaces: hub = .desktop
                case .audio, .deskKvm: hub = .media
                default: hub = .presenting
                }
                nav.openHub(hub); nav.openPresenting(page) } else { nav.openHub(.presenting); nav.openKeystrokes() }
            return (AnyView(SettingsShell(store: store, nav: nav, actions: actions, initialWidth: width)), nav, store)
        }
        switch screen {
        case .home: break
        case .homeDemo, .homePaused:
            HomeDemo.pictures = HomeDemo.Pictures(attention: screen == .homeDemo, paused: screen == .homePaused)
            HomeDemo.apply(to: store)
        case .homeEmpty: store.config.home.quickActions = []
        case .homePending: store.detectedMice = [ShellScreen.pendingMouse]
        case .devices:
            HomeDemo.pictures = HomeDemo.Pictures(attention: false, paused: false)
            HomeDemo.apply(to: store)
            store.detectedMice = [ShellScreen.pendingMouse]
            nav.openHub(.devices)
        case .deviceSettings:
            var mx = LogitechDeviceStatus(id: "demo", kind: .mxMaster3S, name: "MX Master 3S", connection: "Connected over Bolt", batteryPercent: 82)
            mx.hasDPI = true; mx.dpi = 1600
            mx.hasSmartShift = true; mx.wheelMode = .ratchet; mx.smartShiftThreshold = 12
            mx.hasThumbWheel = true; mx.invertThumbWheel = false
            mx.hasReportRate = true; mx.reportRateIndex = 3; mx.reportRateChoices = [0, 1, 2, 3]
            store.logitechStatuses = [mx]
            nav.openHub(.devices); nav.open(.mxMaster3S); nav.page = .settings
        case .mx4Settings:
            store.logitechStatuses = [MaterialSnapshot.demoMX4Status]
            nav.openHub(.devices); nav.open(.mxMaster4); nav.page = .settings
        case .istProSettings:
            nav.openHub(.devices); nav.open(.istPro); nav.page = .settings
        case .sharedEditors:
            let launch = ButtonRow(actionID: ActionCatalog.launch, target: "/Applications/Notes.app")
            store.config.setRow(ButtonRow(actionID: ActionCatalog.shell, target: "say hello"), for: TrackpadGesture.threeFingerTap.trigger, in: BindingScope(device: .trackpad))
            store.scope = BindingScope(device: .trackpad)
            let view = VStack(alignment: .leading, spacing: 0) {
                // The Trackpad page's gesture editor is Material now (Task 13 part 2); the Macros page's step editor is still native.
                VStack(alignment: .leading, spacing: 8) {
                    Text("Trackpad gesture editor (Material)").font(.headline)
                    TrackpadGestureEditor(gesture: .threeFingerTap, store: store)
                }
                .padding(20).frame(width: 420, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Macro step editor").font(.headline)
                    ActionPicker(row: .constant(launch), defaultID: "", title: "Action")
                    ParameterEditor(row: .constant(launch), globalSlowPercent: 30)
                }
                .padding(20).frame(width: 420, alignment: .leading)
            }
            return (AnyView(view.frame(width: 420)), nav, store)
        case .wheel:
            store.config.sharedWheel.smoothScroll = SmoothScrollSettings(enabled: true)
            store.config.editMomentum(for: nil) { $0.scroll.enabled = true }
            nav.openHub(.input); nav.openWheel()
        case .pointer: nav.openHub(.input); nav.openPointer()
        case .effects, .effectsRing, .effectsMagnifier:
            EffectsTab.initialPage = screen == .effectsRing ? .ring : (screen == .effectsMagnifier ? .magnifier : nil)
            nav.openHub(.presenting); nav.openEffects()
        case .effectsDevice:
            nav.openHub(.devices); nav.open(.mxMaster3S); nav.page = .effects
        case .trackpad:
            TrackpadPictures.active = true
            store.connectedDevices.insert(.trackpad)
            store.config.setRow(ButtonRow(actionID: ActionCatalog.launch, target: "/Applications/Notes.app"), for: TrackpadGesture.threeFingerTap.trigger, in: BindingScope(device: .trackpad))
            store.config.editMomentum(for: .trackpad) { $0.cursor.enabled = true }
            store.scope = BindingScope(device: .trackpad)
            nav.openHub(.devices); nav.open(.trackpad); nav.page = .trackpad
        case .listFocus:
            return (AnyView(PointerAccessibilityCheck.ringProbe()), nav, store)
        case .haptics:
            let view = ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Haptic patterns an MX Master 4 offers (the chosen one is Soft thud)").font(.headline)
                    HapticGridFixture()
                }
                .padding(20)
            }
            return (AnyView(view.frame(width: 520)), nav, store)
        case .mouseSetup:
            let sheet = MaterialSheet(title: MouseSetupSheet.title(editing: nil), kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                MouseSetupSheet(store: store, detected: ShellScreen.pendingMouse, editing: nil) {}
            }.background(.material(MaterialSheetMetrics.container(kind: .centred)))
            return (AnyView(sheet.frame(width: 520)), nav, store)
        case .firmware, .firmwareDoubt, .firmwareWrite, .firmwareFlashing, .firmwareFailed, .firmwareFinished, .firmwareOther, .firmwareUnavailable, .firmwareChecking:
            let scene = SystemPagesDemo.FirmwareScene(rawValue: String(screen.rawValue.dropFirst("firmware".count).drop(while: { $0 == "-" }))) ?? .ready
            SystemPagesPictures.firmware = SystemPagesDemo.firmware(scene)
            openSystemPage(.firmware, keyboard: scene == .other ? .alice : .q1, store: store, nav: nav)
        case .health, .healthLow, .healthEmpty, .healthTesting, .healthKeyboard, .healthKeyboardEmpty, .healthKeyboardOff:
            let scene = SystemPagesDemo.HealthScene(rawValue: screen == .health ? "mouse" : String(screen.rawValue.dropFirst("health-".count))) ?? .mouse
            SystemPagesPictures.health = SystemPagesDemo.health(scene)
            openSystemPage(.health, keyboard: SystemPagesPictures.health?.isKeyboard == true ? .q1 : nil, store: store, nav: nav)
            if scene == .low { store.logitechStatuses = store.logitechStatuses.map { var s = $0; s.batteryPercent = 14; return s } }
        case .history, .historyFocus, .historyList, .historyRestored, .historyEmpty, .historyOffline:
            let scene = SystemPagesDemo.HistoryScene(rawValue: screen == .history ? "entries" : String(screen.rawValue.dropFirst("history-".count))) ?? .entries
            SystemPagesPictures.history = SystemPagesDemo.history(scene)
            openSystemPage(.history, keyboard: scene == .list ? nil : .q1, store: store, nav: nav)
        case .awake, .awakeOff, .desktop, .mirror, .mirrorNoCamera, .pointerTools, .pin, .pinPermission, .zoom, .zoomPermission, .keystrokes, .workspaces, .workspacesOrder,
             .workspacesRunning, .workspacesEmpty, .workspacesPermission, .workspaceCapture, .workspaceAdd, .workspaceRedesign, .workspaceAddApp, .audio, .audioEmpty, .audioUnavailable, .hyper, .hyperFailed, .hyperOff,
             .hyperCapsLock, .hyperCapsLockStale, .hyperShortcut:
            break      // handled above (`presentingScene`)
        case .kbKeys, .kbKeysLocked, .kbKeysAlice, .kbKeysOffline, .kbKeysUnplugged, .kbKeysReading, .kbPicker, .kbSettings, .kbAdvanced, .kbCombos, .kbComboEditor,
             .kbLighting, .kbLightingConfig, .kbLightingKeychron, .kbMacros, .kbMacrosNone, .kbTester, .keyTester, .keyTesterPermission:
            break      // handled above (`keyboardScene`)
        case .automation, .automationOff, .backup, .backupNew, .backupFailed, .backupConflicts, .backupConnection, .backupFirstSync, .backupConflictSheet,
             .backupRestore, .perchSettings, .perchSettingsMissing, .macros, .macrosRunning, .macrosEmpty, .typing, .typingResults, .welcome, .welcomeMissing:
            break      // handled above (`automationScene`)
        case .presenting: nav.openHub(.presenting)
        case .keepAwake, .keepAwakeScrolled: nav.openHub(.presenting); nav.openPresenting(.keepAwake)
        case .buttons, .buttonsSheet, .buttonsPaneHidden:
            nav.openHub(.devices)
            nav.open(.mxMaster3S)
            nav.page = .buttons
            store.scope = BindingScope(device: .mxMaster3S)
            nav.selected = store.layout.controls.dropFirst(3).first?.trigger ?? nav.selected
            nav.detailOpen = screen == .buttonsSheet
            nav.paneHidden = screen == .buttonsPaneHidden
        case .mx4Buttons:
            // The MX Master 4's buttons page, with the haptic panel (pin 6) selected: for checking the pins sit on their controls.
            nav.openHub(.devices)
            nav.open(.mxMaster4)
            nav.page = .buttons
            store.scope = BindingScope(device: .mxMaster4)
            nav.selected = Trigger(.control, LogitechControls.hapticPanel)
        case .ringEditor:
            nav.openHub(.devices)
            nav.open(.mxMaster4)
            nav.page = .buttons
            store.scope = BindingScope(device: .mxMaster4)
            let panel = Trigger(.control, LogitechControls.hapticPanel)
            store.config.setRow(ButtonRow(actionID: ActionCatalog.ring), for: panel, in: store.scope)
            nav.selected = panel
            nav.detailOpen = width < 900
        case .gestureMouse:
            nav.openHub(.devices)
            nav.open(.mxMaster4)
            nav.page = .buttons
            store.scope = BindingScope(device: .mxMaster4)
            let panel = Trigger(.control, LogitechControls.hapticPanel)
            var row = ButtonRow(actionID: ActionCatalog.gesture)
            row.gesture = .mouseDefaults()
            store.config.setRow(row, for: panel, in: store.scope)
            nav.selected = panel
            nav.detailOpen = width < 900
        case .gestureBall:
            nav.openHub(.devices)
            nav.open(.istPro)
            nav.page = .buttons
            store.scope = BindingScope(device: .istPro)
            let control = store.layout.controls.dropFirst(3).first?.trigger ?? nav.selected
            var row = ButtonRow(actionID: ActionCatalog.gesture)
            row.gesture.actions = ["tap": ButtonRow(actionID: "mouseBack"), "left": ButtonRow(actionID: "spaceLeft"), "right": ButtonRow(actionID: "spaceRight")]
            store.config.setRow(row, for: control, in: store.scope)
            nav.selected = control
            nav.detailOpen = width < 900
        case .search:
            nav.openHub(.input)
            SearchPaletteHost.pictureQuery = "zoom"
            nav.paletteOpen = true
        case .gallery: nav.openGallery()
        }
        return (AnyView(SettingsShell(store: store, nav: nav, actions: actions, initialWidth: width)), nav, store)
    }

    /// The MX Master 4 as the live dump (docs/research/tools/mx4-dump/dump-2026-11-19.txt) read it: the haptic capabilities (0x19B0 fn0) and config
    /// (fn1: enabled, strength 40), the wheel (0x2111 fn0 and fn1: tunable, ratchet, SmartShift off, force 75), the panel's force range and its force
    /// (0x19C0 fn1 and fn2: Medium), the battery (0x1004 fn1: 60) and the Easy-Switch channels (0x1814 fn0, 0x1815 fn1). The dump redacts the computers'
    /// names, so the two here are made up and the third channel has none. Nothing is read from or sent to a mouse.
    static var demoMX4Status: LogitechDeviceStatus {
        var mx = LogitechDeviceStatus(id: "demo4", kind: .mxMaster4, name: "MX Master 4", modelID: 0xB042, connection: "Connected over Bolt", batteryPercent: 60)
        mx.hasDPI = true; mx.dpi = 1000
        mx.hasSmartShift = true; mx.smartShiftEnhanced = true; mx.wheelMode = .ratchet; mx.smartShiftThreshold = 255
        mx.hasTunableTorque = true; mx.scrollForce = 75
        mx.smartShiftDefaults = HIDPPSmartShiftCapabilities(payload: [0x01, 0x0A, 0x4B, 0x0E])
        mx.hasThumbWheel = true; mx.invertThumbWheel = false
        mx.hasHaptics = true; mx.hapticsEnabled = true; mx.hapticPowerSave = false; mx.hapticLevel = 40
        mx.hapticCapabilities = HIDPPHapticCapabilities(payload: [0x00, 0x01, 0x00, 0x3C, 0x08, 0x00, 0x7F, 0xFF])
        let force = HIDPPForceButtonCapabilities(payload: [0x00, 0x01, 0x15, 0xC8, 0x1C, 0xF8, 0x11, 0x6D, 0x00])
        mx.forceButton = force; mx.panelForce = 0x15C8
        mx.panelPress = force.flatMap { PanelPressLevel(force: 0x15C8, caps: $0) }
        let entries = [[0x00, 0x01, 0x05, 0x01, 0x0F, 0x18], [0x01, 0x01, 0x04, 0x01, 0x0A, 0x18], [0x02, 0x01, 0x04, 0x01, 0x0F, 0x18]].compactMap { HIDPPHostEntry(payload: $0) }
        if let summary = HIDPPHostSummary(payload: [0x03, 0x00]) {
            mx.easySwitch = EasySwitchStatus.make(summary: summary, entries: entries, names: [0: "Studio Mac", 1: "Travel laptop"])
        }
        return mx
    }

    /// How tall a system page's picture is: the whole page, so every section is seen (the window opens 800 tall; the page scrolls). Nil for any other screen.
    private static func systemHeight(_ screen: ShellScreen, width: CGFloat) -> CGFloat? {
        let narrow = width < 900
        switch screen {
        case .firmware, .firmwareDoubt: return narrow ? 1500 : 1400
        case .firmwareWrite, .firmwareFlashing, .firmwareFailed, .firmwareFinished: return narrow ? 1800 : 1600
        case .firmwareOther, .firmwareUnavailable, .firmwareChecking: return 800
        case .health, .healthLow: return narrow ? 1300 : 1100
        case .healthEmpty, .healthTesting, .healthKeyboardEmpty, .healthKeyboardOff: return 800
        case .healthKeyboard: return narrow ? 2200 : 1900
        case .history, .historyFocus, .historyList, .historyRestored, .historyOffline: return narrow ? 1500 : 1200
        case .historyEmpty: return 800
        case .awake: return narrow ? 1500 : 1300
        case .awakeOff: return narrow ? 1250 : 1100
        case .desktop: return narrow ? 1700 : 1500
        case .mirror: return narrow ? 2300 : 2000
        case .mirrorNoCamera: return narrow ? 2200 : 1900
        case .pointerTools: return narrow ? 2200 : 1900
        case .pin, .pinPermission: return narrow ? 1500 : 1300
        case .zoom, .zoomPermission: return narrow ? 2700 : 2300
        case .keystrokes: return narrow ? 2300 : 2000
        case .workspaces, .workspacesOrder, .workspacesRunning, .workspacesPermission: return narrow ? 1800 : 1500
        case .workspacesEmpty: return 800
        case .audio: return narrow ? 1700 : 1400
        case .audioEmpty, .audioUnavailable: return 800
        case .hyper, .hyperFailed, .hyperCapsLock, .hyperCapsLockStale: return narrow ? 1500 : 1200
        case .hyperShortcut: return narrow ? 1800 : 1500
        case .hyperOff: return 900
        default: return nil
        }
    }

    /// The made-up keyboards the system pages' pictures stand on (registered in memory by `HomeDemo.apply`; the registry is never saved from there).
    enum SystemDemoKeyboard {
        case q1, alice
        var kind: DeviceKind { self == .q1 ? DeviceKind.keyboard(vendorID: 0x3434, productID: 0x0610) : DeviceKind.keyboard(vendorID: 0x4F57, productID: 0x4110) }
    }

    /// Opens a device's page in the shell for a picture: a made-up keyboard (or the MX Master 3S when `keyboard` is nil) on the page asked for.
    private static func openSystemPage(_ page: DevicePage, keyboard: SystemDemoKeyboard?, store: SettingsStore, nav: SettingsNavigation) {
        HomeDemo.pictures = HomeDemo.Pictures(attention: false, paused: false)
        HomeDemo.apply(to: store)
        nav.openHub(.devices)
        nav.open(keyboard?.kind ?? .mxMaster3S)
        nav.page = page
    }

    /// Draws the real shell (`shellView`) at every width in `shellWidths`, light and dark, and Increase Contrast at 640 and 1280, into `folder`, and prints
    /// each path. A screen ending in -scrolled has its page's scroll view moved 220 points down before it is drawn, so the top app bar is seen collapsed.
    /// Same rules as `run`: nothing starts, nothing is read or written outside `folder`.
    /// `PERCH_SNAPSHOT_LARGEST_TEXT=1`: the shell and menu panel pictures are drawn only at the largest text size (accessibility 5, held to
    /// `PerchTextStep.largestLaidOut`), in light, so what clips there can be seen. Off, the usual matrix.
    static var largestTextOnly: Bool { ProcessInfo.processInfo.environment["PERCH_SNAPSHOT_LARGEST_TEXT"] == "1" }

    static func runShell(into folder: URL, fontFile: URL?, only: [String]) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        VendorArt.useRepositoryArt()      // the real device artwork from Resources/VendorArt (a debug build has no bundle)
        KeyboardPagesDemo.reuse = true    // each pretend keyboard is made once for all the looks
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        let screens = ShellScreen.allCases.filter { only.isEmpty || only.contains($0.rawValue) }
        var failures = 0
        for screen in screens {
            for width in shellWidths {
                // Home's demo screens are drawn the whole page tall, so every section is seen (the window opens 800 tall; the page scrolls).
                if screen == .mouseSetup || screen == .sharedEditors || screen == .haptics || screen == .listFocus || screen.isStandIn, width != 640 { continue }       // drawn at their own size
                let tall: CGFloat = screen == .homeDemo || screen == .homePaused ? (width < 900 ? 2000 : 1500)
                    : screen == .deviceSettings ? 1900 : screen == .mx4Settings ? (width < 900 ? 3400 : 2900) : screen == .devices ? 1500 : screen == .mouseSetup ? 650
                    : screen == .wheel ? 3000 : screen == .trackpad ? (width < 900 ? 3400 : 2200)
                    : screen == .effects || screen == .effectsDevice || screen == .effectsMagnifier ? 1500 : screen == .effectsRing ? 2700
                    : screen == .ringEditor || screen == .gestureMouse || screen == .gestureBall ? 2600 : 800
                let h = systemHeight(screen, width: width) ?? screen.keyboardScene.map { KeyboardPagesDemo.height($0, width: width) }
                    ?? screen.automationScene.map { AutomationPagesDemo.height($0, width: width) } ?? tall
                var variants = [Variant(dark: false, width: width, height: h), Variant(dark: true, width: width, height: h)]
                if width == 640 || width == 1280 { variants.append(Variant(dark: false, contrast: .high, width: width, height: h)) }
                // Home is the showpiece: also the Soft palette, light and dark, and Increase Contrast in dark.
                if screen.wantsSoft, width == 900 || width == 1280 {
                    variants += [Variant(dark: false, width: width, height: h, style: .soft), Variant(dark: true, width: width, height: h, style: .soft)]
                }
                if screen.isHome, width == 1280 { variants.append(Variant(dark: true, contrast: .high, width: width, height: h)) }
                // The largest text size only (light), for measuring what clips: PERCH_SNAPSHOT_LARGEST_TEXT=1 (Task 17; nothing in the app sets a size yet).
                if largestTextOnly { variants = [Variant(dark: false, width: width, height: h, largestText: true)] }
                for variant in variants {
                    let url = folder.appendingPathComponent("shell-\(screen.rawValue)-\(variant.suffix).png")
                    let scroll: CGFloat = screen == .keepAwakeScrolled ? 220 : 0
                    let w = screen == .mouseSetup ? Variant(dark: variant.dark, contrast: variant.contrast, width: 520, height: h)
                        : screen == .sharedEditors ? Variant(dark: variant.dark, contrast: variant.contrast, width: 420, height: 560)
                        : screen == .haptics ? Variant(dark: variant.dark, contrast: variant.contrast, width: 520, height: 1000)
                        : screen == .listFocus ? Variant(dark: variant.dark, contrast: variant.contrast, width: 340, height: 340)
                        : screen.presentingScene?.isSheet == true ? PresentingPagesDemo.sheetVariant(screen.presentingScene!, dark: variant.dark, contrast: variant.contrast)
                        : screen.keyboardScene?.isSheet == true ? KeyboardPagesDemo.sheetVariant(screen.keyboardScene!, dark: variant.dark, contrast: variant.contrast)
                        : screen.automationScene?.isSheet == true ? AutomationPagesDemo.sheetVariant(screen.automationScene!, dark: variant.dark, contrast: variant.contrast) : variant
                    if write(shellView(screen, width: width), variant: w, scrollBy: scroll, to: url) { print(url.path) } else { failures += 1 }
                    HomeDemo.pictures = nil
                }
            }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }

    /// Registers the bundled faces (.ttf and .otf) among `files`, for this process only. Roboto Flex is left to `MaterialFonts.register`.
    private static func registerFaces(in files: [URL]) {
        for url in files where InterfaceFontResolution.bundledFontExtensions.contains(url.pathExtension)
            && url.deletingPathExtension().lastPathComponent != MaterialFonts.fileName {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// Draws a sample line in each of Allo's weights, and in San Francisco and Inter beside it for comparison, into `folder`, light and dark, and
    /// prints which font file each Allo weight resolves to (so a fall back to another face shows up in the output, not only in the picture).
    /// Same rules as `run`: nothing starts, nothing is read or written outside `folder`. The font files come from `fontFile`'s folder
    /// (Resources/Fonts), registered for this process only.
    static func runFonts(into folder: URL, fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        guard let fontsFolder = fontFile?.deletingLastPathComponent(),
              let files = try? FileManager.default.contentsOfDirectory(at: fontsFolder, includingPropertiesForKeys: nil) else {
            print("cannot find Resources/Fonts (run this from the repository)")
            return 1
        }
        registerFaces(in: files)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        // Which file does each bundled Allo weight come from? Created from the bundled file's own descriptor, then looked up by name.
        var failures = 0
        for name in InterfaceFontResolution.bundledFiles["allo"] ?? [] {
            let url = fontsFolder.appendingPathComponent(name)
            let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
            guard let descriptor = descriptors.first else { print("NOT LOADABLE \(name)"); failures += 1; continue }
            let font = CTFontCreateWithFontDescriptor(descriptor, 14, nil)
            print("\(name): \(CTFontCopyPostScriptName(font)) family \(CTFontCopyFamilyName(font))")
        }
        for weight in [400, 500, 600, 700] {
            let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes([
                kCTFontFamilyNameAttribute: "Allo", kCTFontTraitsAttribute: [kCTFontWeightTrait: weightTrait(weight)],
            ] as CFDictionary), 14, nil)
            print("family Allo at \(weight) resolves to \(CTFontCopyPostScriptName(font) as String)")
        }
        for dark in [false, true] {
            let variant = Variant(dark: dark, width: 900, height: 620)
            let url = folder.appendingPathComponent("allo-sample-\(variant.suffix).png")
            if write(FontSampleSheet(), variant: variant, to: url) { print(url.path) } else { failures += 1 }
        }
        return failures == 0 ? 0 : 1
    }

    /// CoreText's weight trait (-1 to 1) for a numeric weight, the nearest of its named steps.
    private static func weightTrait(_ weight: Int) -> CGFloat {
        switch weight {
        case ..<450: return NSFont.Weight.regular.rawValue
        case ..<550: return NSFont.Weight.medium.rawValue
        case ..<650: return NSFont.Weight.semibold.rawValue
        default: return NSFont.Weight.bold.rawValue
        }
    }

    private static func view(for subject: Subject) -> AnyView {
        let store = SettingsStore(config: .default)       // in memory only: no file behind it, no onChange to save through
        SettingsNavigation.initialGeneral = subject == .appearance
        SettingsNavigation.initialPresenting = subject == .keepAwake ? .keepAwake : nil
        let nav = SettingsNavigation()
        switch subject {
        case .sheet:
            // The Home sheet as the app shows it (Task 10): the real form inside a Material sheet, on the sheet container. (The native sheet window's own
            // corners and shadow are not drawn here; the dialogs picture, --material-snapshot-dialogs, stands them in.)
            return AnyView(MaterialSheet(title: "Quick actions", kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                QuickActionsEditSheet(store: store) {}
            }.background(.material(MaterialSheetMetrics.container(kind: .centred))))
        default: return AnyView(SettingsContentRoot(store: store, nav: nav, actions: inertActions))
        }
    }

    /// Actions that do nothing, so no button in a picture can reach the engine or a device.
    static let inertActions = SettingsActions(
        preview: { _ in }, playHaptic: { _ in }, sendResolution: {},
        saveOnboard: { _, _ in LogitechService.OnboardOutcome(succeeded: false, lines: []) },
        testSlowPointer: {}, openConfigFile: {}, revealConfigFile: {}, resetToDefaults: {})

    /// Draws `view` in the variant and writes it as a PNG. Returns whether it was written.
    static func write(_ view: some View, variant: Variant, sheet: Bool = false, scrollBy: CGFloat = 0, to url: URL) -> Bool {
        let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: variant.dark, increaseContrast: variant.contrast == .high, style: variant.style)
        let sized = variant.fitsHeight ? AnyView(view.frame(width: variant.width, alignment: .topLeading).fixedSize(horizontal: false, vertical: true))
                                       : AnyView(view.frame(width: variant.width, height: variant.height))
        let root = sized
            .environment(\.colorScheme, variant.dark ? .dark : .light)
            .environment(\._colorSchemeContrast, variant.contrast == .standard ? .standard : .increased)
            .environment(\.materialReduceMotionOverride, variant.reduceMotion ? true : nil)
            .dynamicTypeSize(variant.largestText ? .accessibility5 : .large)
            .perchWindowRoot(scheme: scheme, fillsSurface: !sheet)
        let host = NSHostingView(rootView: root)
        var height = variant.height
        host.frame = NSRect(x: 0, y: 0, width: variant.width, height: variant.fitsHeight ? 200 : height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearanceName(dark: variant.dark, high: variant.contrast == .high))
        window.contentView = host
        // Let SwiftUI lay the page out and draw it; a few turns of the run loop settle anything that measures itself first.
        for pass in 0..<6 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            if scrollBy > 0, pass == 2, let scroller = largestScrollView(in: host) {
                // The page's own scroll view (the biggest one), moved down as a person scrolling would, so what follows the scroll (the top app bar) is drawn at it.
                let clip = scroller.contentView
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y + (scroller.documentView?.isFlipped == false ? -scrollBy : scrollBy)))
                scroller.reflectScrolledClipView(clip)
            }
            if variant.fitsHeight, pass == 1 {
                // The content's own height at this width: the window grows to it, and the rest of the passes lay it out there.
                height = ceil(host.fittingSize.height)
                host.frame = NSRect(x: 0, y: 0, width: variant.width, height: height)
                window.setContentSize(host.frame.size)
            }
        }
        defer { window.contentView = nil; window.close() }
        // True 2x (retina): a bitmap twice as many pixels across as the view has points, whose own size stays in points. (`bitmapImageRepForCachingDisplay` on a window
        // that is never on a screen gives 1x, so the pictures of Tasks 6 to 10 were 1x although the reports said 2x.)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * 2, pixelsHigh: Int(host.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        rep.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        do { try png.write(to: url); return true } catch {
            print("cannot write \(url.path): \(error.localizedDescription)")
            return false
        }
    }

    /// The widest scroll view under `view` that is not the navigation (the page's own).
    private static func largestScrollView(in view: NSView) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ v: NSView) { if let s = v as? NSScrollView { found.append(s) }; v.subviews.forEach(walk) }
        walk(view)
        return found.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    private static func appearanceName(dark: Bool, high: Bool) -> NSAppearance.Name {
        switch (dark, high) {
        case (false, false): return .aqua
        case (true, false): return .darkAqua
        case (false, true): return .accessibilityHighContrastAqua
        case (true, true): return .accessibilityHighContrastDarkAqua
        }
    }
}


/// The haptic grid and chooser as the pictures and the check draw them: the chosen pattern is kept here (Soft thud to start), so choosing a card really
/// changes it, and the chooser's play goes to the environment's `playHaptic` (a recording stand-in in the check; nothing in a picture).
struct HapticGridFixture: View {
    /// What the grid offers: the MX Master 4's sixteen (its capability mask from the dump, 0x19B0 fn0), so the check sees the filtering.
    static let offered = HapticPattern.offered(capabilities: [MaterialSnapshot.demoMX4Status.hapticCapabilities].compactMap { $0 })
    @State private var chosen = 3
    @Environment(\.playHaptic) private var playHaptic
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HapticPatternGrid(selection: chosen, offered: Self.offered) { id in chosen = id; playHaptic(id) }
            HapticPatternChooser(waveform: $chosen)
        }
        .environment(\.hapticOffered, Self.offered)
    }
}

/// One sample sheet for `MaterialSnapshot.runFonts`: Allo at each weight the app uses, over the same lines in San Francisco and Inter.
private struct FontSampleSheet: View {
    private let faces: [(title: String, font: InterfaceFont)] = [("Allo", .allo), ("Inter", .inter), ("San Francisco", .sanFrancisco)]
    private let weights: [(name: String, value: Int)] = [("Regular 400", 400), ("Medium 500", 500), ("SemiBold 600", 600), ("Bold 700", 700)]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(faces, id: \.title) { face in
                VStack(alignment: .leading, spacing: 6) {
                    Text(face.title).font(InterfaceFont.sanFrancisco.font(size: 12, weight: 600)).foregroundStyle(.material(.onSurfaceVariant))
                    ForEach(weights, id: \.value) { weight in
                        Text("Pointer speed, Keep Awake & Quick Actions 0123456789 (\(weight.name))")
                            .font(face.font.font(size: 20, weight: weight.value))
                            .foregroundStyle(.material(.onSurface))
                    }
                }
            }
            Text("Aa Gg Rr 1 7 a l I  Hamburgefonstiv")
                .font(InterfaceFont.allo.font(size: 40, weight: 500)).foregroundStyle(.material(.onSurface))
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.material(.surface))
    }
}
