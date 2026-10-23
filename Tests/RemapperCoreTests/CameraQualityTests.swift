import Foundation
import Testing
@testable import RemapperCore

@Suite("Mirror quality and frame rate")
struct CameraQualityTests {
    private typealias F = CameraFormatChoice.Format
    private let v420: UInt32 = 0x34323076, mjpg: UInt32 = 0x646d6231

    /// The Insta360 Link with portrait resolution on: portrait formats mixed in, 60 fps up to 1080p and 30 fps at 4K.
    private var link: [F] {[
        F(width: 736, height: 1280, maxFrameRate: 60), F(width: 1080, height: 1920, maxFrameRate: 60),
        F(width: 1280, height: 720, maxFrameRate: 60, frameRateRanges: [1...30, 60...60]), F(width: 1280, height: 960, maxFrameRate: 60),
        F(width: 1920, height: 1080, maxFrameRate: 60, frameRateRanges: [1...60]), F(width: 1920, height: 1440, maxFrameRate: 60),
        F(width: 3840, height: 2160, maxFrameRate: 30, frameRateRanges: [1...30]),
    ]}
    /// A built-in camera: 480p and 720p only, 30 fps.
    private var macbook: [F] {[
        F(width: 640, height: 480, maxFrameRate: 30), F(width: 1280, height: 720, maxFrameRate: 30), F(width: 1920, height: 1080, maxFrameRate: 30),
    ]}

    @Test func autoKeepsTheExistingRule() {
        let c = CameraFormatChoice.pick(link, quality: .auto, frameRate: 0)
        #expect(c.index == CameraFormatChoice.best(link) && c.index == 2)
        #expect(c.frameRate == nil)
        #expect(c.description == "Automatic: using 720p")
        #expect(CameraFormatChoice.pick(macbook, quality: .auto, frameRate: 0).index == CameraFormatChoice.best(macbook))
    }

    @Test func exactQualityAndRate() {
        let c = CameraFormatChoice.pick(link, quality: .p1080, frameRate: 60)
        #expect(c.index == 4 && c.frameRate == 60)
        #expect(c.description == "Using 1080p at 60 fps")
        let k = CameraFormatChoice.pick(link, quality: .p2160, frameRate: 30)
        #expect(k.index == 6 && k.description == "Using 4K at 30 fps")
    }

    @Test func neverPicksPortrait() {
        for q in MirrorQuality.allCases {
            let c = CameraFormatChoice.pick(link, quality: q, frameRate: 0)
            #expect(c.index != nil && link[c.index!].isLandscape)
        }
        let portraitOnly = [F(width: 1080, height: 1920, maxFrameRate: 60)]
        let none = CameraFormatChoice.pick(portraitOnly, quality: .p1080, frameRate: 30)
        #expect(none.index == nil)
        #expect(CameraFormatChoice.availableQualities(portraitOnly) == [.auto])
    }

    @Test func missingQualityFallsBackLowerThenHigher() {
        let c = CameraFormatChoice.pick(macbook, quality: .p2160, frameRate: 0)
        #expect(c.index == 2 && c.description == "This camera has no 4K: using 1080p")
        // Nothing lower than 720p is wanted and only 1080p and up exist: the nearest higher is used.
        let big = [F(width: 1920, height: 1080, maxFrameRate: 30), F(width: 3840, height: 2160, maxFrameRate: 30)]
        let c2 = CameraFormatChoice.pick(big, quality: .p480, frameRate: 0)
        #expect(c2.index == 0 && c2.description == "This camera has no 480p: using 1080p")
        // 1080p wanted, 720p and 4K exist: the lower one wins over the higher.
        let split = [F(width: 1280, height: 720, maxFrameRate: 30), F(width: 3840, height: 2160, maxFrameRate: 30)]
        #expect(CameraFormatChoice.pick(split, quality: .p1080, frameRate: 0).index == 0)
    }

    @Test func missingRateFallsBackLowerThenHigher() {
        // 60 asked for at 4K, which only does 30: the lower one.
        let c = CameraFormatChoice.pick(link, quality: .p2160, frameRate: 60)
        #expect(c.frameRate == 30 && c.description == "Using 4K at 30 fps (60 fps is not available at 4K)")
        // 24 asked for on a camera that only offers 30 and 60 separately: the nearest higher.
        let discrete = [F(width: 1920, height: 1080, maxFrameRate: 60, frameRateRanges: [30...30, 60...60])]
        let d = CameraFormatChoice.pick(discrete, quality: .p1080, frameRate: 24)
        #expect(d.frameRate == 30)
        // 25 inside a 1...30 range is exact.
        #expect(CameraFormatChoice.pick(link, quality: .p1080, frameRate: 25).frameRate == 25)
    }

    @Test func prefersTheFormatThatDoesTheRate() {
        let two = [F(width: 1920, height: 1080, maxFrameRate: 30, frameRateRanges: [1...30]), F(width: 1920, height: 1080, maxFrameRate: 60, frameRateRanges: [1...60])]
        #expect(CameraFormatChoice.pick(two, quality: .p1080, frameRate: 60).index == 1)
        #expect(CameraFormatChoice.pick(two, quality: .p1080, frameRate: 30).index == 0)       // both do 30: the first
    }

    @Test func keepsTheNativePixelFormat() {
        let both = [F(width: 1920, height: 1080, maxFrameRate: 30, pixelFormat: mjpg), F(width: 1920, height: 1080, maxFrameRate: 30, pixelFormat: v420)]
        #expect(CameraFormatChoice.pick(both, quality: .p1080, frameRate: 0, nativePixelFormat: mjpg).index == 0)
        #expect(CameraFormatChoice.pick(both, quality: .p1080, frameRate: 0, nativePixelFormat: v420).index == 1)
        #expect(CameraFormatChoice.pick(both, quality: .p1080, frameRate: 0).index == 1)         // no native known: a common one over motion JPEG
    }

    @Test func listsOnlyWhatTheCameraSupports() {
        #expect(CameraFormatChoice.availableQualities(link) == [.auto, .p720, .p1080, .p2160])
        #expect(CameraFormatChoice.availableQualities(macbook) == [.auto, .p480, .p720, .p1080])
        #expect(CameraFormatChoice.availableQualities([]) == [.auto])
        #expect(CameraFormatChoice.availableFrameRates(link, quality: .p1080) == [0, 24, 25, 30, 60])
        #expect(CameraFormatChoice.availableFrameRates(link, quality: .p2160) == [0, 24, 25, 30])
        #expect(CameraFormatChoice.availableFrameRates(link, quality: .auto) == [0, 24, 25, 30, 60])
        #expect(CameraFormatChoice.availableFrameRates(macbook, quality: .p720) == [0, 24, 25, 30])
        #expect(CameraFormatChoice.availableFrameRates([], quality: .auto) == [0])
    }

    @Test func discreteRatesAreNotInvented() {
        let discrete = [F(width: 1920, height: 1080, maxFrameRate: 60, frameRateRanges: [30...30, 60...60])]
        #expect(CameraFormatChoice.availableFrameRates(discrete, quality: .p1080) == [0, 30, 60])
    }

    @Test func settingsAreTolerantAndClamped() throws {
        let d = MirrorSettings()
        #expect(d.quality == .auto && d.frameRate == 0)
        let m = try JSONDecoder().decode(MirrorSettings.self, from: Data("{\"quality\":\"1080p\",\"frameRate\":60}".utf8))
        #expect(m.quality == .p1080 && m.frameRate == 60)
        let bad = try JSONDecoder().decode(MirrorSettings.self, from: Data("{\"quality\":\"8k\",\"frameRate\":\"fast\",\"size\":300}".utf8))
        #expect(bad.quality == .auto && bad.frameRate == 0 && bad.size == 300)
        let old = try JSONDecoder().decode(MirrorSettings.self, from: Data("{\"size\":300}".utf8))
        #expect(old.quality == .auto && old.frameRate == 0)
        var s = MirrorSettings(); s.frameRate = 29
        #expect(s.clamped.frameRate == 30)
        s.frameRate = -5; #expect(s.clamped.frameRate == 0)
        s.frameRate = 120; #expect(s.clamped.frameRate == 60)
        s.quality = .p2160; s.frameRate = 24
        let back = try JSONDecoder().decode(MirrorSettings.self, from: JSONEncoder().encode(s))
        #expect(back.quality == .p2160 && back.frameRate == 24)
        let json = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        #expect(json.contains("\"quality\":\"2160p\""))
    }
}
