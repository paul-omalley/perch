import Foundation
import Testing
@testable import RemapperCore

/// A keyboard with a trackball (the Keyball61) is one device in the window but two kinds in the config. Nothing here
/// touches a real keyboard or mouse.
@Suite("Linked devices")
struct LinkedDevicesTests {
    private let board = DeviceKind.keyboard(vendorID: 0x5957, productID: 0x0100)
    private let ball = DeviceKind.custom(vendorID: 0x5957, productID: 0x0100)
    private let alice = DeviceKind.keyboard(vendorID: 0x4F57, productID: 0x4110)

    @Test func theLinkingTableJoinsTheKeyballAndItsBall() {
        #expect(board.rawValue == "kbd-5957-0100" && ball.rawValue == "usb-5957-0100")
        #expect(LinkedDevices.trackball(of: board) == ball)
        #expect(LinkedDevices.keyboard(of: ball) == board)
        #expect(LinkedDevices.parts(of: board) == [board, ball])
    }

    @Test func otherDevicesAreNotLinked() {
        #expect(LinkedDevices.trackball(of: alice) == nil)
        #expect(LinkedDevices.keyboard(of: DeviceKind.custom(vendorID: 0x4F57, productID: 0x4110)) == nil)
        #expect(LinkedDevices.keyboard(of: .istPro) == nil)
        #expect(LinkedDevices.trackball(of: .istPro) == nil)
        #expect(LinkedDevices.keyboard(of: .trackpad) == nil)
        #expect(LinkedDevices.keyboard(of: DeviceKind("logi-mx-master")) == nil)
        #expect(LinkedDevices.parts(of: alice) == [alice])
        // A kind of the wrong shape for its prefix is not linked, and does not crash.
        #expect(LinkedDevices.trackball(of: DeviceKind("kbd-5957")) == nil)
        #expect(LinkedDevices.keyboard(of: DeviceKind("usb-zzzz-0100")) == nil)
        // The keyboard is not its own ball, and the ball is not a keyboard.
        #expect(LinkedDevices.keyboard(of: board) == nil)
        #expect(LinkedDevices.trackball(of: ball) == nil)
    }

    @Test func theBallIsATrackballWhateverItsRegisteredDetailsSay() {
        #expect(ball.isTrackball)
        #expect(!DeviceKind.custom(vendorID: 0x046D, productID: 0xC08B).isTrackball)
        // Kinds stay as they were: the ball is a mouse, the board is not.
        #expect(!ball.isKeyboard && board.isKeyboard)
    }

    // MARK: Home

    @Test func homeShowsOneCardWhenTheKeyboardIsThere() {
        let kinds: [DeviceKind] = [.istPro, board, alice, ball]
        #expect(LinkedDevices.homeDevices(kinds) == [.istPro, board, alice])
    }

    @Test func theBallAppearsOnItsOwnWhenOnlyTheMouseIsFound() {
        #expect(LinkedDevices.homeDevices([.istPro, ball]) == [.istPro, ball])
        #expect(LinkedDevices.homeDevices([ball]) == [ball])
        // And the keyboard alone is just the keyboard.
        #expect(LinkedDevices.homeDevices([board]) == [board])
        #expect(LinkedDevices.homeDevices([]).isEmpty)
    }

    @Test func homeKeepsOrderAndUnlinkedMice() {
        let other = DeviceKind.custom(vendorID: 0x046D, productID: 0xC08B)
        #expect(LinkedDevices.homeDevices([ball, other, board, .trackpad]) == [other, board, .trackpad])
    }

    @Test func aKeyboardWithABallIsConnectedWhenEitherHalfIs() {
        #expect(LinkedDevices.isConnected(board, among: [board]))
        #expect(LinkedDevices.isConnected(board, among: [ball]))
        #expect(!LinkedDevices.isConnected(board, among: []))
        #expect(!LinkedDevices.isConnected(board, among: [alice, .istPro]))
        // The ball alone is connected only when the ball is: its keyboard being plugged in is not news about it.
        #expect(LinkedDevices.isConnected(ball, among: [ball]))
        #expect(!LinkedDevices.isConnected(ball, among: [board]))
        #expect(LinkedDevices.isConnected(alice, among: [alice]))
    }

    // MARK: Sidebar

    @Test func aPlainKeyboardKeepsItsPages() {
        let plain = LinkedDevices.sections(for: alice, keyboardHasMenus: false)
        #expect(plain == [WorkspaceSection(heading: nil, pages: [.keys, .macros, .keyTester, .firmware, .health, .history])])
        let lit = LinkedDevices.sections(for: alice, keyboardHasMenus: true)
        #expect(lit == [WorkspaceSection(heading: nil, pages: [.keys, .macros, .menus, .keyTester, .firmware, .health, .history])])
    }

    @Test func aVialKeyboardGetsItsSettingsAndDynamicPages() {
        #expect(LinkedDevices.pages(for: alice, keyboardHasMenus: false, vialSettings: true, dynamicEntries: true, vialAdvanced: true) == [.keys, .macros, .dynamicEntries, .vialSettings, .vialAdvanced, .keyTester, .firmware, .health, .history])
        #expect(LinkedDevices.pages(for: alice, keyboardHasMenus: false, vialSettings: true) == [.keys, .macros, .vialSettings, .keyTester, .firmware, .health, .history])
        #expect(LinkedDevices.pages(for: alice, keyboardHasMenus: false, dynamicEntries: true) == [.keys, .macros, .dynamicEntries, .keyTester, .firmware, .health, .history])
        // A mouse never gets them.
        #expect(LinkedDevices.pages(for: .istPro, keyboardHasMenus: false, vialSettings: true, dynamicEntries: true) == [.settings, .buttons, .effects, .health, .history])
    }

    @Test func aMouseAndTheTrackpadKeepTheirPages() {
        #expect(LinkedDevices.pages(for: .istPro, keyboardHasMenus: false) == [.settings, .buttons, .effects, .health, .history])
        #expect(LinkedDevices.pages(for: ball, keyboardHasMenus: false) == [.settings, .buttons, .effects, .health, .history])
        #expect(LinkedDevices.pages(for: .trackpad, keyboardHasMenus: false) == [.trackpad, .effects])
    }

    @Test func theKeyballHasTheKeyboardPagesThenATrackballGroup() {
        let sections = LinkedDevices.sections(for: board, keyboardHasMenus: false)
        #expect(sections.count == 2)
        #expect(sections[0] == WorkspaceSection(heading: nil, pages: [.keys, .macros, .keyTester, .firmware, .health, .history]))
        #expect(sections[1] == WorkspaceSection(heading: "Trackball", pages: [.settings, .buttons, .effects, .trackballHealth, .trackballHistory]))
        // Every page is in the sidebar once, so a selection is never ambiguous.
        let all = LinkedDevices.pages(for: board, keyboardHasMenus: true)
        #expect(Set(all).count == all.count)
        #expect(all.contains(.menus) && all.contains(.buttons))
    }

    // MARK: Which device a page works on

    @Test func theMousePagesOfTheKeyballWorkOnTheBall() {
        for page: DevicePage in [.settings, .buttons, .effects, .trackballHealth, .trackballHistory] {
            #expect(LinkedDevices.target(of: page, in: board) == ball)
            #expect(LinkedDevices.isTrackballPage(page, in: board))
        }
        for page: DevicePage in [.keys, .macros, .menus, .keyTester, .firmware, .health, .history] {
            #expect(LinkedDevices.target(of: page, in: board) == board)
            #expect(!LinkedDevices.isTrackballPage(page, in: board))
        }
    }

    @Test func everyPageOfAnyOtherDeviceWorksOnItself() {
        for kind in [alice, .istPro, ball, .trackpad] {
            for page in DevicePage.allCases {
                #expect(LinkedDevices.target(of: page, in: kind) == kind)
                #expect(!LinkedDevices.isTrackballPage(page, in: kind))
            }
        }
    }

    @Test func theBallsBindingsAreStoredUnderItsOwnKindAndAppProfilesApplyToIt() {
        // The Buttons page edits the scope of the ball's kind, so its bindings land under `usb-5957-0100`, never `kbd-...`.
        let trigger = Trigger(.hidBit, 3)
        var config = AppConfig(bindings: [])
        let scope = BindingScope(device: LinkedDevices.target(of: .buttons, in: board))
        config.setRow(ButtonRow(actionID: ActionCatalog.scrollMode, mode: .hold), for: trigger, in: scope)
        let appScope = BindingScope(device: ball, app: "com.apple.Safari")
        config.setRow(ButtonRow(actionID: "missionControl"), for: trigger, in: appScope)
        #expect(config.row(for: trigger, in: scope).actionID == ActionCatalog.scrollMode)
        #expect(config.resolved(device: ball, app: nil).binding(for: trigger)?.action.kind == .scrollMode)
        #expect(config.resolved(device: ball, app: "com.apple.Safari").binding(for: trigger)?.action.kind == .system)
        // The keyboard's own scope sees none of it.
        #expect(config.resolved(device: board, app: nil).binding(for: trigger) == nil)
        #expect(config.profiles.allSatisfy { $0.device == ball })
    }
}
