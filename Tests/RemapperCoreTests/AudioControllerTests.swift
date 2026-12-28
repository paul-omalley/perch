import Foundation
import Testing
@testable import RemapperCore

/// The audio controller against a fake system: switching defaults, the persistent mute rule, the echo guard, the volume-only fallback,
/// and the rows for the settings page. Nothing here touches a real audio device.
struct AudioControllerTests {
    private static let speakers = AudioDevice(uid: "spk", name: "MacBook Pro Speakers", hasOutput: true, hasInput: false, outputMute: .mute, inputMute: .none)
    private static let airPods = AudioDevice(uid: "hp", name: "AirPods Pro", hasOutput: true, hasInput: true, outputMute: .mute, inputMute: .mute)
    private static let mic = AudioDevice(uid: "mic", name: "MacBook Pro Microphone", hasOutput: false, hasInput: true, outputMute: .none, inputMute: .mute)
    private static let tv = AudioDevice(uid: "tv", name: "LG TV", hasOutput: true, hasInput: false, outputMute: .volumeOnly, inputMute: .none)

    private static func out(_ uid: String) -> AudioKey { AudioKey(uid: uid, scope: .output) }
    private static func inp(_ uid: String) -> AudioKey { AudioKey(uid: uid, scope: .input) }
    private static let on = AudioLevel(muted: false, volume: 0.5)
    private static let off = AudioLevel(muted: true, volume: 0.5)

    /// A fake system, a stash, a hand-moved clock and the settings the controller wrote back.
    private final class Rig {
        let hw: FakeAudioHardware
        let stash = InMemoryAudioStash()
        let clock = TestClock()
        var saved: [AudioSettings] = []
        private(set) var controller: AudioController!

        init(_ devices: [AudioDevice], levels: [AudioKey: AudioLevel] = [:], defaults: [AudioScope: String] = [:],
             settings: AudioSettings, prepare: (FakeAudioHardware, InMemoryAudioStash) -> Void = { _, _ in }) {
            hw = FakeAudioHardware(devices)
            hw.levels = levels
            hw.defaults = defaults
            prepare(hw, stash)
            let clock = clock
            controller = AudioController(hardware: hw, stash: stash, settings: settings, now: { clock.date },
                                         after: { clock.after($0, $1) },
                                         settingsChanged: { [unowned self] in self.saved.append($0) })
        }
    }

    @Test func automationCommandsFindADeviceAndSayWhenTheyCannot() {
        let rig = Rig([Self.airPods, Self.mic], levels: [Self.inp("mic"): Self.on], defaults: [.input: "mic"], settings: AudioSettings())
        #expect((try? rig.controller.command("toggle-mute").get()) != nil)
        #expect(rig.controller.inputMuted(uid: "mic") == true)
        #expect((try? rig.controller.command("input", device: "airpods").get()) != nil)
        #expect(rig.hw.defaultUID(.input) == "hp")
        #expect((try? rig.controller.command("mute", device: "nothing").get()) == nil)
        #expect((try? rig.controller.command("output").get()) == nil)
        #expect((try? rig.controller.command("mute", scope: "sideways").get()) == nil)
        #expect((try? rig.controller.command("list").get().value) != nil)
    }

    @Test func unplugHeadphonesSpeakersStayMuted() {
        let rig = Rig([Self.airPods, Self.speakers], levels: [Self.out("hp"): Self.on, Self.out("spk"): Self.off],
                      defaults: [.output: "hp"], settings: AudioSettings(mutedOutputs: ["spk"]))
        #expect(rig.hw.levelWrites.isEmpty)
        rig.clock.advance(5)
        // Headphones go; macOS falls back to the speakers and unmutes them on the way.
        rig.hw.connected.removeAll { $0.uid == "hp" }
        rig.hw.defaults[.output] = "spk"
        rig.hw.levels[Self.out("spk")] = Self.on
        rig.hw.fireChange()
        #expect(rig.hw.defaultUID(.output) == "spk")
        #expect(rig.hw.levels[Self.out("spk")]?.muted == true)
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("spk"), true)])
    }

    @Test func aMutedDeviceThatAppearsLaterIsMutedWhenItAppears() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], settings: AudioSettings(mutedOutputs: ["hp"]))
        #expect(rig.hw.levelWrites.isEmpty)
        rig.clock.advance(5)
        rig.hw.plug(Self.airPods, output: Self.on, input: Self.on)
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("hp"), true)])
        #expect(rig.hw.levels[Self.out("hp")]?.muted == true)
        #expect(rig.hw.levels[Self.inp("hp")]?.muted == false)
    }

    @Test func anExternalUnmuteIsMutedAgain() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], settings: AudioSettings(mutedOutputs: ["spk"]))
        // Launch brings the listed device into line.
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("spk"), true)])
        rig.clock.advance(5)
        rig.hw.externally(Self.out("spk"), Self.on)
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("spk"), true), .setMuted(Self.out("spk"), true)])
        #expect(rig.hw.levels[Self.out("spk")]?.muted == true)
    }

    @Test func ownWriteEchoDoesNotLoop() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.off], settings: AudioSettings(mutedOutputs: ["spk"]))
        // The system reports Perch's write back before its level catches up, so without the echo guard each echo would write again.
        rig.hw.staleReadsAfterWrite = 3
        rig.clock.advance(5)
        rig.hw.externally(Self.out("spk"), Self.on)
        #expect(rig.hw.levelWrites.count == 1)
        #expect(rig.hw.levels[Self.out("spk")]?.muted == true)
    }

    @Test func aStormOfUnrelatedChangesWritesNothing() {
        let rig = Rig([Self.speakers, Self.airPods, Self.mic],
                      levels: [Self.out("spk"): Self.off, Self.out("hp"): Self.on, Self.inp("hp"): Self.off, Self.inp("mic"): Self.on],
                      defaults: [.output: "spk", .input: "mic"], settings: AudioSettings(mutedOutputs: ["spk"], mutedInputs: ["hp"]))
        for _ in 0..<50 {
            rig.clock.advance(0.05)
            rig.hw.fireChange()
        }
        #expect(rig.hw.writes.isEmpty)
    }

    @Test func keepMutedOffEnforcesNothing() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on],
                      settings: AudioSettings(keepMuted: false, mutedOutputs: ["spk"]))
        rig.clock.advance(5)
        rig.hw.fireChange()
        rig.hw.plug(Self.airPods, output: Self.on, input: Self.on)
        #expect(rig.hw.writes.isEmpty)
        #expect(rig.hw.levels[Self.out("spk")]?.muted == false)
        // The menu still works.
        let model = rig.controller.menuModel()
        #expect(model.outputs.map(\.uid) == ["spk", "hp"])
        #expect(model.outputs.first?.isMuted == true)
    }

    @Test func enabledOffEnforcesNothingAndEmptiesTheMenu() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], defaults: [.output: "spk"],
                      settings: AudioSettings(enabled: false, mutedOutputs: ["spk"]))
        rig.clock.advance(5)
        rig.hw.externally(Self.out("spk"), Self.on)
        #expect(rig.hw.writes.isEmpty)
        #expect(rig.controller.menuModel() == AudioMenuModel())
    }

    @Test func volumeOnlyDeviceSavesVolumeThenRestoresOnUnmute() {
        let rig = Rig([Self.tv], levels: [Self.out("tv"): AudioLevel(muted: nil, volume: 0.6)], settings: AudioSettings())
        #expect(rig.controller.setMuted(true, uid: "tv", scope: .output) == "Muted LG TV")
        #expect(rig.hw.levelWrites == [.setVolume(Self.out("tv"), 0)])
        #expect(rig.stash.volumes[Self.out("tv")] == 0.6)
        #expect(rig.saved.last?.mutedOutputs == ["tv"])
        rig.clock.advance(5)
        #expect(rig.controller.setMuted(false, uid: "tv", scope: .output) == "Unmuted LG TV")
        #expect(rig.hw.levelWrites == [.setVolume(Self.out("tv"), 0), .setVolume(Self.out("tv"), 0.6)])
        #expect(rig.hw.levels[Self.out("tv")]?.volume == 0.6)
        #expect(rig.stash.volumes[Self.out("tv")] == nil)
        #expect(rig.saved.last?.mutedOutputs == [])
    }

    @Test func volumeOnlyRestoreSkippedWhenVolumeWasChangedWhileMuted() {
        // keepMuted off, so the person's new volume is not zeroed again while the device is muted.
        let rig = Rig([Self.tv], levels: [Self.out("tv"): AudioLevel(muted: nil, volume: 0.6)], settings: AudioSettings(keepMuted: false))
        _ = rig.controller.setMuted(true, uid: "tv", scope: .output)
        #expect(rig.hw.levels[Self.out("tv")]?.volume == 0)
        rig.clock.advance(5)
        rig.hw.externally(Self.out("tv"), AudioLevel(muted: nil, volume: 0.3))
        _ = rig.controller.setMuted(false, uid: "tv", scope: .output)
        #expect(rig.hw.levelWrites == [.setVolume(Self.out("tv"), 0)])
        #expect(rig.hw.levels[Self.out("tv")]?.volume == 0.3)
    }

    @Test func mutingTheOutputOfAHeadsetLeavesItsInputAlone() {
        let rig = Rig([Self.airPods], levels: [Self.out("hp"): Self.on, Self.inp("hp"): Self.on], settings: AudioSettings())
        #expect(rig.controller.setMuted(true, uid: "hp", scope: .output) == "Muted AirPods Pro")
        rig.clock.advance(5)
        rig.hw.fireChange()
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("hp"), true)])
        #expect(rig.hw.levels[Self.inp("hp")]?.muted == false)
        #expect(rig.saved.last == AudioSettings(mutedOutputs: ["hp"]))
    }

    @Test func aHiddenDefaultIsNamedForTheStatusLineAndChooseDefaultStillWorksAtControllerLevel() {
        let rig = Rig([Self.speakers, Self.airPods], defaults: [.output: "hp"], settings: AudioSettings(hiddenDevices: ["hp"]))
        let model = rig.controller.menuModel()
        #expect(model.hiddenDefaultOutput == "AirPods Pro")
        #expect(model.outputs.map(\.uid) == ["spk"])
        #expect(rig.controller.chooseDefault(uid: "spk", scope: .output) == "Output: MacBook Pro Speakers")
        #expect(rig.controller.chooseDefault(uid: "hp", scope: .output) == "Output: AirPods Pro")
        #expect(rig.hw.defaultUID(.output) == "hp")
        #expect(rig.controller.chooseDefault(uid: "hp", scope: .input) == "Input: AirPods Pro")
        #expect(rig.hw.defaultUID(.input) == "hp")
    }

    @Test func unmutingAListedDeviceWithNoMuteControlClearsTheListWithoutWriting() {
        let screen = AudioDevice(uid: "screen", name: "HDMI Monitor", hasOutput: true, hasInput: false, outputMute: .none, inputMute: .none)
        let rig = Rig([screen], levels: [Self.out("screen"): Self.on], settings: AudioSettings(mutedOutputs: ["screen"]))
        // The page leaves the toggle enabled for a listed entry so it can be cleared; the controller must let that through.
        let text = rig.controller.setMuted(false, uid: "screen", scope: .output)
        #expect(text == "Unmuted HDMI Monitor")
        #expect(!AudioController.isFailure(text))
        #expect(rig.saved.last == AudioSettings())
        #expect(rig.hw.levelWrites.isEmpty)
        // Muting it is still refused: there is nothing Perch can silence, and it must not be listed.
        #expect(AudioController.isFailure(rig.controller.setMuted(true, uid: "screen", scope: .output)))
        #expect(rig.saved.last == AudioSettings())
    }

    @Test func unmutingAListedScopeTheDeviceLacksClearsTheList() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], settings: AudioSettings(mutedInputs: ["spk"]))
        let text = rig.controller.setMuted(false, uid: "spk", scope: .input)
        #expect(text == "Unmuted MacBook Pro Speakers")
        #expect(rig.saved.last == AudioSettings())
        #expect(rig.hw.levelWrites.isEmpty)
        #expect(AudioController.isFailure(rig.controller.setMuted(true, uid: "spk", scope: .input)))
    }

    @Test func aFailedWriteReturnsTheCouldNotChangeText() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], defaults: [.output: "spk"], settings: AudioSettings()) { hw, _ in
            hw.refusing = ["spk"]
        }
        #expect(rig.controller.chooseDefault(uid: "spk", scope: .output) == "Could not change MacBook Pro Speakers")
        #expect(rig.controller.setMuted(true, uid: "spk", scope: .output) == "Could not change MacBook Pro Speakers")
        #expect(rig.hw.levels[Self.out("spk")]?.muted == false)
    }

    @Test func theSettingsPageCanTellAFailureFromASuccess() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], defaults: [.output: "spk"], settings: AudioSettings())
        #expect(!AudioController.isFailure(rig.controller.chooseDefault(uid: "spk", scope: .output)))
        #expect(!AudioController.isFailure(rig.controller.setMuted(true, uid: "spk", scope: .output)))
        #expect(!AudioController.isFailure(rig.controller.setMuted(false, uid: "spk", scope: .output)))
        // A scope the device does not have, and a device with no mute control, are refused in the same words.
        #expect(AudioController.isFailure(rig.controller.setMuted(true, uid: "spk", scope: .input)))
        let refusing = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], settings: AudioSettings()) { hw, _ in hw.refusing = ["spk"] }
        #expect(AudioController.isFailure(refusing.controller.setMuted(true, uid: "spk", scope: .output)))
    }

    @Test func nothingIsWrittenWhenNothingIsMuted() {
        let rig = Rig([Self.speakers, Self.mic], levels: [Self.out("spk"): Self.on, Self.inp("mic"): Self.on],
                      defaults: [.output: "spk", .input: "mic"], settings: AudioSettings())
        rig.clock.advance(5)
        rig.hw.plug(Self.airPods, output: Self.on, input: Self.on)
        rig.hw.externallyChangeDefault("hp", scope: .output)
        rig.hw.unplug("hp", newDefaultOutput: "spk")
        rig.hw.fireChange()
        #expect(rig.hw.writes.isEmpty)
    }

    @Test func deviceRowsIncludeRememberedDisconnectedDevices() {
        let rig = Rig([Self.speakers, Self.airPods], levels: [Self.out("spk"): Self.on, Self.out("hp"): Self.off],
                      settings: AudioSettings(hiddenDevices: ["dock"], mutedOutputs: ["hp"])) { _, stash in
            stash.names["dock"] = "CalDigit Dock"
        }
        // The controller learns names from what is connected, so a device that later goes is still named.
        #expect(rig.stash.names["hp"] == "AirPods Pro")
        rig.hw.unplug("hp")
        let rows = rig.controller.deviceRows()
        #expect(rows.map(\.uid) == ["spk", "hp", "dock"])
        #expect(rows[0] == AudioPageRow(uid: "spk", name: "MacBook Pro Speakers", connected: true, hasOutput: true, hasInput: false,
                                        outputMute: .mute, inputMute: .none, isHidden: false, isMutedOutput: false, isMutedInput: false))
        #expect(rows[1].name == "AirPods Pro")
        #expect(rows[1].connected == false)
        #expect(rows[1].isMutedOutput == true)
        #expect(rows[1].isMutedInput == false)
        #expect(rows[2].name == "CalDigit Dock")
        #expect(rows[2].connected == false)
        #expect(rows[2].isHidden == true)
    }

    @Test func applyReleasesADeviceThatLeftTheListThenEnforcesTheNewOne() {
        let rig = Rig([Self.speakers, Self.mic], levels: [Self.out("spk"): Self.on, Self.inp("mic"): Self.on],
                      settings: AudioSettings(mutedOutputs: ["spk"]))
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("spk"), true)])
        rig.clock.advance(5)
        rig.controller.apply(settings: AudioSettings(mutedInputs: ["mic"]))
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("spk"), true), .setMuted(Self.out("spk"), false), .setMuted(Self.inp("mic"), true)])
        // Turning the whole feature off stops enforcement and gives nothing back.
        rig.clock.advance(5)
        rig.controller.apply(settings: AudioSettings(enabled: false, mutedInputs: ["mic"]))
        rig.hw.externally(Self.inp("mic"), Self.on)
        #expect(rig.hw.levelWrites.count == 3)
    }

    @Test func aLateExternalUnmuteInsideTheEchoWindowIsMutedOnceTheWindowCloses() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], settings: AudioSettings(mutedOutputs: ["spk"]))
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("spk"), true)])
        // Perch's own echo arrives, then macOS unmutes again while the window is still open.
        rig.clock.advance(0.1)
        rig.hw.fireChange()
        rig.clock.advance(0.1)
        rig.hw.externally(Self.out("spk"), Self.on)
        #expect(rig.hw.levels[Self.out("spk")]?.muted == false)
        // No further event comes; the re-check after the window does the work.
        rig.clock.advance(1)
        #expect(rig.hw.levels[Self.out("spk")]?.muted == true)
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("spk"), true), .setMuted(Self.out("spk"), true)])
    }

    @Test func skippedEchoesScheduleAtMostOneRecheck() {
        let rig = Rig([Self.speakers, Self.mic], levels: [Self.out("spk"): Self.on, Self.inp("mic"): Self.on],
                      settings: AudioSettings(mutedOutputs: ["spk"], mutedInputs: ["mic"]))
        for _ in 0..<20 { rig.hw.fireChange() }
        #expect(rig.clock.pendingCount == 1)
    }

    @Test func unmutingAnUnpluggedDeviceFinishesWhenItComesBack() {
        let rig = Rig([Self.speakers, Self.airPods], levels: [Self.out("hp"): Self.off], settings: AudioSettings(mutedOutputs: ["hp"]))
        rig.hw.unplug("hp")
        rig.clock.advance(5)
        #expect(rig.controller.setMuted(false, uid: "hp", scope: .output) == "Unmuted AirPods Pro")
        #expect(rig.saved.last?.mutedOutputs == [])
        #expect(rig.stash.pendingReleases == [Self.out("hp")])
        #expect(rig.hw.levelWrites.isEmpty)
        // macOS remembered it muted.
        rig.hw.plug(Self.airPods, output: Self.off, input: Self.on)
        #expect(rig.hw.levelWrites == [.setMuted(Self.out("hp"), false)])
        #expect(rig.hw.levels[Self.out("hp")]?.muted == false)
        #expect(rig.stash.pendingReleases.isEmpty)
        // Done once: a later change leaves it alone.
        rig.clock.advance(5)
        rig.hw.externally(Self.out("hp"), Self.off)
        #expect(rig.hw.levelWrites.count == 1)
    }

    @Test func unmutingAnUnpluggedVolumeOnlyDeviceRestoresItsVolumeWhenItComesBack() {
        let rig = Rig([Self.tv], levels: [Self.out("tv"): AudioLevel(muted: nil, volume: 0.6)], settings: AudioSettings(mutedOutputs: ["tv"]))
        #expect(rig.stash.volumes[Self.out("tv")] == 0.6)
        rig.hw.unplug("tv")
        rig.clock.advance(5)
        _ = rig.controller.setMuted(false, uid: "tv", scope: .output)
        #expect(rig.stash.volumes[Self.out("tv")] == 0.6)
        rig.hw.plug(Self.tv, output: AudioLevel(muted: nil, volume: 0))
        #expect(rig.hw.levels[Self.out("tv")]?.volume == 0.6)
        #expect(rig.stash.volumes[Self.out("tv")] == nil)
        #expect(rig.stash.pendingReleases.isEmpty)
    }

    @Test func configDroppingAnUnpluggedDeviceFinishesWhenItComesBack() {
        let rig = Rig([Self.mic], levels: [Self.inp("mic"): Self.off], settings: AudioSettings(mutedInputs: ["mic"]))
        rig.hw.unplug("mic")
        rig.controller.apply(settings: AudioSettings())
        #expect(rig.stash.pendingReleases == [Self.inp("mic")])
        rig.clock.advance(5)
        rig.hw.plug(Self.mic, input: Self.off)
        #expect(rig.hw.levels[Self.inp("mic")]?.muted == false)
        #expect(rig.stash.pendingReleases.isEmpty)
    }

    @Test func reMutingAnUnpluggedDeviceClearsItsPendingRelease() {
        let rig = Rig([Self.airPods], levels: [Self.out("hp"): Self.off, Self.inp("hp"): Self.off],
                      settings: AudioSettings(mutedOutputs: ["hp"], mutedInputs: ["hp"]))
        rig.hw.unplug("hp")
        _ = rig.controller.setMuted(false, uid: "hp", scope: .output)
        _ = rig.controller.setMuted(false, uid: "hp", scope: .input)
        #expect(rig.stash.pendingReleases == [Self.out("hp"), Self.inp("hp")])
        _ = rig.controller.setMuted(true, uid: "hp", scope: .output)
        #expect(rig.stash.pendingReleases == [Self.inp("hp")])
        rig.controller.apply(settings: AudioSettings(mutedOutputs: ["hp"], mutedInputs: ["hp"]))
        #expect(rig.stash.pendingReleases.isEmpty)
        rig.clock.advance(5)
        rig.hw.plug(Self.airPods, output: Self.off, input: Self.off)
        #expect(rig.hw.levelWrites.isEmpty)
    }

    @Test func aPersistedPendingReleaseThatIsAlsoListedIsNotUnmutedAtLaunch() {
        // The stash survives a relaunch, so a key left pending last time can be listed again by now. It must stay muted, not be given
        // back and then muted again.
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.off], settings: AudioSettings(mutedOutputs: ["spk"]),
                      prepare: { _, stash in stash.pendingReleases = [Self.out("spk")] })
        #expect(rig.hw.levelWrites.isEmpty)
        #expect(rig.stash.pendingReleases.isEmpty)
        #expect(rig.hw.levels[Self.out("spk")]?.muted == true)
    }

    // MARK: Writes a device ignores, and controls Perch cannot use

    private static let xlr = AudioDevice(uid: "xlr", name: "Wave XLR", hasOutput: false, hasInput: true, outputMute: .none, inputMute: .mute)

    @Test func aMuteTheDeviceIgnoresLeavesTheKeyOffTheList() {
        let rig = Rig([Self.xlr], levels: [Self.inp("xlr"): Self.on], settings: AudioSettings()) { hw, _ in hw.ignoring = [Self.inp("xlr")] }
        let text = rig.controller.setMuted(true, uid: "xlr", scope: .input)
        #expect(text == "Could not change Wave XLR")
        #expect(AudioController.isFailure(text))
        // It was listed for the write and taken off again once the device turned out to ignore it: the list is never left saying "muted".
        #expect(rig.saved.last == AudioSettings())
        #expect(rig.saved.contains(AudioSettings(mutedInputs: ["xlr"])))
        #expect(rig.controller.deviceRows().first?.isMutedInput == false)
        #expect(rig.controller.deviceRows().first?.inputMute == .ignored)
        #expect(rig.hw.levelWrites == [.setMuted(Self.inp("xlr"), true)])
        // Nothing tries again: the control is ignored now, so enforcement plans no write.
        rig.clock.advance(5)
        rig.hw.fireChange()
        #expect(rig.hw.levelWrites.count == 1)
    }

    @Test func aVolumeOnlyDeviceThatIgnoresTheVolumeLeavesTheKeyOffTheList() {
        let rig = Rig([Self.tv], levels: [Self.out("tv"): AudioLevel(muted: nil, volume: 0.5)], settings: AudioSettings()) { hw, _ in
            hw.ignoring = [Self.out("tv")]
        }
        #expect(AudioController.isFailure(rig.controller.setMuted(true, uid: "tv", scope: .output)))
        #expect(rig.saved.last == AudioSettings())
        #expect(rig.stash.volumes[Self.out("tv")] == nil)
    }

    @Test func aRefusedMuteOnAWorkingControlStaysListedToTryAgain() {
        let rig = Rig([Self.speakers], levels: [Self.out("spk"): Self.on], settings: AudioSettings()) { hw, _ in hw.refusing = ["spk"] }
        #expect(AudioController.isFailure(rig.controller.setMuted(true, uid: "spk", scope: .output)))
        #expect(rig.saved.last == AudioSettings(mutedOutputs: ["spk"]))
    }

    @Test func mutingADeviceWhoseControlIsIgnoredOrNeedsWaveLinkIsRefusedWithoutTouchingTheList() {
        for control in [MuteControl.ignored, .needsWaveLink] {
            let d = AudioDevice(uid: "m", name: "Mic", hasOutput: false, hasInput: true, outputMute: .none, inputMute: control)
            let rig = Rig([d], levels: [Self.inp("m"): Self.on], settings: AudioSettings())
            let text = rig.controller.setMuted(true, uid: "m", scope: .input)
            #expect(text == "Could not change Mic")
            #expect(rig.saved.isEmpty)
            #expect(rig.hw.levelWrites.isEmpty)
        }
    }

    @Test func unmutingAListedDeviceWhoseControlIsIgnoredOrNeedsWaveLinkStillClearsTheList() {
        for control in [MuteControl.ignored, .needsWaveLink] {
            let d = AudioDevice(uid: "m", name: "Mic", hasOutput: false, hasInput: true, outputMute: .none, inputMute: control)
            let rig = Rig([d], levels: [Self.inp("m"): Self.on], settings: AudioSettings(mutedInputs: ["m"]))
            let text = rig.controller.setMuted(false, uid: "m", scope: .input)
            #expect(text == "Unmuted Mic")
            #expect(rig.saved.last == AudioSettings())
            #expect(rig.hw.levelWrites.isEmpty)
        }
    }

    @Test func aListedDeviceThatNeedsWaveLinkIsLeftAloneByEnforcement() {
        let d = AudioDevice(uid: "m", name: "Mic", hasOutput: false, hasInput: true, outputMute: .none, inputMute: .needsWaveLink)
        let rig = Rig([d], levels: [Self.inp("m"): Self.on], settings: AudioSettings(mutedInputs: ["m"]))
        rig.clock.advance(5)
        rig.hw.fireChange()
        #expect(rig.hw.levelWrites.isEmpty)
        #expect(rig.saved.isEmpty)
    }
}
