import Foundation
import Testing
@testable import RemapperCore

@Suite("ButtonRow")
struct ButtonRowTests {
    let trigger = Trigger(.hidBit, 5)

    @Test("A plain row with nothing chosen makes no binding")
    func empty() {
        #expect(ButtonRow().makeBinding(trigger: trigger) == nil)
    }

    @Test("Controls read as their real defaults, not as an anonymous default")
    func realDefaults() {
        let c = AppConfig(bindings: [])
        #expect(c.row(forBit: 0).actionID == "leftClick")
        #expect(c.row(forBit: 1).actionID == "rightClick")
        #expect(c.row(forBit: 2).actionID == "middleClick")
        #expect(c.row(forBit: 3).actionID == "mouseBack")
        #expect(c.row(forBit: 4).actionID == "mouseForward")
        #expect(c.row(forBit: 5).actionID == ActionCatalog.none)
        #expect(c.row(for: Trigger(.wheel, WheelDirection.up.rawValue)).actionID == "scrollUp")
        #expect(c.row(for: Trigger(.wheel, WheelDirection.tiltRight.rawValue)).actionID == "scrollRight")
    }

    @Test("Choosing a control's own default stores nothing, so the button is not swallowed")
    func choosingDefaultStoresNothing() {
        var c = AppConfig(bindings: [])
        c.setRow(ButtonRow(actionID: "leftClick"), forBit: 0)       // the bug that locked out the main button
        #expect(c.bindings.isEmpty)
        #expect(c.swallowedMouseButtons.isEmpty)
        c.setRow(ButtonRow(actionID: "mouseBack"), forBit: 3)
        #expect(c.bindings.isEmpty)
    }

    @Test("Changing away from the default and back removes the binding")
    func returningToDefault() {
        var c = AppConfig(bindings: [])
        c.setRow(ButtonRow(actionID: "copy"), forBit: 3)
        #expect(c.isCustomised(Trigger(.hidBit, 3)))
        c.setRow(ButtonRow(actionID: "mouseBack"), forBit: 3)
        #expect(!c.isCustomised(Trigger(.hidBit, 3)))
    }

    @Test("A binding that only restates the default is dropped on load")
    func redundantBindingsRemoved() {
        var leftClick = ActionCatalog.entry("leftClick")!.spec!
        leftClick.preset = "leftClick"
        let c = AppConfig(bindings: [
            ButtonBinding(Trigger(.hidBit, 0), leftClick),                                  // restates the default
            ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.scrollMode, mode: .toggle)),     // genuine
            ButtonBinding(Trigger(.hidBit, 1), ActionSpec(.none)),                          // explicit disable
        ])
        let cleaned = c.removingRedundantBindings()
        #expect(!cleaned.isCustomised(Trigger(.hidBit, 0)))
        #expect(cleaned.isCustomised(Trigger(.hidBit, 3)))
        #expect(cleaned.isCustomised(Trigger(.hidBit, 1)))
    }

    @Test("Disabling a control is a real binding, distinct from its default")
    func disableIsABinding() {
        var c = AppConfig(bindings: [])
        c.setRow(ButtonRow(actionID: ActionCatalog.disable), forBit: 0)
        #expect(c.isCustomised(Trigger(.hidBit, 0)))
        #expect(c.swallowedMouseButtons == [0])
    }

    @Test("Every fixed catalogue entry survives a round trip, with its identity intact")
    func catalogueRoundTrips() {
        let fixed = ActionCatalog.entries.filter { $0.spec != nil }
        #expect(fixed.count > 50)
        for entry in fixed {
            let binding = ButtonRow(actionID: entry.id).makeBinding(trigger: trigger)
            #expect(binding != nil, "\(entry.id) produced no binding")
            #expect(ButtonRow(binding: binding).actionID == entry.id, "\(entry.id) came back as something else")
        }
    }

    @Test("Entries that share a keystroke stay distinct")
    func sharedKeystrokes() {
        // Close window and Close tab are both Cmd+W.
        let a = ButtonRow(actionID: "closeWindow").makeBinding(trigger: trigger)
        let b = ButtonRow(actionID: "closeTab").makeBinding(trigger: trigger)
        #expect(ButtonRow(binding: a).actionID == "closeWindow")
        #expect(ButtonRow(binding: b).actionID == "closeTab")
    }

    @Test("Catalogue ids are unique")
    func uniqueIDs() {
        let ids = ActionCatalog.entries.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test("Parametric choices round trip with their parameters")
    func parametric() {
        let rows = [
            ButtonRow(actionID: ActionCatalog.highlighter, mode: .toggle),
            ButtonRow(actionID: ActionCatalog.highlighter, mode: .hold),
            ButtonRow(actionID: ActionCatalog.slowPointer, mode: .hold, speedPercent: 25),
            ButtonRow(actionID: ActionCatalog.scrollMode, mode: .toggle),
            ButtonRow(actionID: ActionCatalog.customShortcut, keyCode: 8, modifiers: ["command", "shift"]),
            ButtonRow(actionID: ActionCatalog.launch, target: "/Applications/Safari.app"),
            ButtonRow(actionID: ActionCatalog.shell, target: "say hello"),
            ButtonRow(actionID: ActionCatalog.typeText, target: "hello@example.com"),
            ButtonRow(actionID: ActionCatalog.disable),
        ]
        for row in rows {
            let back = ButtonRow(binding: row.makeBinding(trigger: trigger))
            #expect(back.actionID == row.actionID)
            if row.supportsMode { #expect(back.mode == row.mode) }
            #expect(back.speedPercent == row.speedPercent)
            #expect(back.keyCode == row.keyCode)
            #expect(back.modifiers == row.modifiers)
            #expect(back.target == row.target)
        }
    }

    @Test("A shortcut matching a preset shows as that preset")
    func shortcutMatchesPreset() {
        let spec = ActionSpec(.shortcut, keyCode: 8, modifiers: ["command"])   // Cmd+C
        #expect(ButtonRow(binding: ButtonBinding(trigger, spec)).actionID == "copy")
    }

    @Test("Incomplete parametric rows keep their choice, with the detail empty")
    func incomplete() {
        // Returning nil here made the picker snap back to the default the moment you chose
        // one of these, so the detail field could never be filled in.
        for id in [ActionCatalog.customShortcut, ActionCatalog.launch, ActionCatalog.shell, ActionCatalog.typeText] {
            let b = ButtonRow(actionID: id).makeBinding(trigger: trigger)
            #expect(b != nil)
            #expect(ButtonRow(binding: b).actionID == id)
        }
    }

    @Test("Slow pointer percentage becomes a factor")
    func factor() {
        let b = ButtonRow(actionID: ActionCatalog.slowPointer, mode: .hold, speedPercent: 40).makeBinding(trigger: trigger)
        #expect(b?.action.speedFactor == 0.4)
    }

    @Test("Only hold/toggle-capable choices expose a mode")
    func supportsMode() {
        #expect(ButtonRow(actionID: ActionCatalog.highlighter).supportsMode)
        #expect(ButtonRow(actionID: ActionCatalog.slowPointer).supportsMode)
        #expect(ButtonRow(actionID: ActionCatalog.scrollMode).supportsMode)
        #expect(!ButtonRow(actionID: "missionControl").supportsMode)
        #expect(!ButtonRow(actionID: ActionCatalog.customShortcut).supportsMode)
    }

    @Test("setRow replaces only that control's binding")
    func setRowIsolated() {
        var c = AppConfig.default                       // bindings on bits 5 and 6
        c.setRow(ButtonRow(actionID: ActionCatalog.scrollMode, mode: .toggle), forBit: 3)
        #expect(c.row(forBit: 3).actionID == ActionCatalog.scrollMode)
        #expect(c.row(forBit: 5).actionID == ActionCatalog.highlighter)
        c.setRow(ButtonRow(actionID: "missionControl"), forBit: 3)
        #expect(c.bindings.filter { $0.trigger == Trigger(.hidBit, 3) }.count == 1)
        c.setRow(ButtonRow(actionID: ControlDefaults.actionID(for: Trigger(.hidBit, 3))), forBit: 3)
        #expect(c.bindings.filter { $0.trigger == Trigger(.hidBit, 3) }.isEmpty)
    }

    @Test("Wheel and button triggers do not collide")
    func wheelVersusButton() {
        var c = AppConfig(bindings: [])
        c.setRow(ButtonRow(actionID: "copy"), for: Trigger(.wheel, WheelDirection.up.rawValue))
        c.setRow(ButtonRow(actionID: "paste"), for: Trigger(.hidBit, 0))
        #expect(c.row(for: Trigger(.wheel, 0)).actionID == "copy")
        #expect(c.row(forBit: 0).actionID == "paste")
        #expect(c.boundWheelDirections == [.up])
    }

    @Test("Key-triggered bindings are left alone by row edits")
    func keyBindingsPreserved() {
        var c = AppConfig.default
        c.bindings.append(ButtonBinding(Trigger(.key, 105), ActionSpec(.effects, mode: .toggle)))
        c.setRow(ButtonRow(actionID: ActionCatalog.disable), forBit: 4)
        #expect(c.binding(for: Trigger(.key, 105)) != nil)
    }

    // MARK: Gesture style

    @Test("A mouse-style gesture survives the settings window's round trip, so an edit never turns it back into a ball gesture")
    func mouseStyleSurvivesTheRoundTrip() throws {
        var spec = GestureSpec.mouseDefaults(preset: .media)
        spec.threshold = 90
        let binding = ButtonBinding(trigger, ActionSpec(.gesture, gesture: spec), note: "Gesture")
        let row = ButtonRow(binding: binding)
        #expect(row.gesture.style == .mouse)
        let back = try #require(row.makeBinding(trigger: trigger)?.action.gesture)
        #expect(back.style == .mouse)
        #expect(back.threshold == 90 && !back.showFeedback && back.freezePointer)
        // The actions come back as the same choices (a catalogue action gains its preset label on the way, as it always has).
        #expect(back.actions.mapValues { ButtonRow(action: $0).actionID } == spec.actions.mapValues { ButtonRow(action: $0).actionID })
        #expect(Set(back.actions.keys) == ["tap", "up", "down", "left", "right"])
        // Through the config the way the window does it.
        var config = AppConfig(bindings: [])
        config.setRow(row, for: trigger)
        #expect(config.row(for: trigger).gesture.style == .mouse)
        #expect(config.effectiveBinding(for: trigger, in: .everything)?.action.gesture?.style == .mouse)
    }

    @Test("A ball gesture stays a ball gesture through the round trip and is written with no style")
    func ballStyleStaysBall() throws {
        let binding = ButtonBinding(trigger, ActionSpec(.gesture, gesture: GestureSpec(threshold: 140, actions: ["left": ActionSpec(.none)])), note: "Gesture")
        let row = ButtonRow(binding: binding)
        #expect(row.gesture.style == .ball)
        let out = try #require(row.makeBinding(trigger: trigger)?.action.gesture)
        #expect(out.style == .ball && out.threshold == 140)
        #expect(!String(decoding: try JSONEncoder().encode(out), as: UTF8.self).contains("\"style\""))
        // A row that was never a gesture starts as a ball gesture (today's behaviour).
        #expect(ButtonRow(actionID: ActionCatalog.gesture).gesture.style == .ball)
    }

    @Test("A mouse's gesture starts as Options+ sets one up: 120 counts, pointer still, no trail, window navigation")
    func mouseDefaultsStartTheRows() {
        let rows = ButtonRow.GestureRows.mouseDefaults()
        #expect(rows.style == .mouse && rows.threshold == 120 && rows.freezePointer && !rows.showFeedback)
        #expect(Set(rows.actions.keys) == ["tap", "up", "down", "left", "right"])
        #expect(rows.preset == .windowNavigation)
        #expect(rows.row("left").actionID == "spaceLeft" && rows.row("tap").actionID == "missionControl")
        // A row that was never a gesture is plain ball defaults, which is how the picker tells "had no gesture before".
        #expect(ButtonRow().gesture == ButtonRow.GestureRows() && ButtonRow().gesture != rows)
    }

    @Test("Choosing a preset fills all five rows, each a real action, and the rows read back as that preset")
    func applyingAPresetFillsTheFiveRows() throws {
        for preset in GesturePreset.allCases where preset != .custom {
            var rows = ButtonRow.GestureRows()
            rows.apply(preset)
            #expect(rows.preset == preset, "\(preset)")
            #expect(Set(rows.actions.keys) == ["tap", "up", "down", "left", "right"], "\(preset)")
            for (key, row) in rows.actions { #expect(row.makeBinding(trigger: trigger) != nil, "\(preset) \(key)") }
            // After the window stores it and reads it back (a catalogue action gains its preset label on the way) it is still that preset.
            var row = ButtonRow(actionID: ActionCatalog.gesture)
            row.gesture = rows
            let stored = try #require(row.makeBinding(trigger: trigger))
            #expect(ButtonRow(binding: stored).gesture.preset == preset, "\(preset) after a round trip")
        }
    }

    @Test("Editing any one of the five makes it Custom and keeps the edit; choosing Custom changes nothing")
    func editingAnActionMakesItCustom() {
        for key in ["tap", "up", "down", "left", "right"] {
            var rows = ButtonRow.GestureRows.mouseDefaults(preset: .media)
            #expect(rows.preset == .media)
            rows.actions[key] = ButtonRow(actionID: "copy")
            #expect(rows.preset == .custom, "\(key)")
            #expect(rows.row(key).actionID == "copy", "\(key)")
            var again = rows; again.apply(.custom)
            #expect(again == rows, "\(key)")
        }
        // A row with nothing set is Custom, and so is one with some of the five.
        #expect(ButtonRow.GestureRows().preset == .custom)
        var some = ButtonRow.GestureRows(); some.actions["tap"] = ButtonRow(actionID: "playPause")
        #expect(some.preset == .custom)
    }
}

@Suite("Open-a-place presets")
struct PlacePresetTests {
    @Test func finderDownloadsAndHomeSurviveASaveAndReload() {
        for id in ["openFinder", "openDownloads", "openHome"] {
            let row = ButtonRow(actionID: id)
            let binding = row.makeBinding(trigger: Trigger(.hidBit, 3))
            #expect(binding?.action.kind == .launch)
            #expect(binding?.action.target?.isEmpty == false)
            #expect(ButtonRow(binding: binding).actionID == id, "\(id) came back as the generic open action")
        }
    }

    @Test func aHandTypedTargetStaysTheGenericAction() {
        let binding = ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.launch, target: "/System/Applications/Calculator.app"))
        #expect(ButtonRow(binding: binding).actionID == ActionCatalog.launch)
    }
}

@Suite("WheelDirection")
struct WheelDirectionTests {
    @Test("Positive wheel is up, negative is down")
    func vertical() {
        #expect(WheelDirection.from(wheel: 1, pan: 0) == [.up])
        #expect(WheelDirection.from(wheel: -1, pan: 0) == [.down])
    }

    @Test("Positive pan is right, negative is left")
    func horizontal() {
        #expect(WheelDirection.from(wheel: 0, pan: 1) == [.tiltRight])
        #expect(WheelDirection.from(wheel: 0, pan: -1) == [.tiltLeft])
    }

    @Test("A fast roll reports several notches")
    func multiple() {
        #expect(WheelDirection.from(wheel: 3, pan: 0) == [.up, .up, .up])
        #expect(WheelDirection.from(wheel: -2, pan: 0) == [.down, .down])
    }

    @Test("No movement, no events")
    func none() {
        #expect(WheelDirection.from(wheel: 0, pan: 0).isEmpty)
    }

    @Test("Only vertical directions are vertical")
    func axes() {
        #expect(WheelDirection.up.isVertical && WheelDirection.down.isVertical)
        #expect(!WheelDirection.tiltLeft.isVertical && !WheelDirection.tiltRight.isVertical)
    }
}
