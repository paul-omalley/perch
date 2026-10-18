using Perch.Core.Input;

namespace Perch.Macros.Core;

/// <summary>How to press a key by HID usage with SendInput: a scan code (with the extended flag), or a virtual key for the one key that has none.</summary>
public readonly record struct ScanKey(int Scan, bool Extended, int VirtualKey)
{
    /// <summary>True if the key is sent by virtual key (Pause: Windows reports it as an E1 sequence that SendInput cannot make).</summary>
    public bool UsesVirtualKey => VirtualKey != 0;
}

/// <summary>
/// The reverse of <see cref="ScanCodeMap"/>: from a USB HID keyboard usage (0x04 is A) to the scan code Windows would have reported for it, so
/// a recorded key can be played back with <c>KEYEVENTF_SCANCODE</c>. It is built by asking the forward table about every scan code, so
/// the two can never disagree.
/// </summary>
public static class UsageKeys
{
    public const int PauseUsage = 0x48, VkPause = 0x13;

    private static readonly Dictionary<int, ScanKey> reverse = Build();

    private static Dictionary<int, ScanKey> Build()
    {
        var d = new Dictionary<int, ScanKey>();
        foreach (var extended in new[] { false, true })
            for (var scan = 0; scan <= 0xFF; scan++)
                if (ScanCodeMap.Usage(scan, extended) is { } usage && !d.ContainsKey(usage))
                    d[usage] = new ScanKey(scan, extended, 0);
        // Pause has no scan code of its own; the forward table recognises it by its virtual key.
        if (ScanCodeMap.Usage(0, false, VkPause) is { } pause) d[pause] = new ScanKey(0, false, VkPause);
        return d;
    }

    /// <summary>How to press the key, or null if this build cannot play that usage (media keys, vendor keys and so on).</summary>
    public static ScanKey? Resolve(int usage) => reverse.TryGetValue(usage, out var k) ? k : null;

    public static bool IsSupported(int usage) => reverse.ContainsKey(usage);

    /// <summary>Every usage this build can play, in order.</summary>
    public static IReadOnlyList<int> SupportedUsages => reverse.Keys.OrderBy(u => u).ToList();

    /// <summary>True for a value in the keyboard usage range (0x04 to 0xE7), whether or not Windows can play it.</summary>
    public static bool IsKeyboardUsage(int usage) => usage is >= MacroLimits.MinKeyUsage and <= MacroLimits.MaxKeyUsage;

    /// <summary>The usage for a scan code Windows reported (what the key-capture box uses, after asking Windows for the key's scan code).</summary>
    public static int? FromScan(int scan, bool extended, int virtualKey = 0) => ScanCodeMap.Usage(scan, extended, virtualKey);
}

/// <summary>Names for HID usages, for the key boxes in the editor.</summary>
public static class UsageNames
{
    public static string Name(int usage)
    {
        if (usage is >= 0x04 and <= 0x1D) return ((char)('A' + usage - 0x04)).ToString();
        if (usage is >= 0x1E and <= 0x26) return ((char)('1' + usage - 0x1E)).ToString();
        if (usage is >= 0x3A and <= 0x45) return "F" + (usage - 0x3A + 1);
        if (usage is >= 0x68 and <= 0x73) return "F" + (usage - 0x68 + 13);
        if (usage is >= 0x59 and <= 0x61) return "Numpad " + (usage - 0x59 + 1);
        return usage switch
        {
            0x27 => "0",
            0x28 => "Enter", 0x29 => "Esc", 0x2A => "Backspace", 0x2B => "Tab", 0x2C => "Space",
            0x2D => "-", 0x2E => "=", 0x2F => "[", 0x30 => "]", 0x31 => "\\", 0x32 => "#", 0x33 => ";", 0x34 => "'", 0x35 => "`",
            0x36 => ",", 0x37 => ".", 0x38 => "/", 0x39 => "Caps Lock",
            0x46 => "Print Screen", 0x47 => "Scroll Lock", 0x48 => "Pause", 0x49 => "Insert", 0x4A => "Home", 0x4B => "Page Up",
            0x4C => "Delete", 0x4D => "End", 0x4E => "Page Down", 0x4F => "Right", 0x50 => "Left", 0x51 => "Down", 0x52 => "Up",
            0x53 => "Num Lock", 0x54 => "Numpad /", 0x55 => "Numpad *", 0x56 => "Numpad -", 0x57 => "Numpad +", 0x58 => "Numpad Enter",
            0x62 => "Numpad 0", 0x63 => "Numpad .", 0x64 => "\\ (extra key)", 0x65 => "Menu",
            0x87 => "Ro", 0x88 => "Kana", 0x89 => "Yen", 0x8A => "Henkan", 0x8B => "Muhenkan",
            0xE0 => "Left Ctrl", 0xE1 => "Left Shift", 0xE2 => "Left Alt", 0xE3 => "Left Win",
            0xE4 => "Right Ctrl", 0xE5 => "Right Shift", 0xE6 => "Right Alt", 0xE7 => "Right Win",
            _ => $"Key 0x{usage:X2}",
        };
    }

    public static bool IsModifier(int usage) => usage is >= 0xE0 and <= 0xE7;
}
