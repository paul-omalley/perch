namespace Perch.Keyboards.Core;

/// <summary>
/// Vial's standard QMK Settings: the settings every Vial firmware can offer (grave escape, combo term, auto shift, one-shot, tap-hold timings, mouse keys, magic and so on), with
/// Vial's own tab names, titles, ranges and widths as published in the vial-qmk and vial-gui sources. The keyboard says which of them it has (<c>FE 09</c>); Perch only draws those.
/// Values are read with <c>FE 0A</c> and written with <c>FE 0B</c>, exactly as for the definition's own settings.
/// </summary>
public static class VialQmkSettings
{
    private static VialSettingField Flag(string title, int qsid, int bit, int width) =>
        new(VialSettingType.Boolean, title, qsid, bit, null, Array.Empty<string>(), null, null, width);

    private static VialSettingField Num(string title, int qsid, int width, long min, long max) =>
        new(VialSettingType.Integer, title, qsid, null, null, Array.Empty<string>(), min, max, width);

    /// <summary>The settings Vial defines, grouped by Vial's tab names, in Vial's order.</summary>
    public static IReadOnlyList<VialSettingGroup> Table { get; } = new[]
    {
        new VialSettingGroup("Magic", new[]
        {
            Flag("Swap Caps Lock and Left Control", 21, 0, 4), Flag("Treat Caps Lock as Control", 21, 1, 4), Flag("Swap Left Alt and GUI", 21, 2, 4),
            Flag("Swap Right Alt and GUI", 21, 3, 4), Flag("Disable the GUI keys", 21, 4, 4), Flag("Swap ` and Escape", 21, 5, 4),
            Flag("Swap \\ and Backspace", 21, 6, 4), Flag("Enable N-key rollover", 21, 7, 4), Flag("Swap Left Control and GUI", 21, 8, 4),
            Flag("Swap Right Control and GUI", 21, 9, 4),
        }),
        new VialSettingGroup("Grave Escape", new[]
        {
            Flag("Always send Escape if Alt is pressed", 1, 0, 1), Flag("Always send Escape if Control is pressed", 1, 1, 1),
            Flag("Always send Escape if GUI is pressed", 1, 2, 1), Flag("Always send Escape if Shift is pressed", 1, 3, 1),
        }),
        new VialSettingGroup("Tap-Hold", new[]
        {
            Num("Tapping Term (ms)", 7, 2, 0, 10000),
            Flag("Permissive Hold", 8, 0, 1), Flag("Ignore Mod Tap Interrupt", 8, 1, 1), Flag("Tapping Force Hold", 8, 2, 1), Flag("Retro Tapping", 8, 3, 1),
            Flag("Permissive Hold", 22, 0, 1), Flag("Hold On Other Key Press", 23, 0, 1), Flag("Retro Tapping", 24, 0, 1),
            Num("Quick Tap Term (ms)", 25, 2, 0, 10000), Num("Tap Code Delay (ms)", 18, 2, 0, 1000), Num("Tap Hold Caps Delay (ms)", 19, 2, 0, 1000),
            Num("Tapping Toggle (taps)", 20, 1, 0, 100), Flag("Chordal Hold", 26, 0, 1), Num("Flow Tap (ms)", 27, 2, 0, 10000),
        }),
        new VialSettingGroup("Auto Shift", new[]
        {
            Flag("Enable", 3, 0, 1), Flag("Enable for modifiers", 3, 1, 1), Num("Timeout (ms)", 4, 2, 0, 1000),
            Flag("Do not Auto Shift special keys", 3, 2, 1), Flag("Do not Auto Shift numeric keys", 3, 3, 1), Flag("Do not Auto Shift alpha characters", 3, 4, 1),
            Flag("Enable keyrepeat", 3, 5, 1), Flag("Disable keyrepeat when timeout is exceeded", 3, 6, 1),
        }),
        new VialSettingGroup("Combo", new[] { Num("Time out period for combos (ms)", 2, 2, 0, 10000) }),
        new VialSettingGroup("One Shot Keys", new[]
        {
            Num("Tapping this number of times holds the key until tapped once again", 5, 1, 0, 50),
            Num("Time (ms) before the one shot key is released", 6, 2, 0, 60000),
        }),
        new VialSettingGroup("Mouse keys", new[]
        {
            Num("Delay between pressing a movement key and cursor movement (ms)", 9, 2, 0, 10000), Num("Time between cursor movements (ms)", 10, 2, 0, 10000),
            Num("Step size", 11, 2, 0, 1000), Num("Maximum cursor speed at which acceleration stops", 12, 2, 0, 1000),
            Num("Time until maximum cursor speed is reached (ms)", 13, 2, 0, 1000), Num("Delay between pressing a wheel key and wheel movement (ms)", 14, 2, 0, 10000),
            Num("Time between wheel movements (ms)", 15, 2, 0, 10000), Num("Maximum number of scroll steps per scroll action", 16, 2, 0, 1000),
            Num("Time until maximum scroll speed is reached (ms)", 17, 2, 0, 1000),
        }),
    };

    /// <summary>The settings from <see cref="Table"/> whose qsid is in <paramref name="supported"/>, minus any qsid the definition's own settings page already draws.</summary>
    public static List<VialSettingGroup> ForKeyboard(IReadOnlyCollection<int> supported, IEnumerable<int>? alreadyShown = null)
    {
        var skip = (alreadyShown ?? Array.Empty<int>()).ToHashSet();
        var have = supported.ToHashSet();
        return Table
            .Select(g => new VialSettingGroup(g.Name, g.Fields.Where(f => have.Contains(f.Qsid) && !skip.Contains(f.Qsid)).ToList()))
            .Where(g => g.Fields.Count > 0).ToList();
    }

    /// <summary>The ids a keyboard reports that Vial's table does not describe (their meaning and width are not known, so Perch does not draw or write them).</summary>
    public static List<int> Unknown(IEnumerable<int> supported) => supported.Where(q => !Table.Any(g => g.Fields.Any(f => f.Qsid == q))).OrderBy(q => q).ToList();

    // ---- FE 09: which settings the keyboard has

    /// <summary>Ask for the supported setting ids greater than <paramref name="greaterThan"/> (start with 0). A read.</summary>
    public static byte[] RequestQuery(int greaterThan) => Via.Pad(Vial.Prefix, 0x09, (byte)greaterThan, (byte)(greaterThan >> 8));

    /// <summary>The ids in a query reply: little-endian u16s from byte 0, in ascending order, ended by 0xFFFF. Null if the reply is too short.</summary>
    public static List<int>? ParseQuery(byte[]? reply)
    {
        if (reply == null || reply.Length < 2) return null;
        var list = new List<int>();
        for (var i = 0; i + 1 < reply.Length; i += 2)
        {
            var q = reply[i] | reply[i + 1] << 8;
            if (q == 0xFFFF) break;
            if (list.Count > 0 && q <= list[^1]) break;      // not ascending: not a list of ids
            list.Add(q);
        }
        return list;
    }
}
