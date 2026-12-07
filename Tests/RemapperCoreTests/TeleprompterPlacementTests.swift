import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterPlacementTests {
    // A laptop screen (visible area below a 25 point menu bar) and an external one to its right.
    private let laptop = CGRect(x: 0, y: 0, width: 1512, height: 957)
    private let external = CGRect(x: 1512, y: -200, width: 2560, height: 1415)

    @Test func topCentreSitsUnderTheCamera() {
        let f = TeleprompterPlacement.topCentre(size: CGSize(width: 700, height: 300), visible: laptop)
        #expect(f == CGRect(x: 406, y: 657, width: 700, height: 300))
        // Too big for the display: shrunk to fit.
        let big = TeleprompterPlacement.topCentre(size: CGSize(width: 4000, height: 3000), visible: laptop)
        #expect(big == laptop)
    }

    @Test func defaultFrameUsesTheSnapSetting() {
        let snapped = TeleprompterPlacement.defaultFrame(visible: laptop, snapToTop: true)
        #expect(snapped.size == TeleprompterPlacement.defaultSize)
        #expect(snapped.maxY == laptop.maxY)
        #expect(snapped.midX == laptop.midX)
        let free = TeleprompterPlacement.defaultFrame(visible: laptop, snapToTop: false)
        #expect(free.size == TeleprompterPlacement.defaultSize)
        #expect(free.midX == laptop.midX)
        #expect(free.maxY < laptop.maxY)
        #expect(laptop.contains(free))
    }

    @Test func clampKeepsTheWholePanelOnTheDisplay() {
        // Hanging off the right and the top.
        let f = TeleprompterPlacement.clamp(CGRect(x: 1400, y: 900, width: 600, height: 300), into: laptop)
        #expect(f == CGRect(x: 912, y: 657, width: 600, height: 300))
        // Already inside: unchanged.
        let inside = CGRect(x: 100, y: 100, width: 600, height: 300)
        #expect(TeleprompterPlacement.clamp(inside, into: laptop) == inside)
        // Bigger than the display: the display's size.
        #expect(TeleprompterPlacement.clamp(CGRect(x: -50, y: -50, width: 5000, height: 5000), into: laptop) == laptop)
        // Smaller than the minimum: grown to it.
        let tiny = TeleprompterPlacement.clamp(CGRect(x: 10, y: 10, width: 20, height: 20), into: laptop)
        #expect(tiny.size == TeleprompterPlacement.minimumSize)
    }

    @Test func bestDisplayIsTheOneHoldingMostOfThePanel() {
        let visibles = [laptop, external]
        #expect(TeleprompterPlacement.bestDisplay(for: CGRect(x: 1400, y: 100, width: 600, height: 300), among: visibles) == 1)
        #expect(TeleprompterPlacement.bestDisplay(for: CGRect(x: 1200, y: 100, width: 600, height: 300), among: visibles) == 0)
        // Off every display (an external screen that was unplugged).
        #expect(TeleprompterPlacement.bestDisplay(for: CGRect(x: 9000, y: 100, width: 600, height: 300), among: visibles) == nil)
        #expect(TeleprompterPlacement.bestDisplay(for: .zero, among: []) == nil)
    }

    @Test func restoreUsesTheSavedFrameClampedOrTheDefault() {
        let saved = CGRect(x: 200, y: 300, width: 800, height: 260)
        #expect(TeleprompterPlacement.restore(saved: saved, visible: laptop, snapToTop: false) == saved)
        // Snap keeps the saved size but moves it under the camera.
        #expect(TeleprompterPlacement.restore(saved: saved, visible: laptop, snapToTop: true) == CGRect(x: 356, y: 697, width: 800, height: 260))
        // A frame saved on a bigger display is clamped onto this one.
        let wide = TeleprompterPlacement.restore(saved: CGRect(x: 1000, y: 800, width: 2000, height: 500), visible: laptop, snapToTop: false)
        #expect(laptop.contains(wide))
        // Nothing saved, or nonsense: the default.
        #expect(TeleprompterPlacement.restore(saved: nil, visible: laptop, snapToTop: false) == TeleprompterPlacement.defaultFrame(visible: laptop, snapToTop: false))
        let nan = CGRect(x: CGFloat.nan, y: 0, width: 100, height: 100)
        #expect(TeleprompterPlacement.restore(saved: nan, visible: laptop, snapToTop: true) == TeleprompterPlacement.defaultFrame(visible: laptop, snapToTop: true))
        #expect(TeleprompterPlacement.restore(saved: CGRect(x: 0, y: 0, width: -10, height: 0), visible: laptop, snapToTop: false)
                == TeleprompterPlacement.defaultFrame(visible: laptop, snapToTop: false))
    }

    @Test func savedFramesRoundTripAsText() {
        let f = CGRect(x: 12.5, y: -300, width: 800, height: 260)
        #expect(TeleprompterPlacement.decode(TeleprompterPlacement.encode(f)) == f)
        #expect(TeleprompterPlacement.decode("nonsense") == nil)
        #expect(TeleprompterPlacement.decode("1,2,3") == nil)
        #expect(TeleprompterPlacement.decode("1,2,nan,4") == nil)
    }
}
