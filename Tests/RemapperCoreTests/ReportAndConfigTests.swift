import CoreGraphics
import Foundation
import Testing
@testable import RemapperCore

@Suite("ReportParser")
struct ReportParserTests {
    let huge = ElecomDevices.layout(productID: 0x010D)!
    let bridge = ElecomDevices.layout(productID: 0x01A9)!

    @Test("Huge report with the ID byte included")
    func hugeWithID() {
        // [id=1][buttons=0x20 (Fn1)][x=+5][y=-3][wheel=0][pan=0]
        let bytes: [UInt8] = [0x01, 0x20, 0x05, 0x00, 0xFD, 0xFF, 0x00, 0x00]
        let r = ReportParser.parse(reportID: 1, bytes: bytes, layout: huge)
        #expect(r == MouseReport(buttons: 0x20, dx: 5, dy: -3, wheel: 0, pan: 0))
    }

    @Test("The same report without the ID byte")
    func hugeWithoutID() {
        let bytes: [UInt8] = [0x20, 0x05, 0x00, 0xFD, 0xFF, 0x00, 0x00]
        let r = ReportParser.parse(reportID: 1, bytes: bytes, layout: huge)
        #expect(r == MouseReport(buttons: 0x20, dx: 5, dy: -3, wheel: 0, pan: 0))
    }

    @Test("Captured Fn bytes from the LinearMouse PR decode as bits 5, 6 and 7")
    func fnBits() {
        for (byte, bit) in [(UInt8(0x20), 5), (0x40, 6), (0x80, 7)] {
            let r = ReportParser.parse(reportID: 1, bytes: [1, byte, 0, 0, 0, 0, 0, 0], layout: huge)!
            var tracker = ButtonEdgeTracker()
            let edges = tracker.edges(for: r.buttons)
            #expect(edges.count == 1)
            #expect(edges[0].bit == bit && edges[0].down)
        }
    }

    @Test("Large and negative deltas are signed 16-bit little endian")
    func signedDeltas() {
        // dx = -300 (0xFED4), dy = +1000 (0x03E8)
        let bytes: [UInt8] = [0x01, 0x00, 0xD4, 0xFE, 0xE8, 0x03, 0xFF, 0x01]
        let r = ReportParser.parse(reportID: 1, bytes: bytes, layout: huge)!
        #expect(r.dx == -300)
        #expect(r.dy == 1000)
        #expect(r.wheel == -1)
        #expect(r.pan == 1)
    }

    @Test("Bridge G1000 mouse is report ID 2; ID 1 (keyboard) is ignored")
    func bridgeMouseReport() {
        let mouse: [UInt8] = [0x02, 0x08, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00]
        #expect(ReportParser.parse(reportID: 2, bytes: mouse, layout: bridge)?.buttons == 0x08)
        let keyboard: [UInt8] = [0x01, 0x00, 0x00, 0x04, 0, 0, 0, 0, 0]
        #expect(ReportParser.parse(reportID: 1, bytes: keyboard, layout: bridge) == nil)
    }

    @Test("Short or wrong reports are rejected")
    func rejects() {
        #expect(ReportParser.parse(reportID: 1, bytes: [1, 0, 0], layout: huge) == nil)
        #expect(ReportParser.parse(reportID: 2, bytes: [2, 0, 0, 0, 0, 0, 0, 0], layout: huge) == nil)
    }

    @Test("Unknown products have no layout")
    func unknown() {
        #expect(ElecomDevices.layout(productID: 0xBEEF) == nil)
    }
}

@Suite("ButtonEdgeTracker")
struct ButtonEdgeTrackerTests {
    @Test("Press then release")
    func pressRelease() {
        var t = ButtonEdgeTracker()
        #expect(t.edges(for: 0x00).isEmpty)
        let down = t.edges(for: 0x20)
        #expect(down.map(\.bit) == [5] && down.allSatisfy(\.down))
        #expect(t.edges(for: 0x20).isEmpty)               // held: no new edge
        let up = t.edges(for: 0x00)
        #expect(up.map(\.bit) == [5] && up.allSatisfy { !$0.down })
    }

    @Test("Two buttons change at once")
    func chord() {
        var t = ButtonEdgeTracker()
        _ = t.edges(for: 0x01)
        let e = t.edges(for: 0x60)   // bit 0 up, bits 5 and 6 down
        #expect(Set(e.map(\.bit)) == [0, 5, 6])
        #expect(e.first { $0.bit == 0 }?.down == false)
    }
}

@Suite("Geometry")
struct GeometryTests {
    let a = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let b = CGRect(x: 1000, y: 0, width: 1000, height: 800)

    @Test("A point inside any frame is unchanged")
    func inside() {
        #expect(Geometry.clamp(CGPoint(x: 1500, y: 400), to: [a, b]) == CGPoint(x: 1500, y: 400))
    }

    @Test("Outside snaps to the nearest edge, 1 pt short of the far side")
    func snap() {
        let p = Geometry.clamp(CGPoint(x: 2500, y: 400), to: [a, b])
        #expect(p == CGPoint(x: 1999, y: 400))
        let q = Geometry.clamp(CGPoint(x: -50, y: -50), to: [a, b])
        #expect(q == CGPoint(x: 0, y: 0))
    }

    @Test("Boxing to one frame")
    func boxing() {
        let p = Geometry.clamp(CGPoint(x: 1500, y: 400), to: [a])
        #expect(p == CGPoint(x: 999, y: 400))
    }

    @Test("Radius is a percentage of height")
    func radius() {
        // Logi default: 40 percent of an 800 pt high screen = 320 pt diameter.
        #expect(Geometry.radius(percent: 40, screenHeight: 800) == 160)
    }
}

@Suite("Config")
struct ConfigTests {
    @Test("Default config round-trips through JSON")
    func roundTrip() throws {
        let original = AppConfig.default
        let decoded = try ConfigStore.decode(try ConfigStore.encode(original))
        #expect(decoded == original)
    }

    @Test("Logi's observed defaults")
    func logiDefaults() {
        let c = AppConfig.default
        #expect(c.gate.startDistance == 20)
        #expect(c.gate.holdThreshold == 0.5)
        #expect(c.gate.doublePressWindow == 1.0)
        #expect(c.effects.pointerMode == .highlightFirst)
        #expect(c.effects.magnification == 2.0)
        #expect(c.effects.fadeDuration == 0.5)
        #expect(c.effects.magnifierDiameterPercent == 40)
    }

    @Test("Bindings map to swallowed mouse buttons")
    func swallowed() {
        #expect(AppConfig.default.swallowedMouseButtons == [5, 6])
        #expect(AppConfig.default.binding(for: Trigger(.hidBit, 5))?.action.kind == .effects)
        #expect(AppConfig.default.binding(for: Trigger(.hidBit, 0)) == nil)
    }

    @Test("loadOrCreate writes the default file once")
    func loadOrCreate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("trk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("config.json")
        let first = try ConfigStore.loadOrCreate(at: url)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(first == AppConfig.default)

        var edited = first
        edited.effects.pointerMode = .cursorFirst
        try ConfigStore.encode(edited).write(to: url)
        #expect(try ConfigStore.loadOrCreate(at: url).effects.pointerMode == .cursorFirst)
    }

    @Test("A hand-written minimal file decodes")
    func minimalJSON() throws {
        let json = """
        {"version":1,
         "gate":{"startDistance":20,"holdThreshold":0.5,"doublePressWindow":1},
         "effects":{"selected":["magnifier"],"pointerMode":"cursorFirst","centerOnStart":false,
           "freeze":true,"boxing":false,"onlyCurrentScreen":false,"motionScale":1,
           "magnifierDiameterPercent":73,"magnifierColor":{"r":1,"g":1,"b":1,"a":1},
           "magnification":2,"vignetteDiameterPercent":45,
           "vignetteColor":{"r":0,"g":0,"b":0,"a":0.8},"fadeDuration":0.5},
         "bindings":[{"trigger":{"kind":"key","value":105},"action":{"kind":"effects"}}]}
        """
        let c = try ConfigStore.decode(Data(json.utf8))
        #expect(c.effects.freeze)
        #expect(c.effects.magnifierDiameterPercent == 73)
        #expect(c.swallowedKeys == [105])
    }
}

@Suite("Pointer speed config")
struct PointerSpeedConfigTests {
    @Test("Hold and toggle bindings round-trip")
    func roundTrip() throws {
        var c = AppConfig.default
        c.pointerSpeed = PointerSpeedSettings(factor: 0.25)
        c.bindings.append(ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.pointerSpeed, mode: .hold)))
        c.bindings.append(ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.pointerSpeed, mode: .toggle, speedFactor: 0.5)))
        let decoded = try ConfigStore.decode(try ConfigStore.encode(c))
        #expect(decoded == c)
        #expect(decoded.binding(for: Trigger(.hidBit, 4))?.action.mode == .toggle)
        #expect(decoded.binding(for: Trigger(.hidBit, 4))?.action.speedFactor == 0.5)
    }

    @Test("A config file written before pointerSpeed existed still loads")
    func oldFileLoads() throws {
        let json = """
        {"version":1,
         "gate":{"startDistance":20,"holdThreshold":0.5,"doublePressWindow":1},
         "effects":{"selected":["vignette"],"pointerMode":"highlightFirst","centerOnStart":false,
           "freeze":false,"boxing":false,"onlyCurrentScreen":false,"motionScale":1,
           "magnifierDiameterPercent":40,"magnifierColor":{"r":1,"g":1,"b":1,"a":1},
           "magnification":2,"vignetteDiameterPercent":40,
           "vignetteColor":{"r":0,"g":0,"b":0,"a":0.8},"fadeDuration":0.5},
         "bindings":[]}
        """
        let c = try ConfigStore.decode(Data(json.utf8))
        #expect(c.pointerSpeed.factor == 0.3)
    }
}


@Suite("Live magnifier settings")
struct LiveMagnifierConfigTests {
    @Test("Live is on by default, at 30 fps, with no cursor in the lens")
    func defaults() {
        let e = EffectSettings()
        #expect(e.magnifierLive)
        #expect(e.liveFrameRate == 30)
        #expect(!e.lensShowsCursor)
    }

    @Test("A config written before the live settings existed still loads, with defaults")
    func oldFile() throws {
        let json = """
        {"version":1,
         "gate":{"startDistance":20,"holdThreshold":0.5,"doublePressWindow":1},
         "effects":{"selected":["magnifier"],"pointerMode":"cursorFirst","centerOnStart":false,
           "freeze":false,"boxing":false,"onlyCurrentScreen":false,"motionScale":1,
           "magnifierDiameterPercent":50,"magnifierColor":{"r":1,"g":1,"b":1,"a":1},
           "magnification":3,"vignetteDiameterPercent":40,
           "vignetteColor":{"r":0,"g":0,"b":0,"a":0.8},"fadeDuration":0.5},
         "bindings":[]}
        """
        let c = try ConfigStore.decode(Data(json.utf8))
        #expect(c.effects.magnifierDiameterPercent == 50)     // kept
        #expect(c.effects.magnification == 3)                  // kept
        #expect(c.effects.magnifierLive)                        // defaulted
    }

    @Test("A near-empty effects block loads entirely from defaults")
    func sparse() throws {
        let json = #"{"version":1,"gate":{"startDistance":20,"holdThreshold":0.5,"doublePressWindow":1},"effects":{},"bindings":[]}"#
        let c = try ConfigStore.decode(Data(json.utf8))
        #expect(c.effects == EffectSettings())
    }

    @Test("The new fields round trip")
    func roundTrip() throws {
        var c = AppConfig.default
        c.effects.magnifierLive = false
        c.effects.liveFrameRate = 60
        c.effects.lensShowsCursor = true
        #expect(try ConfigStore.decode(try ConfigStore.encode(c)) == c)
    }
}
