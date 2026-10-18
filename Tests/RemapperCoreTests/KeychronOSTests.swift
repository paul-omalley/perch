import Testing
@testable import RemapperCore

struct KeychronOSTests {
    private let custom: [(name: String, short: String?, title: String?)] = [
        ("Left Option", "LOpt", "[KC_LOPTN] Left Option"), ("Right Option", "ROpt", nil), ("Left Command", "LCmd", nil), ("Right Command", "RCmd", nil),
        ("Mission Control", "MCtl", nil), ("Launchpad", "LPad", nil), ("Task View", "Task", nil),
    ]
    private var mods: [Int: UInt16] { KeychronOS.macModifierIndexes(custom: custom) }

    @Test func defaultLayerIsReadFromTheReply() {
        #expect(KeychronOS.requestDefaultLayer().first == 0xA3)
        #expect(KeychronOS.defaultLayer(from: VIA.pad([0xA3, 2])) == 2)
        #expect(KeychronOS.defaultLayer(from: VIA.pad([0xA2, 2])) == nil)
    }

    @Test func layersPairUpOnlyOnAFourLayerBoard() {
        #expect(KeychronOS.partner(of: 0, layerCount: 4) == 2 && KeychronOS.partner(of: 3, layerCount: 4) == 1)
        #expect(KeychronOS.partner(of: 0, layerCount: 3) == nil && KeychronOS.partner(of: 4, layerCount: 5) == nil)
        #expect(KeychronOS.name(of: 2, layerCount: 4) == "Windows" && KeychronOS.name(of: 1, layerCount: 4) == "Mac Fn")
    }

    @Test func theFourOptionAndCommandKeysAreFoundByName() {
        #expect(mods == [0: 0x00E2, 1: 0x00E6, 2: 0x00E3, 3: 0x00E7])
    }

    @Test func macModifiersBecomeStandardKeysOtherCustomKeysAreLeftAlone() {
        #expect(KeychronOS.mirrored(0x7E00, from: 0, layerCount: 4, macModifiers: mods) == .code(0x00E2))
        #expect(KeychronOS.mirrored(0x7E03, from: 0, layerCount: 4, macModifiers: mods) == .code(0x00E7))
        #expect(KeychronOS.mirrored(0x7E04, from: 0, layerCount: 4, macModifiers: mods) == .skip)
    }

    @Test func layerKeysPointAtTheOtherSystemsLayers() {
        #expect(KeychronOS.mirrored(0x5221, from: 0, layerCount: 4, macModifiers: mods) == .code(0x5223))     // MO(1) -> MO(3)
        #expect(KeychronOS.mirrored(0x5223, from: 2, layerCount: 4, macModifiers: mods) == .code(0x5221))     // MO(3) -> MO(1)
        #expect(KeychronOS.mirrored(0x5260, from: 0, layerCount: 4, macModifiers: mods) == .code(0x5262))     // TG(0) -> TG(2)
        #expect(KeychronOS.mirrored(0x4104, from: 0, layerCount: 4, macModifiers: mods) == .code(0x4304))     // LT(1, A) -> LT(3, A)
        #expect(KeychronOS.mirrored(0x5021, from: 0, layerCount: 4, macModifiers: mods) == .code(0x5061))     // LM(1, ctrl) -> LM(3, ctrl)
        #expect(KeychronOS.mirrored(0x5223, from: 0, layerCount: 4, macModifiers: mods) == .code(0x5223))     // a Windows layer from a Mac layer stays
        #expect(KeychronOS.mirrored(0x52A4, from: 0, layerCount: 4, macModifiers: mods) == .code(0x52A4))     // one-shot Alt is not a layer
    }

    @Test func ordinaryKeysAreCopiedAsTheyAre() {
        for c: UInt16 in [0x0000, 0x0001, 0x0004, 0x00E0, 0x0806, 0x2804, 0x7700, 0x7C77] {
            #expect(KeychronOS.mirrored(c, from: 0, layerCount: 4, macModifiers: mods) == .code(c))
        }
    }

    @Test func aPlanListsOnlyWhatDiffers() {
        var map = VIAKeymap(layers: 4, rows: 1, cols: 4)
        // Mac layer: LCtrl, Option(custom), Command(custom), MO(1). Windows layer as Keychron ships it: LCtrl, Win, Alt, MO(3).
        for (c, code) in [0x00E0, 0x7E00, 0x7E02, 0x5221].enumerated() { map.set(UInt16(code), layer: 0, row: 0, col: c) }
        for (c, code) in [0x00E0, 0x00E3, 0x00E2, 0x5223].enumerated() { map.set(UInt16(code), layer: 2, row: 0, col: c) }
        let plan = KeychronOS.plan(map, from: 0, macModifiers: mods)
        #expect(plan == [.init(layer: 2, row: 0, col: 1, code: 0x00E2), .init(layer: 2, row: 0, col: 2, code: 0x00E3)])
        #expect(KeychronOS.plan(map, from: 4, macModifiers: mods).isEmpty)
    }
}
