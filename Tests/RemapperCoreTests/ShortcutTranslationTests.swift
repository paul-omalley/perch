import XCTest
@testable import RemapperCore

final class ShortcutTranslationTests: XCTestCase {
    private func translate(_ key: Int, shift: Bool = false, command: Bool = false, app: String = "com.apple.TextEdit") -> ShortcutTranslation.Chord? {
        ShortcutTranslation.translate(keyCode: key, control: true, shift: shift, command: command, option: false,
                                      app: app, exclusions: ShortcutTranslation.defaultExclusions)
    }

    func testControlActsAsCommand() {
        XCTAssertEqual(translate(8), .init(keyCode: 8, modifiers: ["command"]))
        XCTAssertEqual(translate(16), .init(keyCode: 6, modifiers: ["command", "shift"]))
        XCTAssertNil(translate(48))                          // Control+Tab already changes tab
        XCTAssertNil(translate(8, command: true))
        XCTAssertNil(translate(8, app: "com.vmware.fusion"))
    }

    func testTerminalsKeepControlC() {
        XCTAssertNil(translate(8, app: "com.apple.Terminal"))
        XCTAssertEqual(translate(8, shift: true, app: "com.apple.Terminal"), .init(keyCode: 8, modifiers: ["command"]))
    }

    func testChangedKeys() {
        func changed(_ key: Int) -> ShortcutTranslation.Chord? {
            ShortcutTranslation.translate(keyCode: key, control: true, shift: false, command: false, option: false,
                                          app: "com.apple.TextEdit", exclusions: "", changes: "r=cmd+shift+r, c=none")
        }
        XCTAssertEqual(changed(15), .init(keyCode: 15, modifiers: ["command", "shift"]))
        XCTAssertNil(changed(8))
    }
}
