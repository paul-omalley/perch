namespace Perch.Pointer.Core;

/// <summary>
/// The shared config stores shortcuts as macOS virtual key codes and modifier names (control, option, command, shift). This turns them into what Windows
/// wants for a global hotkey, and back again for the recorder on the settings page. Option is Alt and command is the Windows key.
/// </summary>
public static class MacKeyMap
{
    // Mac virtual key code, Windows virtual key, and what the key is called.
    private static readonly (int Mac, ushort Vk, string Name)[] Keys =
    {
        (0, 0x41, "A"), (11, 0x42, "B"), (8, 0x43, "C"), (2, 0x44, "D"), (14, 0x45, "E"), (3, 0x46, "F"), (5, 0x47, "G"), (4, 0x48, "H"),
        (34, 0x49, "I"), (38, 0x4A, "J"), (40, 0x4B, "K"), (37, 0x4C, "L"), (46, 0x4D, "M"), (45, 0x4E, "N"), (31, 0x4F, "O"), (35, 0x50, "P"),
        (12, 0x51, "Q"), (15, 0x52, "R"), (1, 0x53, "S"), (17, 0x54, "T"), (32, 0x55, "U"), (9, 0x56, "V"), (13, 0x57, "W"), (7, 0x58, "X"),
        (16, 0x59, "Y"), (6, 0x5A, "Z"),
        (29, 0x30, "0"), (18, 0x31, "1"), (19, 0x32, "2"), (20, 0x33, "3"), (21, 0x34, "4"), (23, 0x35, "5"), (22, 0x36, "6"), (26, 0x37, "7"), (28, 0x38, "8"), (25, 0x39, "9"),
        (122, 0x70, "F1"), (120, 0x71, "F2"), (99, 0x72, "F3"), (118, 0x73, "F4"), (96, 0x74, "F5"), (97, 0x75, "F6"), (98, 0x76, "F7"), (100, 0x77, "F8"),
        (101, 0x78, "F9"), (109, 0x79, "F10"), (103, 0x7A, "F11"), (111, 0x7B, "F12"), (105, 0x7C, "F13"), (107, 0x7D, "F14"), (113, 0x7E, "F15"), (106, 0x7F, "F16"),
        (64, 0x80, "F17"), (79, 0x81, "F18"), (80, 0x82, "F19"), (90, 0x83, "F20"),
        (123, 0x25, "Left"), (126, 0x26, "Up"), (124, 0x27, "Right"), (125, 0x28, "Down"),
        (49, 0x20, "Space"), (36, 0x0D, "Enter"), (48, 0x09, "Tab"), (51, 0x08, "Backspace"), (117, 0x2E, "Delete"), (53, 0x1B, "Esc"),
        (115, 0x24, "Home"), (119, 0x23, "End"), (116, 0x21, "Page Up"), (121, 0x22, "Page Down"),
        (27, 0xBD, "-"), (24, 0xBB, "="), (33, 0xDB, "["), (30, 0xDD, "]"), (42, 0xDC, "\\"), (41, 0xBA, ";"), (39, 0xDE, "'"),
        (43, 0xBC, ","), (47, 0xBE, "."), (44, 0xBF, "/"), (50, 0xC0, "`"),
        (82, 0x60, "Num 0"), (83, 0x61, "Num 1"), (84, 0x62, "Num 2"), (85, 0x63, "Num 3"), (86, 0x64, "Num 4"),
        (87, 0x65, "Num 5"), (88, 0x66, "Num 6"), (89, 0x67, "Num 7"), (91, 0x68, "Num 8"), (92, 0x69, "Num 9"),
    };

    private static readonly Dictionary<int, (ushort Vk, string Name)> ByMac = Keys.ToDictionary(k => k.Mac, k => (k.Vk, k.Name));
    private static readonly Dictionary<ushort, int> ByVk = Keys.ToDictionary(k => k.Vk, k => k.Mac);

    /// <summary>The Windows virtual key for a Mac key code, or null for a key this table does not cover.</summary>
    public static ushort? WindowsVk(int macCode) => ByMac.TryGetValue(macCode, out var k) ? k.Vk : null;

    /// <summary>The Mac key code for a Windows virtual key (what the recorder stores), or null for a key this table does not cover.</summary>
    public static int? MacCode(ushort windowsVk) => ByVk.TryGetValue(windowsVk, out var m) ? m : null;

    /// <summary>What the key is called ("J", "F5", "Space").</summary>
    public static string? Name(int macCode) => ByMac.TryGetValue(macCode, out var k) ? k.Name : null;

    /// <summary>Every Mac key code the table covers.</summary>
    public static IEnumerable<int> KnownMacCodes => Keys.Select(k => k.Mac);

    // RegisterHotKey's modifier flags.
    public const uint ModAlt = 0x1, ModControl = 0x2, ModShift = 0x4, ModWin = 0x8, ModNoRepeat = 0x4000;

    /// <summary>The RegisterHotKey flags for modifier names (control, option, command, shift). A name it does not know is ignored.</summary>
    public static uint ModifierFlags(IEnumerable<string>? names)
    {
        uint flags = 0;
        if (names == null) return flags;
        foreach (var n in names)
        {
            switch (n.Trim().ToLowerInvariant())
            {
                case "control": flags |= ModControl; break;
                case "option": flags |= ModAlt; break;
                case "command": flags |= ModWin; break;
                case "shift": flags |= ModShift; break;
            }
        }
        return flags;
    }

    /// <summary>The names the config uses for RegisterHotKey flags, in a steady order.</summary>
    public static List<string> ModifierNames(uint flags)
    {
        var names = new List<string>();
        if ((flags & ModControl) != 0) names.Add("control");
        if ((flags & ModAlt) != 0) names.Add("option");
        if ((flags & ModShift) != 0) names.Add("shift");
        if ((flags & ModWin) != 0) names.Add("command");
        return names;
    }

    /// <summary>A shortcut as people read it on Windows: "Ctrl + Alt + J". Null when there is no key, or the key is not one this table covers.</summary>
    public static string? Describe(int? macCode, IEnumerable<string>? modifierNames)
    {
        if (macCode is not { } code || Name(code) is not { } key) return null;
        var flags = ModifierFlags(modifierNames);
        var parts = new List<string>();
        if ((flags & ModControl) != 0) parts.Add("Ctrl");
        if ((flags & ModAlt) != 0) parts.Add("Alt");
        if ((flags & ModShift) != 0) parts.Add("Shift");
        if ((flags & ModWin) != 0) parts.Add("Win");
        parts.Add(key);
        return string.Join(" + ", parts);
    }
}

/// <summary>A global hotkey as Windows registers it: a virtual key and modifier flags (with "do not repeat" set, so holding the keys does not toggle again and again).</summary>
public readonly record struct HotKeySpec(ushort Vk, uint Modifiers)
{
    /// <summary>From the shared settings, or null when there is no key or it is one Windows has no equivalent for here.</summary>
    public static HotKeySpec? From(int? macKeyCode, IEnumerable<string>? modifierNames)
    {
        if (macKeyCode is not { } code || MacKeyMap.WindowsVk(code) is not { } vk) return null;
        return new HotKeySpec(vk, MacKeyMap.ModifierFlags(modifierNames) | MacKeyMap.ModNoRepeat);
    }
}
