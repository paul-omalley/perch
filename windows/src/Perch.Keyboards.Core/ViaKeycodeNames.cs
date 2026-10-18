using System.Globalization;

namespace Perch.Keyboards.Core;

/// <summary>
/// The names VIA's configurator uses for keycodes (<c>KC_A</c>, <c>MO(1)</c>, <c>LT(1,KC_SPC)</c>, <c>C(KC_C)</c>), so a saved layout written here reads in
/// VIA and the other way round. A code VIA has no name for is written as hex (<c>0x7c73</c>), the way VIA writes it.
/// </summary>
public static class ViaKeycodeNames
{
    private sealed class Table
    {
        public readonly Dictionary<string, ushort> ByName = new();
        public readonly Dictionary<ushort, string> ByCode = new();
    }

    /// <summary>When two names share a code the first one is used (VIA's order).</summary>
    private static Table Build(IEnumerable<(string Name, ushort Code)> pairs)
    {
        var t = new Table();
        foreach (var (name, code) in pairs)
        {
            t.ByName.TryAdd(name, code);
            t.ByCode.TryAdd(code, name);
        }
        return t;
    }

    private static readonly Table Classic = Build(ViaKeycodeTable.V12);

    private static readonly HashSet<string> Renamed = new()
    {
        "RGB_TOG", "RGB_MOD", "RGB_RMOD", "RGB_HUI", "RGB_HUD", "RGB_SAI", "RGB_SAD", "RGB_VAI", "RGB_VAD",
        "RGB_SPI", "RGB_SPD", "RGB_M_P", "RGB_M_B", "RGB_M_R", "RGB_M_SW", "RGB_M_SN", "RGB_M_K", "RGB_M_X",
        "RGB_M_G", "RGB_MODE_RGBTEST",
    };

    private static readonly Table Modern = Build(ViaKeycodeTable.V12.Where(p => !Renamed.Contains(p.Name)).Concat(ViaKeycodeTable.V13Additions));

    /// <summary>Every name either version knows, for reading a file written by either.</summary>
    private static readonly Dictionary<string, ushort> AnyName = MakeAnyName();

    private static Dictionary<string, ushort> MakeAnyName()
    {
        var all = new Dictionary<string, ushort>(Classic.ByName);
        foreach (var (name, code) in Modern.ByName) all.TryAdd(name, code);
        return all;
    }

    /// <summary>VIA protocol 13 and later renamed the underglow and RGB matrix keycodes.</summary>
    private static Table TableFor(int protocolVersion) => protocolVersion >= 13 ? Modern : Classic;

    // ---- modifiers

    private static readonly (string Name, ushort Value)[] ModifierWrappers =
    {
        ("LCTL", 0x0100), ("C", 0x0100), ("LSFT", 0x0200), ("S", 0x0200), ("LALT", 0x0400), ("A", 0x0400),
        ("LGUI", 0x0800), ("LCMD", 0x0800), ("LWIN", 0x0800), ("G", 0x0800),
        ("RCTL", 0x1100), ("RSFT", 0x1200), ("ALGR", 0x1400), ("RALT", 0x1400), ("RCMD", 0x1800), ("RWIN", 0x1800), ("RGUI", 0x1800),
        ("SCMD", 0x0A00), ("SWIN", 0x0A00), ("SGUI", 0x0A00), ("LSG", 0x0A00), ("LAG", 0x0C00), ("RSG", 0x1A00), ("RAG", 0x1C00),
        ("LCA", 0x0500), ("LSA", 0x0600), ("SAGR", 0x1600), ("RSA", 0x1600), ("RCS", 0x1300),
        ("LCAG", 0x0D00), ("MEH", 0x0700), ("HYPR", 0x0F00),
    };

    /// <summary>VIA shows the last name listed for a combination.</summary>
    private static readonly Dictionary<ushort, string> WrapperName = MakeWrapperName();
    private static readonly Dictionary<string, ushort> WrapperValue = MakeWrapperValue();

    private static Dictionary<ushort, string> MakeWrapperName()
    {
        var d = new Dictionary<ushort, string>();
        foreach (var (name, value) in ModifierWrappers) d[value] = name;
        return d;
    }

    private static Dictionary<string, ushort> MakeWrapperValue()
    {
        var d = new Dictionary<string, ushort>();
        foreach (var (name, value) in ModifierWrappers) d.TryAdd(name, value);
        return d;
    }

    private static readonly (string, ushort)[] LeftSingles = { ("C", 0x0100), ("S", 0x0200), ("A", 0x0400), ("G", 0x0800) };
    private static readonly (string, ushort)[] RightSingles = { ("RCTL", 0x1100), ("RSFT", 0x1200), ("RALT", 0x1400), ("RGUI", 0x1800) };

    private static readonly (string Name, ushort Mask)[] ModMasks =
    {
        ("MOD_LCTL", 0x01), ("MOD_LSFT", 0x02), ("MOD_LALT", 0x04), ("MOD_LGUI", 0x08),
        ("MOD_RCTL", 0x11), ("MOD_RSFT", 0x12), ("MOD_RALT", 0x14), ("MOD_RGUI", 0x18),
        ("MOD_HYPR", 0x0F), ("MOD_MEH", 0x07),
    };

    /// <summary><c>MOD_LCTL | MOD_LSFT</c>; null when the mask holds no modifier VIA can name (only the right-hand flag, say).</summary>
    private static string? ModifierText(int mask)
    {
        var text = string.Join(" | ", ModMasks.Where(m => m.Name != "MOD_HYPR" && m.Name != "MOD_MEH" && (m.Mask & mask) == m.Mask).Select(m => m.Name));
        return text.Length == 0 ? null : text;
    }

    private static ushort? ModifierMask(string text)
    {
        var parts = text.Split('|').Select(p => p.Trim()).ToList();
        if (parts.Count == 0) return null;
        ushort value = 0;
        foreach (var part in parts)
        {
            var entry = ModMasks.FirstOrDefault(m => m.Name == part);
            if (entry.Name == null) return null;
            value |= entry.Mask;
        }
        return value == 0 ? null : value;
    }

    // ---- code to name

    public static string Name(ushort code, int protocolVersion = 12)
    {
        var t = TableFor(protocolVersion);
        if (t.ByCode.TryGetValue(code, out var plain)) return plain;
        string? Basic(int c) => t.ByCode.TryGetValue((ushort)c, out var n) ? n : null;
        var hex = "0x" + code.ToString("x", CultureInfo.InvariantCulture);

        if (code >= 0x0100 && code <= 0x1FFF)
        {
            var key = Basic(code & 0xFF);
            if (key == null) return hex;
            var mods = code & 0x1F00;
            if (WrapperName.TryGetValue((ushort)mods, out var exact)) return $"{exact}({key})";
            var singles = (mods & 0x1000) != 0 ? RightSingles : LeftSingles;
            var on = singles.Where(s => (s.Item2 & mods) == s.Item2).Select(s => s.Item1).ToList();
            if (on.Count == 0) return hex;
            return string.Join("(", on) + "(" + key + new string(')', on.Count);
        }
        if (code >= 0x2000 && code <= 0x3FFF)
        {
            var key = Basic(code & 0xFF);
            var mods = ModifierText((code >> 8) & 0x1F);
            return key == null || mods == null ? hex : $"MT({mods},{key})";
        }
        if (code >= 0x4000 && code <= 0x4FFF)
        {
            var key = Basic(code & 0xFF);
            return key == null ? hex : $"LT({(code >> 8) & 0xF},{key})";
        }
        if (code >= 0x5200 && code <= 0x521F) return $"TO({code - 0x5200})";
        if (code >= 0x5220 && code <= 0x523F) return $"MO({code - 0x5220})";
        if (code >= 0x5240 && code <= 0x525F) return $"DF({code - 0x5240})";
        if (code >= 0x5260 && code <= 0x527F) return $"TG({code - 0x5260})";
        if (code >= 0x5280 && code <= 0x529F) return $"OSL({code - 0x5280})";
        if (code >= 0x52A0 && code <= 0x52BF) return ModifierText(code & 0x1F) is string osm ? $"OSM({osm})" : hex;
        if (code >= 0x52C0 && code <= 0x52DF) return $"TT({code - 0x52C0})";
        if (code >= 0x5000 && code <= 0x51FF) return ModifierText(code & 0x1F) is string lm ? $"LM({(code >> 5) & 0xF},{lm})" : hex;
        if (code >= 0x7700 && code <= 0x777F) return $"MACRO({code - 0x7700})";
        if (code >= 0x7E00 && code <= 0x7EFF) return $"CUSTOM({code - 0x7E00})";
        return hex;
    }

    // ---- name to code

    /// <summary>The code a name stands for, or null if it is not one VIA would read.</summary>
    public static ushort? Code(string name)
    {
        var text = name.Trim();
        if (text.Length == 0) return null;
        if (AnyName.TryGetValue(text, out var direct)) return direct;
        var upper = text.ToUpperInvariant();
        if (AnyName.TryGetValue(upper, out var direct2)) return direct2;
        foreach (var old in ViaKeycodeTable.Deprecated)
            if (old.Name == upper) return Code(old.Replacement);
        if (text.StartsWith("0x", StringComparison.OrdinalIgnoreCase))
        {
            var digits = text.Substring(2);
            return digits.Length > 0 && digits.All(Uri.IsHexDigit) && ushort.TryParse(digits, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var v) ? v : null;
        }
        return Composite(upper);
    }

    private static ushort? Number(string s) =>
        ushort.TryParse(s.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var v) ? v : null;

    private static ushort? BasicKey(string s) => AnyName.TryGetValue(s, out var v) && v <= 0xFF ? v : null;

    private static ushort? Composite(string text)
    {
        var parts = text.Split(new[] { '(', ')' }).Select(p => p.Trim()).Where(p => p.Length > 0).ToList();
        if (parts.Count == 0) return null;
        var head = parts[0];
        var argument = parts.Count > 1 ? parts[1] : "";

        (string, string)? Pair()
        {
            var bits = argument.Split(',', 2).Select(b => b.Trim()).ToArray();
            return bits.Length == 2 ? (bits[0], bits[1]) : null;
        }

        switch (head)
        {
            case "TO": case "MO": case "DF": case "TG": case "OSL": case "TT":
            {
                if (parts.Count != 2 || Number(argument) is not ushort layer || layer > 0x1F) return null;
                ushort baseCode = head switch { "TO" => 0x5200, "MO" => 0x5220, "DF" => 0x5240, "TG" => 0x5260, "OSL" => 0x5280, _ => 0x52C0 };
                return (ushort)(baseCode + layer);
            }
            case "MACRO":
                return Number(argument) is ushort macroNo && macroNo <= 0x7F ? (ushort)(0x7700 + macroNo) : null;
            case "CUSTOM":
                return Number(argument) is ushort customNo && customNo <= 0xFF ? (ushort)(0x7E00 + customNo) : null;
            case "OSM":
                return ModifierMask(argument) is ushort oneShot ? (ushort)(0x52A0 | (oneShot & 0x1F)) : null;
            case "LM":
            {
                if (Pair() is not (string l, string mm) || Number(l) is not ushort layer || layer > 0xF || ModifierMask(mm) is not ushort mods) return null;
                return (ushort)(0x5000 | (layer << 5) | (mods & 0x1F));
            }
            case "LT":
            {
                if (Pair() is not (string l, string k) || Number(l) is not ushort layer || layer > 0xF || BasicKey(k) is not ushort key) return null;
                return (ushort)(0x4000 | (layer << 8) | key);
            }
            case "MT":
            {
                if (Pair() is not (string m, string k) || ModifierMask(m) is not ushort mods || BasicKey(k) is not ushort key) return null;
                return (ushort)(0x2000 | ((mods & 0x1F) << 8) | key);
            }
            default:
            {
                // A modifier wrapper around a key, possibly nested: C(S(KC_A)).
                if (!WrapperValue.ContainsKey(head) || parts.Count < 2) return null;
                ushort value = 0;
                for (var i = 0; i < parts.Count; i++)
                {
                    if (i == parts.Count - 1)
                    {
                        if (BasicKey(parts[i]) is not ushort key) return null;
                        value |= key;
                    }
                    else
                    {
                        if (!WrapperValue.TryGetValue(parts[i], out var w)) return null;
                        value |= w;
                    }
                }
                return value;
            }
        }
    }
}
