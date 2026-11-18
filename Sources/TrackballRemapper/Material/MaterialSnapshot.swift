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
    static func write(_ view: some View, variant: Variant, sheet: Bool = false, to url: URL) -> Bool {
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

    private static func appearanceName(dark: Bool, high: Bool) -> NSAppearance.Name {
        switch (dark, high) {
        case (false, false): return .aqua
        case (true, false): return .darkAqua
        case (false, true): return .accessibilityHighContrastAqua
        case (true, true): return .accessibilityHighContrastDarkAqua
        }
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
