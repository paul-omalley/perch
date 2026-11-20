import Testing
@testable import RemapperCore

/// The verdict on a write, from the level read back. Nothing here touches a device.
struct AudioWriteCheckTests {
    @Test func aMuteReadBackAsWrittenStuck() {
        #expect(AudioWriteCheck.muteStuck(wanted: true, read: true))
        #expect(AudioWriteCheck.muteStuck(wanted: false, read: false))
    }

    @Test func aMuteReadBackDifferentDidNotStick() {
        #expect(!AudioWriteCheck.muteStuck(wanted: true, read: false))
        #expect(!AudioWriteCheck.muteStuck(wanted: false, read: true))
    }

    @Test func aMuteThatCannotBeReadIsTrusted() {
        #expect(AudioWriteCheck.muteStuck(wanted: true, read: nil))
        #expect(AudioWriteCheck.muteStuck(wanted: false, read: nil))
    }

    @Test func aVolumeReadBackAsWrittenStuck() {
        #expect(AudioWriteCheck.volumeStuck(wanted: 0, read: 0))
        #expect(AudioWriteCheck.volumeStuck(wanted: 0.5, read: 0.5))
    }

    @Test func aVolumeWithinTheToleranceStuck() {
        #expect(AudioWriteCheck.volumeStuck(wanted: 0.5, read: 0.51))
        #expect(AudioWriteCheck.volumeStuck(wanted: 0.5, read: 0.49))
        // Exactly one tolerance away, from either side, still counts (a Float cannot hold 0.02 exactly).
        #expect(AudioWriteCheck.volumeStuck(wanted: 0.5, read: 0.52))
        #expect(AudioWriteCheck.volumeStuck(wanted: 0.5, read: 0.48))
        #expect(AudioWriteCheck.volumeStuck(wanted: 0, read: 0.02))
    }

    @Test func aVolumeBeyondTheToleranceDidNotStick() {
        #expect(!AudioWriteCheck.volumeStuck(wanted: 0.5, read: 0.53))
        #expect(!AudioWriteCheck.volumeStuck(wanted: 0.5, read: 0.47))
        #expect(!AudioWriteCheck.volumeStuck(wanted: 0, read: 0.5))
        #expect(!AudioWriteCheck.volumeStuck(wanted: 1, read: 0))
    }

    @Test func aCoarseStepDeviceThatMovedTowardTheTargetIsNotIgnoring() {
        // 16 steps: 0.39 restored from 0 lands on 0.375 or so, more than the tolerance from 0.45 but clearly moved.
        #expect(AudioWriteCheck.volumeStuck(wanted: 0.45, read: 0.375, before: 0))
    }

    @Test func aLevelThatDidNotMoveAndIsOffTargetIsIgnoring() {
        #expect(!AudioWriteCheck.volumeStuck(wanted: 0, read: 0.390625, before: 0.390625))
    }

    @Test func aVolumeThatCannotBeReadIsTrusted() {
        #expect(AudioWriteCheck.volumeStuck(wanted: 0, read: nil))
    }

    @Test func onlyAWorkingControlCanSilence() {
        #expect(MuteControl.mute.canSilence)
        #expect(MuteControl.volumeOnly.canSilence)
        for c in [MuteControl.none, .ignored, .needsWaveLink] { #expect(!c.canSilence) }
    }

    @Test func everyControlThatCannotSilenceSaysWhy() {
        #expect(MuteControl.none.unavailableReason == "This device has no mute control")
        #expect(MuteControl.ignored.unavailableReason == "macOS can't mute this device: it ignores the change")
        #expect(MuteControl.needsWaveLink.unavailableReason == "Open Wave Link to mute this device")
        #expect(MuteControl.mute.unavailableReason == nil)
        #expect(MuteControl.volumeOnly.unavailableReason == nil)
    }
}
