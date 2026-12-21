namespace Perch.Pointer.Core.Audio;

/// <summary>Whether a mute or volume write took effect, judged from reading the level back.</summary>
public static class AudioWriteCheck
{
    public const float VolumeTolerance = 0.02f;

    public static bool MuteStuck(bool wanted, bool? read) => read is null || read.Value == wanted;

    public static bool VolumeStuck(float wanted, float? read, float? before = null)
    {
        if (read is null) return true;
        if (MathF.Abs(read.Value - wanted) <= VolumeTolerance + 1e-5f) return true;
        if (before is { } b && MathF.Abs(read.Value - b) > 1e-4f) return true;
        return false;
    }
}
