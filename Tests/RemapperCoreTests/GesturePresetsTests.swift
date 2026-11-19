import Foundation
import Testing
@testable import RemapperCore

@Suite("Gesture presets")
struct GesturePresetsTests {
    private let keys = ["tap", "up", "down", "left", "right"]

    @Test("Every direction of a real preset has an action; Custom starts empty")
    func everyPresetDirectionIsFilled() {
        for p in [GesturePreset.windowNavigation, .media, .applicationNavigation] {
            #expect(Set(p.actions.keys) == Set(keys), "\(p)")
            for (k, a) in p.actions { #expect(a.kind != .none, "\(p) \(k)") }
        }
        #expect(GesturePreset.custom.actions.isEmpty)
    }

    @Test("Titles are the Options+ names, in Australian English where it matters")
    func titles() {
        #expect(GesturePreset.windowNavigation.title == "Window navigation")
        #expect(GesturePreset.media.title == "Media control")
        #expect(GesturePreset.applicationNavigation.title == "Application navigation")
        #expect(GesturePreset.custom.title == "Custom")
    }

    @Test("Editing one action turns a preset into Custom")
    func editingAnActionBecomesCustom() {
        for p in [GesturePreset.windowNavigation, .media, .applicationNavigation] {
            var edited = p.actions
            edited["left"] = ActionSpec(.shortcut, keyCode: 0, modifiers: ["command"])
            #expect(GesturePreset.matching(edited) == .custom)
            var removed = p.actions
            removed["up"] = nil
            #expect(GesturePreset.matching(removed) == .custom)
        }
    }

    @Test("Each preset matches itself, and nothing else matches a preset")
    func presetsMatchThemselves() {
        for p in GesturePreset.allCases { #expect(GesturePreset.matching(p.actions) == p) }
        #expect(GesturePreset.matching([:]) == .custom)
    }

    @Test("The presets differ from each other")
    func presetsAreDistinct() {
        let all = [GesturePreset.windowNavigation, .media, .applicationNavigation].map(\.actions)
        for i in all.indices { for j in all.indices where i < j { #expect(all[i] != all[j]) } }
    }

    @Test("Every preset action is a catalogue action or a plain shortcut that can run")
    func presetActionsAreReal() {
        let catalogue = ActionCatalog.entries.compactMap(\.spec)
        for p in [GesturePreset.windowNavigation, .media, .applicationNavigation] {
            for (k, a) in p.actions {
                if a.kind == .shortcut {
                    #expect(a.keyCode != nil, "\(p) \(k)")
                } else {
                    #expect(catalogue.contains(a), "\(p) \(k)")
                }
            }
        }
    }

    @Test("A preset survives the gesture's own JSON")
    func presetSurvivesJSON() throws {
        let g = GestureSpec.mouseDefaults(preset: .applicationNavigation)
        let back = try JSONDecoder().decode(GestureSpec.self, from: JSONEncoder().encode(g))
        #expect(GesturePreset.matching(back.actions) == .applicationNavigation)
    }
}
