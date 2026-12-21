namespace Perch.Pointer.Core.Audio;

/// <summary>The two halves of a device. A headset has both an output and an input, and each has its own mute.</summary>
public enum AudioScope { Output, Input }

/// <summary>
/// How a device can be silenced in one scope: a real mute switch, a volume control only (set it to 0), or neither.
/// <see cref="Ignored"/> is a control the system advertises but the device does not obey (a write is accepted and the level never moves),
/// found by reading a write back. <see cref="NeedsWaveLink"/> is a Wave device whose real mute lives in Wave Link's own API, which is not reachable right now.
/// </summary>
public enum MuteControl
{
    Mute,
    VolumeOnly,
    None,
    Ignored,
    NeedsWaveLink,
}

public static class MuteControlExtensions
{
    /// <summary>Whether Perch can silence this scope now: only a real mute switch or a volume control that works.</summary>
    public static bool CanSilence(this MuteControl control) => control is MuteControl.Mute or MuteControl.VolumeOnly;

    /// <summary>Why Perch cannot silence this scope, in the words the Audio page shows; null when it can.</summary>
    public static string? UnavailableReason(this MuteControl control) => control switch
    {
        MuteControl.None => "This device has no mute control",
        MuteControl.Ignored => "Windows can't mute this device: it ignores the change",
        MuteControl.NeedsWaveLink => "Open Wave Link to mute this device",
        _ => null,
    };

    public static string RawValue(this AudioScope scope) => scope == AudioScope.Output ? "output" : "input";

    public static AudioScope? ParseScope(string raw) => raw switch
    {
        "output" => AudioScope.Output,
        "input" => AudioScope.Input,
        _ => null,
    };

    /// <summary>
    /// How a scope can be silenced, given where its mute and volume can be written and how many channels the scope has.
    /// Per-channel controls cover only channels 1 and 2, so on a device with more than two channels they would leave the rest playing.
    /// An unknown channel count (0) is treated as stereo.
    /// </summary>
    public static MuteControl Resolve(AudioElementChoice mute, AudioElementChoice volume, int channelCount)
    {
        bool Covers(AudioElementChoice choice) => choice switch
        {
            AudioElementChoice.Main => true,
            AudioElementChoice.Channels => channelCount <= 2,
            _ => false,
        };
        if (Covers(mute)) return MuteControl.Mute;
        if (Covers(volume)) return MuteControl.VolumeOnly;
        return MuteControl.None;
    }
}

/// <summary>One audio device as Perch sees it. Named by its stable endpoint ID (Windows MMDevice ID or macOS CoreAudio UID).</summary>
public sealed record AudioDevice(
    string Uid,
    string Name,
    bool HasOutput,
    bool HasInput,
    MuteControl OutputMute,
    MuteControl InputMute,
    string? UsbSerial = null)
{
    public string Id => Uid;

    public MuteControl MuteControlFor(AudioScope scope) => scope == AudioScope.Output ? OutputMute : InputMute;

    public bool Has(AudioScope scope) => scope == AudioScope.Output ? HasOutput : HasInput;
}

/// <summary>One half of one device: the unit that is muted, listed and written.</summary>
public readonly record struct AudioKey(string Uid, AudioScope Scope);

/// <summary>What the system reports for a key right now. Null means the device did not say.</summary>
public readonly record struct AudioLevel(bool? Muted, float? Volume);
