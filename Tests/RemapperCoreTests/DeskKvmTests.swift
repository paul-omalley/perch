import Foundation
import Testing
@testable import RemapperCore

@Suite("Desk KVM Mode")
struct DeskKvmTests {
    @Test func ddcPacketBuildAndParse() {
        let write = DdcPacket.buildWrite(vcpCode: DdcVcp.brightness, value: 75)
        #expect(write.count == 6)
        #expect(Array(write[0..<5]) == [0x84, 0x03, 0x10, 0x00, 0x4B])
        #expect(write[5] == (0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x10 ^ 0x00 ^ 0x4B))

        let read = DdcPacket.buildRead(vcpCode: DdcVcp.inputSource)
        #expect(read.count == 4)
        #expect(Array(read[0..<3]) == [0x82, 0x01, 0x60])
        #expect(read[3] == (0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x60))

        var reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x60, 0x00, 0x00, 0x1B, 0x0F, 0x1B, 0x00]
        var xor: UInt8 = 0x50
        for i in 0..<10 { xor ^= reply[i] }
        reply[10] = xor

        let parsed = DdcPacket.parseReadReply(reply, expectedVcp: DdcVcp.inputSource)
        #expect(parsed?.current == 0x1B)
        #expect(parsed?.max == 0x1B)

        reply[10] ^= 0xFF
        #expect(DdcPacket.parseReadReply(reply, expectedVcp: DdcVcp.inputSource) == nil)
    }

    @Test func inputParsingAndScaling() {
        #expect(DdcInputs.parse("hdmi1") == 0x11)
        #expect(DdcInputs.parse("HDMI-1") == 0x11)
        #expect(DdcInputs.parse("0x11") == 0x11)
        #expect(DdcInputs.parse("17") == 0x11)
        #expect(DdcInputs.parse("USB-C") == 0x1B)
        #expect(DdcInputs.parse("displayport") == 0x0F)
        #expect(DdcInputs.parse("vga99") == nil)
        #expect(DdcInputs.label(0x11) == "HDMI 1")
        #expect(DdcInputs.scalePercentToRaw(60, max: 200) == 120)
        #expect(DdcInputs.scaleRawToPercent(120, max: 200) == 60)
    }

    @Test func settingsPreserveUnknownFieldsAndDefaultOptInFalse() throws {
        let json = """
        {
          "presets": [
            { "id": "mac", "name": "Switch to Mac", "icon": "display.2", "monitors": [{ "display": "all", "input": "usbc", "brightness": 80 }], "easySwitchHost": 1 }
          ],
          "futureField": 42
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(DeskKvmSettings.self, from: json)
        #expect(decoded.allowHostSwitch == false)
        #expect(decoded.presets.count == 1)
        #expect(decoded.extra?["futureField"] == .number(42))

        let encoded = try JSONEncoder().encode(decoded)
        let roundTripped = try JSONDecoder().decode(DeskKvmSettings.self, from: encoded)
        #expect(roundTripped == decoded)
    }

    @Test func aNumberPicksAMonitorByPositionBeforeItsName() {
        let monitors = ["DELL U2723QE", "BenQ"].enumerated().map {
            DeskKvmMonitorSnapshot(id: "m\($0.offset)", name: $0.element, isPrimary: $0.offset == 0, ddcSupported: true)
        }
        #expect(DeskKvmPlanner.resolveMonitors("2", in: monitors).map(\.name) == ["BenQ"])
        #expect(DeskKvmPlanner.resolveMonitors("2723", in: monitors).map(\.name) == ["DELL U2723QE"])
    }

    @Test func plannerOrdersDdcBeforeEasySwitch() {
        let monitors = [
            DeskKvmMonitorSnapshot(id: "m1", name: "Dell U2723QE", isPrimary: true, ddcSupported: true, brightness: 60),
            DeskKvmMonitorSnapshot(id: "m2", name: "Built-in", isPrimary: false, ddcSupported: false),
        ]
        let preset = DeskKvmPreset(
            id: "mac",
            name: "Switch to Mac",
            monitors: [DeskKvmMonitorAction(display: "dell", brightness: 85, contrast: 75, input: "usbc")],
            easySwitchHost: 2
        )

        let skipped = DeskKvmPlanner.plan(preset: preset, monitors: monitors, allowHostSwitch: false)
        #expect(skipped.steps.map(\.kind) == [.brightness, .contrast, .input])
        #expect(!skipped.warnings.isEmpty)

        let full = DeskKvmPlanner.plan(preset: preset, monitors: monitors, allowHostSwitch: true)
        #expect(full.steps.map(\.kind) == [.brightness, .contrast, .input, .easySwitch])
        #expect(full.steps.last?.value == 2)
    }

    @Test func undoHomeSearchSyncAndAutomation() {
        #expect(SyncItems.globalKeys.contains("global/deskKvm"))
        let preset = DeskKvmPresets.switchToMac(existing: [])
        var cfg = AppConfig.default
        cfg.deskKvm = DeskKvmSettings(allowHostSwitch: true, presets: [preset])
        let undo = ConfigEdits.deleteDeskKvmPreset(preset.id, in: &cfg)
        #expect(undo != nil)
        #expect(cfg.deskKvm.presets.isEmpty)
        undo?.restore(into: &cfg)
        #expect(cfg.deskKvm.presets == [preset])

        let tile = HomeCatalog.action(for: "desk-kvm:\(preset.id)", workspaces: [], deskKvmPresets: [preset])
        #expect(tile?.command == "desk-kvm.preset")
        #expect(HomeCatalog.state(of: tile!, in: nil, formatTime: { _ in "" }).line == "Run preset")

        let search = SearchCatalog.deskKvmEntries([preset])
        #expect(search.count == 2)
        #expect(!SearchCatalog.runnableCommands().contains { $0.id == "desk-kvm.brightness" || $0.id == "desk-kvm.contrast" })
        #expect(SearchCatalog.runnableCommands().contains { $0.id == "desk-kvm.read" })

        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.brightness", args: ["value": .number(50)])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.brightness", args: ["value": .number(150)])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.input", args: ["source": .string("usbc")])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.input", args: ["source": .number(17)])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.input", args: ["source": .string("bad")])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.host", args: ["channel": .number(2)])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.host", args: ["channel": .number(4)])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.preset")) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "desk-kvm.preset", args: ["name": .string("Switch to Mac")])) == nil)
    }

    @Test func aWriteTheMonitorIgnoresIsNoticed() {
        #expect(DeskKvmMonitorSnapshot.took(wantedPercent: 35, raw: 4, max: 10))
        #expect(!DeskKvmMonitorSnapshot.took(wantedPercent: 60, raw: 100, max: 100))
        let locked = DeskKvmMonitorSnapshot(id: "a", name: "OLED", isPrimary: true, ddcSupported: true, hdr: true)
        #expect(locked.ignoredMessage("brightness").contains("HDR is on"))
    }
}
