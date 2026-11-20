import Foundation
import Testing
@testable import RemapperCore

@Suite("Hyper key") struct HyperKeyTests {
    // MARK: Settings

    @Test func settingsAreOffAndCapsLockByDefault() {
        let s = HyperKeySettings()
        #expect(!s.enabled)
        #expect(s.source == .capsLock)
        #expect(s.tapAction == .nothing)
        #expect(AppConfig.default.hyperKey == s)
    }

    @Test func settingsDecodeTolerantly() throws {
        func decode(_ json: String) throws -> HyperKeySettings { try JSONDecoder().decode(HyperKeySettings.self, from: Data(json.utf8)) }
        #expect(try decode("{}") == HyperKeySettings())
        #expect(try decode("{\"enabled\":true}") == HyperKeySettings(enabled: true))
        // A source from a newer build, a wrong kind of value and a tap action nobody knows fall back instead of failing the whole file.
        #expect(try decode("{\"source\":\"leftBanana\"}").source == .capsLock)
        #expect(try decode("{\"source\":7}").source == .capsLock)
        #expect(try decode("{\"source\":\"usage:2\"}").source == .capsLock)
        #expect(try decode("{\"source\":\"usage:300\"}").source == .capsLock)
        #expect(try decode("{\"tapAction\":\"launchMissiles\"}").tapAction == .nothing)
        #expect(try decode("{\"enabled\":\"yes\",\"tapAction\":\"escape\"}") == HyperKeySettings(enabled: false, source: .capsLock, tapAction: .escape))
    }

    // MARK: The tap action (Caps Lock, shortcut)

    @Test func tapActionsKeepTheirOldWordsAndGainTwoNew() {
        #expect(HyperTapAction.nothing.rawValue == "nothing")
        #expect(HyperTapAction.escape.rawValue == "escape")
        #expect(HyperTapAction.capsLock.rawValue == "capsLock")
        #expect(HyperTapAction.shortcut.rawValue == "shortcut")
        #expect(HyperTapAction.allCases == [.nothing, .escape, .capsLock, .shortcut])
        #expect(HyperTapAction.capsLock.title == "Caps Lock")
        #expect(HyperTapAction.shortcut.title == "Keyboard shortcut")
    }

    @Test func theTapShortcutIsOptionalAndOffByDefault() throws {
        let s = HyperKeySettings()
        #expect(s.tapKeyCode == nil)
        #expect(s.tapModifiers == [])
        func decode(_ json: String) throws -> HyperKeySettings { try JSONDecoder().decode(HyperKeySettings.self, from: Data(json.utf8)) }
        let full = try decode("{\"tapAction\":\"shortcut\",\"tapKeyCode\":15,\"tapModifiers\":[\"control\",\"option\",\"shift\",\"command\"]}")
        #expect(full.tapAction == .shortcut && full.tapKeyCode == 15 && full.tapModifiers == ["control", "option", "shift", "command"])
        // A file from before these fields, and wrong kinds of value, read as not set.
        #expect(try decode("{\"tapAction\":\"escape\"}").tapKeyCode == nil)
        #expect(try decode("{\"tapKeyCode\":\"R\"}").tapKeyCode == nil)
        #expect(try decode("{\"tapModifiers\":\"command\"}").tapModifiers == [])
        #expect(try decode("{\"tapModifiers\":[1,2]}").tapModifiers == [])
    }

    @Test func aTapActionThisBuildDoesNotKnowReadsAsNothing() throws {
        func decode(_ json: String) throws -> HyperKeySettings { try JSONDecoder().decode(HyperKeySettings.self, from: Data(json.utf8)) }
        #expect(try decode("{\"tapAction\":\"typeHello\",\"tapKeyCode\":15}").tapAction == .nothing)
        #expect(try decode("{\"tapAction\":7}").tapAction == .nothing)
    }

    @Test func theTapShortcutRoundTripsAndTheKeyIsWrittenOnlyWhenSet() throws {
        let plain = try JSONEncoder().encode(HyperKeySettings(enabled: true, tapAction: .escape))
        let plainJSON = try #require(String(data: plain, encoding: .utf8))
        #expect(!plainJSON.contains("tapKeyCode") && plainJSON.contains("\"tapModifiers\":[]"))
        let set = HyperKeySettings(enabled: true, source: .capsLock, tapAction: .shortcut, tapKeyCode: 0, tapModifiers: ["command", "shift"])
        let data = try JSONEncoder().encode(set)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("tapKeyCode") && json.contains("tapModifiers") && json.contains("\"shortcut\""))
        #expect(try JSONDecoder().decode(HyperKeySettings.self, from: data) == set)
        // Key code 0 (A) is a key, not "not set".
        #expect(set.tapKeyCode == 0)
    }

    @Test func capsLockAsTheTapOnlyCountsWhileCapsLockIsTheHyperKey() {
        func effective(_ source: HyperSource) -> HyperTapAction { HyperKeySettings(source: source, tapAction: .capsLock).effectiveTapAction }
        #expect(effective(.capsLock) == .capsLock)
        for other in [HyperSource.rightCommand, .rightOption, .rightControl, .rightShift, .key(usage: 0x3A)] { #expect(effective(other) == .nothing) }
        // The saved choice is kept, so choosing Caps Lock again brings it back.
        #expect(HyperKeySettings(source: .rightShift, tapAction: .capsLock).tapAction == .capsLock)
        #expect(HyperKeySettings(source: .rightShift, tapAction: .escape).effectiveTapAction == .escape)
        #expect(HyperKeySettings(source: .rightShift, tapAction: .nothing).effectiveTapAction == .nothing)
    }

    @Test func theTapPickerOffersCapsLockOnlyWhileItCanWork() {
        #expect(HyperTapAction.offered(source: .capsLock, saved: .nothing) == [.nothing, .escape, .capsLock, .shortcut])
        #expect(HyperTapAction.offered(source: .rightCommand, saved: .escape) == [.nothing, .escape, .shortcut])
        #expect(HyperTapAction.offered(source: .key(usage: 0x3A), saved: .shortcut) == [.nothing, .escape, .shortcut])
        // Caps Lock saved and the key changed away: still listed, so the picker shows what is saved (the page then says it does nothing).
        #expect(HyperTapAction.offered(source: .rightShift, saved: .capsLock) == [.nothing, .escape, .capsLock, .shortcut])
    }

    @Test func aShortcutTapWithNoKeyDoesNothing() {
        #expect(HyperKeySettings(tapAction: .shortcut).effectiveTapAction == .shortcut)
        #expect(!HyperKeySettings(tapAction: .shortcut).hasTapShortcut)
        #expect(HyperKeySettings(tapAction: .shortcut, tapKeyCode: 15).hasTapShortcut)
        #expect(HyperKeySettings(tapAction: .shortcut, tapKeyCode: 0).hasTapShortcut)
    }

    @Test func sourcesEncodeAsStringsAndRoundTrip() throws {
        let cases: [(HyperSource, String)] = [(.capsLock, "capsLock"), (.rightCommand, "rightCommand"), (.rightOption, "rightOption"), (.rightControl, "rightControl"),
                                              (.rightShift, "rightShift"), (.key(usage: 0x3A), "usage:58")]
        for (source, text) in cases {
            #expect(source.encoded == text)
            #expect(HyperSource(encoded: text) == source)
            let data = try JSONEncoder().encode(HyperKeySettings(enabled: true, source: source, tapAction: .escape))
            let json = try #require(String(data: data, encoding: .utf8))
            #expect(json.contains("\"\(text)\""))
            #expect(try JSONDecoder().decode(HyperKeySettings.self, from: data) == HyperKeySettings(enabled: true, source: source, tapAction: .escape))
        }
        // The same key is one value however it was written.
        #expect(HyperSource(encoded: "usage:57") == .capsLock)
        #expect(HyperSource(encoded: "usage:231") == .rightCommand)
        #expect(HyperSource(encoded: "usage:3") == nil)
    }

    @Test func sourceUsagesAndTitles() {
        #expect(HyperSource.capsLock.hidUsage == 0x39)
        #expect(HyperSource.rightCommand.hidUsage == 0xE7)
        #expect(HyperSource.rightOption.hidUsage == 0xE6)
        #expect(HyperSource.rightControl.hidUsage == 0xE4)
        #expect(HyperSource.rightShift.hidUsage == 0xE5)
        #expect(HyperSource.presets.map(\.title) == ["Caps Lock", "Right Command", "Right Option", "Right Control", "Right Shift"])
        #expect(HyperSource.key(usage: 0x3A).title == "F1")
        #expect(HyperSource.key(usage: 0x6E).title == "F19")
        #expect(HyperSource.key(usage: 0x04).title == "A")
        #expect(HyperSource.key(usage: 0x65).title == "Key (usage 0x65)")
    }

    @Test func theConfigKeepsItAndSyncsIt() throws {
        var config = AppConfig.default
        config.hyperKey = HyperKeySettings(enabled: true, source: .rightOption, tapAction: .escape)
        let back = try ConfigStore.decode(ConfigStore.encode(config))
        #expect(back.hyperKey == config.hyperKey)
        #expect(SyncItems.globalKeys.contains("global/hyperKey"))
        let items = SyncItems.items(config: config, registry: [:], keyboards: [:])
        #expect(items["global/hyperKey"] != nil)
        var other = AppConfig.default
        SyncItems.apply(items, to: &other)
        #expect(other.hyperKey == config.hyperKey)
        // A file written before this field existed reads as off, and an older build's file (no key) is not an error.
        var json = try #require(JSONSerialization.jsonObject(with: ConfigStore.encode(config)) as? [String: Any])
        json.removeValue(forKey: "hyperKey")
        let old = try ConfigStore.decode(JSONSerialization.data(withJSONObject: json))
        #expect(old.hyperKey == HyperKeySettings())
        #expect(SyncItems.title("global/hyperKey", deviceName: { $0 }) == "Hyper key")
    }

    // MARK: The mapping entries

    @Test func entriesMapTheKeyToF19() {
        #expect(HyperKeyMapping.triggerKeyCode == 80)
        #expect(HyperKeyMapping.triggerUsage == 0x6E)
        let caps = HyperKeyMapping.mappingEntry(for: .capsLock)
        #expect(caps[HyperKeyMapping.srcKey] == 0x7_0000_0039 && caps[HyperKeyMapping.dstKey] == 0x7_0000_006E)
        #expect(caps[HyperKeyMapping.srcKey] == 30064771129)       // what `hidutil` prints for Caps Lock
        #expect(caps[HyperKeyMapping.dstKey] == 30064771182)       // F19
        for (source, usage) in [(HyperSource.rightCommand, 0xE7), (.rightOption, 0xE6), (.rightControl, 0xE4), (.rightShift, 0xE5), (.key(usage: 0x3A), 0x3A)] {
            let e = HyperKeyMapping.mappingEntry(for: source)
            #expect(e[HyperKeyMapping.srcKey] == 0x7_0000_0000 | usage && e[HyperKeyMapping.dstKey] == 0x7_0000_006E)
            #expect(e.count == 2)
        }
    }

    private func entry(_ src: Int, _ dst: Int) -> [String: Int] { [HyperKeyMapping.srcKey: src, HyperKeyMapping.dstKey: dst] }

    @Test func mergedKeepsOtherEntriesAndReplacesTheSameKey() {
        let brightness = entry(51539607663, 30064771179)
        let capsToF18 = entry(30064771129, 30064771181)
        let merged = HyperKeyMapping.merged(existing: [brightness, capsToF18], adding: .capsLock)
        #expect(merged == [brightness, HyperKeyMapping.mappingEntry(for: .capsLock)])
        // A different key leaves the Caps Lock entry alone.
        #expect(HyperKeyMapping.merged(existing: [brightness, capsToF18], adding: .rightCommand) == [brightness, capsToF18, HyperKeyMapping.mappingEntry(for: .rightCommand)])
        #expect(HyperKeyMapping.merged(existing: [], adding: .capsLock) == [HyperKeyMapping.mappingEntry(for: .capsLock)])
        // Applying twice is the same as once.
        let once = HyperKeyMapping.merged(existing: [brightness], adding: .capsLock)
        #expect(HyperKeyMapping.merged(existing: once, adding: .capsLock) == once)
        // Changing the key takes the old one away: the trigger is only ever sent by the key now chosen.
        #expect(HyperKeyMapping.merged(existing: once, adding: .rightOption) == [brightness, HyperKeyMapping.mappingEntry(for: .rightOption)])
    }

    @Test func removedDropsOnlyPerchsEntries() {
        let brightness = entry(51539607663, 30064771179)
        let capsToF18 = entry(30064771129, 30064771181)
        let ours = HyperKeyMapping.mappingEntry(for: .capsLock)
        #expect(HyperKeyMapping.removed(existing: [brightness, ours, capsToF18]) == [brightness, capsToF18])
        #expect(HyperKeyMapping.removed(existing: [ours]) == [])
        #expect(HyperKeyMapping.removed(existing: [brightness]) == [brightness])
        #expect(HyperKeyMapping.removed(existing: [HyperKeyMapping.mappingEntry(for: .rightShift), ours]) == [])
        #expect(HyperKeyMapping.isPerchs(ours) && !HyperKeyMapping.isPerchs(brightness))
    }

    // MARK: Keys by number

    @Test func aKeyPressedToChooseItMapsToItsUsage() {
        #expect(HyperKeyMapping.usage(forMacKeyCode: 0) == 0x04)       // A
        #expect(HyperKeyMapping.usage(forMacKeyCode: 122) == 0x3A)     // F1
        #expect(HyperKeyMapping.usage(forMacKeyCode: 105) == 0x68)     // F13
        #expect(HyperKeyMapping.usage(forMacKeyCode: 79) == 0x6D)      // F18
        #expect(HyperKeyMapping.usage(forMacKeyCode: 90) == 0x6F)      // F20
        #expect(HyperKeyMapping.usage(forMacKeyCode: 80) == nil, "F19 is the trigger itself and is never offered")
        #expect(HyperKeyMapping.usage(forMacKeyCode: 999) == nil)
        #expect(HyperKeyMapping.macKeyCode(forUsage: 0x04) == 0)
        #expect(HyperKeyMapping.macKeyCode(forUsage: 0x39) == 57)
        #expect(HyperKeyMapping.macKeyCode(forUsage: 0xE7) == 54)
        #expect(HyperKeyMapping.macKeyCode(forUsage: 0x68) == 105)
    }

    @Test func warningsAreInPlainWords() {
        #expect(HyperKeyMapping.warning(for: .capsLock, bindingKeyCodes: []) == nil)
        #expect(HyperKeyMapping.warning(for: .capsLock, bindingKeyCodes: [0, 1]) == nil)
        let f19 = HyperKeyMapping.warning(for: .key(usage: 0x6E), bindingKeyCodes: [])
        #expect(f19 == "F19 is the key Perch uses inside to make Hyper work. Choose a different key.")
        let used = HyperKeyMapping.warning(for: .key(usage: 0x3A), bindingKeyCodes: [122])
        #expect(used?.contains("F1 already has a button binding") == true)
        #expect(HyperKeyMapping.warning(for: .rightCommand, bindingKeyCodes: [54]) != nil)
        for text in [f19, used].compactMap({ $0 }) { #expect(!text.contains("\u{2014}")) }
    }

    // MARK: What `hidutil` prints (captured from a real Mac, trimmed)

    static let getOutput = """
    RegistryID  Key                   Value
    100000b49   UserKeyMapping   (null)
    100059e87   UserKeyMapping   (
            {
            HIDKeyboardModifierMappingDst = 30064771179;
            HIDKeyboardModifierMappingSrc = 51539607663;
        },
            {
            HIDKeyboardModifierMappingDst = 30064771180;
            HIDKeyboardModifierMappingSrc = 51539607664;
        }
    )
    10003542f   UserKeyMapping   (
            {
            HIDKeyboardModifierMappingDst = 30064771181;
            HIDKeyboardModifierMappingSrc = 30064771129;
        },
            {
            HIDKeyboardModifierMappingDst = 30064771179;
            HIDKeyboardModifierMappingSrc = 51539607663;
        }
    )
    100035564   UserKeyMapping   (null)
    """

    static let listOutput = """
    Services:
    VendorID ProductID LocationID UsagePage Usage RegistryID  Transport Class                                Product                                      UserClass               Built-In
    0x0      0x0       0x54503564 65280     5     0x100000b49 (null)    AppleSMCKeysEndpoint                 PMU tdev5                                    (null)                  1
    0x5ac    0x24f     0x0        1         6     0x10003542f (null)    AppleHIDKeyboardEventDriver          Karabiner DriverKit VirtualHIDKeyboard 1.8.0 (null)                  0
    0x0      0x0       0x6f       1         6     0x100000d4c FIFO      AppleHIDKeyboardEventDriverV2        Apple Internal Keyboard / Trackpad           (null)                  1
    0x4f57   0x4110    0x2111200  1         6     0x100035564 USB       AppleUserHIDEventService             QK ALICE                                     AppleUserHIDEventDriver 0
    0x4f57   0x4110    0x2111200  1         2     0x100035566 USB       AppleUserHIDEventService             QK ALICE                                     AppleUserHIDEventDriver 0

    Devices:
    0x46d    0xc548    0x2113000  1         6     0x100059e55 USB       AppleUserHIDDevice         USB Receiver                                 AppleUserUSBHostHIDDevice                       0
    """

    @Test func theGetTableIsReadServiceByService() {
        let m = HyperKeyHID.parseMappings(Self.getOutput)
        #expect(Set(m.keys) == ["100000b49", "100059e87", "10003542f", "100035564"])
        #expect(m["100000b49"] == [] && m["100035564"] == [])
        #expect(m["100059e87"] == [[HyperKeyMapping.srcKey: 51539607663, HyperKeyMapping.dstKey: 30064771179],
                                   [HyperKeyMapping.srcKey: 51539607664, HyperKeyMapping.dstKey: 30064771180]])
        #expect(m["10003542f"]?.first == [HyperKeyMapping.srcKey: 30064771129, HyperKeyMapping.dstKey: 30064771181])
        #expect(HyperKeyHID.hasPerchsEntry(m) == false)
        // Output that cannot be read is no mappings at all, never a crash.
        #expect(HyperKeyHID.parseMappings("").isEmpty)
        #expect(HyperKeyHID.parseMappings("hidutil: error\n").isEmpty)
        // A bare array with no service rows is one service.
        let bare = HyperKeyHID.parseMappings("(\n    {\n    HIDKeyboardModifierMappingDst = 5;\n    HIDKeyboardModifierMappingSrc = 6;\n}\n)")
        #expect(bare[""] == [[HyperKeyMapping.srcKey: 6, HyperKeyMapping.dstKey: 5]])
    }

    @Test func theListIsReadForItsKeyboards() {
        let keyboards = HyperKeyHID.parseKeyboards(Self.listOutput)
        #expect(keyboards.map(\.registryID) == ["10003542f", "100000d4c", "100035564"], "keyboards only, from the Services table only")
        #expect(keyboards[1] == HIDKeyboardService(registryID: "100000d4c", vendorID: 0, productID: 0, locationID: 0x6f, usagePage: 1, usage: 6, name: keyboards[1].name))
        #expect(keyboards[1].name.contains("Apple Internal Keyboard"))
        #expect(keyboards[2].vendorID == 0x4f57 && keyboards[2].productID == 0x4110 && keyboards[2].locationID == 0x2111200)
        #expect(HyperKeyHID.parseKeyboards("").isEmpty)
        #expect(keyboards.map(\.isOffLimits) == [true, false, false], "only Karabiner's virtual keyboard is off limits")
    }

    private var brightness: [String: Int] { [HyperKeyMapping.srcKey: 51539607663, HyperKeyMapping.dstKey: 30064771179] }
    private var capsToF18: [String: Int] { [HyperKeyMapping.srcKey: 30064771129, HyperKeyMapping.dstKey: 30064771181] }

    /// The captured mappings, with the Apple keyboard given its own brightness entry.
    private func capturedMappings() -> (mappings: [String: [[String: Int]]], keyboards: [HIDKeyboardService]) {
        var mappings = HyperKeyHID.parseMappings(Self.getOutput)
        mappings["100000d4c"] = [brightness]
        return (mappings, HyperKeyHID.parseKeyboards(Self.listOutput))
    }

    @Test func thePlanChangesEachKeyboardOnItsOwnAndKeepsWhatItHad() throws {
        var (mappings, keyboards) = capturedMappings()
        let ours = HyperKeyMapping.mappingEntry(for: .capsLock)
        let apply = HyperKeyHID.plan(source: .capsLock, mappings: mappings, keyboards: keyboards)
        #expect(apply.count == 2, "the Apple keyboard and the Alice; never Karabiner's virtual keyboard")
        #expect(try #require(apply.first { $0.registryIDs == ["100000d4c"] }).mapping == [brightness, ours])
        #expect(try #require(apply.first { $0.registryIDs == ["100035564"] }).mapping == [ours])
        #expect(!apply.contains { $0.registryIDs.contains("10003542f") })
        #expect(apply.first { $0.registryIDs == ["100000d4c"] }?.matching == "{\"VendorID\":0,\"ProductID\":0,\"LocationID\":111,\"PrimaryUsagePage\":1,\"PrimaryUsage\":6}")

        // Once applied, the plan has nothing left to do; turning it off puts every other entry back as it was and clears the rest.
        let karabinerBefore = mappings["10003542f"]
        for change in apply { for id in change.registryIDs { mappings[id] = change.mapping } }
        #expect(HyperKeyHID.plan(source: .capsLock, mappings: mappings, keyboards: keyboards).isEmpty)
        #expect(HyperKeyHID.mappable(keyboards, mappings: mappings).count == 2, "Karabiner's keyboard is not counted")
        let off = HyperKeyHID.plan(source: nil, mappings: mappings, keyboards: keyboards)
        #expect(off.count == 2)
        #expect(try #require(off.first { $0.registryIDs == ["100000d4c"] }).mapping == [brightness])
        #expect(try #require(off.first { $0.registryIDs == ["100035564"] }).mapping == [])
        for change in off { for id in change.registryIDs { mappings[id] = change.mapping } }
        #expect(HyperKeyHID.plan(source: nil, mappings: mappings, keyboards: keyboards).isEmpty)
        #expect(mappings["10003542f"] == karabinerBefore, "Karabiner's entries are byte for byte what they were")
    }

    @Test func karabinersVirtualKeyboardIsNeverChangedOrCleared() throws {
        let (mappings, keyboards) = capturedMappings()
        let karabiner = try #require(keyboards.first { $0.registryID == "10003542f" })
        #expect(karabiner.isOffLimits && karabiner.vendorID == 0x5ac && karabiner.productID == 0x24f)
        #expect(mappings["10003542f"]?.first == capsToF18, "it carries Caps Lock to F18 and a modifier fix, which are Karabiner's")
        // On, off, changing the key, and the clean-up at launch (off, nothing of Perch's anywhere): never a change for it, whatever else is planned.
        for source in [HyperSource.capsLock, .rightOption, .key(usage: 0x3A), nil] {
            let plan = HyperKeyHID.plan(source: source, mappings: mappings, keyboards: keyboards)
            #expect(!plan.contains { $0.registryIDs.contains("10003542f") }, "\(String(describing: source)): Karabiner's keyboard is left alone")
            #expect(!plan.contains { $0.matching.contains("\"VendorID\":\(0x5ac)") }, "\(String(describing: source)): nothing is matched on Karabiner's vendor and product")
        }
        // Even with an entry of Perch's on it (nothing should have put one there), Perch does not take it off.
        var odd = mappings
        odd["10003542f"] = (mappings["10003542f"] ?? []) + [HyperKeyMapping.mappingEntry(for: .capsLock)]
        #expect(HyperKeyHID.plan(source: nil, mappings: odd, keyboards: keyboards).allSatisfy { !$0.registryIDs.contains("10003542f") })
        // With only Karabiner's keyboard present there is nothing to map, and nothing is counted.
        let only = [karabiner]
        #expect(HyperKeyHID.plan(source: .capsLock, mappings: mappings, keyboards: only).isEmpty)
        #expect(HyperKeyHID.mappable(only, mappings: mappings).isEmpty)
        // Anything listed with a Karabiner product and no transport is the same, however the row is spaced.
        let other = HIDKeyboardService(registryID: "abc", vendorID: 1, productID: 2, locationID: 0, usagePage: 1, usage: 6, name: "(null) AppleUserHIDEventService Karabiner DriverKit VirtualHIDKeyboard 1.9 (null) 0")
        #expect(other.isOffLimits)
        #expect(HyperKeyHID.plan(source: .capsLock, mappings: ["abc": []], keyboards: [other]).isEmpty)
    }

    @Test func aKeyboardWithNothingOfPerchsIsNotTouchedWhenTurningOff() {
        let (mappings, keyboards) = capturedMappings()
        #expect(HyperKeyHID.plan(source: nil, mappings: mappings, keyboards: keyboards).isEmpty)
    }

    @Test func keyboardsThatMatchTheSameAreOneGroup() {
        let a = HIDKeyboardService(registryID: "a1", vendorID: 1, productID: 2, locationID: 3, usagePage: 1, usage: 6)
        let b = HIDKeyboardService(registryID: "b2", vendorID: 1, productID: 2, locationID: 3, usagePage: 1, usage: 6)
        let other = [HyperKeyMapping.srcKey: 9, HyperKeyMapping.dstKey: 8]
        let plan = HyperKeyHID.plan(source: .capsLock, mappings: ["a1": [other], "b2": []], keyboards: [a, b])
        #expect(plan.count == 1)
        #expect(plan[0].registryIDs == ["a1", "b2"])
        #expect(plan[0].mapping == [other, HyperKeyMapping.mappingEntry(for: .capsLock)])
        // A keyboard `list` shows but `get` did not answer for is left alone.
        #expect(HyperKeyHID.plan(source: .capsLock, mappings: [:], keyboards: [a]).isEmpty)
    }

    @Test func theSetArgumentIsPlainJSON() throws {
        #expect(HyperKeyHID.setArgument([]) == "{\"UserKeyMapping\":[]}")
        let text = HyperKeyHID.setArgument([HyperKeyMapping.mappingEntry(for: .capsLock)])
        #expect(text == "{\"UserKeyMapping\":[{\"HIDKeyboardModifierMappingDst\":30064771182,\"HIDKeyboardModifierMappingSrc\":30064771129}]}")
        let parsed = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect((parsed["UserKeyMapping"] as? [[String: Int]])?.count == 1)
    }
}
