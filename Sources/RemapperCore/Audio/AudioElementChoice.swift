import Foundation

// Which element of a device a mute or volume read and write goes to, and what a device can honestly be called when only some of its
// channels have a control. The CoreAudio layer asks the system the questions (does the main element have it, can it be set, which of
// channels 1 and 2 have it); the decisions are here so they are tested without a device.

/// Where a mute or volume property is read or written: the main element, channels 1 and 2 (those that have it), or nowhere.
public enum AudioElementChoice: Sendable, Equatable {
    case main, channels, none

    /// Where a write goes: the main element when it can be set; else the channels that have the property, when there is at least one
    /// and every one of them can be set. `channelSettable` has one entry per channel that has the property.
    public static func write(mainSettable: Bool, channelSettable: [Bool]) -> AudioElementChoice {
        if mainSettable { return .main }
        return !channelSettable.isEmpty && channelSettable.allSatisfy { $0 } ? .channels : .none
    }

    /// Where a read comes from. It follows the elements that are written, so what Perch sets is what it reads back: with the main element
    /// present but not settable and the channels settable, a read of the main element would never see the write. Only when nothing can be
    /// written does a read fall back to whatever is readable (the main element when it has the property, else the channels that have it).
    public static func read(mainSettable: Bool, mainReadable: Bool, channelSettable: [Bool]) -> AudioElementChoice {
        let written = write(mainSettable: mainSettable, channelSettable: channelSettable)
        if written != .none { return written }
        if mainReadable { return .main }
        return channelSettable.isEmpty ? .none : .channels
    }
}

extension MuteControl {
    /// How a scope can be silenced, given where its mute and volume can be written and how many channels the scope has.
    /// Per-channel controls cover only channels 1 and 2, so on a device with more than two channels they would leave the rest playing while
    /// the level read as muted. Such a control is not offered: only a main-element control (which silences every channel) counts there.
    /// An unknown channel count (0) is treated as stereo.
    public static func resolve(mute: AudioElementChoice, volume: AudioElementChoice, channelCount: Int) -> MuteControl {
        func covers(_ choice: AudioElementChoice) -> Bool {
            switch choice {
            case .main: true
            case .channels: channelCount <= 2
            case .none: false
            }
        }
        if covers(mute) { return .mute }
        if covers(volume) { return .volumeOnly }
        return .none
    }
}
