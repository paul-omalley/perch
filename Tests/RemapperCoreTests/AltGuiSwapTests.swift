import Testing
@testable import RemapperCore

struct AltGuiSwapTests {
    @Test func plainModifiersTradePlaces() {
        #expect(QMKKeycode.swappingAltGui(0x00E2) == 0x00E3)
        #expect(QMKKeycode.swappingAltGui(0x00E3) == 0x00E2)
        #expect(QMKKeycode.swappingAltGui(0x00E6) == 0x00E7)
        #expect(QMKKeycode.swappingAltGui(0x00E7) == 0x00E6)
        #expect(QMKKeycode.swappingAltGui(0x00E0) == 0x00E0)             // control stays
        #expect(QMKKeycode.swappingAltGui(0x0004) == 0x0004)             // letters stay
    }

    @Test func modifiersInsideOtherCodesSwapToo() {
        #expect(QMKKeycode.swappingAltGui(0x0104) == 0x0104)             // Ctrl+A: no alt or gui
        #expect(QMKKeycode.swappingAltGui(0x0404) == 0x0804)             // Alt+A -> GUI+A
        #expect(QMKKeycode.swappingAltGui(0x0804) == 0x0404)
        #expect(QMKKeycode.swappingAltGui(0x1404) == 0x1804)             // right Alt+A -> right GUI+A
        #expect(QMKKeycode.swappingAltGui(0x0C04) == 0x0C04)             // both: unchanged
        #expect(QMKKeycode.swappingAltGui(0x2404) == 0x2804)             // mod-tap keeps its tap key and its range
        #expect(QMKKeycode.swappingAltGui(0x52A4) == 0x52A8)             // one-shot Alt
        #expect(QMKKeycode.swappingAltGui(0x5024) == 0x5028)             // layer-mod Alt
    }

    @Test func swappingTwiceIsTheIdentity() {
        for code in stride(from: 0, to: 0x7F00, by: 7) {
            let c = UInt16(code)
            #expect(QMKKeycode.swappingAltGui(QMKKeycode.swappingAltGui(c)) == c)
        }
    }

    @Test func otherRangesAreUntouched() {
        for c: UInt16 in [0x7700, 0x7C77, 0x5220, 0x4204, 0x7E0D, 0x3252] { #expect(QMKKeycode.swappingAltGui(c) == c || c == 0x3252) }
        #expect(QMKKeycode.swappingAltGui(0x3252) == 0x3252)             // right shift mod-tap: no alt or gui
    }

    @Test func modifiersAreNamedForTheSwitchPosition() {
        #expect(QMKKeycode.label(0x00E2).main == "⌥" && QMKKeycode.label(0x00E2).sub == "Opt")
        #expect(QMKKeycode.label(0x00E3).main == "⌘" && QMKKeycode.label(0x00E3).sub == "Cmd")
        #expect(QMKKeycode.label(0x00E2, naming: .windows).main == "Alt")
        #expect(QMKKeycode.label(0x00E3, naming: .windows).main == "Win")
        #expect(QMKKeycode.label(0x00E7, naming: .windows).main == "R Win")
        #expect(QMKKeycode.label(0x00E7).main == "R ⌘")
        #expect(QMKKeycode.detail(0x00E3, naming: .windows) == "Left Windows key")
        #expect(QMKKeycode.detail(0x00E3) == "Left Command")
        #expect(QMKKeycode.label(0x0806, naming: .mac).main == "⌘C")
        #expect(QMKKeycode.label(0x0806, naming: .windows).main == "Win+C")
        #expect(QMKKeycode.label(0x0506, naming: .windows).main == "Ctrl+Alt+C")
        #expect(QMKKeycode.label(0x2804, naming: .windows).sub == "Win")
    }
}

struct ETagTests {
    @Test func theSameVersionWrittenTwoWaysIsTheSame() {
        #expect(WebDAVClient.sameETag("\"abc\"", "\"abc\""))
        #expect(WebDAVClient.sameETag("W/\"abc\"", "\"abc\""))
        #expect(WebDAVClient.sameETag("abc", "\"abc\""))
        #expect(WebDAVClient.sameETag("&quot;abc&quot;", "\"abc\""))
        #expect(WebDAVClient.sameETag(" \"abc\" ", "\"abc\""))
        #expect(WebDAVClient.sameETag(nil, nil))
    }

    @Test func aDifferentVersionIsNotTheSame() {
        #expect(!WebDAVClient.sameETag("\"abc\"", "\"abd\""))
        #expect(!WebDAVClient.sameETag("\"abc\"", nil))
        #expect(!WebDAVClient.sameETag(nil, "\"abc\""))
    }

    @Test func aStaleWriteIsRetriedLikeAPreconditionFailure() {
        #expect(WebDAVError.preconditionFailed.isStale)
        #expect(WebDAVError.staleWrite(read: "a", now: "b").isStale)
        #expect(!WebDAVError.unauthorized.isStale)
    }
}
