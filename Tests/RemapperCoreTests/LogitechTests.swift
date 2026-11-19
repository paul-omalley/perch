import CoreGraphics
import Foundation
import Testing
@testable import RemapperCore

@Suite("Logitech and press styles")
struct LogitechTests {
    @Test("Devices are recognised by the name they report")
    func names() {
        #expect(DeviceKind.from(logitechName: "MX Master 3S") == .mxMaster3S)
        #expect(DeviceKind.from(logitechName: "Spotlight 2") == .spotlight2)
        #expect(DeviceKind.from(logitechName: "Some Keyboard") == nil)
        #expect(DeviceKind.mxMaster3S.isLogitech && !DeviceKind.istPro.isLogitech)
    }

    @Test("Standard buttons keep their normal job as their default")
    func defaults() {
        #expect(ControlDefaults.actionID(for: Trigger(.control, LogitechControls.back)) == "mouseBack")
        #expect(ControlDefaults.actionID(for: Trigger(.control, LogitechControls.forward)) == "mouseForward")
        #expect(ControlDefaults.actionID(for: Trigger(.control, LogitechControls.middleClick)) == "middleClick")
        #expect(ControlDefaults.actionID(for: Trigger(.control, LogitechControls.holdNext)) == ActionCatalog.none)
    }

    @Test("A control binding applies only to its device's profile")
    func perDevice() {
        var c = AppConfig(bindings: [])
        let t = Trigger(.control, LogitechControls.pointerButton)
        c.setRow(ButtonRow(actionID: "missionControl"), for: t, in: BindingScope(device: .spotlight2))
        #expect(c.resolved(device: .spotlight2, app: nil).binding(for: t) != nil)
        #expect(c.resolved(device: .mxMaster3S, app: nil).binding(for: t) == nil)
        // A Logitech control is never mistaken for an ELECOM button that macOS must swallow.
        #expect(c.resolved(device: .spotlight2, app: nil).swallowedMouseButtons.isEmpty)
    }

    @Test("A short and long press survives a row round trip and the config file")
    func pressRoundTrip() throws {
        var row = ButtonRow(actionID: ActionCatalog.press)
        row.press.longPressSeconds = 0.6
        row.press.actions[PressSpec.shortKey] = ButtonRow(actionID: "playPause")
        row.press.actions[PressSpec.longKey] = ButtonRow(actionID: "spaceRight")
        var c = AppConfig(bindings: [])
        let t = Trigger(.control, LogitechControls.holdNext)
        c.setRow(row, for: t, in: BindingScope(device: .spotlight2))
        let decoded = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(decoded == c)
        let back = decoded.row(for: t, in: BindingScope(device: .spotlight2))
        #expect(back.actionID == ActionCatalog.press)
        #expect(back.press.longPressSeconds == 0.6)
        #expect(back.press.row(PressSpec.shortKey).actionID == "playPause")
        #expect(back.press.row(PressSpec.longKey).actionID == "spaceRight")
    }

    // MARK: Actions Ring

    /// A slot as the Buttons page stores it: a catalogue pick carries its id as `preset`.
    private func picked(_ id: String) -> ActionSpec {
        var spec = ActionCatalog.entry(id)?.spec ?? ActionSpec(.none)
        spec.preset = id
        return spec
    }

    @Test("An Actions Ring survives a row round trip and the config file")
    func ringRowRoundTrip() throws {
        // Empty slots keep their place, and the held or toggled kinds a slot may hold come back as they went in, and so does a macro.
        let spec = ActionsRingSpec(slots: [
            picked("copy"), picked("paste"), ActionSpec(.none), ActionSpec(.launch, target: "https://example.com"),
            ActionSpec(.effects, mode: .toggle), ActionSpec(.pointerSpeed, mode: .hold, speedFactor: 0.25),
            ActionSpec(.scrollMode, mode: .toggle), ActionSpec(.macro, target: "8d1f00aa-0000-4000-8000-000000000001"),
        ])
        let action = ActionSpec(.ring, ring: spec)

        let row = ButtonRow(action: action)
        #expect(row.actionID == ActionCatalog.ring)
        #expect(row.ring.slots.map(\.actionID) == ["copy", "paste", ActionCatalog.disable, ActionCatalog.launch,
                                                   ActionCatalog.highlighter, ActionCatalog.slowPointer, ActionCatalog.scrollMode, ActionCatalog.macro])
        #expect(row.makeBinding(trigger: Trigger(.hidBit, 99))?.action == action)

        var c = AppConfig(bindings: [])
        let t = Trigger(.control, LogitechControls.hapticPanel)
        c.setRow(row, for: t, in: BindingScope(device: .spotlight2))
        let decoded = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(decoded == c)
        let back = decoded.row(for: t, in: BindingScope(device: .spotlight2))
        #expect(back == row)
        #expect(decoded.effectiveBinding(for: t, in: BindingScope(device: .spotlight2))?.action.ring == spec)
    }

    @Test("A fresh Actions Ring row has the Options+ defaults, which all keep their catalogue ids")
    func freshRingRowHasTheDefaults() throws {
        let row = ButtonRow(actionID: ActionCatalog.ring)
        #expect(row.ring.slots.map(\.actionID) == ["cut", "copy", "paste", "navForward", "navBack", "undo", "redo", "openFinder"])
        // The same actions as the defaults. A row stores each catalogue pick with its id as `preset`, as every other row does.
        let made = try #require(row.makeBinding(trigger: Trigger(.hidBit, 99))?.action.ring)
        #expect(made.slots.map { slot -> ActionSpec in var bare = slot; bare.preset = nil; return bare } == ActionsRingSpec.optionsPlusDefaults.slots)
        #expect(made.slots.map(\.preset) == ["cut", "copy", "paste", "navForward", "navBack", "undo", "redo", "openFinder"])
        // Reading the defaults back from a stored action gives the same row.
        #expect(ButtonRow(action: ActionSpec(.ring, ring: ActionsRingSpec.optionsPlusDefaults)) == row)
        // A stored ring with no `ring` member is the defaults too.
        let bare = try JSONDecoder().decode(ActionSpec.self, from: Data(#"{"kind":"ring"}"#.utf8))
        #expect(ButtonRow(action: bare) == row)
    }

    @Test("A ring with fewer slots keeps only those, and a row of nothing but empty slots still stores them")
    func ringKeepsItsLength() throws {
        var row = ButtonRow(actionID: ActionCatalog.ring)
        row.ring.slots = [ButtonRow(actionID: "copy"), ButtonRow()]       // nothing chosen is an empty slot, not a dropped one
        let spec = try #require(row.makeBinding(trigger: Trigger(.hidBit, 99))?.action.ring)
        #expect(spec.slots.count == 2)
        #expect(spec.slots[1] == ActionSpec(.none))
        row.ring.slots = Array(repeating: ButtonRow(actionID: "copy"), count: 12)
        #expect(row.makeBinding(trigger: Trigger(.hidBit, 99))?.action.ring?.slots.count == ActionsRingSpec.maxSlots)
    }

    @Test("The catalogue offers the Actions Ring beside the gesture and press choices")
    func catalogueHasTheRing() throws {
        #expect(ActionCatalog.ring == "ring")
        let entry = try #require(ActionCatalog.entry(ActionCatalog.ring))
        #expect(entry.title == "Actions Ring")
        #expect(entry.spec == nil)       // like the gesture and press choices, it carries its own settings
        #expect(entry.category == ActionCatalog.entry(ActionCatalog.press)?.category)
        #expect(entry.category == ActionCatalog.entry(ActionCatalog.gesture)?.category)
        #expect(ActionCatalog.title(for: ActionCatalog.ring) == "Actions Ring")
    }

    @Test("A press with missing fields still loads")
    func tolerantPress() throws {
        let spec = try JSONDecoder().decode(ActionSpec.self, from: Data(#"{"kind":"press","press":{}}"#.utf8))
        #expect(spec.press?.longPressSeconds == PressSpec.defaultLongPress)
        #expect(spec.press?.shortAction == nil)
    }
}

@Suite("Per-device migration")
struct MigrationTests {
    private func sample() -> AppConfig {
        var c = AppConfig(bindings: [
            ButtonBinding(Trigger(.hidBit, 5), ActionSpec(.effects)),
            ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.shortcut, keyCode: 126)),
        ], profiles: [
            BindingProfile(device: nil, app: "com.apple.Safari", appName: "Safari",
                           bindings: [ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.shortcut, keyCode: 123))]),
            BindingProfile(device: .huge, app: nil, bindings: [ButtonBinding(Trigger(.hidBit, 5), ActionSpec(.none))]),
        ])
        c.version = 1
        return c
    }

    @Test("Shared bindings move into each ELECOM mouse's own profile, and behaviour is unchanged")
    func movesAndPreserves() {
        let old = sample()
        let new = old.migratedToPerDevice()
        #expect(new.version == 2)
        #expect(new.bindings.isEmpty)
        for kind in [DeviceKind.istPro, .huge] {
            for app in [nil, "com.apple.Safari"] as [String?] {
                let before = old.resolved(device: kind, app: app)
                let after = new.resolved(device: kind, app: app)
                for bit in 0..<8 {
                    let t = Trigger(.hidBit, bit)
                    // The HUGE already had its own Fn1 binding, which wins in both.
                    #expect(before.binding(for: t)?.action == after.binding(for: t)?.action, "bit \(bit) \(kind) \(app ?? "any")")
                }
            }
        }
        #expect(!new.profiles.contains { $0.device == nil })
    }

    @Test("Migrating twice changes nothing")
    func idempotent() {
        let once = sample().migratedToPerDevice()
        #expect(once.migratedToPerDevice() == once)
    }
}

@Suite("Device settings and haptics")
struct DeviceSettingsTests {
    @Test("Settings left alone stay out of the file")
    func emptyIsOmitted() throws {
        var c = AppConfig(bindings: [])
        c.setDeviceSettings(DeviceSettings(dpi: 1600), for: .mxMaster3S)
        #expect(c.deviceSettings(for: .mxMaster3S).dpi == 1600)
        #expect(c.deviceSettings(for: .spotlight2).isEmpty)
        c.setDeviceSettings(DeviceSettings(), for: .mxMaster3S)
        #expect(c.deviceSettings.isEmpty)
    }

    @Test("Device settings survive the config file")
    func roundTrip() throws {
        var c = AppConfig(bindings: [])
        c.setDeviceSettings(DeviceSettings(dpi: 2000, wheelMode: .ratchet, smartShift: true, smartShiftThreshold: 20,
                                           invertScroll: true, invertThumbWheel: false, hapticsEnabled: true, hapticLevel: 40),
                            for: .mxMaster3S)
        let decoded = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(decoded == c)
    }

    @Test("A file from before device settings still loads")
    func oldFile() throws {
        let c = AppConfig(bindings: [])
        var json = try JSONSerialization.jsonObject(with: ConfigStore.encode(c)) as! [String: Any]
        json.removeValue(forKey: "deviceSettings")
        let decoded = try ConfigStore.decode(JSONSerialization.data(withJSONObject: json))
        #expect(decoded.deviceSettings.isEmpty)
    }

    @Test("A haptic action keeps its pattern through a row round trip")
    func hapticRow() {
        var row = ButtonRow(actionID: ActionCatalog.haptic)
        row.waveform = 9
        let binding = row.makeBinding(trigger: Trigger(.control, LogitechControls.actionButton))
        #expect(binding?.action.kind == .haptic)
        #expect(binding?.action.waveform == 9)
        #expect(ButtonRow(binding: binding).waveform == 9)
    }

    @Test("Thumb wheel steps default to scrolling sideways")
    func thumbDefaults() {
        #expect(ControlDefaults.actionID(for: Trigger(.control, LogitechControls.thumbLeft)) == "scrollLeft")
        #expect(ControlDefaults.actionID(for: Trigger(.control, LogitechControls.thumbRight)) == "scrollRight")
    }
}

@Suite("Haptic patterns")
struct HapticPatternTests {
    @Test func catalogueCoversEveryNumberOnce() {
        #expect(HapticPattern.all.map(\.id) == Array(0...18) + [27])
        #expect(Set(HapticPattern.all.map(\.logiName)).count == HapticPattern.all.count)
        #expect(Set(HapticPattern.all.map(\.title)).count == HapticPattern.all.count)
    }

    @Test func burstsStayInsideTheTimeLine() {
        for p in HapticPattern.all {
            #expect(!p.bursts.isEmpty, "\(p.title) has no bursts")
            for b in p.bursts {
                #expect(b.start >= 0 && b.start + b.length <= 1.0001, "\(p.title) runs off the end")
                #expect(b.strength > 0 && b.strength <= 1)
            }
        }
    }

    @Test func everyCategoryHasPatternsAndKnownNamesMatchLogitech() {
        for c in HapticPattern.Category.allCases { #expect(!HapticPattern.patterns(in: c).isEmpty) }
        #expect(HapticPattern.named(17)?.logiName == "belly_breathing")
        #expect(HapticPattern.named(18)?.logiName == "timer")
        #expect(HapticPattern.named(99) == nil)
        #expect(HapticPattern.label(for: 99) == "Pattern 99")
    }
}

@Suite("Action catalogue")
struct ActionCatalogueTests {
    @Test func idsAreUniqueAndTitlesPresent() {
        let ids = ActionCatalog.entries.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ActionCatalog.entries.allSatisfy { !$0.title.isEmpty })
    }

    @Test func everyCategoryHasEntries() {
        for c in CatalogCategory.allCases { #expect(!ActionCatalog.entries(in: c).isEmpty, "\(c) is empty") }
    }

    @Test func newScreenshotAndWindowActionsAreThere() {
        for id in ["screenshotWindow", "screenshotFrontWindow", "copyTextFromScreen", "pickColour", "snapLeft", "maximise", "pastePlain"] {
            #expect(ActionCatalog.entry(id) != nil, "\(id) missing")
        }
        #expect(ActionCatalog.entry("snapLeft")?.spec?.kind == .system)
    }
}

@Suite("Scroll direction preference")
struct ScrollDirectionTests {
    @Test func followSystemNeverFlips() {
        #expect(!ScrollDirectionPreference.followSystem.needsFlip(systemIsNatural: true))
        #expect(!ScrollDirectionPreference.followSystem.needsFlip(systemIsNatural: false))
    }

    @Test func naturalFlipsOnlyWhenMacOSIsTraditional() {
        #expect(!ScrollDirectionPreference.natural.needsFlip(systemIsNatural: true))
        #expect(ScrollDirectionPreference.natural.needsFlip(systemIsNatural: false))
    }

    @Test func traditionalFlipsOnlyWhenMacOSIsNatural() {
        #expect(ScrollDirectionPreference.traditional.needsFlip(systemIsNatural: true))
        #expect(!ScrollDirectionPreference.traditional.needsFlip(systemIsNatural: false))
    }
}

@Suite("Open device identity")
struct DeviceIdentityTests {
    @Test func builtInMiceKeepTheirOldNamesAndRawValues() {
        #expect(DeviceKind.istPro.rawValue == "istPro")
        #expect(DeviceKind.proX2Superstrike.rawValue == "proX2Superstrike")
        #expect(DeviceKind.builtIn.count == 7)
        #expect(DeviceKind.builtIn.firstIndex(of: .mxMaster4) == DeviceKind.builtIn.firstIndex(of: .mxMaster3S).map { $0 + 1 })
        #expect(DeviceKind.builtIn.allSatisfy { $0.isBuiltIn })
    }

    @Test func oldConfigStillLoads() throws {
        let json = #"{"device":"istPro","bindings":[]}"#.data(using: .utf8)!
        let profile = try JSONDecoder().decode(BindingProfile.self, from: json)
        #expect(profile.device == .istPro)
    }

    @Test func customIDsComeFromUSBVendorAndProduct() {
        #expect(DeviceKind.custom(vendorID: 0x046D, productID: 0xC08B).rawValue == "usb-046d-c08b")
        #expect(DeviceKind.custom(vendorID: 0x1, productID: 0x2).rawValue == "usb-0001-0002")
    }

    @Test func aKindEncodesAsAPlainString() throws {
        let data = try JSONEncoder().encode(["k": DeviceKind.huge])
        #expect(String(data: data, encoding: .utf8) == #"{"k":"huge"}"#)
    }

    @Test func catalogRegistersAndForgets() {
        let catalog = DeviceCatalog()
        let kind = DeviceKind.custom(vendorID: 0x1234, productID: 0x5678)
        catalog.register(DeviceTraits(name: "Test Mouse", vendorID: 0x1234, productID: 0x5678, buttonCount: 6), as: kind)
        #expect(catalog.traits(for: kind)?.name == "Test Mouse")
        #expect(catalog.registeredKinds == [kind])
        catalog.forget(kind)
        #expect(catalog.traits(for: kind) == nil)
        #expect(catalog.registeredKinds.isEmpty)
    }

    @Test func catalogRoundTripsAndKeepsOrder() {
        let a = DeviceCatalog(), b = DeviceCatalog()
        let k1 = DeviceKind("usb-0001-0001"), k2 = DeviceKind("usb-0002-0002")
        a.register(DeviceTraits(name: "One", vendorID: 1, productID: 1), as: k1)
        a.register(DeviceTraits(name: "Two", vendorID: 2, productID: 2), as: k2)
        let snap = a.snapshot()
        b.load(snap.entries, order: snap.order)
        #expect(b.registeredKinds == [k1, k2])
        #expect(b.traits(for: k2)?.name == "Two")
    }

    @Test func buttonNamesFallBackToTheUsualOnes() {
        var t = DeviceTraits(name: "X", vendorID: 1, productID: 1, buttonCount: 6, buttonNames: ["", "", "", "Thumb", "", "DPI"])
        #expect(t.buttonName(1) == "Left click")
        #expect(t.buttonName(4) == "Thumb")
        #expect(t.buttonName(6) == "DPI")
        t.buttonNames = []
        #expect(t.buttonName(7) == "Button 7")
    }

    @Test func registeredKindsTakeTheirTraits() {
        let kind = DeviceKind.custom(vendorID: 0xAAAA, productID: 0xBBBB)
        DeviceCatalog.shared.register(DeviceTraits(name: "Wheelless", vendorID: 0xAAAA, productID: 0xBBBB, hasScrollWheel: false, isTrackball: true), as: kind)
        defer { DeviceCatalog.shared.forget(kind) }
        #expect(kind.title == "Wheelless")
        #expect(!kind.hasScrollWheel)
        #expect(kind.isTrackball)
        #expect(kind.usesStandardButtons)
        #expect(!kind.isBuiltIn)
        #expect(DeviceKind.allCases.contains(kind))
    }
}

@Suite("Mouse lookup parsing")
struct MouseLookupTests {
    private func wrap(_ text: String) -> Data {
        let body: [String: Any] = ["content": [["type": "server_tool_use", "name": "web_search"], ["type": "text", "text": text]]]
        return try! JSONSerialization.data(withJSONObject: body)
    }

    @Test func parsesAGoodAnswer() throws {
        let text = """
        Here you go: {"name":"G502 HERO","maker":"Logitech","summary":"Wired gaming mouse.","confidence":"high",
        "images":[{"url":"https://example.com/a.png","page":"https://example.com/p","note":"top"}],
        "buttons":[{"number":1,"name":"Left click"},{"number":4,"name":"Back"},{"number":6,"name":"DPI shift"}]}
        """
        let r = try MouseLookupParser.parse(response: wrap(text))
        #expect(r.name == "G502 HERO")
        #expect(r.confidence == "high")
        #expect(r.images.count == 1)
        #expect(r.buttonNames == ["Left click", "", "", "Back", "", "DPI shift"])
    }

    @Test func dropsNonHTTPSImagesAndCapsTheRest() throws {
        let text = #"{"name":"X","images":[{"url":"http://a.com/1.png"},{"url":"javascript:alert(1)"},{"url":"https://a.com/2.png"},{"url":"https://a.com/3.png"},{"url":"https://a.com/4.png"},{"url":"https://a.com/5.png"}]}"#
        let r = try MouseLookupParser.parse(text: text)
        #expect(r.images.map(\.url.absoluteString) == ["https://a.com/2.png", "https://a.com/3.png", "https://a.com/4.png", "https://a.com/5.png"])
    }

    @Test func ignoresOutOfRangeButtonsAndUnknownConfidence() throws {
        let text = #"{"name":"X","confidence":"certain","buttons":[{"number":0,"name":"no"},{"number":99,"name":"no"},{"number":"2","name":"Right"}]}"#
        let r = try MouseLookupParser.parse(text: text)
        #expect(r.confidence == "low")
        #expect(r.buttonNames == ["", "Right"])
    }

    @Test func longTextIsCutAndNewlinesFlattened() throws {
        let long = String(repeating: "a", count: 500)
        let r = try MouseLookupParser.parse(text: #"{"name":"Line one\nline two","summary":"\#(long)"}"#)
        #expect(r.name == "Line one line two")
        #expect(r.summary.count == 200)
    }

    @Test func malformedAnswersThrow() {
        #expect(throws: MouseLookupError.noText) { try MouseLookupParser.parse(text: "   ") }
        #expect(throws: MouseLookupError.noJSON) { try MouseLookupParser.parse(text: "I could not find it.") }
        #expect(throws: MouseLookupError.badJSON) { try MouseLookupParser.parse(text: "{not json}") }
    }

    @Test func apiErrorsAreReported() {
        let data = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.data(using: .utf8)!
        #expect(throws: MouseLookupError.apiError("invalid x-api-key")) { try MouseLookupParser.parse(response: data) }
    }

    @Test func theRequestSendsOnlyTheMouseDetails() {
        let p = MouseLookupRequest(maker: "Acme", name: "Rodent 3", vendorID: 0x1234, productID: 0xABCD, buttonCount: 6).prompt()
        #expect(p.contains("Acme") && p.contains("Rodent 3") && p.contains("1234:ABCD") && p.contains("6"))
    }

    @Test func parsesTheClaudeCodeJSONWrapper() throws {
        let inner = #"{"name":"EX-G","maker":"ELECOM","confidence":"medium"}"#
        let wrapper = try JSONSerialization.data(withJSONObject: ["type": "result", "is_error": false, "result": "Sure: " + inner])
        let r = try MouseLookupParser.parse(response: wrapper)
        #expect(r.name == "EX-G")
        #expect(r.confidence == "medium")
    }

    @Test func aFailedClaudeCodeRunIsReported() throws {
        let wrapper = try JSONSerialization.data(withJSONObject: ["is_error": true, "result": "Not logged in"])
        #expect(throws: MouseLookupError.apiError("Not logged in")) { try MouseLookupParser.parse(response: wrapper) }
    }
}

@Suite("Photo analysis")
struct PhotoAnalysisTests {
    /// A picture of `size` with the given filled rectangles (pixels, origin top left) on `background`,
    /// or on transparent when `background` is nil.
    private func picture(_ size: Int = 400, boxes: [CGRect], background: CGFloat? = 1) -> CGImage {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if let background {
            ctx.setFillColor(red: background, green: background, blue: background, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        }
        ctx.setFillColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1)
        for b in boxes { ctx.fill(CGRect(x: b.minX, y: CGFloat(size) - b.maxY, width: b.width, height: b.height)) }
        return ctx.makeImage()!
    }

    @Test func oneObjectOnAWhiteBackgroundIsOneMouse() {
        let r = PhotoAnalysis.analyze(picture(boxes: [CGRect(x: 120, y: 60, width: 160, height: 280)]))
        #expect(r.looksLikeOneMouse)
        let box = r.main!
        #expect(abs(box.minX - 0.30) < 0.04 && abs(box.width - 0.40) < 0.05)
    }

    @Test func twoSeparateViewsAreTwoObjects() {
        let r = PhotoAnalysis.analyze(picture(boxes: [CGRect(x: 30, y: 60, width: 130, height: 280), CGRect(x: 240, y: 120, width: 130, height: 160)]))
        #expect(r.significantCount == 2)
        #expect(!r.looksLikeOneMouse)
        // The biggest comes first, and it is the taller one on the left.
        #expect(r.main!.minX < 0.3)
    }

    @Test func transparentBackgroundsWork() {
        let r = PhotoAnalysis.analyze(picture(boxes: [CGRect(x: 100, y: 100, width: 200, height: 200)], background: nil))
        #expect(r.looksLikeOneMouse)
        #expect(abs(r.main!.width - 0.5) < 0.05)
    }

    @Test func aTinySpeckIsNotAView() {
        let r = PhotoAnalysis.analyze(picture(boxes: [CGRect(x: 100, y: 60, width: 200, height: 280), CGRect(x: 360, y: 360, width: 8, height: 8)]))
        #expect(r.looksLikeOneMouse)
    }

    @Test func croppingKeepsTheMainViewOnly() {
        let img = picture(boxes: [CGRect(x: 30, y: 60, width: 130, height: 280), CGRect(x: 240, y: 120, width: 130, height: 160)])
        let report = PhotoAnalysis.analyze(img)
        let cut = PhotoAnalysis.crop(img, to: report.main!)!
        #expect(cut.width < 200 && cut.height > 250)
    }

    @Test func aBlankPictureHasNothingInIt() {
        let r = PhotoAnalysis.analyze(picture(boxes: []))
        #expect(r.significantCount == 0)
        #expect(r.main == nil)
    }
}

@Suite("VIA keyboard")
struct VIAKeyboardTests {
    @Test func requestsAreThirtyTwoBytesStartingWithTheCommand() {
        #expect(VIA.requestProtocolVersion().count == 32 && VIA.requestProtocolVersion()[0] == 0x01)
        let read = VIA.requestKeymapBuffer(offset: 0x0124, size: 28)
        #expect(Array(read.prefix(4)) == [0x12, 0x01, 0x24, 28])
        let set = VIA.setKeycode(layer: 1, row: 2, col: 3, code: 0x7701)
        #expect(Array(set.prefix(6)) == [0x05, 1, 2, 3, 0x77, 0x01])
    }

    @Test func capturedRepliesParse() {
        // Replies captured from a QK Alice Duo.
        #expect(VIA.protocolVersion(from: VIA.pad([0x01, 0x00, 0x0C])) == 12)
        #expect(VIA.layerCount(from: VIA.pad([0x11, 0x04])) == 4)
        #expect(VIA.macroCount(from: VIA.pad([0x0C, 0x10])) == 16)
        #expect(VIA.macroBufferSize(from: VIA.pad([0x0D, 0x04, 0xB7])) == 1207)
        #expect(VIA.layoutOptions(from: VIA.pad([0x02, 0x02, 0x00, 0x00, 0x00, 0x08])) == 8)
        #expect(VIA.layerCount(from: VIA.pad([0x01, 0x04])) == nil)
    }

    @Test func buffersAreChunkedIntoTwentyEightBytes() {
        let chunks = VIA.chunks(total: 640)
        #expect(chunks.count == 23 && chunks.first! == (0, 28) && chunks.last! == (616, 24))
        #expect(chunks.map(\.size).reduce(0, +) == 640)
        #expect(VIA.chunks(total: 10).count == 1)
    }

    @Test func aKeymapRoundTripsAndFindsDifferences() {
        // The first row of layer 0 captured from the keyboard: M0 Esc 1 2 3.
        var bytes = [UInt8](repeating: 0, count: 2 * 2 * 5 * 2)
        for (i, code) in [0x7700, 0x0029, 0x001E, 0x001F, 0x0020].enumerated() { bytes[i * 2] = UInt8(code >> 8); bytes[i * 2 + 1] = UInt8(code & 0xFF) }
        let map = VIAKeymap(layers: 2, rows: 2, cols: 5, bytes: bytes)!
        #expect(map.code(layer: 0, row: 0, col: 0) == 0x7700 && map.code(layer: 0, row: 0, col: 1) == 0x0029)
        #expect(map.bytes == bytes)
        var edited = map
        edited.set(0x0004, layer: 1, row: 1, col: 4)
        let diff = edited.differences(from: map)
        #expect(diff.count == 1 && diff[0].layer == 1 && diff[0].row == 1 && diff[0].col == 4 && diff[0].code == 4)
        #expect(map.code(layer: 5, row: 0, col: 0) == nil)
        #expect(VIAKeymap(layers: 4, rows: 5, cols: 16, bytes: [1, 2, 3]) == nil)
    }

    private let sampleDefinition = #"""
    {"name":"Test","vendorProductId":1331118352,"matrix":{"rows":5,"cols":16},
     "customKeycodes":[{"name":"Light mode","title":"Toggle","shortName":"LgtMod"}],
     "layouts":{"labels":["Split Backspace","Split Left Shift"],"width":20,"height":6,
       "keys":[{"row":0,"col":1,"x":1,"y":0,"r":0,"rx":0,"ry":0,"d":false,"h":1,"w":1,"color":"alpha"},
               {"row":0,"col":4,"x":5.05,"y":0.5,"r":12,"rx":4.8,"ry":1.5,"d":false,"h":1,"w":1,"color":"alpha"}],
       "optionKeys":{"0":{"0":[{"row":0,"col":15,"x":17.95,"y":0.5,"r":0,"rx":0,"ry":0,"d":false,"h":1,"w":2,"color":"alpha"}],
                          "1":[{"row":0,"col":14,"x":17.95,"y":0.5,"r":0,"rx":0,"ry":0,"d":false,"h":1,"w":1,"color":"alpha"},
                               {"row":0,"col":15,"x":18.95,"y":0.5,"r":0,"rx":0,"ry":0,"d":false,"h":1,"w":1,"color":"alpha"}]},
                     "1":{"0":[],"1":[]}}}}
    """#

    @Test func aDefinitionDecodesAndChoosesKeysByLayoutOption() throws {
        let def = try VIADefinition.decode(Data(sampleDefinition.utf8))
        #expect(def.name == "Test" && def.matrix.rows == 5 && def.matrix.cols == 16)
        #expect(def.customKeycodes?.first?.shortName == "LgtMod")
        #expect(def.visibleKeys(options: [0, 0]).count == 3)            // two base keys + one wide backspace
        #expect(def.visibleKeys(options: [1, 0]).count == 4)            // split backspace: two keys
        #expect(def.optionChoiceCounts == [2, 2])
    }

    @Test func layoutOptionsPackWithTheFirstGroupInTheHighestBits() throws {
        let def = try VIADefinition.decode(Data(sampleDefinition.utf8))
        #expect(def.selectedOptions(from: 0b10) == [1, 0])
        #expect(def.selectedOptions(from: 0b01) == [0, 1])
        #expect(def.packOptions([1, 0]) == 0b10)
    }

    @Test func rotatedKeysTurnAboutTheirOrigin() throws {
        let def = try VIADefinition.decode(Data(sampleDefinition.utf8))
        let rotated = def.layouts.keys[1]
        let unrotated = VIADefinition.Key(row: 0, col: 4, x: 5.05, y: 0.5, w: 1, h: 1, r: 0, rx: 4.8, ry: 1.5)
        #expect(rotated.center != unrotated.center)
        // Rotation keeps the distance from the origin.
        func dist(_ p: CGPoint) -> Double { hypot(Double(p.x) - 4.8, Double(p.y) - 1.5) }
        #expect(abs(dist(rotated.center) - dist(unrotated.center)) < 0.0001)
    }

    @Test func keycodesReadLikeTheCapturedKeymap() {
        let custom = ["LgtMod", "LgtTog", "DevOff", "USB", "BCl", "BCls", "BLE1", "BLE2", "BLE3", "R2.4G", "2.4DFU", "SlpMod", "InfLed", "Info", "SplitRgbMod"]
        #expect(QMKKeycode.label(0x7700).main == "M0")
        #expect(QMKKeycode.label(0x0029).main == "Esc")
        #expect(QMKKeycode.label(0x0039).main == "Space" || QMKKeycode.label(0x0039).main == "Caps")
        #expect(QMKKeycode.label(0x00A8).main == "Mute" && QMKKeycode.label(0x00A9).main == "Vol +")
        let tap = QMKKeycode.label(0x3252)                               // right shift on hold, up arrow on tap
        #expect(tap.main == "↑" && tap.sub == "R⇧" && tap.kind == .modTap)
        #expect(QMKKeycode.label(0x7C77).main == "Lower")
        #expect(QMKKeycode.label(0x7E0E, custom: custom).main == "SplitRgbMod")
        #expect(QMKKeycode.label(0x7827).main == "UG Val +" && QMKKeycode.label(0x7847).main == "RM Sat +")
        #expect(QMKKeycode.label(0x5701).main == "TD 1")
        #expect(QMKKeycode.label(0x0001).kind == .transparent)
    }

    @Test func keycodeBuildersMatchQMKsEncoding() {
        #expect(QMKKeycode.wrap(0x06, with: .control) == 0x0106)         // Ctrl+C
        #expect(QMKKeycode.wrap(0x06, with: [.control, .shift]) == 0x0306)
        #expect(QMKKeycode.modTap(0x52, hold: [.right, .shift]) == 0x3252)
        #expect(QMKKeycode.layerTap(0x2C, layer: 1) == 0x412C)
        #expect(QMKKeycode.label(0x0106).main == "⌃C")
        #expect(QMKKeycode.label(0x0106).kind == .wrapped)
    }

    @Test func thePickerOffersLayersMacrosAndTheKeyboardsOwnKeys() {
        let g = QMKKeycode.groups(layers: 4, macros: 16, custom: [(name: "Light mode", short: "LgtMod", title: nil)])
        #expect(g.first { $0.title == "Layers" }?.items.count == 24)
        #expect(g.first { $0.title == "Macros" }?.items.count == 16)
        #expect(g.first { $0.title == "This keyboard" }?.items.first?.code == 0x7E00)
        #expect(Set(g.flatMap { $0.items.map(\.code) }).count == g.flatMap { $0.items.map(\.code) }.count)
    }
}

@Suite("Keyboard macros")
struct KeyboardMacroTests {
    /// A macro captured from a QK Alice Duo: hold Ctrl and Cmd, press Q, let go.
    private let captured: [UInt8] = [0x01, 0x02, 0xE0, 0x01, 0x02, 0xE3, 0x01, 0x02, 0x14, 0x01, 0x03, 0x14, 0x01, 0x03, 0xE3, 0x01, 0x03, 0xE0]

    @Test func aCapturedMacroDecodesAndEncodesBackIdentically() {
        let macros = VIAMacros.decode(captured + [0, 0, 0], count: 3)
        #expect(macros.count == 3)
        #expect(macros[0] == [.down(0xE0), .down(0xE3), .down(0x14), .up(0x14), .up(0xE3), .up(0xE0)])
        #expect(macros[1].isEmpty && macros[2].isEmpty)
        #expect(VIAMacros.encode(macros[0]) == captured)
    }

    @Test func textAndKeysMixAndTheBufferPadsToItsSize() {
        let macros: [[MacroAction]] = [[.text("hi"), .tap(0x28), .delay(300)], [], [.text("a b")]]
        let buffer = VIAMacros.buffer(for: macros, bufferSize: 40)!
        #expect(buffer.count == 40)
        #expect(Array(buffer.prefix(11)) == [0x68, 0x69, 0x01, 0x01, 0x28, 0x01, 0x04, 46, 2, 0x00, 0x00])
        #expect(VIAMacros.decode(buffer, count: 3) == macros)
    }

    @Test func delaysUseQMKsOffsetEncoding() {
        #expect(VIAMacros.encode([.delay(0)]) == [1, 4, 1, 1])
        #expect(VIAMacros.encode([.delay(254)]) == [1, 4, 255, 1])
        #expect(VIAMacros.decode([1, 4, 255, 1, 0], count: 1) == [[.delay(254)]])
        #expect(VIAMacros.decode(VIAMacros.encode([.delay(1000)])! + [0], count: 1) == [[.delay(1000)]])
    }

    @Test func tooBigOrUntypableMacrosAreRefused() {
        #expect(VIAMacros.buffer(for: [[.text(String(repeating: "x", count: 50))]], bufferSize: 40) == nil)
        #expect(VIAMacros.encode([.text("café")]) == nil)
        #expect(VIAMacros.encode([.tap(0)]) == nil)
        #expect(VIAMacros.encode([.text("tab\there\n")]) != nil)
    }

    @Test func unknownActionsSurviveARoundTrip() {
        let odd: [UInt8] = [0x68, 0x01, 0x7F, 0x01, 0x02]
        let macros = VIAMacros.decode(odd + [0], count: 1)
        #expect(macros == [[.text("h"), .raw([0x01, 0x7F, 0x01, 0x02])]])
        #expect(VIAMacros.encode(macros[0]) == odd)
    }

    @Test func bigKeycodesUseTheSixteenBitForm() {
        let bytes = VIAMacros.encode([.tap(0x0104)])!
        #expect(bytes == [1, 5, 0x04, 0x01])
        #expect(VIAMacros.decode(bytes + [0], count: 1) == [[.tap(0x0104)]])
    }

    @Test func macKeyCodesMapToUSBUsages() {
        #expect(MacKeys.usage(forMacKeyCode: 0) == 0x04)     // A
        #expect(MacKeys.usage(forMacKeyCode: 36) == 0x28)    // Return
        #expect(MacKeys.usage(forMacKeyCode: 55) == 0xE3)    // Left Cmd
        #expect(MacKeys.usage(forMacKeyCode: 200) == nil)
        #expect(MacKeys.character(forUsage: 0x04) == "a" && MacKeys.character(forUsage: 0x28) == nil)
    }

    @Test func recordingCompactsTapsAndTypingIntoText() {
        var r = MacroRecorder()
        // Type "hi", then Cmd+C, with the usual key repeat noise.
        r.record(usage: 0x0B, isDown: true, at: 0.0); r.record(usage: 0x0B, isDown: true, at: 0.03)
        r.record(usage: 0x0B, isDown: false, at: 0.05)
        r.record(usage: 0x0C, isDown: true, at: 0.1); r.record(usage: 0x0C, isDown: false, at: 0.14)
        r.record(usage: 0xE3, isDown: true, at: 0.5)
        r.record(usage: 0x06, isDown: true, at: 0.55); r.record(usage: 0x06, isDown: false, at: 0.6)
        r.record(usage: 0xE3, isDown: false, at: 0.7)
        #expect(r.actions() == [.text("hi"), .down(0xE3), .tap(0x06), .up(0xE3)])
        #expect(r.actions(keepTiming: true).contains(.delay(360)))
    }

    @Test func keysStillHeldWhenRecordingStopsAreReleased() {
        var r = MacroRecorder()
        r.record(usage: 0xE1, isDown: true, at: 0)
        #expect(r.actions() == [.down(0xE1), .up(0xE1)])
    }
}


@Suite("MX Master 4 identity")
struct MX4IdentityTests {
    @Test func mx4ByModelID() {
        #expect(DeviceKind.from(logitechModelID: 0xB042) == .mxMaster4)
        #expect(DeviceKind.from(logitechModelID: 0xB048) == .mxMaster4)
        #expect(DeviceKind.from(logitechModelID: 0xB034) == .mxMaster3S)
        #expect(DeviceKind.from(logitechModelID: 0xC548) == nil)
    }

    @Test func mx4ByName() {
        #expect(DeviceKind.from(logitechName: "MX Master 4") == .mxMaster4)
        #expect(DeviceKind.from(logitechName: "MX Master 4 for Business") == .mxMaster4)
    }

    @Test func threeSStaysThreeS() {
        #expect(DeviceKind.from(logitechName: "MX Master 3S") == .mxMaster3S)
        #expect(DeviceKind.from(logitechName: "MX Master 3S") != .mxMaster4)
        // The model ID wins over the name.
        #expect(DeviceKind.resolveLogitech(modelID: 0xB034, name: "MX Master 4", isRegistered: { _ in false }) == .mxMaster3S)
        #expect(DeviceKind.resolveLogitech(modelID: 0xB042, name: "MX Master 3S", isRegistered: { _ in false }) == .mxMaster4)
    }

    @Test func builtInBeatsARegisteredOne() {
        #expect(DeviceKind.resolveLogitech(modelID: nil, name: "MX Master 4", isRegistered: { _ in true }) == .mxMaster4)
        #expect(DeviceKind.resolveLogitech(modelID: nil, name: "MX Master 4", isRegistered: { _ in true }) != DeviceKind("logi-mx-master-4"))
    }

    @Test func unknownStaysRegistered() {
        let custom = DeviceKind("logi-mx-anywhere-3")
        #expect(DeviceKind.resolveLogitech(modelID: nil, name: "MX Anywhere 3", isRegistered: { $0 == custom }) == custom)
        #expect(DeviceKind.resolveLogitech(modelID: 0xC548, name: "MX Anywhere 3", isRegistered: { _ in false }) == nil)
        // A model ID Perch does not know falls through to the name.
        #expect(DeviceKind.resolveLogitech(modelID: 0xB0FF, name: "MX Master 4", isRegistered: { _ in false }) == .mxMaster4)
    }

    @Test func mx4Traits() {
        let k = DeviceKind.mxMaster4
        #expect(k.rawValue == "mxMaster4")
        #expect(k.isBuiltIn && k.isLogitech && !k.isElecom)
        #expect(!k.usesStandardButtons)
        #expect(k.hasScrollWheel)
        #expect(k.reversesWheelInHardware && DeviceKind.mxMaster3S.reversesWheelInHardware)
        #expect(!DeviceKind.istPro.reversesWheelInHardware && !DeviceKind.spotlight2.reversesWheelInHardware)
        #expect(k.title == "MX Master 4")
        #expect(!k.isTrackball && !k.isKeyboard)
        #expect(DeviceKind.allCases.contains(k))
    }

    @Test func receiverPIDNeverIdentifies() {
        #expect(DeviceKind.from(logitechModelID: 0xC548) == nil)
        #expect(DeviceKind.from(logitechModelID: 0xC52B) == nil)
    }

    @Test func modelIDIsTheSameOverBluetooth() throws {
        var payload = try MX4Dump.payload(0x0003, fn: 0)
        let bolt = try #require(HIDPPModelInfo(payload: payload))
        payload[5] = 0x00; payload[6] = 0x04        // the transport bitmap, now Bluetooth
        let ble = try #require(HIDPPModelInfo(payload: payload))
        #expect(bolt.primaryModelID == 0xB042 && ble.primaryModelID == 0xB042)
        #expect(DeviceKind.from(logitechModelID: try #require(ble.primaryModelID)) == .mxMaster4)
    }
}

@Suite("MX Master 4 controls and pins")
struct MX4PinTests {
    @Test func mx4PinsCoverTheEightControls() {
        let pins = LogitechPins.mxMaster4
        #expect(pins.map(\.cid) == [0x52, 0xC4, 0x56, 0x53, 0xC3, 0x1A0, 0xF001, 0xF002])
        #expect(pins.map(\.label) == ["1", "2", "3", "4", "5", "6", "7", "8"])
        #expect(Set(pins.map(\.cid)).count == pins.count && Set(pins.map(\.label)).count == pins.count)
        #expect(pins.map(\.name).first == "Middle button (wheel click)")
        #expect(pins.first { $0.cid == 0xC4 }?.name == "Top button (SmartShift)")
        #expect(pins.first { $0.cid == 0x1A0 }?.name == "Haptic Sense Panel")
    }

    @Test func panelIsPinned() throws {
        let panel = try #require(LogitechPins.mxMaster4.first { $0.cid == LogitechControls.hapticPanel })
        #expect(panel.x == 30.4 && panel.y == 48.9)
        #expect(panel.calloutX == nil && panel.calloutY == nil)
    }

    @Test func leftRightAndVirtualAreNotPinned() {
        let cids = Set(LogitechPins.mxMaster4.map(\.cid))
        for cid in [LogitechControls.leftClick, LogitechControls.rightClick, LogitechControls.virtualGesture] {
            #expect(!cids.contains(cid), "0x\(String(cid, radix: 16)) must not have a pin")
        }
    }

    @Test func pinsInsideTheImage() {
        for p in LogitechPins.mxMaster4 {
            for v in [p.x, p.y, p.calloutX, p.calloutY].compactMap({ $0 }) { #expect((0...100).contains(v), "\(p.name): \(v)") }
            #expect((p.calloutX == nil) == (p.calloutY == nil))
        }
    }

    @Test func thumbWheelPinsAreCalledOut() {
        let thumbs = LogitechPins.mxMaster4.filter { $0.cid == LogitechControls.thumbLeft || $0.cid == LogitechControls.thumbRight }
        #expect(thumbs.count == 2 && thumbs.allSatisfy { $0.calloutX != nil && $0.x == 56.5 && $0.y == 56.4 })
    }

    @Test func virtualGestureIsD7() {
        #expect(LogitechControls.virtualGesture == 0xD7)
        #expect(LogitechControls.hapticPanel == 0x1A0)
    }

    /// 0xD7 is divertable (flags 0x20) and virtual (flags 0x80) with forced raw movement: taking it over would feed
    /// Perch a stream of movement nobody asked for, so it is never taken over, bound or not. The haptic panel is
    /// divertable and not virtual, so it is an ordinary bindable control.
    @Test func theVirtualGestureControlIsNeverTakenOver() throws {
        let keys = try (0..<9).map { i in try #require(HIDPPKeyInfo(payload: try MX4Dump.payload(0x1B04, fn: 1, params: [UInt8(i)]))) }
        let d7 = try #require(keys.first { $0.cid == 0xD7 })
        #expect(d7.divertable && d7.isVirtual)
        #expect(!LogitechControls.mayTakeOver(d7))
        for k in keys where k.cid != 0xD7 { #expect(LogitechControls.mayTakeOver(k) == k.divertable, "0x\(String(k.cid, radix: 16))") }
        #expect(LogitechControls.mayTakeOver(try #require(keys.first { $0.cid == 0x1A0 })))
    }

    // MARK: Which program manages a Logitech mouse (decided by 0x8100, not by standard buttons)

    @Test func registeredLogitechMouseIsNotGaming() {
        #expect(LogitechManager.of(isLogitech: true, hasOnboardProfiles: false) == .optionsPlus)
    }

    @Test func onboardProfilesMeanGHub() {
        #expect(LogitechManager.of(isLogitech: true, hasOnboardProfiles: true) == .gHub)
        #expect(LogitechManager.of(isLogitech: false, hasOnboardProfiles: true) == nil)
    }

    @Test func unknownFeaturesMeanOptionsPlus() {
        #expect(LogitechManager.of(isLogitech: true, hasOnboardProfiles: nil) == .optionsPlus)
        #expect(LogitechManager.of(isLogitech: false, hasOnboardProfiles: nil) == nil)
    }

    @Test func onlyOnboardMiceSwitchToHostMode() {
        #expect(LogitechManager.takesChargeOnEdit(hasOnboardProfiles: true))
        #expect(!LogitechManager.takesChargeOnEdit(hasOnboardProfiles: false))
    }
}
