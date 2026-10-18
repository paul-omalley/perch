namespace Perch.Keyboards.Core;

/// <summary>Turns what you type into a macro: Windows virtual-key codes onto the USB key numbers a keyboard understands.</summary>
public static class WinKeys
{
    private static readonly Dictionary<int, ushort> Table = Build();

    private static Dictionary<int, ushort> Build()
    {
        var t = new Dictionary<int, ushort>();
        for (var i = 0; i < 26; i++) t[0x41 + i] = (ushort)(0x04 + i);                 // A to Z
        for (var i = 0; i < 9; i++) t[0x31 + i] = (ushort)(0x1E + i);                  // 1 to 9
        t[0x30] = 0x27;                                                                  // 0
        for (var i = 0; i < 12; i++) t[0x70 + i] = (ushort)(0x3A + i);                 // F1 to F12
        for (var i = 0; i < 12; i++) t[0x7C + i] = (ushort)(0x68 + i);                 // F13 to F24
        for (var i = 0; i < 9; i++) t[0x61 + i] = (ushort)(0x59 + i);                  // keypad 1 to 9
        t[0x60] = 0x62;                                                                  // keypad 0
        var singles = new (int Vk, ushort Usage)[]
        {
            (0x0D, 0x28), (0x1B, 0x29), (0x08, 0x2A), (0x09, 0x2B), (0x20, 0x2C),
            (0xBD, 0x2D), (0xBB, 0x2E), (0xDB, 0x2F), (0xDD, 0x30), (0xDC, 0x31),
            (0xBA, 0x33), (0xDE, 0x34), (0xC0, 0x35), (0xBC, 0x36), (0xBE, 0x37), (0xBF, 0x38), (0x14, 0x39),
            (0x2C, 0x46), (0x91, 0x47), (0x13, 0x48), (0x2D, 0x49), (0x24, 0x4A), (0x21, 0x4B), (0x2E, 0x4C), (0x23, 0x4D), (0x22, 0x4E),
            (0x27, 0x4F), (0x25, 0x50), (0x28, 0x51), (0x26, 0x52),
            (0x90, 0x53), (0x6F, 0x54), (0x6A, 0x55), (0x6D, 0x56), (0x6B, 0x57), (0x6E, 0x63), (0xE2, 0x64), (0x5D, 0x65),
            (0xA2, 0xE0), (0xA0, 0xE1), (0xA4, 0xE2), (0x5B, 0xE3), (0xA3, 0xE4), (0xA1, 0xE5), (0xA5, 0xE6), (0x5C, 0xE7),
        };
        foreach (var (vk, usage) in singles) t[vk] = usage;
        return t;
    }

    /// <summary>The USB usage for a Windows virtual-key code (left and right modifiers need their own codes, VK_LSHIFT and so on), or null for a key a macro cannot hold.</summary>
    public static ushort? UsageForVirtualKey(int vk) => Table.TryGetValue(vk, out var u) ? u : null;

    /// <summary>Is this usage a modifier (Ctrl, Shift, Alt or Win, either side)?</summary>
    public static bool IsModifier(ushort usage) => usage >= 0xE0 && usage <= 0xE7;

    private static readonly Dictionary<ushort, char> Plain = MakePlain();

    private static Dictionary<ushort, char> MakePlain()
    {
        var m = new Dictionary<ushort, char>();
        for (var i = 0; i < 26; i++) m[(ushort)(0x04 + i)] = (char)('a' + i);
        const string digits = "1234567890";
        for (var i = 0; i < digits.Length; i++) m[(ushort)(0x1E + i)] = digits[i];
        m[0x2C] = ' '; m[0x2D] = '-'; m[0x2E] = '='; m[0x2F] = '['; m[0x30] = ']'; m[0x31] = '\\';
        m[0x33] = ';'; m[0x34] = '\''; m[0x35] = '`'; m[0x36] = ','; m[0x37] = '.'; m[0x38] = '/';
        return m;
    }

    /// <summary>The character this key types with nothing held, if it is a plain typing key.</summary>
    public static char? CharacterForUsage(ushort usage) => Plain.TryGetValue(usage, out var c) ? c : null;
}

/// <summary>Collects key presses and releases and turns them into macro actions.</summary>
public sealed class MacroRecorder
{
    public readonly record struct KeyEvent(ushort Usage, bool IsDown, double Time);

    private readonly List<KeyEvent> events = new();
    private readonly HashSet<ushort> held = new();

    public bool IsEmpty => events.Count == 0;
    public int Count => events.Count;

    /// <summary>Add a press or release. Repeats from holding a key down are ignored.</summary>
    public void Record(ushort usage, bool isDown, double time)
    {
        if (isDown) { if (!held.Add(usage)) return; }
        else if (!held.Remove(usage)) return;
        events.Add(new KeyEvent(usage, isDown, time));
    }

    /// <summary>
    /// The macro for what was recorded. A press straight followed by its own release becomes a tap; runs of plain typing become text.
    /// With <paramref name="keepTiming"/>, pauses longer than <paramref name="pause"/> seconds become waits.
    /// </summary>
    public List<MacroAction> Actions(bool keepTiming = false, double pause = 0.12)
    {
        var output = new List<MacroAction>();
        var heldModifiers = 0;
        var i = 0;
        void AppendText(char c)
        {
            if (output.Count > 0 && output[^1].Kind == MacroKind.Text) output[^1] = MacroAction.TextOf(output[^1].Text + c);
            else output.Add(MacroAction.TextOf(c.ToString()));
        }
        double? previousEnd = null;
        while (i < events.Count)
        {
            var e = events[i];
            if (keepTiming && previousEnd is double end && e.Time - end > pause)
                output.Add(MacroAction.Delay((int)((e.Time - end) * 1000 / 10) * 10));
            if (e.IsDown && i + 1 < events.Count && !events[i + 1].IsDown && events[i + 1].Usage == e.Usage)
            {
                if (heldModifiers == 0 && WinKeys.CharacterForUsage(e.Usage) is char ch) AppendText(ch);
                else output.Add(MacroAction.Tap(e.Usage));
                previousEnd = events[i + 1].Time;
                i += 2;
                continue;
            }
            if (WinKeys.IsModifier(e.Usage)) { heldModifiers += e.IsDown ? 1 : -1; heldModifiers = Math.Max(0, heldModifiers); }
            output.Add(e.IsDown ? MacroAction.Down(e.Usage) : MacroAction.Up(e.Usage));
            previousEnd = e.Time;
            i++;
        }
        // Anything still held when recording stopped is let go, so the macro cannot leave a key stuck.
        foreach (var u in held.OrderBy(u => u)) output.Add(MacroAction.Up(u));
        return output;
    }
}
