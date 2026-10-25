using System.Globalization;

namespace Perch.Keyboards.Core;

public enum KeyKind
{
    None, Transparent, Basic, Modifier, Wrapped, ModTap, LayerTap, Layer, OneShotMod, LayerMod, TapDance,
    Macro, Media, System, Mouse, Lighting, Quantum, Custom, Unknown,
}

/// <summary>What goes on a key cap: a main line and, for keys that do two things, a small second line.</summary>
public sealed record KeyLabel(string Main, string? Sub, KeyKind Kind)
{
    public KeyLabel(string main, KeyKind kind) : this(main, null, kind) { }
}

public sealed record KeycodeItem(ushort Code, string Label, string Detail);

public sealed record KeycodeGroup(string Title, IReadOnlyList<KeycodeItem> Items);

/// <summary>How the modifier and system keys are named on a key cap: Windows names (Ctrl, Win) or the Mac's symbols.</summary>
public enum KeyNaming { Windows, Mac }

[Flags]
public enum KeyMods : byte { None = 0, Control = 0x01, Shift = 0x02, Alt = 0x04, Gui = 0x08, Right = 0x10 }

/// <summary>
/// QMK's 16-bit keycodes as VIA protocol 12 uses them: what a code means, how to draw it on a key cap, and the codes the picker
/// offers. Ranges follow QMK 0.2x (<c>quantum/keycodes.h</c>). A port of the Mac app's QMKKeycodes.swift.
/// </summary>
public static class QmkKeycode
{
    public const ushort ModsBase = 0x0100, ModTapBase = 0x2000, LayerTapBase = 0x4000;
    public const ushort ToBase = 0x5200, MomentaryBase = 0x5220, DefaultLayerBase = 0x5240;
    public const ushort ToggleLayerBase = 0x5260, OneShotLayerBase = 0x5280, OneShotModBase = 0x52A0;
    public const ushort LayerTapToggleBase = 0x52C0, LayerModBase = 0x5000, TapDanceBase = 0x5700;
    public const ushort MacroBase = 0x7700, CustomBase = 0x7E00;

    /// <summary>Keycodes that stop the keyboard behaving as a keyboard, or erase what it holds. Offered, but only after a confirmation.</summary>
    public static readonly IReadOnlySet<ushort> Hazardous = new HashSet<ushort> { 0x7C00 /* boot */, 0x7C01 /* reboot */, 0x7C03 /* clear EEPROM */, 0x7C02 /* debug */ };

    // ---- modifiers

    /// <summary>The text for the modifiers set, in the usual order: symbols on the Mac, names ("Ctrl+Alt") on Windows.</summary>
    public static string ModsText(KeyMods mods, KeyNaming naming = KeyNaming.Windows)
    {
        var right = mods.HasFlag(KeyMods.Right);
        var names = new List<string>();
        if (naming == KeyNaming.Mac)
        {
            var s = "";
            if (mods.HasFlag(KeyMods.Control)) s += "⌃";
            if (mods.HasFlag(KeyMods.Alt)) s += "⌥";
            if (mods.HasFlag(KeyMods.Shift)) s += "⇧";
            if (mods.HasFlag(KeyMods.Gui)) s += "⌘";
            return s.Length == 0 ? "" : right ? "R" + s : s;
        }
        var prefix = right ? "R" : "";
        if (mods.HasFlag(KeyMods.Control)) names.Add(prefix + "Ctrl");
        if (mods.HasFlag(KeyMods.Alt)) names.Add(prefix + "Alt");
        if (mods.HasFlag(KeyMods.Shift)) names.Add(prefix + "Shift");
        if (mods.HasFlag(KeyMods.Gui)) names.Add(prefix + "Win");
        return string.Join("+", names);
    }

    /// <summary>
    /// What <paramref name="code"/> does when the keyboard's "swap Alt and GUI" setting is on (the macOS position of a Windows/macOS switch): Alt and the Windows key trade
    /// places, as keys on their own and inside Ctrl+key, mod-tap, one-shot and layer-mod codes. Everything else is unchanged.
    /// </summary>
    public static ushort SwappingAltGui(ushort code)
    {
        static int SwapBits(int m) => (m & ~0x0C) | ((m & 0x04) << 1) | ((m & 0x08) >> 1);
        switch (code)
        {
            case 0x00E2: return 0x00E3;
            case 0x00E3: return 0x00E2;
            case 0x00E6: return 0x00E7;
            case 0x00E7: return 0x00E6;
        }
        if (code >= 0x0100 && code <= 0x3FFF) return (ushort)((code & 0xE0FF) | (SwapBits((code >> 8) & 0x1F) << 8));
        if ((code >= 0x52A0 && code <= 0x52BF) || (code >= 0x5000 && code <= 0x51FF)) return (ushort)((code & ~0x1F) | SwapBits(code & 0x1F));
        return code;
    }

    public static ushort Wrap(ushort key, KeyMods mods) => (ushort)((((int)mods & 0x1F) << 8) | (key & 0xFF));
    public static ushort ModTap(ushort tap, KeyMods hold) => (ushort)(ModTapBase | (((int)hold & 0x1F) << 8) | (tap & 0xFF));
    public static ushort LayerTap(ushort tap, int layer) => (ushort)(LayerTapBase | ((layer & 0xF) << 8) | (tap & 0xFF));

    // ---- basic keys (USB HID usage numbers plus QMK's media and mouse extras)

    private static readonly Dictionary<ushort, (string Cap, string Long)> BasicNames = MakeBasicNames();

    private static Dictionary<ushort, (string, string)> MakeBasicNames()
    {
        var m = new Dictionary<ushort, (string, string)>();
        m[0x00] = ("", "No key");
        const string letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
        for (var i = 0; i < letters.Length; i++) m[(ushort)(0x04 + i)] = (letters[i].ToString(), "Letter " + letters[i]);
        var digits = new[] { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0" };
        for (var i = 0; i < digits.Length; i++) m[(ushort)(0x1E + i)] = (digits[i], "Number " + digits[i]);
        var table = new (ushort, string, string)[]
        {
            (0x28, "Enter", "Enter"), (0x29, "Esc", "Escape"), (0x2A, "⌫", "Backspace"), (0x2B, "Tab", "Tab"), (0x2C, "Space", "Space"),
            (0x2D, "-", "Minus"), (0x2E, "=", "Equals"), (0x2F, "[", "Left bracket"), (0x30, "]", "Right bracket"), (0x31, "\\", "Backslash"),
            (0x32, "#", "Non-US hash"), (0x33, ";", "Semicolon"), (0x34, "'", "Quote"), (0x35, "`", "Grave accent"), (0x36, ",", "Comma"),
            (0x37, ".", "Full stop"), (0x38, "/", "Slash"), (0x39, "Caps", "Caps Lock"),
            (0x46, "PrtSc", "Print Screen"), (0x47, "ScrLk", "Scroll Lock"), (0x48, "Pause", "Pause"), (0x49, "Ins", "Insert"),
            (0x4A, "Home", "Home"), (0x4B, "PgUp", "Page Up"), (0x4C, "Del", "Delete"), (0x4D, "End", "End"), (0x4E, "PgDn", "Page Down"),
            (0x4F, "→", "Right arrow"), (0x50, "←", "Left arrow"), (0x51, "↓", "Down arrow"), (0x52, "↑", "Up arrow"),
            (0x53, "Num", "Num Lock"), (0x54, "KP /", "Keypad /"), (0x55, "KP *", "Keypad *"), (0x56, "KP -", "Keypad -"), (0x57, "KP +", "Keypad +"),
            (0x58, "KP ⏎", "Keypad Enter"), (0x63, "KP .", "Keypad ."), (0x64, "\\", "Non-US backslash"), (0x65, "Menu", "Application / Menu"),
            (0x66, "Power", "Power"), (0x67, "KP =", "Keypad ="),
            (0xE0, "Ctrl", "Left Control"), (0xE1, "Shift", "Left Shift"), (0xE2, "⌥ Opt", "Left Option"), (0xE3, "⌘ Cmd", "Left Command"),
            (0xE4, "R Ctrl", "Right Control"), (0xE5, "R Shift", "Right Shift"), (0xE6, "R ⌥ Opt", "Right Option"), (0xE7, "R ⌘ Cmd", "Right Command"),
        };
        foreach (var (c, s, l) in table) m[c] = (s, l);
        for (var i = 0; i < 12; i++) m[(ushort)(0x3A + i)] = ($"F{i + 1}", $"F{i + 1}");
        for (var i = 0; i < 12; i++) m[(ushort)(0x68 + i)] = ($"F{i + 13}", $"F{i + 13}");
        for (var i = 0; i < digits.Length; i++) m[(ushort)(0x59 + i)] = ($"KP {digits[i]}", $"Keypad {digits[i]}");
        return m;
    }

    /// <summary>The basic key's cap text and long name, in the chosen naming (the Gui keys are "Win" on Windows).</summary>
    private static (string Cap, string Long)? Basic(ushort code, KeyNaming naming)
    {
        if (!BasicNames.TryGetValue(code, out var v)) return null;
        if (naming == KeyNaming.Windows)
        {
            switch (code)
            {
                case 0xE2: return ("Alt", "Left Alt");
                case 0xE3: return ("Win", "Left Windows key");
                case 0xE6: return ("R Alt", "Right Alt");
                case 0xE7: return ("R Win", "Right Windows key");
            }
        }
        return v;
    }

    private static readonly Dictionary<ushort, (string Cap, string Long)> MediaNames = new()
    {
        [0xA5] = ("Power", "System power"), [0xA6] = ("Sleep", "System sleep"), [0xA7] = ("Wake", "System wake"),
        [0xA8] = ("Mute", "Mute"), [0xA9] = ("Vol +", "Volume up"), [0xAA] = ("Vol −", "Volume down"), [0xAB] = ("Next", "Next track"),
        [0xAC] = ("Prev", "Previous track"), [0xAD] = ("Stop", "Stop"), [0xAE] = ("Play", "Play / Pause"), [0xAF] = ("Media", "Media select"),
        [0xB0] = ("Eject", "Eject"), [0xB1] = ("Mail", "Mail"), [0xB2] = ("Calc", "Calculator"), [0xB3] = ("My PC", "My computer"),
        [0xB4] = ("Search", "Web search"), [0xB5] = ("Web", "Web home"), [0xB6] = ("Back", "Web back"), [0xB7] = ("Fwd", "Web forward"),
        [0xB8] = ("Stop", "Web stop"), [0xB9] = ("Reload", "Web refresh"), [0xBA] = ("Fav", "Web favourites"), [0xBB] = ("FF", "Fast forward"),
        [0xBC] = ("Rew", "Rewind"), [0xBD] = ("Bri +", "Brightness up"), [0xBE] = ("Bri −", "Brightness down"), [0xBF] = ("Ctrl Pnl", "Control panel"),
        [0xC0] = ("Launch", "Launchpad"),
    };

    private static readonly Dictionary<ushort, (string Cap, string Long)> MouseNames = new()
    {
        [0xCD] = ("M ↑", "Mouse up"), [0xCE] = ("M ↓", "Mouse down"), [0xCF] = ("M ←", "Mouse left"), [0xD0] = ("M →", "Mouse right"),
        [0xD1] = ("Btn 1", "Mouse button 1"), [0xD2] = ("Btn 2", "Mouse button 2"), [0xD3] = ("Btn 3", "Mouse button 3"),
        [0xD4] = ("Btn 4", "Mouse button 4"), [0xD5] = ("Btn 5", "Mouse button 5"), [0xD6] = ("Btn 6", "Mouse button 6"),
        [0xD7] = ("Btn 7", "Mouse button 7"), [0xD8] = ("Btn 8", "Mouse button 8"),
        [0xD9] = ("Wh ↑", "Wheel up"), [0xDA] = ("Wh ↓", "Wheel down"), [0xDB] = ("Wh ←", "Wheel left"), [0xDC] = ("Wh →", "Wheel right"),
        [0xDD] = ("Acc 0", "Mouse acceleration 0"), [0xDE] = ("Acc 1", "Mouse acceleration 1"), [0xDF] = ("Acc 2", "Mouse acceleration 2"),
    };

    private static readonly Dictionary<ushort, (string Cap, string Long)> LightingNames = MakeLightingNames();

    private static Dictionary<ushort, (string, string)> MakeLightingNames()
    {
        var m = new Dictionary<ushort, (string, string)>
        {
            [0x7800] = ("BL On", "Backlight on"), [0x7801] = ("BL Off", "Backlight off"), [0x7802] = ("BL Tog", "Backlight toggle"),
            [0x7803] = ("BL −", "Backlight down"), [0x7804] = ("BL +", "Backlight up"), [0x7805] = ("BL Step", "Backlight step"), [0x7806] = ("BL Breath", "Backlight breathing"),
        };
        var under = new[] { "Toggle", "Next effect", "Previous effect", "Hue +", "Hue −", "Saturation +", "Saturation −", "Brightness +", "Brightness −", "Speed +", "Speed −" };
        var matrix = new[] { "On", "Off" }.Concat(under).ToArray();
        for (var i = 0; i < under.Length; i++) m[(ushort)(0x7820 + i)] = ("UG " + Short(under[i]), "Underglow: " + under[i]);
        for (var i = 0; i < matrix.Length; i++) m[(ushort)(0x7840 + i)] = ("RM " + Short(matrix[i]), "RGB matrix: " + matrix[i]);
        return m;
    }

    private static string Short(string s) =>
        s.Replace("Saturation", "Sat").Replace("Brightness", "Val").Replace("Previous effect", "Prev").Replace("Next effect", "Next").Replace("Toggle", "Tog");

    private static readonly Dictionary<ushort, (string Cap, string Long)> QuantumNames = new()
    {
        [0x7C00] = ("Boot", "Reset to bootloader"), [0x7C01] = ("Reboot", "Reboot"), [0x7C02] = ("Debug", "Toggle debug"), [0x7C03] = ("Clr EEPROM", "Clear EEPROM"),
        [0x7C16] = ("Esc `", "Grave / Escape"), [0x7C58] = ("Lead", "Leader key"), [0x7C59] = ("Lock", "Key lock"), [0x7C73] = ("Caps Word", "Caps Word"),
        [0x7C74] = ("AC On", "Autocorrect on"), [0x7C75] = ("AC Off", "Autocorrect off"), [0x7C76] = ("AC Tog", "Autocorrect toggle"),
        [0x7C77] = ("Lower", "Tri-layer lower"), [0x7C78] = ("Upper", "Tri-layer upper"), [0x7C79] = ("Repeat", "Repeat key"), [0x7C7A] = ("Alt Rep", "Alternate repeat key"),
    };

    // ---- decoding

    /// <summary>The key cap text for <paramref name="code"/>. <paramref name="custom"/> are the keyboard's own keycodes (from its definition), by index.</summary>
    public static KeyLabel Label(ushort code, IReadOnlyList<string>? custom = null, KeyNaming naming = KeyNaming.Windows)
    {
        custom ??= Array.Empty<string>();
        if (code == 0x0000) return new KeyLabel("", KeyKind.None);
        if (code == 0x0001) return new KeyLabel("▽", KeyKind.Transparent);
        if (code >= 0x0002 && code <= 0x00FF)
        {
            if (Basic(code, naming) is { } basic) return new KeyLabel(basic.Cap, code >= 0xE0 && code <= 0xE7 ? KeyKind.Modifier : KeyKind.Basic);
            if (MediaNames.TryGetValue(code, out var media)) return new KeyLabel(media.Cap, code <= 0xA7 ? KeyKind.System : KeyKind.Media);
            if (MouseNames.TryGetValue(code, out var mouse)) return new KeyLabel(mouse.Cap, KeyKind.Mouse);
            return new KeyLabel("0x" + code.ToString("X2", CultureInfo.InvariantCulture), KeyKind.Unknown);
        }
        if (code >= 0x0100 && code <= 0x1FFF)
        {
            var mods = (KeyMods)((code >> 8) & 0x1F);
            var kc = (ushort)(code & 0xFF);
            var sep = naming == KeyNaming.Mac ? "" : "+";
            return new KeyLabel(ModsText(mods, naming) + sep + Label(kc, custom, naming).Main, KeyKind.Wrapped);
        }
        if (code >= 0x2000 && code <= 0x3FFF)
        {
            var mods = (KeyMods)((code >> 8) & 0x1F);
            return new KeyLabel(Label((ushort)(code & 0xFF), custom, naming).Main, ModsText(mods, naming), KeyKind.ModTap);
        }
        if (code >= 0x4000 && code <= 0x4FFF) return new KeyLabel(Label((ushort)(code & 0xFF), custom, naming).Main, $"L{(code >> 8) & 0xF}", KeyKind.LayerTap);
        if (code >= 0x5200 && code <= 0x521F) return new KeyLabel($"TO {code & 0x1F}", KeyKind.Layer);
        if (code >= 0x5220 && code <= 0x523F) return new KeyLabel($"MO {code & 0x1F}", KeyKind.Layer);
        if (code >= 0x5240 && code <= 0x525F) return new KeyLabel($"DF {code & 0x1F}", KeyKind.Layer);
        if (code >= 0x5260 && code <= 0x527F) return new KeyLabel($"TG {code & 0x1F}", KeyKind.Layer);
        if (code >= 0x5280 && code <= 0x529F) return new KeyLabel($"OSL {code & 0x1F}", KeyKind.Layer);
        if (code >= 0x52A0 && code <= 0x52BF) return new KeyLabel("OS " + ModsText((KeyMods)(code & 0x1F), naming), KeyKind.OneShotMod);
        if (code >= 0x52C0 && code <= 0x52DF) return new KeyLabel($"TT {code & 0x1F}", KeyKind.Layer);
        if (code >= 0x5700 && code <= 0x57FF) return new KeyLabel($"TD {code & 0xFF}", KeyKind.TapDance);
        if (code >= 0x5000 && code <= 0x51FF) return new KeyLabel($"LM {(code >> 5) & 0xF}", ModsText((KeyMods)(code & 0x1F), naming), KeyKind.LayerMod);
        if (code >= 0x7700 && code <= 0x777F) return new KeyLabel($"M{code - MacroBase}", KeyKind.Macro);
        if (code >= 0x7800 && code <= 0x784F)
            return LightingNames.TryGetValue(code, out var light) ? new KeyLabel(light.Cap, KeyKind.Lighting) : new KeyLabel("0x" + code.ToString("X4", CultureInfo.InvariantCulture), KeyKind.Lighting);
        if (code >= 0x7C00 && code <= 0x7CFF)
            return QuantumNames.TryGetValue(code, out var q) ? new KeyLabel(q.Cap, KeyKind.Quantum) : new KeyLabel("0x" + code.ToString("X4", CultureInfo.InvariantCulture), KeyKind.Quantum);
        if (code >= 0x7E00 && code <= 0x7E3F)
        {
            var i = code - CustomBase;
            return new KeyLabel(i < custom.Count ? custom[i] : $"Custom {i}", KeyKind.Custom);
        }
        return new KeyLabel("0x" + code.ToString("X4", CultureInfo.InvariantCulture), KeyKind.Unknown);
    }

    /// <summary>A sentence for the key's inspector.</summary>
    public static string Detail(ushort code, IReadOnlyList<(string Name, string? Title)>? custom = null, KeyNaming naming = KeyNaming.Windows)
    {
        custom ??= Array.Empty<(string, string?)>();
        if (code == 0x0000) return "No key: pressing it does nothing.";
        if (code == 0x0001) return "Transparent: uses whatever the layer below has for this key.";
        if (code >= 0x0002 && code <= 0x00FF)
            return Basic(code, naming)?.Long ?? (MediaNames.TryGetValue(code, out var md) ? md.Long : MouseNames.TryGetValue(code, out var ms) ? ms.Long : "Keycode 0x" + code.ToString("X2", CultureInfo.InvariantCulture));
        if (code >= 0x0100 && code <= 0x1FFF)
            return $"{ModsText((KeyMods)((code >> 8) & 0x1F), naming)} + {Detail((ushort)(code & 0xFF), null, naming)}";
        if (code >= 0x2000 && code <= 0x3FFF)
            return $"Tap: {Detail((ushort)(code & 0xFF), null, naming)}. Hold: {ModsText((KeyMods)((code >> 8) & 0x1F), naming)}.";
        if (code >= 0x4000 && code <= 0x4FFF) return $"Tap: {Detail((ushort)(code & 0xFF), null, naming)}. Hold: layer {(code >> 8) & 0xF}.";
        if (code >= 0x5200 && code <= 0x521F) return $"Go to layer {code & 0x1F} and stay there.";
        if (code >= 0x5220 && code <= 0x523F) return $"Layer {code & 0x1F} while held.";
        if (code >= 0x5240 && code <= 0x525F) return $"Make layer {code & 0x1F} the default layer.";
        if (code >= 0x5260 && code <= 0x527F) return $"Toggle layer {code & 0x1F} on and off.";
        if (code >= 0x5280 && code <= 0x529F) return $"Layer {code & 0x1F} for the next key press only.";
        if (code >= 0x52A0 && code <= 0x52BF) return $"{ModsText((KeyMods)(code & 0x1F), naming)} for the next key press only.";
        if (code >= 0x52C0 && code <= 0x52DF) return $"Layer {code & 0x1F} while held; tap several times to toggle it.";
        if (code >= 0x5700 && code <= 0x57FF) return $"Tap dance {code & 0xFF} (set up in the keyboard's firmware).";
        if (code >= 0x5000 && code <= 0x51FF) return $"Layer {(code >> 5) & 0xF} with {ModsText((KeyMods)(code & 0x1F), naming)} held.";
        if (code >= 0x7700 && code <= 0x777F) return $"Runs macro {code - MacroBase} (see the Macros page).";
        if (code >= 0x7800 && code <= 0x784F) return LightingNames.TryGetValue(code, out var l) ? l.Long : "Lighting";
        if (code >= 0x7C00 && code <= 0x7CFF) return QuantumNames.TryGetValue(code, out var q) ? q.Long : "QMK special function";
        if (code >= 0x7E00 && code <= 0x7E3F)
        {
            var i = code - CustomBase;
            if (i < custom.Count) return custom[i].Title ?? custom[i].Name;
            return $"Keyboard-specific key {i}";
        }
        return "Keycode 0x" + code.ToString("X4", CultureInfo.InvariantCulture);
    }

    // ---- the picker

    private static List<KeycodeItem> Items(Func<ushort, (string Cap, string Long)?> table, IEnumerable<ushort> codes)
    {
        var list = new List<KeycodeItem>();
        foreach (var c in codes)
            if (table(c) is { } v) list.Add(new KeycodeItem(c, v.Cap, v.Long));
        return list;
    }

    /// <summary>The characters Shift gives on a US layout, as one key each (Shift with the key under them), as QMK's own table has them: <c>0x02xx</c>, the key's code with left Shift.</summary>
    public static readonly IReadOnlyList<(ushort Key, string Symbol)> ShiftedSymbolKeys = new (ushort, string)[]
    {
        (0x1E, "!"), (0x1F, "@"), (0x20, "#"), (0x21, "$"), (0x22, "%"), (0x23, "^"), (0x24, "&"), (0x25, "*"), (0x26, "("), (0x27, ")"),
        (0x2D, "_"), (0x2E, "+"), (0x2F, "{"), (0x30, "}"), (0x31, "|"), (0x33, ":"), (0x34, "\""), (0x35, "~"), (0x36, "<"), (0x37, ">"), (0x38, "?"),
    };

    private static KeycodeGroup ShiftedSymbols(Func<ushort, (string, string)?> basic) =>
        new("Shifted symbols", ShiftedSymbolKeys.Select(k => new KeycodeItem((ushort)(0x0200 | k.Key), k.Symbol,
            $"Shift with {(basic(k.Key) is { } b ? b.Item2.ToLowerInvariant() : "the key")}: types {k.Symbol} on a US layout")).ToList());

    private static IEnumerable<ushort> Range(int from, int to) => Enumerable.Range(from, to - from + 1).Select(i => (ushort)i);

    /// <summary>The codes offered for typing into a key, grouped.</summary>
    public static List<KeycodeGroup> Groups(int layers, int macros, IReadOnlyList<(string Name, string? Short, string? Title)>? custom = null, KeyNaming naming = KeyNaming.Windows, string customTitle = "This keyboard", int tapDances = 0)
    {
        custom ??= Array.Empty<(string, string?, string?)>();
        (string, string)? Basic(ushort c) => QmkKeycode.Basic(c, naming);
        (string, string)? Media(ushort c) => MediaNames.TryGetValue(c, out var v) ? v : null;
        (string, string)? Mouse(ushort c) => MouseNames.TryGetValue(c, out var v) ? v : null;
        (string, string)? Light(ushort c) => LightingNames.TryGetValue(c, out var v) ? v : null;
        (string, string)? Quantum(ushort c) => QuantumNames.TryGetValue(c, out var v) ? v : null;

        var g = new List<KeycodeGroup>
        {
            new("Special", new List<KeycodeItem>
            {
                new(0x0000, "None", "No key"), new(0x0001, "▽", "Transparent: use the layer below"),
                new(0x7C73, "Caps Word", "Caps Word"), new(0x7C16, "Esc `", "Grave / Escape"), new(0x7C79, "Repeat", "Repeat key"),
            }),
            new("Letters", Items(Basic, Range(0x04, 0x1D))),
            new("Numbers and symbols", Items(Basic, Range(0x1E, 0x27).Concat(new ushort[] { 0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38 }))),
            ShiftedSymbols(Basic),
            new("Editing", Items(Basic, new ushort[] { 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x39, 0x49, 0x4C, 0x65 })),
            new("Navigation", Items(Basic, new ushort[] { 0x4A, 0x4B, 0x4D, 0x4E, 0x4F, 0x50, 0x51, 0x52, 0x46, 0x47, 0x48 })),
            new("Function keys", Items(Basic, Range(0x3A, 0x45).Concat(Range(0x68, 0x73)))),
            new("Modifiers", Items(Basic, Range(0xE0, 0xE7))),
            new("Keypad", Items(Basic, new ushort[] { 0x53, 0x54, 0x55, 0x56, 0x57, 0x58 }.Concat(Range(0x59, 0x63)).Concat(new ushort[] { 0x67 }))),
            new("Media", Items(Media, Range(0xA8, 0xB0).Concat(new ushort[] { 0xBB, 0xBC, 0xBD, 0xBE }))),
            new("Launch and web", Items(Media, new ushort[] { 0xB1, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xBF, 0xC0 })),
            new("System", Items(Media, new ushort[] { 0xA5, 0xA6, 0xA7 })),
            new("Mouse", Items(Mouse, Range(0xCD, 0xDF))),
        };
        var layerItems = new List<KeycodeItem>();
        for (var l = 0; l < Math.Max(1, layers); l++)
        {
            layerItems.Add(new((ushort)(MomentaryBase + l), $"MO {l}", $"Layer {l} while held"));
            layerItems.Add(new((ushort)(ToggleLayerBase + l), $"TG {l}", $"Toggle layer {l}"));
            layerItems.Add(new((ushort)(ToBase + l), $"TO {l}", $"Go to layer {l}"));
            layerItems.Add(new((ushort)(OneShotLayerBase + l), $"OSL {l}", $"Layer {l} for one key"));
            layerItems.Add(new((ushort)(DefaultLayerBase + l), $"DF {l}", $"Default layer {l}"));
            layerItems.Add(new((ushort)(LayerTapToggleBase + l), $"TT {l}", $"Layer {l} held, or toggled by tapping"));
        }
        g.Add(new("Layers", layerItems));
        g.Add(new("Macros", Enumerable.Range(0, Math.Max(0, macros)).Select(i => new KeycodeItem((ushort)(MacroBase + i), $"M{i}", $"Macro {i}")).ToList()));
        // The keyboard's tap dance slots (Vial's TD(n)), when it has any; what each does is set on the Tap dance page.
        g.Add(new("Tap dance", Enumerable.Range(0, Math.Clamp(tapDances, 0, 256)).Select(i => new KeycodeItem((ushort)(TapDanceBase + i), $"TD {i}", $"Tap dance {i} (set up on the Tap dance page)")).ToList()));
        // A modifier that stays on for the next key press only, one hand at a time.
        var oneShot = new List<KeycodeItem>();
        foreach (var right in new[] { false, true })
            foreach (var bit in new[] { KeyMods.Control, KeyMods.Shift, KeyMods.Alt, KeyMods.Gui })
            {
                var mods = right ? bit | KeyMods.Right : bit;
                var text = ModsText(mods, naming);
                oneShot.Add(new KeycodeItem((ushort)(OneShotModBase | ((int)mods & 0x1F)), "OS " + text, $"{text} for the next key press only"));
            }
        g.Add(new("One-shot modifiers", oneShot));
        g.Add(new("Lighting", Items(Light, Range(0x7800, 0x7806).Concat(Range(0x7820, 0x782A)).Concat(Range(0x7840, 0x784C)))));
        if (custom.Count > 0)
            g.Add(new(customTitle, custom.Select((c, i) => new KeycodeItem((ushort)(CustomBase + i), c.Short ?? c.Name, c.Title ?? c.Name)).ToList()));
        g.Add(new("Advanced", Items(Quantum, new ushort[] { 0x7C58, 0x7C59, 0x7C74, 0x7C75, 0x7C76, 0x7C77, 0x7C78, 0x7C7A, 0x7C00, 0x7C01, 0x7C03 })));
        return g.Where(x => x.Items.Count > 0).ToList();
    }

    /// <summary>The picker's groups narrowed to the items whose cap text or description contains the search words.</summary>
    public static List<KeycodeGroup> Search(IEnumerable<KeycodeGroup> groups, string query)
    {
        var words = query.Trim().ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (words.Length == 0) return groups.ToList();
        var result = new List<KeycodeGroup>();
        foreach (var group in groups)
        {
            var items = group.Items.Where(i =>
            {
                var hay = (i.Label + " " + i.Detail + " " + group.Title).ToLowerInvariant();
                return words.All(hay.Contains);
            }).ToList();
            if (items.Count > 0) result.Add(new KeycodeGroup(group.Title, items));
        }
        return result;
    }
}
