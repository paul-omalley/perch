import Foundation
import Testing
@testable import RemapperCore

/// The pure menu model: which devices become rows, which row is the default, and what "muted" means on a row.
struct AudioMenuModelTests {
    private func device(_ uid: String, _ name: String, out: Bool = true, inp: Bool = false,
                        outMute: MuteControl = .mute, inMute: MuteControl = .mute) -> AudioDevice {
        AudioDevice(uid: uid, name: name, hasOutput: out, hasInput: inp, outputMute: outMute, inputMute: inMute)
    }

    @Test func hiddenDevicesAreLeftOutOfTheRows() {
        let devices = [device("a", "Speakers", inp: false), device("b", "Headset", inp: true)]
        let model = AudioMenuModel.make(devices: devices, defaultOutput: "a", defaultInput: "b",
                                        settings: AudioSettings(hiddenDevices: ["b"]))
        #expect(model.outputs.map(\.uid) == ["a"])
        #expect(model.inputs.isEmpty)
    }

    @Test func aHiddenDefaultIsNamedForTheStatusLine() {
        let devices = [device("a", "Speakers"), device("b", "Headset", inp: true)]
        let model = AudioMenuModel.make(devices: devices, defaultOutput: "a", defaultInput: "b",
                                        settings: AudioSettings(hiddenDevices: ["a", "b"]))
        #expect(model.hiddenDefaultOutput == "Speakers")
        #expect(model.hiddenDefaultInput == "Headset")
        #expect(model.outputs.isEmpty)
        let visible = AudioMenuModel.make(devices: devices, defaultOutput: "a", defaultInput: "b", settings: AudioSettings())
        #expect(visible.hiddenDefaultOutput == nil)
        #expect(visible.hiddenDefaultInput == nil)
    }

    @Test func twoDevicesWithTheSameNameStayDistinct() {
        let devices = [device("uid-1", "USB Audio"), device("uid-2", "USB Audio")]
        let model = AudioMenuModel.make(devices: devices, defaultOutput: "uid-2", defaultInput: nil,
                                        settings: AudioSettings(mutedOutputs: ["uid-1"]))
        #expect(model.outputs.count == 2)
        #expect(model.outputs.map(\.title) == ["USB Audio", "USB Audio"])
        #expect(model.outputs[0].isMuted)
        #expect(!model.outputs[1].isMuted)
        #expect(!model.outputs[0].isDefault)
        #expect(model.outputs[1].isDefault)
    }

    @Test func outputOnlyDevicesNeverAppearInInputs() {
        let devices = [device("a", "Speakers"), device("b", "Mic", out: false, inp: true)]
        let model = AudioMenuModel.make(devices: devices, defaultOutput: "a", defaultInput: "b", settings: AudioSettings())
        #expect(model.outputs.map(\.uid) == ["a"])
        #expect(model.inputs.map(\.uid) == ["b"])
    }

    @Test func disabledGivesEmptyRows() {
        let devices = [device("a", "Speakers", inp: true)]
        let model = AudioMenuModel.make(devices: devices, defaultOutput: "a", defaultInput: "a",
                                        settings: AudioSettings(enabled: false, hiddenDevices: ["a"]))
        #expect(model.outputs.isEmpty)
        #expect(model.inputs.isEmpty)
        #expect(model.hiddenDefaultOutput == nil)
        #expect(model.hiddenDefaultInput == nil)
    }

    @Test func isMutedFollowsTheRuleNotTheHardware() {
        // A headset in both lists: only its output is listed, so only the output row reads as muted.
        let devices = [device("h", "Headset", inp: true, outMute: .none, inMute: .volumeOnly)]
        let model = AudioMenuModel.make(devices: devices, defaultOutput: "h", defaultInput: "h",
                                        settings: AudioSettings(mutedOutputs: ["h"]))
        #expect(model.outputs[0].isMuted)
        #expect(model.outputs[0].muteControl == .none)
        #expect(!model.inputs[0].isMuted)
        #expect(model.inputs[0].muteControl == .volumeOnly)
    }
}
