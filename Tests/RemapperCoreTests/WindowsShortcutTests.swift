import XCTest
@testable import RemapperCore

final class WindowsShortcutTests: XCTestCase {
    func testCtrlBecomesCommandAndWinBecomesControl() {
        let copy = WindowsShortcut.parse("ctrl+c")
        XCTAssertEqual(copy?.keyCode, 8)
        XCTAssertEqual(copy?.modifiers, ["command"])
        XCTAssertEqual(WindowsShortcut.parse("Win+Alt+Shift+Left")?.modifiers, ["control", "option", "shift"])
        XCTAssertEqual(WindowsShortcut.parse("ctrl++")?.keyCode, 24)
        XCTAssertNil(WindowsShortcut.parse("ctrl+printscreen"))
        XCTAssertNil(WindowsShortcut.parse("ctrl"))
        XCTAssertNil(WindowsShortcut.parse("a+b"))
    }

    func testOnlyAWindowsShortcutIsTranslated() {
        XCTAssertEqual(ActionSpec(.shortcut, target: "ctrl+t").translatedForMac.keyCode, 17)
        XCTAssertEqual(ActionSpec(.shortcut, keyCode: 1, target: "ctrl+t").translatedForMac.keyCode, 1)
        XCTAssertNil(ActionSpec(.typeText, target: "ctrl+t").translatedForMac.keyCode)
    }

    func testSpecialChordsAndMediaKeys() {
        XCTAssertEqual(WindowsShortcut.parse("ctrl+tab")?.modifiers, ["control"])
        XCTAssertEqual(WindowsShortcut.parse("ctrl+backspace")?.modifiers, ["option"])
        XCTAssertEqual(ActionSpec(.shortcut, target: "volumeup").translatedForMac.mediaKey, "volumeUp")
    }
}
