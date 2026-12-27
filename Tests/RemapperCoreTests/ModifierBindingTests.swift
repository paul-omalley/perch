import XCTest
@testable import RemapperCore

final class ModifierBindingTests: XCTestCase {
    func testExactModifiersAndNarrowestScope() {
        let t = Trigger(.hidBit, 3)
        var c = AppConfig(bindings: [])
        c.modifierBindings = [
            ModifierBinding(trigger: t, modifiers: ["control"], action: ActionSpec(.effects)),
            ModifierBinding(trigger: t, modifiers: ["control"], action: ActionSpec(.pointerSpeed), app: "a"),
        ]
        c.profiles = [BindingProfile(device: nil, app: "a", appName: "A", bindings: [])]
        XCTAssertNil(c.resolved(device: nil, app: nil, modifiers: []).binding(for: t))
        XCTAssertNil(c.resolved(device: nil, app: nil, modifiers: ["control", "shift"]).binding(for: t))
        XCTAssertEqual(c.resolved(device: nil, app: "b", modifiers: ["control"]).binding(for: t)?.action.kind, .effects)
        XCTAssertEqual(c.resolved(device: nil, app: "a", modifiers: ["control"]).binding(for: t)?.action.kind, .pointerSpeed)
    }

    func testAChordNeedsItsHeldButton() {
        let starter = Trigger(.hidBit, 3), second = Trigger(.hidBit, 4)
        var c = AppConfig(bindings: [])
        c.modifierBindings = [ModifierBinding(trigger: second, modifiers: [], action: ActionSpec(.effects), hold: starter)]
        XCTAssertEqual(c.chordStarters(device: nil, app: nil), [starter])
        XCTAssertNil(c.resolved(device: nil, app: nil, modifiers: []).binding(for: second))
        XCTAssertEqual(c.resolved(device: nil, app: nil, modifiers: [], holding: [starter]).binding(for: second)?.action.kind, .effects)
        XCTAssertEqual(c.resolved(device: nil, app: nil, modifiers: []).binding(for: starter)?.action.kind, .mouseClick)
    }
}
