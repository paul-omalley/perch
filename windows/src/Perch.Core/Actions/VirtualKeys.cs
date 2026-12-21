namespace Perch.Core.Actions;

/// <summary>Windows virtual-key codes and the chord text parser ("ctrl+win+right").</summary>
public static class VirtualKeys
{
    public const ushort LControl = 0xA2, LShift = 0xA0, LMenu = 0xA4, LWin = 0x5B;
    public const ushort CapsLock = 0x14, Escape = 0x1B;
    public const ushort MediaNext = 0xB0, MediaPrev = 0xB1, MediaStop = 0xB2, MediaPlayPause = 0xB3;
    public const ushort VolumeMute = 0xAD, VolumeDown = 0xAE, VolumeUp = 0xAF;

    private static readonly Dictionary<string, ushort> names = BuildNames();

    private static Dictionary<string, ushort> BuildNames()
    {
        var d = new Dictionary<string, ushort>(StringComparer.OrdinalIgnoreCase)
        {
            ["ctrl"] = LControl, ["control"] = LControl, ["shift"] = LShift, ["alt"] = LMenu, ["win"] = LWin, ["windows"] = LWin,
            ["backspace"] = 0x08, ["tab"] = 0x09, ["enter"] = 0x0D, ["return"] = 0x0D, ["esc"] = 0x1B, ["escape"] = 0x1B,
            ["space"] = 0x20, ["pageup"] = 0x21, ["pagedown"] = 0x22, ["end"] = 0x23, ["home"] = 0x24,
            ["left"] = 0x25, ["up"] = 0x26, ["right"] = 0x27, ["down"] = 0x28,
            ["printscreen"] = 0x2C, ["prtsc"] = 0x2C, ["insert"] = 0x2D, ["delete"] = 0x2E, ["del"] = 0x2E,
            ["plus"] = 0xBB, ["="] = 0xBB, ["comma"] = 0xBC, [","] = 0xBC, ["minus"] = 0xBD, ["-"] = 0xBD,
            ["period"] = 0xBE, ["."] = 0xBE, ["slash"] = 0xBF, ["/"] = 0xBF, ["grave"] = 0xC0, ["`"] = 0xC0,
            ["semicolon"] = 0xBA, ["quote"] = 0xDE, ["lbracket"] = 0xDB, ["rbracket"] = 0xDD, ["backslash"] = 0xDC,
            ["volumeup"] = VolumeUp, ["volumedown"] = VolumeDown, ["mute"] = VolumeMute,
            ["playpause"] = MediaPlayPause, ["nexttrack"] = MediaNext, ["prevtrack"] = MediaPrev,
        };
        for (var c = 'a'; c <= 'z'; c++) d[c.ToString()] = (ushort)char.ToUpperInvariant(c);
        for (var n = 0; n <= 9; n++) d[n.ToString()] = (ushort)('0' + n);
        for (var f = 1; f <= 24; f++) d["f" + f] = (ushort)(0x70 + f - 1);
        for (var n = 0; n <= 9; n++) d["num" + n] = (ushort)(0x60 + n);
        return d;
    }

    public static bool IsExtended(ushort vk) => vk is 0x21 or 0x22 or 0x23 or 0x24 or 0x25 or 0x26 or 0x27 or 0x28
        or 0x2C or 0x2D or 0x2E or 0x5B or 0x5C or 0xA3 or 0xA5 or 0x6F;

    public static bool IsModifier(ushort vk) => vk is LControl or LShift or LMenu or LWin or 0x11 or 0x10 or 0x12 or 0xA1 or 0xA3 or 0xA5 or 0x5C;

    /// <summary>Parse "ctrl+shift+t" into virtual keys, modifiers first. Returns null if any part is unknown.</summary>
    public static ushort[]? ParseChord(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var parts = text.Split('+', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        // "ctrl++" and "ctrl+plus" both mean Ctrl and the plus key.
        if (text.TrimEnd().EndsWith("++", StringComparison.Ordinal)) parts = parts.Append("plus").ToArray();
        if (parts.Length == 0) return null;
        var keys = new List<ushort>();
        foreach (var p in parts)
        {
            if (!names.TryGetValue(p, out var vk)) return null;
            keys.Add(vk);
        }
        // Modifiers go first so the chord presses in a natural order.
        return keys.OrderBy(k => IsModifier(k) ? 0 : 1).ToArray();
    }

    public static string? NameOf(ushort vk) => names.FirstOrDefault(kv => kv.Value == vk && kv.Key.Length > 1).Key;

    // The name written for each key by <see cref="NameFor"/>: the first name in the table that is not an alias.
    private static readonly Dictionary<ushort, string> preferred = BuildPreferred();

    private static Dictionary<ushort, string> BuildPreferred()
    {
        var d = new Dictionary<ushort, string>();
        foreach (var (name, vk) in names)
        {
            // "control", "windows", "return", "escape", "del", "prtsc" are aliases for the shorter or more usual name already in the table.
            if (name is "control" or "windows" or "return" or "escape" or "del" or "prtsc" or "=" or "-" or "," or "." or "/" or "`") continue;
            if (!d.ContainsKey(vk)) d[vk] = name;
        }
        return d;
    }

    /// <summary>
    /// The text <see cref="ParseChord"/> reads back for one key: "t", "f5", "pageup", "ctrl". Null for a key the parser has no name for. The left
    /// and right modifier keys read the same.
    /// </summary>
    public static string? NameFor(ushort vk)
    {
        vk = vk switch { 0x11 or 0xA3 => LControl, 0x10 or 0xA1 => LShift, 0x12 or 0xA5 => LMenu, 0x5C => LWin, _ => vk };
        return preferred.GetValueOrDefault(vk);
    }
}
