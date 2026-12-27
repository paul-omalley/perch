import XCTest
@testable import RemapperCore

final class ShortcutTranslationTests: XCTestCase {
    private func translate(_ key: Int, shift: Bool = false, command: Bool = false, app: String = "com.apple.TextEdit") -> ShortcutTranslation.Chord? {
        ShortcutTranslation.translate(keyCode: key, control: true, shift: shift, command: command, option: false,
                                      app: app, exclusions: ShortcutTranslation.defaultExclusions)
    }

    func testControlActsAsCommand() {
        XCTAssertEqual(translate(8), .init(keyCode: 8, command: true, shift: false))
        XCTAssertEqual(translate(16), .init(keyCode: 6, command: true, shift: true))
        XCTAssertNil(translate(48))                          // Control+Tab already changes tab
        XCTAssertNil(translate(8, command: true))
        XCTAssertNil(translate(8, app: "com.vmware.fusion"))
    }

    func testTerminalsKeepControlC() {
        XCTAssertNil(translate(8, app: "com.apple.Terminal"))
        XCTAssertEqual(translate(8, shift: true, app: "com.apple.Terminal"), .init(keyCode: 8, command: true, shift: false))
    }
}
