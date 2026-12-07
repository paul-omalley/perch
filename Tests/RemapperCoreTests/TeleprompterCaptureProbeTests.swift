import Testing
import Foundation
import CoreGraphics
@testable import RemapperCore

@Suite struct TeleprompterCaptureProbeTests {

    @Test func magentaPixelsAreRecognised() {
        #expect(CaptureProbe.isMagenta(r: 255, g: 0, b: 255))
        #expect(CaptureProbe.isMagenta(r: 240, g: 30, b: 235))
        #expect(!CaptureProbe.isMagenta(r: 0, g: 0, b: 0))
        #expect(!CaptureProbe.isMagenta(r: 255, g: 255, b: 255))
        #expect(!CaptureProbe.isMagenta(r: 255, g: 0, b: 0))
        #expect(!CaptureProbe.isMagenta(r: 0, g: 0, b: 255))
        #expect(!CaptureProbe.isMagenta(r: 128, g: 0, b: 128))
        #expect(!CaptureProbe.isMagenta(r: 255, g: 200, b: 255))
    }

    @Test func presenceFromTheFractionOfMagentaPixels() {
        #expect(CaptureProbe.presence(matching: 100, of: 100) == .present)
        #expect(CaptureProbe.presence(matching: 60, of: 100) == .present)
        #expect(CaptureProbe.presence(matching: 0, of: 100) == .absent)
        #expect(CaptureProbe.presence(matching: 4, of: 100) == .absent)
        #expect(CaptureProbe.presence(matching: 30, of: 100) == .partial)
        #expect(CaptureProbe.presence(matching: 0, of: 0) == .absent)
        #expect(CaptureProbe.presence(matching: 5, of: 0) == .absent)
    }

    // Not excluded: one capture of the strip with sharing allowed.
    @Test func withExclusionOffTheFirstStepIsATestCapture() {
        #expect(CaptureProbe.nextStep(excluded: false, control: nil, tests: []) == .captureTest)
    }

    @Test func withExclusionOffAStripThatShowsIsVisibleAsExpected() {
        #expect(CaptureProbe.nextStep(excluded: false, control: nil, tests: [.present]) == .done(.visible(exclusionWasOn: false)))
        #expect(CaptureProbe.nextStep(excluded: false, control: nil, tests: [.partial]) == .done(.visible(exclusionWasOn: false)))
    }

    @Test func withExclusionOffAnAbsentStripProvesNothing() {
        #expect(CaptureProbe.nextStep(excluded: false, control: nil, tests: [.absent]) == .done(.inconclusive))
    }

    // Excluded: control first (sharing allowed), then the test with exclusion on, twice if nothing showed.
    @Test func withExclusionOnTheControlComesFirst() {
        #expect(CaptureProbe.nextStep(excluded: true, control: nil, tests: []) == .captureControl)
    }

    @Test func aControlThatDidNotShowTheStripIsInconclusive() {
        #expect(CaptureProbe.nextStep(excluded: true, control: .absent, tests: []) == .done(.inconclusive))
        #expect(CaptureProbe.nextStep(excluded: true, control: .partial, tests: []) == .done(.inconclusive))
    }

    @Test func afterAGoodControlTheTestIsCaptured() {
        #expect(CaptureProbe.nextStep(excluded: true, control: .present, tests: []) == .captureTest)
    }

    @Test func aStripThatShowsWithExclusionOnMeansExclusionIsNotWorking() {
        #expect(CaptureProbe.nextStep(excluded: true, control: .present, tests: [.present]) == .done(.visible(exclusionWasOn: true)))
        #expect(CaptureProbe.nextStep(excluded: true, control: .present, tests: [.partial]) == .done(.visible(exclusionWasOn: true)))
    }

    @Test func oneAbsentTestIsConfirmedByASecondBeforeHidden() {
        #expect(CaptureProbe.nextStep(excluded: true, control: .present, tests: [.absent]) == .captureTest)
        #expect(CaptureProbe.nextStep(excluded: true, control: .present, tests: [.absent, .absent]) == .done(.hidden))
    }

    @Test func aSecondTestThatShowsTheStripIsVisibleNotHidden() {
        #expect(CaptureProbe.nextStep(excluded: true, control: .present, tests: [.absent, .present]) == .done(.visible(exclusionWasOn: true)))
    }

    @Test func hiddenNeverComesWithoutAGoodControl() {
        for control in [CaptureProbe.Presence.absent, .partial] {
            for tests in [[], [.absent], [.absent, .absent]] as [[CaptureProbe.Presence]] {
                #expect(CaptureProbe.nextStep(excluded: true, control: control, tests: tests) == .done(.inconclusive))
            }
        }
    }

    @Test func pixelRectFlipsYAndScalesToTheImage() {
        // A 1000 x 500 point screen at (0, 0), captured at 2x (2000 x 1000 pixels). A strip 100 x 40 points whose
        // bottom-left is at (50, 400), so its top is 60 points below the top of the screen.
        let rect = CaptureProbe.pixelRect(
            for: CGRect(x: 50, y: 400, width: 100, height: 40),
            onScreen: CGRect(x: 0, y: 0, width: 1000, height: 500),
            imageWidth: 2000, imageHeight: 1000)
        #expect(rect == CGRect(x: 100, y: 120, width: 200, height: 80))
    }

    @Test func pixelRectUsesTheScreenOrigin() {
        // A second display to the left and below: origin (-1920, -200).
        let rect = CaptureProbe.pixelRect(
            for: CGRect(x: -1900, y: 300, width: 200, height: 50),
            onScreen: CGRect(x: -1920, y: -200, width: 1920, height: 1080),
            imageWidth: 1920, imageHeight: 1080)
        // x = 20, top of the strip is at screen y 350 from the bottom, so 1080 - (500 + 50) = 530 from the top.
        #expect(rect == CGRect(x: 20, y: 530, width: 200, height: 50))
    }

    @Test func pixelRectIsClippedToTheImage() {
        let rect = CaptureProbe.pixelRect(
            for: CGRect(x: 950, y: 0, width: 200, height: 50),
            onScreen: CGRect(x: 0, y: 0, width: 1000, height: 500),
            imageWidth: 1000, imageHeight: 500)
        #expect(rect == CGRect(x: 950, y: 450, width: 50, height: 50))
        let outside = CaptureProbe.pixelRect(
            for: CGRect(x: 2000, y: 2000, width: 10, height: 10),
            onScreen: CGRect(x: 0, y: 0, width: 1000, height: 500),
            imageWidth: 1000, imageHeight: 500)
        #expect(outside.isEmpty)
    }

    @Test func stripFrameSitsInsideThePanelAndIsCentred() {
        let panel = CGRect(x: 100, y: 200, width: 600, height: 400)
        let strip = CaptureProbe.stripFrame(inside: panel)
        #expect(panel.contains(strip))
        #expect(strip.midX == panel.midX)
        #expect(strip.midY == panel.midY)
        #expect(strip.width > 0 && strip.height > 0)
    }

    @Test func stripFrameForATinyPanelStillFits() {
        let panel = CGRect(x: 0, y: 0, width: 50, height: 30)
        let strip = CaptureProbe.stripFrame(inside: panel)
        #expect(panel.contains(strip))
        #expect(strip.width > 0 && strip.height > 0)
    }
}
