import AppKit
import RemapperCore

// Menu-bar agent: no Dock icon, no main window.
// Flags:
//   --probe   start in probe mode (log raw HID reports and tap events, no remapping)
//   --stdout  also echo the log to the terminal
//   --preview vignette|magnifier  show the effect for 3 s then quit (testing)
//   --settings  open the settings window at launch

// --material-snapshot <folder>: draw Home, Keep Awake, Perch Settings and a sheet in the Material look (light and dark, widths 640 and
// 1280, high contrast, the largest text size) into PNGs in <folder>, then exit. It runs before anything else: no engine, no event tap,
// no config file, no log file, no window on screen (see MaterialSnapshot). Run it from the repository so it finds Roboto Flex in
// Resources/Fonts, or the app's own copy is used (testing).
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let status = MainActor.assumeIsolated { MaterialSnapshot.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font) }
    exit(status)
}

// --material-snapshot-buttons <folder>: draw every button variant in every state (forced, since hover and press cannot happen offscreen) into
// PNGs in <folder>, then exit. The same safety rules as --material-snapshot (see MaterialSnapshot).
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-buttons"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let status = MainActor.assumeIsolated { MaterialSnapshot.runButtons(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font) }
    exit(status)
}

// --material-snapshot-inputs <folder>: draw every selection, input, list and progress component in every state (forced, since hover and press
// cannot happen offscreen) into PNGs in <folder>, then exit. The same safety rules as --material-snapshot (see MaterialSnapshot).
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-inputs"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let status = MainActor.assumeIsolated { MaterialSnapshot.runInputs(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font) }
    exit(status)
}

// --material-snapshot-containers <folder>: draw every top app bar, search, navigation, dialog, snackbar, menu, tooltip and sheet component in every state
// (forced, since hover and press cannot happen offscreen) into PNGs in <folder>, then exit. The same safety rules as --material-snapshot (see MaterialSnapshot).
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-containers"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let status = MainActor.assumeIsolated { MaterialSnapshot.runContainers(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font) }
    exit(status)
}

// --material-snapshot-gallery <folder> [section ...]: draw the components gallery, one picture per section (palette, typography, buttons, selection, fields, lists, bars,
// navigation, overlays) in light and dark, standard and Increase Contrast, the default and the largest text size, the Soft palette and Reduce Motion, into PNGs in <folder>, then exit.
// The same safety rules as --material-snapshot (see MaterialSnapshot). The matrix and how to read it are in docs/material.md.
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-gallery"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let only = Array(CommandLine.arguments.dropFirst(i + 2))
    let status = MainActor.assumeIsolated { MaterialSnapshot.runGallery(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font, only: only) }
    exit(status)
}

// --material-snapshot-shell <folder> [screen ...]: draw the real settings shell (rail, expanded rail or drawer; top app bar; supporting pane or side sheet;
// the Command-K search view) with demo data at widths 640, 900, 1280 and 1700, light and dark (and Increase Contrast at 640 and 1280), into PNGs in <folder>,
// then exit. The screens are home, hub-presenting, keep-awake, keep-awake-scrolled, buttons, buttons-sidesheet, buttons-pane-hidden, mx4-buttons, search and gallery.
// The same safety rules as --material-snapshot (see MaterialSnapshot): no engine, no config file, no log, no window on screen.
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-shell"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let only = Array(CommandLine.arguments.dropFirst(i + 2))
    let status = MainActor.assumeIsolated { MaterialSnapshot.runShell(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font, only: only) }
    exit(status)
}

// --material-snapshot-dialogs <folder>: draw the dialogs, alert panel, sheets and snackbars as the app shows them (confirm, destructive, notice, long text, a text input,
// the Home and photo crop sheets, snackbars with and without Undo), light and dark, into PNGs in <folder>, then exit. The same safety rules as --material-snapshot.
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-dialogs"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let status = MainActor.assumeIsolated { MaterialDialogSnapshots.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font) }
    exit(status)
}

// --material-snapshot-fonts <folder>: draw a sample sheet of the bundled Allo weights (beside San Francisco and Inter), light and dark, into PNGs in <folder>,
// print which font file each weight comes from, then exit. The same safety rules as --material-snapshot (see MaterialSnapshot).
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-fonts"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let status = MainActor.assumeIsolated { MaterialSnapshot.runFonts(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font) }
    exit(status)
}

// --material-snapshot-menu <folder>: draw the menu bar panel with made-up state (the top level, pages, empty and disabled states, a focused row, a short
// display), light and dark, Vivid and Soft, Increase Contrast, into PNGs in <folder>, then exit. The same safety rules as --material-snapshot.
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-menu"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let status = MainActor.assumeIsolated { MenuPanelDemo.runPictures(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font) }
    exit(status)
}

// --material-snapshot-ring <folder>: draw the Actions Ring overlay with made-up slots (nothing highlighted, a highlighted slot, a long label, three
// slots, moved in from a screen corner), light and dark, Vivid and Soft, Increase Contrast, into PNGs in <folder>, then exit. The same safety rules as
// --material-snapshot: no engine, no device, no Keychain, nothing of the installed Perch is touched (see ActionsRingPictures).
if let i = CommandLine.arguments.firstIndex(of: "--material-snapshot-ring"), i + 1 < CommandLine.arguments.count {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    let status = MainActor.assumeIsolated { ActionsRingPictures.run(into: URL(fileURLWithPath: CommandLine.arguments[i + 1]), fontFile: font) }
    exit(status)
}

// --material-a11y-check: draw one of each Material button offscreen, read its accessibility tree in process and check the role, label, value,
// enabled state and press action (see MaterialAccessibilityCheck). Same isolation as --material-snapshot; prints the findings and exits.
if CommandLine.arguments.contains("--material-a11y-check") {
    let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Fonts/RobotoFlex-VariableFont.ttf")
    let font = FileManager.default.fileExists(atPath: local.path) ? local : Bundle.main.url(forResource: "RobotoFlex-VariableFont", withExtension: "ttf")
    exit(MainActor.assumeIsolated { MaterialAccessibilityCheck.run(fontFile: font) })
}

// --login-item on|off|status: change or print the login item, then exit (testing).
if let i = CommandLine.arguments.firstIndex(of: "--login-item"), i + 1 < CommandLine.arguments.count {
    switch CommandLine.arguments[i + 1] {
    case "on": print(LaunchAtLogin.set(true) ?? "registered")
    case "off": print(LaunchAtLogin.set(false) ?? "unregistered")
    default: break
    }
    print("state: \(LaunchAtLogin.state)")
    exit(0)
}

// --appearance system|light|dark: show the window in one mode without changing the preference (testing).
// --ring-demo <prefix>  show the ring (with the saved ring settings) at the pointer and save close-up screenshots of it still, with the left button
//                       down, and with the right button down, as <prefix>-idle.png and so on, then quit. Launch it with `open -a Perch --args ...` so it
//                       has Perch's Screen Recording permission (testing).
if let i = CommandLine.arguments.firstIndex(of: "--ring-demo"), i + 1 < CommandLine.arguments.count {
    Task { @MainActor in
        await RingDemo.run(prefix: CommandLine.arguments[i + 1])
        exit(0)
    }
    RunLoop.main.run()
}
// --presenting-demo <prefix>  exercise Keep Awake, Hide Desktop, Focus Dim and the Mirror's shapes, log and photograph the results, then quit (testing).
if let i = CommandLine.arguments.firstIndex(of: "--presenting-demo"), i + 1 < CommandLine.arguments.count {
    Task { @MainActor in
        await PresentingDemo.run(prefix: CommandLine.arguments[i + 1])
        exit(0)
    }
    RunLoop.main.run()
}
// --pointer-tools-check <prefix>  exercise Cursor Wrap, Auto Hide Cursor, the spotlight and Mouse Jump, write <prefix>-report.txt and pictures, then quit (testing).
if let i = CommandLine.arguments.firstIndex(of: "--pointer-tools-check"), i + 1 < CommandLine.arguments.count {
    Task { @MainActor in
        await PointerToolsCheck.run(prefix: CommandLine.arguments[i + 1])
        exit(0)
    }
    RunLoop.main.run()
}
// --zoom-check <prefix>  show Zoom on the main display, draw a few synthetic strokes, show the break timer, save pictures and <prefix>-report.txt, then quit (testing; flashes the screen for a few seconds).
if let i = CommandLine.arguments.firstIndex(of: "--zoom-check"), i + 1 < CommandLine.arguments.count {
    Task { @MainActor in
        await ZoomToolsCheck.run(prefix: CommandLine.arguments[i + 1])
        exit(0)
    }
    RunLoop.main.run()
}
// --window-tools-check <prefix>  pin a window of its own as a floating live copy and capture a workspace from a made-up window list, write <prefix>-report.txt and <prefix>-pin.png, then quit (testing; never touches anyone else's windows).
if let i = CommandLine.arguments.firstIndex(of: "--window-tools-check"), i + 1 < CommandLine.arguments.count {
    Task { @MainActor in
        await WindowToolsCheck.run(prefix: CommandLine.arguments[i + 1])
        exit(0)
    }
    RunLoop.main.run()
}
// --check-window-host <seconds> <status file>  (used by --window-tools-check) show one throwaway window, count the clicks it gets, and quit after the time.
if let i = CommandLine.arguments.firstIndex(of: "--check-window-host"), i + 2 < CommandLine.arguments.count {
    MainActor.assumeIsolated { WindowToolsCheck.runHost(seconds: Double(CommandLine.arguments[i + 1]) ?? 30, statusPath: CommandLine.arguments[i + 2]) }
    exit(0)
}
// --keys-demo <prefix>  show key caps in each style and save close-up screenshots, then quit (testing; launch it with `open -a Perch --args ...`).
if let i = CommandLine.arguments.firstIndex(of: "--keys-demo"), i + 1 < CommandLine.arguments.count {
    Task { @MainActor in
        await KeysDemo.run(prefix: CommandLine.arguments[i + 1])
        exit(0)
    }
    RunLoop.main.run()
}
// --keys-sound-check    load each keyboard sound pack, play a few keys and log what happened, then quit (testing).
if CommandLine.arguments.contains("--keys-sound-check") {
    Task { @MainActor in
        await KeysSoundCheck.run()
        exit(0)
    }
    RunLoop.main.run()
}
// --menubar-demo <prefix>    draw every menu bar picture, off and with each Keep Awake mark, to <prefix>-light.png and <prefix>-dark.png (testing).
if let i = CommandLine.arguments.firstIndex(of: "--menubar-demo"), CommandLine.arguments.count > i + 1 {
    _ = NSApplication.shared
    MainActor.assumeIsolated { MenuBarDemo.run(prefix: CommandLine.arguments[i + 1]) }
    exit(0)
}
// --dim-demo    switch between two windows with Focus Dim on and log how bright each is over time (testing).
if CommandLine.arguments.contains("--dim-demo") {
    Task { @MainActor in
        await DimTransitionDemo.run()
        exit(0)
    }
    RunLoop.main.run()
}
// --dim-blur-demo    measure how much detail is left under each Focus Dim style (testing).
if CommandLine.arguments.contains("--dim-blur-demo") {
    Task { @MainActor in
        await DimBlurDemo.run()
        exit(0)
    }
    RunLoop.main.run()
}
// --camera-formats    list each camera's formats and what each session preset makes it use (testing).
if CommandLine.arguments.contains("--camera-formats") {
    Task { @MainActor in
        await CameraFormatsDemo.run()
        exit(0)
    }
    RunLoop.main.run()
}
// --selftest-audio    print every audio device, the two defaults and each level, then quit. Read-only: it never writes (testing).
if CommandLine.arguments.contains("--selftest-audio") {
    print(MainActor.assumeIsolated { SelfTest.audioReport() }, terminator: "")
    exit(0)
}
// --selftest-hyper    run the Hyper key's keyboard mapping against a pretend hidutil, then quit. Never runs the real tool or posts a key (testing).
if CommandLine.arguments.contains("--selftest-hyper") {
    exit(HyperKeySelfTest.run() ? 0 : 1)
}
// --wavelink-probe    connect to Wave Link, print what it reports and how Perch would route each CoreAudio input, then quit.
//                     Read-only: it asks `getApplicationInfo` and `getInputDevices` and never sends a mute (testing).
if CommandLine.arguments.contains("--wavelink-probe") {
    print(MainActor.assumeIsolated { SelfTest.waveLinkProbeReport() }, terminator: "")
    exit(0)
}
if CommandLine.arguments.contains("--keep-awake-check") {
    Task { @MainActor in
        await KeepAwakeCheck.run()
        exit(0)
    }
    RunLoop.main.run()
}
// --render-ring <png>  draw the ring in its states (still, left down, right down, one per shape) into a picture and quit (testing, needs no permission)
if let i = CommandLine.arguments.firstIndex(of: "--render-ring"), i + 1 < CommandLine.arguments.count {
    RingRender.sheet(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--appearance"), i + 1 < CommandLine.arguments.count {
    AppearanceMode.forced = AppearanceMode(rawValue: CommandLine.arguments[i + 1])
}

// --hidpp-probe: list what the connected Logitech devices can do (read-only), then exit.
if CommandLine.arguments.contains("--hidpp-probe") {
    HIDPPProbe().run()
    exit(0)
}

// --hidpp-watch [seconds]: take over every Logitech control and print what you press (testing).
if let i = CommandLine.arguments.firstIndex(of: "--hidpp-watch") {
    let seconds = (i + 1 < CommandLine.arguments.count ? Double(CommandLine.arguments[i + 1]) : nil) ?? 40
    MainActor.assumeIsolated {
        let service = LogitechService()
        service.divertEverything = true
        service.echo = { print($0); fflush(stdout) }
        service.onMotion = { _, dx, dy in print(String(format: "  motion %.0f, %.0f", dx, dy)); fflush(stdout) }
        service.start()
        print("watching for \(Int(seconds)) s: press the buttons on your Logitech devices")
        fflush(stdout)
        CFRunLoopRunInMode(.defaultMode, seconds, false)
        service.stop()
        CFRunLoopRunInMode(.defaultMode, 1.0, false)      // let the hand-back finish
    }
    exit(0)
}

// --hidpp-haptic <pattern>: play one haptic pattern on a connected Spotlight 2 (testing).
if let i = CommandLine.arguments.firstIndex(of: "--hidpp-haptic"), i + 1 < CommandLine.arguments.count {
    // A single pattern, or a comma list ("1,2,3") played two seconds apart.
    let patterns = CommandLine.arguments[i + 1].split(separator: ",").compactMap { Int($0) }
    MainActor.assumeIsolated {
        let service = LogitechService()
        service.echo = { print($0); fflush(stdout) }
        service.start()
        CFRunLoopRunInMode(.defaultMode, 4.0, false)
        for pattern in patterns.isEmpty ? [17] : patterns {
            print(">>> pattern \(pattern) NOW"); fflush(stdout)
            service.playHaptic(pattern)
            CFRunLoopRunInMode(.defaultMode, 2.5, false)
        }
        service.stop()
    }
    exit(0)
}

// --onboard-test dry|rewrite: read the Superstrike's onboard profile, save a backup copy, and (rewrite
// only, with PERCH_ALLOW_ONBOARD_WRITE=1) write the very same bytes back to prove the write path.
if let i = CommandLine.arguments.firstIndex(of: "--onboard-test"), i + 1 < CommandLine.arguments.count {
    let mode = CommandLine.arguments[i + 1]
    MainActor.assumeIsolated {
        let service = LogitechService()
        service.echo = { print($0); fflush(stdout) }
        service.start()
        CFRunLoopRunInMode(.defaultMode, 6.0, false)
        var done = false
        Task { @MainActor in
            let rewrite = mode == "rewrite" && ProcessInfo.processInfo.environment["PERCH_ALLOW_ONBOARD_WRITE"] == "1"
            if mode == "rewrite", !rewrite { print("rewrite needs PERCH_ALLOW_ONBOARD_WRITE=1; doing a dry run") }
            let outcome = await service.updateOnboardProfile(for: .proX2Superstrike, dryRun: !rewrite, force: rewrite) { _ in }
            print(outcome.succeeded ? "OK" : "FAILED")
            outcome.lines.forEach { print("  " + $0) }
            done = true
        }
        let deadline = Date().addingTimeInterval(120)
        while !done, Date() < deadline { CFRunLoopRunInMode(.defaultMode, 0.1, false) }
        service.stop()
    }
    exit(0)
}

// --elecom-cpi 500,1100,1500: send those IST Pro resolution stages and report what the mouse says.
// Writes to the mouse, so it needs PERCH_ALLOW_ELECOM_WRITE=1 (testing).
if let i = CommandLine.arguments.firstIndex(of: "--elecom-cpi"), i + 1 < CommandLine.arguments.count {
    let stages = CommandLine.arguments[i + 1].split(separator: ",").compactMap { Int($0) }
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        Log.echoToStdout = true
        let service = ElecomService()
        service.echo = { print($0); fflush(stdout) }
        let allowed = ProcessInfo.processInfo.environment["PERCH_ALLOW_ELECOM_WRITE"] == "1"
        // Without the flag the service is given nothing to send, so finding the mouse writes nothing.
        service.settingsFor = { _ in DeviceSettings(cpiStages: allowed ? stages : nil) }
        service.start()
        CFRunLoopRunInMode(.defaultMode, 3.0, false)      // the mouse is found, and sent to once it has settled
        print("routes: \(service.status.routes)")
        if allowed {
            service.apply(force: true)
            CFRunLoopRunInMode(.defaultMode, 3.0, false)
        } else {
            print("not writing: set PERCH_ALLOW_ELECOM_WRITE=1")
        }
        print("status: \(service.status)")
        service.stop()
    }
    exit(0)
}

// --prep-photo <in> <out.png>: run the photo preparation (trim, cut out of its background) on a file and exit (testing).
if let i = CommandLine.arguments.firstIndex(of: "--prep-photo"), i + 2 < CommandLine.arguments.count {
    let url = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    if let raw = try? Data(contentsOf: url), let image = NSImage(data: raw), let tiff = image.tiffRepresentation,
       let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
        let raw = CommandLine.arguments.contains("--raw")      // cut out without trimming first
        let out = raw ? (PhotoPrep.cgImage(png).flatMap { PhotoPrep.cutOut($0) }.flatMap { PhotoPrep.png($0) } ?? png) : PhotoPrep.prepared(png, mainViewOnly: false)
        try? out.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 2]))
        print("wrote \(out.count) bytes")
    } else { print("could not read the photo") }
    exit(0)
}

// --find-definition <name> <maker> <vendor hex> <product hex>: look a VIA definition up online and print what was found (testing).
if let i = CommandLine.arguments.firstIndex(of: "--find-definition"), i + 4 < CommandLine.arguments.count {
    let a = CommandLine.arguments
    let vendor = Int(a[i + 3], radix: 16) ?? 0, product = Int(a[i + 4], radix: 16) ?? 0
    Task {
        do {
            let data = try await KeyboardDefinitionFinder.find(name: a[i + 1], maker: a[i + 2], vendorID: vendor, productID: product)
            let def = try VIADefinition.decodeAny(data)
            let keys = def.visibleKeys(options: [])
            print("found: \(def.name) (shown as \(VIADefinition.displayName(vendorID: vendor, productID: product, definitionName: def.name))), matrix \(def.matrix.rows)x\(def.matrix.cols), \(keys.count) keys, \(def.encoderCount) knobs, \(def.menus.count) menus, \(def.customKeycodes?.count ?? 0) custom keys, \(def.optionChoiceCounts.count) layout option groups")
        } catch { print("not found: \(error.localizedDescription)") }
        exit(0)
    }
    RunLoop.main.run()
}

// --vial-check <prefix>: find the first raw-HID keyboard that answers as Vial, read its definition, lock state and keymap, and write
// <prefix>-report.txt. Read only: it never writes to, unlocks or locks the keyboard (testing).
if let i = CommandLine.arguments.firstIndex(of: "--vial-check"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { VialCheck.start(prefix: CommandLine.arguments[i + 1]) }
    RunLoop.main.run()
}

// --native-check <prefix>: drive the real keyboard code against a pretend Velvet and write <prefix>-report.txt. No hardware is touched (testing).
// Needs PERCH_REGISTRY_DIR (a scratch folder) and, to find the fixtures, PERCH_DEMO_VELVET (the source folder).
if let i = CommandLine.arguments.firstIndex(of: "--native-check"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { _ = NSApplication.shared; NativeCheck.start(prefix: CommandLine.arguments[i + 1]) }
    RunLoop.main.run()
}

// --system-action <name>: run one catalogue system action and exit (testing).
if let i = CommandLine.arguments.firstIndex(of: "--system-action"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        Log.echoToStdout = true
        SystemActions.flash = { print("flash: \($0)"); fflush(stdout) }
        SystemActions.run(CommandLine.arguments[i + 1])
        CFRunLoopRunInMode(.defaultMode, 3.0, false)
    }
    exit(0)
}

// --scope-device istPro|huge and --scope-app <bundle id>: open the Buttons page on that scope (testing).
if let i = CommandLine.arguments.firstIndex(of: "--scope-device"), i + 1 < CommandLine.arguments.count {
    SettingsStore.initialScope.device = DeviceKind(rawValue: CommandLine.arguments[i + 1])
    SettingsStore.initialScopeForced = true
    SettingsNavigation.initialDevice = DeviceKind(rawValue: CommandLine.arguments[i + 1])
}
if let i = CommandLine.arguments.firstIndex(of: "--device"), i + 1 < CommandLine.arguments.count {
    SettingsNavigation.initialDevice = DeviceKind(rawValue: CommandLine.arguments[i + 1])     // open that device's settings
}
if let i = CommandLine.arguments.firstIndex(of: "--scope-app"), i + 1 < CommandLine.arguments.count {
    SettingsStore.initialScope.app = CommandLine.arguments[i + 1]
}

// --font system|rounded|avenirNext|helveticaNeue|inter|geist|manrope|dmSans|jakarta|allo: show one font (testing).
if let i = CommandLine.arguments.firstIndex(of: "--font"), i + 1 < CommandLine.arguments.count {
    InterfaceFontStore.forced = InterfaceFont(rawValue: CommandLine.arguments[i + 1])
}

// The app object and its delegate live on the main actor.
MainActor.assumeIsolated {
    InterfaceFontStore.migrateSavedChoice()      // before anything reads the saved font; see InterfaceFontMigration
    InterfaceFont.registerBundled()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    delegate.startInProbeMode = CommandLine.arguments.contains("--probe")
    if let i = CommandLine.arguments.firstIndex(of: "--preview"), i + 1 < CommandLine.arguments.count {
        delegate.previewOnLaunch = EffectKind(rawValue: CommandLine.arguments[i + 1])
    }
    if let i = CommandLine.arguments.firstIndex(of: "--snapshot-settings"), i + 1 < CommandLine.arguments.count {
        delegate.snapshotSettingsPath = CommandLine.arguments[i + 1]
    }
    delegate.keyboardTest = CommandLine.arguments.contains("--keyboard-test")
    delegate.healthTest = CommandLine.arguments.contains("--health-test")
    delegate.syncTest = CommandLine.arguments.contains("--sync-test")
    if let i = CommandLine.arguments.firstIndex(of: "--lookup"), i + 5 < CommandLine.arguments.count {
        delegate.lookupTestArgs = Array(CommandLine.arguments[(i + 1)...(i + 5)])
    }
    if let i = CommandLine.arguments.firstIndex(of: "--snapshot-sheet"), i + 1 < CommandLine.arguments.count {
        delegate.snapshotSheetPath = CommandLine.arguments[i + 1]
    }
    if let i = CommandLine.arguments.firstIndex(of: "--sheet"), i + 1 < CommandLine.arguments.count {
        delegate.snapshotSheetKind = CommandLine.arguments[i + 1]
    }
    if let i = CommandLine.arguments.firstIndex(of: "--snapshot-welcome"), i + 1 < CommandLine.arguments.count {
        delegate.snapshotWelcomePath = CommandLine.arguments[i + 1]
    }
    // --page home|general|backup|macros|keytester|typingtest|alwaysontop|workspaces|zoomdraw|pointertools|desktop|mirror|settings|buttons|effects|keys|vialSettings|dynamicEntries (the device pages need --device, or --scope-device).
    if let i = CommandLine.arguments.firstIndex(of: "--page"), i + 1 < CommandLine.arguments.count {
        let name = CommandLine.arguments[i + 1]
        if let page = SettingsPage(rawValue: name) { SettingsNavigation.initialPage = page }
        if name == "general" { SettingsNavigation.initialGeneral = true }
        if name == "backup" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialBackup = true }
        if name == "macros" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialMacros = true }
        if name == "home" || name == "devices" { SettingsNavigation.initialDevice = nil }
        if name == "pointer" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPointer = true }
        if name == "wheel" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialWheel = true }
        if name == "automation" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialAutomation = true }
        if name == "effects-all" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialEffects = true }
        if name == "keytester" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialKeyTester = true }
        if name == "typingtest" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialTypingTest = true }
        if name == "keystrokes" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialKeystrokes = true }
        if name == "alwaysontop" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPresenting = .alwaysOnTop }
        if name == "workspaces" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPresenting = .workspaces }
        if name == "pointertools" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPresenting = .pointerTools }
        if name == "desktop" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPresenting = .desktop }
        if name == "mirror" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPresenting = .mirror }
        if name == "keyboard" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPresenting = .keyboard }
        if name == "zoomdraw" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPresenting = .zoomDraw }
        if name == "teleprompter" { SettingsNavigation.initialGeneral = true; SettingsNavigation.initialPresenting = .teleprompter }
        if let hub = HomeHub(rawValue: name) { SettingsNavigation.initialDevice = nil; SettingsNavigation.initialHub = hub }       // --page presenting|shared|devices
    }
    if let i = CommandLine.arguments.firstIndex(of: "--snapshot-overlay"), i + 1 < CommandLine.arguments.count {
        delegate.snapshotOverlayPath = CommandLine.arguments[i + 1]
    }
    if let i = CommandLine.arguments.firstIndex(of: "--demo-gesture"), i + 1 < CommandLine.arguments.count {
        delegate.demoGesturePath = CommandLine.arguments[i + 1]
    }
    delegate.runSelfTest = CommandLine.arguments.contains("--selftest")
    delegate.previewAtMenuBar = CommandLine.arguments.contains("--preview-menubar")
    delegate.openSettingsOnLaunch = CommandLine.arguments.contains("--settings")
    Log.echoToStdout = CommandLine.arguments.contains("--stdout")
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
