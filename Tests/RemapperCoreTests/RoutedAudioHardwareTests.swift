import Foundation
import Testing
@testable import RemapperCore

/// Wave devices' input mute goes to a fake Wave Link; everything else goes to the fake system. Nothing here touches a real device.
struct RoutedAudioHardwareTests {
    private static let xlrUID = WaveLinkTests.xlrUID
    private static let waveUID = WaveLinkTests.secondUID
    private static let xlr = AudioDevice(uid: xlrUID, name: "Elgato Wave XLR MK.2", hasOutput: false, hasInput: true, outputMute: .none, inputMute: .mute)
    private static let wave3 = AudioDevice(uid: waveUID, name: "Elgato Wave:3", hasOutput: true, hasInput: true, outputMute: .mute, inputMute: .mute)
    private static let insta = AudioDevice(uid: "AppleUSBAudioEngine:Insta360:Insta360 Link:20231115:1", name: "Insta360 Link Microphone",
                                           hasOutput: false, hasInput: true, outputMute: .none, inputMute: .mute)
    private static let speakers = AudioDevice(uid: "spk", name: "MacBook Pro Speakers", hasOutput: true, hasInput: false, outputMute: .mute, inputMute: .none)

    private static func inp(_ uid: String) -> AudioKey { AudioKey(uid: uid, scope: .input) }
    private static func out(_ uid: String) -> AudioKey { AudioKey(uid: uid, scope: .output) }

    private static let xlrInput = WaveLinkInput(deviceID: WaveLinkTests.xlrID, inputID: "xlr1", isWaveDevice: true, isMuted: false)
    private static let waveInput = WaveLinkInput(deviceID: WaveLinkTests.secondID, inputID: "mic1", isWaveDevice: true, isMuted: true)
    private static let instaMirror = WaveLinkInput(deviceID: insta.uid, inputID: "generic", isWaveDevice: false, isMuted: true)

    private struct Rig {
        let base: FakeAudioHardware
        let link = FakeWaveLink()
        let routed: RoutedAudioHardware
        init(_ devices: [AudioDevice], reachable: Bool, inputs: [WaveLinkInput] = [xlrInput, waveInput, instaMirror]) {
            base = FakeAudioHardware(devices)
            link.reachable = reachable
            link.snapshot = inputs
            routed = RoutedAudioHardware(base: base, waveLink: link)
        }
    }

    @Test func aReachableMatchedWaveInputIsAMuteReadFromWaveLink() {
        let rig = Rig([Self.xlr], reachable: true)
        rig.base.levels[Self.inp(Self.xlrUID)] = AudioLevel(muted: true, volume: 0.9)    // the driver's value, which the device ignores
        #expect(rig.routed.devices()[0].inputMute == .mute)
        #expect(rig.routed.level(Self.inp(Self.xlrUID)) == AudioLevel(muted: false, volume: nil))
    }

    @Test func aMuteGoesToWaveLinkAndNeverToTheSystem() {
        let rig = Rig([Self.xlr], reachable: true)
        #expect(rig.routed.setMuted(true, key: Self.inp(Self.xlrUID)))
        #expect(rig.link.writes == [FakeWaveLink.Write(muted: true, deviceID: WaveLinkTests.xlrID, inputID: "xlr1")])
        #expect(rig.base.writes.isEmpty)
        #expect(rig.routed.level(Self.inp(Self.xlrUID)).muted == true)
    }

    @Test func aVolumeWriteToARoutedKeyIsRefusedAndWritesNothing() {
        let rig = Rig([Self.xlr], reachable: true)
        #expect(!rig.routed.setVolume(0, key: Self.inp(Self.xlrUID)))
        #expect(rig.base.writes.isEmpty && rig.link.writes.isEmpty)
    }

    @Test func aRefusedWaveLinkWriteIsReportedAsRefused() {
        let rig = Rig([Self.xlr], reachable: true)
        rig.link.refusingWrites = true
        #expect(!rig.routed.setMuted(true, key: Self.inp(Self.xlrUID)))
        #expect(rig.base.writes.isEmpty)
    }

    @Test func theOutputScopeAndEveryOtherDevicePassStraightThrough() {
        let rig = Rig([Self.wave3, Self.insta, Self.speakers], reachable: true)
        rig.base.levels[Self.out(Self.waveUID)] = AudioLevel(muted: false, volume: 0.5)
        rig.base.levels[Self.inp(Self.insta.uid)] = AudioLevel(muted: false, volume: 0.5)
        rig.base.levels[Self.out("spk")] = AudioLevel(muted: false, volume: 0.5)
        let devices = rig.routed.devices()
        #expect(devices[0].outputMute == .mute && devices[0].inputMute == .mute)
        #expect(devices[1] == Self.insta && devices[2] == Self.speakers)
        // The Wave:3's output, a mirrored non-Wave input and speakers all write to the system and read from it.
        #expect(rig.routed.setMuted(true, key: Self.out(Self.waveUID)))
        #expect(rig.routed.setMuted(true, key: Self.inp(Self.insta.uid)))
        #expect(rig.routed.setVolume(0, key: Self.out("spk")))
        #expect(rig.base.writes == [.setMuted(Self.out(Self.waveUID), true), .setMuted(Self.inp(Self.insta.uid), true), .setVolume(Self.out("spk"), 0)])
        #expect(rig.link.writes.isEmpty)
        // The mirrored mic reads the macOS level (false before the write), not Wave Link's mirror (true).
        #expect(rig.routed.level(Self.inp(Self.insta.uid)).muted == true)
        rig.base.levels[Self.inp(Self.insta.uid)] = AudioLevel(muted: false, volume: 0.5)
        #expect(rig.routed.level(Self.inp(Self.insta.uid)).muted == false)
    }

    @Test func aWaveDeviceWhileWaveLinkIsAwayNeedsWaveLinkAndTheSystemIsNeverWritten() {
        let rig = Rig([Self.xlr, Self.speakers], reachable: false)
        let devices = rig.routed.devices()
        #expect(devices[0].inputMute == .needsWaveLink)
        #expect(devices[1] == Self.speakers)
        #expect(!rig.routed.setMuted(true, key: Self.inp(Self.xlrUID)))
        #expect(!rig.routed.setVolume(0, key: Self.inp(Self.xlrUID)))
        #expect(rig.base.writes.isEmpty && rig.link.writes.isEmpty)
    }

    @Test func aNonWaveDeviceIsUnchangedWhileWaveLinkIsAway() {
        let rig = Rig([Self.insta], reachable: false)
        #expect(rig.routed.devices() == [Self.insta])
        #expect(rig.routed.setMuted(true, key: Self.inp(Self.insta.uid)))
        #expect(rig.base.writes == [.setMuted(Self.inp(Self.insta.uid), true)])
    }

    @Test func theMuteFlipsWithWaveLinkComingAndGoing() {
        let rig = Rig([Self.xlr], reachable: false)
        #expect(rig.routed.devices()[0].inputMute == .needsWaveLink)
        rig.link.setReachable(true)
        #expect(rig.routed.devices()[0].inputMute == .mute)
        rig.link.setReachable(false)
        #expect(rig.routed.devices()[0].inputMute == .needsWaveLink)
    }

    @Test func severalWaveDevicesAreRoutedToTheirOwnInputs() {
        let rig = Rig([Self.xlr, Self.wave3], reachable: true)
        #expect(rig.routed.setMuted(true, key: Self.inp(Self.waveUID)))
        #expect(rig.routed.setMuted(true, key: Self.inp(Self.xlrUID)))
        #expect(rig.link.writes == [FakeWaveLink.Write(muted: true, deviceID: WaveLinkTests.secondID, inputID: "mic1"),
                                    FakeWaveLink.Write(muted: true, deviceID: WaveLinkTests.xlrID, inputID: "xlr1")])
        // The Wave:3's output is still the system's.
        #expect(rig.routed.devices()[1].outputMute == .mute)
    }

    @Test func aWaveDeviceWaveLinkDoesNotListFallsBackToTheSystem() {
        // Wave Link is up but this device is not in its list (not set up there): the system's control is all there is, and the readback
        // in the CoreAudio layer finds out whether the device obeys it.
        let rig = Rig([Self.xlr], reachable: true, inputs: [Self.waveInput])
        #expect(rig.routed.devices()[0].inputMute == .mute)
        rig.base.levels[Self.inp(Self.xlrUID)] = AudioLevel(muted: false, volume: 0.5)
        #expect(rig.routed.setMuted(true, key: Self.inp(Self.xlrUID)))
        #expect(rig.base.writes == [.setMuted(Self.inp(Self.xlrUID), true)])
        #expect(rig.link.writes.isEmpty)
    }

    @Test func defaultsPassThrough() {
        let rig = Rig([Self.xlr, Self.speakers], reachable: true)
        rig.base.defaults = [.input: Self.xlrUID, .output: "spk"]
        #expect(rig.routed.defaultUID(.input) == Self.xlrUID)
        #expect(rig.routed.setDefault(uid: "spk", scope: .output))
        #expect(rig.base.writes == [.setDefault("spk", .output)])
    }

    @Test func wantsConnectionIsTrueExactlyWhileAWaveDeviceIsConnected() {
        let rig = Rig([Self.speakers], reachable: false)
        #expect(!rig.link.wantsConnection)
        rig.base.plug(Self.xlr)
        #expect(rig.link.wantsConnection)
        rig.base.plug(Self.wave3)
        rig.base.unplug(Self.xlrUID)
        #expect(rig.link.wantsConnection)
        rig.base.unplug(Self.waveUID)
        #expect(!rig.link.wantsConnection)
        // A mirrored non-Wave device never asks for a connection.
        rig.base.plug(Self.insta)
        #expect(!rig.link.wantsConnection)
    }

    @Test func wantsConnectionIsSetAtStartWhenAWaveDeviceIsAlreadyThere() {
        let rig = Rig([Self.xlr], reachable: false)
        #expect(rig.link.wantsConnection)
    }

    @Test func aChangeFromEitherSideReachesTheListener() {
        let rig = Rig([Self.xlr], reachable: true)
        var count = 0
        rig.routed.onChange = { count += 1 }
        rig.base.fireChange()
        #expect(count == 1)
        rig.link.externally(deviceID: WaveLinkTests.xlrID, inputID: "xlr1", muted: true)
        #expect(count == 2)
        rig.link.setReachable(false)
        #expect(count == 3)
    }

    // MARK: Through the controller

    /// The real controller on the routed hardware: the end-to-end behaviour the plan's review points ask for.
    private final class ControllerRig {
        let rig: Rig
        let stash = InMemoryAudioStash()
        let clock = TestClock()
        var saved: [AudioSettings] = []
        private(set) var controller: AudioController!

        init(_ rig: Rig, settings: AudioSettings) {
            self.rig = rig
            let clock = clock
            controller = AudioController(hardware: rig.routed, stash: stash, settings: settings, now: { clock.date }, after: { clock.after($0, $1) },
                                         settingsChanged: { [unowned self] in self.saved.append($0) })
        }
    }

    @Test func theControllerMutesTheXlrThroughWaveLinkAndListsIt() {
        let c = ControllerRig(Rig([Self.xlr], reachable: true), settings: AudioSettings())
        let text = c.controller.setMuted(true, uid: Self.xlrUID, scope: .input)
        #expect(text == "Muted Elgato Wave XLR MK.2")
        #expect(c.saved.last == AudioSettings(mutedInputs: [Self.xlrUID]))
        #expect(c.rig.link.snapshot[0].isMuted)
        #expect(c.rig.base.writes.isEmpty)
    }

    @Test func theControllerRefusesToMuteTheXlrWhileWaveLinkIsAway() {
        let c = ControllerRig(Rig([Self.xlr], reachable: false), settings: AudioSettings())
        let text = c.controller.setMuted(true, uid: Self.xlrUID, scope: .input)
        #expect(AudioController.isFailure(text))
        #expect(c.saved.isEmpty)
        #expect(c.rig.base.writes.isEmpty && c.rig.link.writes.isEmpty)
    }

    @Test func aListedXlrIsMutedAgainWhenWaveLinkReturnsAndWhenSomeoneUnmutesIt() {
        let c = ControllerRig(Rig([Self.xlr], reachable: false), settings: AudioSettings(mutedInputs: [Self.xlrUID]))
        #expect(c.rig.link.writes.isEmpty && c.rig.base.writes.isEmpty)
        c.clock.advance(5)
        c.rig.link.setReachable(true)
        #expect(c.rig.link.writes == [FakeWaveLink.Write(muted: true, deviceID: WaveLinkTests.xlrID, inputID: "xlr1")])
        c.clock.advance(5)
        // Someone unmutes it in Wave Link: Perch mutes it again.
        c.rig.link.externally(deviceID: WaveLinkTests.xlrID, inputID: "xlr1", muted: false)
        #expect(c.rig.link.snapshot[0].isMuted)
        // Wave Link quits and comes back with the mute lost: it is applied again.
        c.clock.advance(5)
        c.rig.link.setReachable(false)
        c.rig.link.snapshot[0].isMuted = false
        c.clock.advance(5)
        c.rig.link.setReachable(true)
        #expect(c.rig.link.snapshot[0].isMuted)
        #expect(c.rig.base.writes.isEmpty)
    }

    @Test func aMirroredMicStaysOnTheSystemThroughTheController() {
        let rig = Rig([Self.insta], reachable: true)
        rig.base.levels[Self.inp(Self.insta.uid)] = AudioLevel(muted: false, volume: 0.5)
        let c = ControllerRig(rig, settings: AudioSettings())
        #expect(!AudioController.isFailure(c.controller.setMuted(true, uid: Self.insta.uid, scope: .input)))
        #expect(rig.base.writes == [.setMuted(Self.inp(Self.insta.uid), true)])
        #expect(rig.link.writes.isEmpty)
    }
}
