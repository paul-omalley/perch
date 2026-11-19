import AppKit
import RemapperCore
import SwiftUI

/// `--material-snapshot-ring <folder>`: the Actions Ring overlay drawn offscreen (ActionsRingView, the view the overlay window shows) with made-up
/// slots, light and dark, Vivid and Soft, Increase Contrast, into PNGs, then exit. The same isolation as `--material-snapshot`: no engine, no device,
/// no config file, no Keychain, no log file, no window on screen. The ring sits on a backdrop that runs from white to black, so the translucent disc is
/// seen over both.
@MainActor
enum ActionsRingPictures {
    static func run(into folder: URL, fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        let macro = PerchMacro(id: "8d1f00aa-0000-4000-8000-000000000001", name: "Rename every screenshot on the Desktop by date")
        func words(_ actions: [ActionSpec]) -> [String] {
            actions.map { ActionsRingSlotWords.words(for: $0) { $0.summary(macros: [macro]) } }
        }
        let defaults = ActionsRingSpec.optionsPlusDefaults.slots
        var long = defaults
        long[1] = ActionSpec(.macro, target: macro.id)                                   // a long macro name, highlighted
        long[3] = ActionSpec(.typeText, target: "my home address, which is private")     // private: only the kind is drawn
        long[5] = ActionSpec(.shell, target: "open -a Terminal ~/secret")                // private too
        long[6] = ActionSpec(.none)                                                      // an empty slot
        long[7] = ActionSpec(.launch, target: "/Users/someone/Documents/Private.pdf")    // and what is opened

        struct Picture { let name: String; let words: [String]; let highlighted: Int?; var corner = false; var reduceMotion = false }
        let pictures = [
            Picture(name: "none", words: words(defaults), highlighted: nil),
            Picture(name: "slot-1", words: words(defaults), highlighted: 1),
            Picture(name: "slot-1-reducemotion", words: words(defaults), highlighted: 1, reduceMotion: true),
            Picture(name: "long-label", words: words(long), highlighted: 1),
            Picture(name: "three", words: words(Array(defaults.prefix(3))), highlighted: 2),
            Picture(name: "corner", words: words(defaults), highlighted: 4, corner: true),
        ]
        var failures = 0
        for picture in pictures {
            var looks: [MaterialSnapshot.Variant] = []
            let geometry = ActionsRingGeometry(slotCount: picture.words.count)
            let size = picture.corner ? 520 : ActionsRingView.side(geometry) + 80
            for dark in [false, true] {
                for style in [PaletteStyle.vivid, .soft] {
                    looks.append(.init(dark: dark, width: size, height: size, style: style, reduceMotion: picture.reduceMotion))
                }
                looks.append(.init(dark: dark, contrast: .high, width: size, height: size, reduceMotion: picture.reduceMotion))
            }
            if picture.reduceMotion { looks = looks.filter { $0.style == .vivid && $0.contrast == .standard } }
            for look in looks {
                let url = folder.appendingPathComponent("ring-\(picture.name)-\(look.suffix.replacingOccurrences(of: "-reducemotion", with: "")).png")
                let model = ActionsRingModel(words: picture.words, highlighted: picture.highlighted)
                let view = Stage(model: model, geometry: geometry, size: size, corner: picture.corner)
                if MaterialSnapshot.write(view, variant: look, sheet: true, to: url) { print(url.path) } else { failures += 1 }
            }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }

    /// The backdrop and the ring on it. For `corner` the canvas stands for the bottom-left corner of a screen's visible frame and the press is a few
    /// points from that corner: the ring is placed where the overlay would put it (`ActionsRingGeometry.centre`), moved in so it is drawn whole, and
    /// the press point is marked.
    private struct Stage: View {
        let model: ActionsRingModel
        let geometry: ActionsRingGeometry
        let size: CGFloat
        let corner: Bool

        var body: some View {
            let side = ActionsRingView.side(geometry)
            let press = CGPoint(x: 6, y: 6)
            let centre = corner ? geometry.centre(press: press, visible: CGRect(x: 0, y: 0, width: size, height: size)) : CGPoint(x: size / 2, y: size / 2)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [.white, Color(white: 0.55), .black], startPoint: .leading, endPoint: .trailing)
                ActionsRingView(model: model)
                    .frame(width: side, height: side)
                    // AppKit's y up (the geometry) to SwiftUI's y down.
                    .position(x: centre.x, y: size - centre.y)
                if corner {
                    Circle().fill(Color.red).frame(width: 8, height: 8).position(x: press.x, y: size - press.y)
                }
            }
            .frame(width: size, height: size)
        }
    }
}
