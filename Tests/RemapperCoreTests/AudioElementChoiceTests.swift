import Testing
@testable import RemapperCore

/// Which element of a device a mute or volume read and write goes to, and what a multichannel device can honestly be called.
/// The CoreAudio layer asks these questions; the answers are decided here so they can be tested without a device.
struct AudioElementChoiceTests {
    @Test func aSettableMainElementIsWrittenAndRead() {
        #expect(AudioElementChoice.write(mainSettable: true, channelSettable: [true, true]) == .main)
        #expect(AudioElementChoice.read(mainSettable: true, mainReadable: true, channelSettable: [true, true]) == .main)
    }

    @Test func channelsAreWrittenOnlyWhenEveryOneCanBeSet() {
        #expect(AudioElementChoice.write(mainSettable: false, channelSettable: [true, true]) == .channels)
        #expect(AudioElementChoice.write(mainSettable: false, channelSettable: [true]) == .channels)
        #expect(AudioElementChoice.write(mainSettable: false, channelSettable: [true, false]) == .none)
        #expect(AudioElementChoice.write(mainSettable: false, channelSettable: []) == .none)
    }

    /// The defect: the main element has the property but cannot be set, the channels can. Writes go to the channels, so reads must too,
    /// or Perch writes the channels and keeps reading a main element that never changes.
    @Test func aReadFollowsTheElementsThatAreWrittenWhenTheMainElementCannotBeSet() {
        #expect(AudioElementChoice.write(mainSettable: false, channelSettable: [true, true]) == .channels)
        #expect(AudioElementChoice.read(mainSettable: false, mainReadable: true, channelSettable: [true, true]) == .channels)
    }

    @Test func aReadFallsBackToWhatIsReadableWhenNothingCanBeSet() {
        #expect(AudioElementChoice.read(mainSettable: false, mainReadable: true, channelSettable: []) == .main)
        #expect(AudioElementChoice.read(mainSettable: false, mainReadable: true, channelSettable: [false, false]) == .main)
        #expect(AudioElementChoice.read(mainSettable: false, mainReadable: false, channelSettable: [false, false]) == .channels)
        #expect(AudioElementChoice.read(mainSettable: false, mainReadable: false, channelSettable: [true, false]) == .channels)
        #expect(AudioElementChoice.read(mainSettable: false, mainReadable: false, channelSettable: []) == .none)
    }

    @Test func aStereoDeviceWithPerChannelMuteIsStillMuteCapable() {
        #expect(MuteControl.resolve(mute: .channels, volume: .channels, channelCount: 2) == .mute)
        #expect(MuteControl.resolve(mute: .channels, volume: .none, channelCount: 1) == .mute)
        #expect(MuteControl.resolve(mute: .none, volume: .channels, channelCount: 2) == .volumeOnly)
    }

    /// Only channels 1 and 2 are written, so on a 5.1 or 7.1 device the rest would keep playing while the level read as muted.
    @Test func aMultichannelDeviceWithOnlyPerChannelControlsHasNoMuteControl() {
        #expect(MuteControl.resolve(mute: .channels, volume: .channels, channelCount: 6) == .none)
        #expect(MuteControl.resolve(mute: .channels, volume: .none, channelCount: 8) == .none)
        #expect(MuteControl.resolve(mute: .none, volume: .channels, channelCount: 3) == .none)
    }

    @Test func aMainElementControlSilencesEveryChannel() {
        #expect(MuteControl.resolve(mute: .main, volume: .none, channelCount: 8) == .mute)
        #expect(MuteControl.resolve(mute: .none, volume: .main, channelCount: 6) == .volumeOnly)
        // A per-channel mute on a wide device does not hide a main-element volume that can silence it all.
        #expect(MuteControl.resolve(mute: .channels, volume: .main, channelCount: 6) == .volumeOnly)
    }

    @Test func noControlsMeansNone() {
        #expect(MuteControl.resolve(mute: .none, volume: .none, channelCount: 2) == .none)
    }

    @Test func anUnknownChannelCountIsTreatedAsStereo() {
        #expect(MuteControl.resolve(mute: .channels, volume: .none, channelCount: 0) == .mute)
    }
}
