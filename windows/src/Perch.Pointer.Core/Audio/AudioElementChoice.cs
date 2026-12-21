namespace Perch.Pointer.Core.Audio;

/// <summary>Where a mute or volume property is read or written: the main element, channels 1 and 2, or nowhere.</summary>
public enum AudioElementChoice { Main, Channels, None }

public static class AudioElementChoiceRules
{
    public static AudioElementChoice Write(bool mainSettable, IReadOnlyList<bool> channelSettable)
    {
        if (mainSettable) return AudioElementChoice.Main;
        return channelSettable.Count > 0 && channelSettable.All(s => s) ? AudioElementChoice.Channels : AudioElementChoice.None;
    }

    public static AudioElementChoice Read(bool mainSettable, bool mainReadable, IReadOnlyList<bool> channelSettable)
    {
        var written = Write(mainSettable, channelSettable);
        if (written != AudioElementChoice.None) return written;
        if (mainReadable) return AudioElementChoice.Main;
        return channelSettable.Count == 0 ? AudioElementChoice.None : AudioElementChoice.Channels;
    }
}
