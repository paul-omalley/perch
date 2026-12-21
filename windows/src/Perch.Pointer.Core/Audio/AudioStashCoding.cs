namespace Perch.Pointer.Core.Audio;

/// <summary>Encodes and decodes an <see cref="AudioKey"/> as "uid|output" or "uid|input".</summary>
public static class AudioStashCoding
{
    public static string Encode(AudioKey key) => $"{key.Uid}|{key.Scope.RawValue()}";

    public static AudioKey? Decode(string text)
    {
        if (string.IsNullOrEmpty(text)) return null;
        var bar = text.LastIndexOf('|');
        if (bar <= 0) return null;
        var uid = text[..bar];
        var scope = MuteControlExtensions.ParseScope(text[(bar + 1)..]);
        return scope is { } s ? new AudioKey(uid, s) : null;
    }
}
