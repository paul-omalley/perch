using System.Globalization;
using System.Text.Json;

namespace Perch.Keyboards.Core;

/// <summary>Where a control's value lives on the keyboard. <see cref="Name"/> is also what conditions in <c>showIf</c> call it.</summary>
public sealed record ViaMenuAddress(string Name, byte Channel, byte[] Ids)
{
    public bool Equals(ViaMenuAddress? other) =>
        other != null && Name == other.Name && Channel == other.Channel && Ids.AsSpan().SequenceEqual(other.Ids);
    public override int GetHashCode() => HashCode.Combine(Name, Channel, Ids.Length);
}

public sealed record ViaMenuChoice(string Label, int Value);

public enum ViaMenuKind { Group, Range, Toggle, Dropdown, Color, Keycode, Unsupported }

/// <summary>
/// One entry of a keyboard's own menu (lighting, settings): either a group of entries or one control that reads and writes a
/// value inside the keyboard. A control's address is a channel and value number, sent with VIA's "custom value" commands.
/// </summary>
public sealed class ViaMenu
{
    public string Label { get; private init; } = "";
    public ViaMenuKind Kind { get; private init; } = ViaMenuKind.Unsupported;
    public int RangeLow { get; private init; }
    public int RangeHigh { get; private init; }
    public IReadOnlyList<ViaMenuChoice> Choices { get; private init; } = Array.Empty<ViaMenuChoice>();
    public string? ShowIf { get; private init; }
    public IReadOnlyList<ViaMenu> Children { get; private init; } = Array.Empty<ViaMenu>();
    public ViaMenuAddress? Address { get; private init; }

    public string Id => Address?.Name ?? "group:" + Label;

    /// <summary>How many bytes the control's value takes on the keyboard.</summary>
    public int ValueSize => Kind switch
    {
        ViaMenuKind.Range => RangeHigh > 255 ? 2 : 1,
        ViaMenuKind.Dropdown => (Choices.Count == 0 ? 0 : Choices.Max(c => c.Value)) > 255 ? 2 : 1,
        ViaMenuKind.Toggle => 1,
        ViaMenuKind.Color or ViaMenuKind.Keycode => 2,
        _ => 0,
    };

    /// <summary>Every control under this entry (or this entry itself), in order.</summary>
    public IEnumerable<ViaMenu> Controls
    {
        get
        {
            if (Address != null && Kind != ViaMenuKind.Group) { yield return this; yield break; }
            foreach (var c in Children.SelectMany(c => c.Controls)) yield return c;
        }
    }

    // ---- reading

    /// <summary>One entry of a definition's <c>menus</c>, or null if this version cannot read it (a name that stands for a built-in menu, say).</summary>
    internal static ViaMenu? Read(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object) return null;
        var label = e.TryGetProperty("label", out var l) && l.ValueKind == JsonValueKind.String ? l.GetString() ?? "" : "";
        var showIf = e.TryGetProperty("showIf", out var s) && s.ValueKind == JsonValueKind.String ? s.GetString() : null;
        var type = e.TryGetProperty("type", out var t) && t.ValueKind == JsonValueKind.String ? t.GetString() : null;
        if (!e.TryGetProperty("content", out var content)) return null;

        // A group's content is a list of entries; a control's is [name, channel, value id, ...].
        if (content.ValueKind == JsonValueKind.Array && content.GetArrayLength() > 0 && content.EnumerateArray().All(x => x.ValueKind == JsonValueKind.Object))
        {
            var kids = content.EnumerateArray().Select(Read).Where(m => m != null).Select(m => m!).ToList();
            return new ViaMenu { Label = label, ShowIf = showIf, Kind = ViaMenuKind.Group, Children = kids };
        }
        if (content.ValueKind == JsonValueKind.Array && content.GetArrayLength() == 0)
            return new ViaMenu { Label = label, ShowIf = showIf, Kind = ViaMenuKind.Group };

        ViaMenu Unsupported(ViaMenuAddress? at = null) => new() { Label = label, ShowIf = showIf, Kind = ViaMenuKind.Unsupported, Address = at };
        if (content.ValueKind != JsonValueKind.Array) return Unsupported();
        var parts = content.EnumerateArray().ToList();
        if (parts.Count < 3 || parts[0].ValueKind != JsonValueKind.String || AsInt(parts[1]) is not int channel) return Unsupported();
        var ids = parts.Skip(2).Select(AsInt).Where(i => i != null && i >= 0 && i <= 255).Select(i => (byte)i!.Value).ToArray();
        if (channel < 0 || channel > 255 || ids.Length == 0) return Unsupported();
        var address = new ViaMenuAddress(parts[0].GetString() ?? "", (byte)channel, ids);

        e.TryGetProperty("options", out var options);
        switch (type)
        {
            case "range":
                if (options.ValueKind == JsonValueKind.Array && options.GetArrayLength() == 2 && AsInt(options[0]) is int low && AsInt(options[1]) is int high && low <= high)
                    return new ViaMenu { Label = label, ShowIf = showIf, Address = address, Kind = ViaMenuKind.Range, RangeLow = low, RangeHigh = high };
                return Unsupported(address);
            case "toggle": return new ViaMenu { Label = label, ShowIf = showIf, Address = address, Kind = ViaMenuKind.Toggle };
            case "color": return new ViaMenu { Label = label, ShowIf = showIf, Address = address, Kind = ViaMenuKind.Color };
            case "keycode": return new ViaMenu { Label = label, ShowIf = showIf, Address = address, Kind = ViaMenuKind.Keycode };
            case "dropdown":
                if (options.ValueKind != JsonValueKind.Array) return Unsupported(address);
                var choices = new List<ViaMenuChoice>();
                var index = 0;
                foreach (var item in options.EnumerateArray())
                {
                    if (item.ValueKind == JsonValueKind.String) choices.Add(new ViaMenuChoice(item.GetString() ?? "", index));
                    else if (item.ValueKind == JsonValueKind.Array && item.GetArrayLength() == 2 && item[0].ValueKind == JsonValueKind.String && AsInt(item[1]) is int v)
                        choices.Add(new ViaMenuChoice(item[0].GetString() ?? "", v));
                    index++;
                }
                return choices.Count == 0 ? Unsupported(address) : new ViaMenu { Label = label, ShowIf = showIf, Address = address, Kind = ViaMenuKind.Dropdown, Choices = choices };
            default: return Unsupported(address);
        }
    }

    private static int? AsInt(JsonElement e) => e.ValueKind == JsonValueKind.Number && e.TryGetDouble(out var d) ? (int)d : null;

    // ---- value bytes

    /// <summary>The value as the keyboard stores it (big-endian when it takes two bytes).</summary>
    public byte[] Encode(int value)
    {
        var v = (ushort)Math.Clamp(value, 0, ushort.MaxValue);
        return ValueSize == 2 ? new[] { (byte)(v >> 8), (byte)(v & 0xFF) } : new[] { (byte)(v & 0xFF) };
    }

    public int? Decode(byte[] bytes)
    {
        if (ValueSize == 0 || bytes.Length < ValueSize) return null;
        return ValueSize == 2 ? bytes[0] << 8 | bytes[1] : bytes[0];
    }
}

/// <summary>
/// Evaluates a menu entry's <c>showIf</c>: a small expression over other controls' values, written <c>{name}</c>, such as
/// <c>{id_effect} != 0 &amp;&amp; {id_effect} != 35</c>.
/// </summary>
public static class ViaMenuCondition
{
    public static bool IsShown(string? expression, IReadOnlyDictionary<string, int> values)
    {
        if (string.IsNullOrWhiteSpace(expression)) return true;
        var parser = new Parser(expression, values);
        var result = parser.ParseOr();
        // An expression that cannot be read shows the entry.
        if (result == null || !parser.AtEnd) return true;
        return result != 0;
    }

    /// <summary>The control names an expression looks at, so a page knows which controls changing may show or hide others.</summary>
    public static IReadOnlyList<string> Names(string? expression)
    {
        var names = new List<string>();
        if (string.IsNullOrEmpty(expression)) return names;
        var i = 0;
        while (i < expression.Length)
        {
            var open = expression.IndexOf('{', i);
            if (open < 0) break;
            var close = expression.IndexOf('}', open);
            if (close < 0) break;
            names.Add(expression.Substring(open + 1, close - open - 1));
            i = close + 1;
        }
        return names;
    }

    private sealed class Parser
    {
        private readonly string text;
        private readonly IReadOnlyDictionary<string, int> values;
        private int i;

        public Parser(string text, IReadOnlyDictionary<string, int> values) { this.text = text; this.values = values; }

        public bool AtEnd { get { Skip(); return i >= text.Length; } }

        private void Skip() { while (i < text.Length && char.IsWhiteSpace(text[i])) i++; }

        private bool Take(string s)
        {
            Skip();
            if (i + s.Length > text.Length || string.CompareOrdinal(text, i, s, 0, s.Length) != 0) return false;
            i += s.Length;
            return true;
        }

        public double? ParseOr()
        {
            var left = ParseAnd();
            if (left == null) return null;
            while (Take("||"))
            {
                var right = ParseAnd();
                if (right == null) return null;
                left = (left != 0 || right != 0) ? 1 : 0;
            }
            return left;
        }

        private double? ParseAnd()
        {
            var left = ParseCompare();
            if (left == null) return null;
            while (Take("&&"))
            {
                var right = ParseCompare();
                if (right == null) return null;
                left = (left != 0 && right != 0) ? 1 : 0;
            }
            return left;
        }

        private static readonly string[] Operators = { "===", "!==", "==", "!=", ">=", "<=", ">", "<" };

        private double? ParseCompare()
        {
            var left = ParseSum();
            if (left == null) return null;
            foreach (var op in Operators)
            {
                if (!Take(op)) continue;
                var right = ParseSum();
                if (right == null) return null;
                return op switch
                {
                    "==" or "===" => left == right ? 1 : 0,
                    "!=" or "!==" => left != right ? 1 : 0,
                    ">=" => left >= right ? 1 : 0,
                    "<=" => left <= right ? 1 : 0,
                    ">" => left > right ? 1 : 0,
                    _ => left < right ? 1 : 0,
                };
            }
            return left;
        }

        private double? ParseSum()
        {
            var left = ParseUnary();
            if (left == null) return null;
            while (true)
            {
                if (Take("+")) { var r = ParseUnary(); if (r == null) return null; left += r; }
                else if (Take("-")) { var r = ParseUnary(); if (r == null) return null; left -= r; }
                else return left;
            }
        }

        private double? ParseUnary()
        {
            Skip();
            if (i < text.Length && text[i] == '!' && !(i + 1 < text.Length && text[i + 1] == '='))
            {
                i++;
                var v = ParseUnary();
                if (v == null) return null;
                return v == 0 ? 1 : 0;
            }
            if (Take("("))
            {
                var v = ParseOr();
                if (v == null || !Take(")")) return null;
                return v;
            }
            if (i < text.Length && text[i] == '{')
            {
                var close = text.IndexOf('}', i);
                if (close < 0) return null;
                var name = text.Substring(i + 1, close - i - 1);
                i = close + 1;
                return values.TryGetValue(name, out var found) ? found : 0;
            }
            var start = i;
            while (i < text.Length && (char.IsDigit(text[i]) || text[i] == '.')) i++;
            return double.TryParse(text.AsSpan(start, i - start), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : null;
        }
    }
}
