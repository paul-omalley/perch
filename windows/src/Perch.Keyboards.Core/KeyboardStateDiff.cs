namespace Perch.Keyboards.Core;

/// <summary>One difference between two keyboard states, in words a person can read. Macro text is never part of one.</summary>
public sealed record StateChange(string Area, string Text);

/// <summary>Names a state's diff needs from the app: a keyboard's own keycodes, its menu control titles, and which system its keys are named for.</summary>
public sealed class KeyboardDiffNaming
{
    public IReadOnlyList<string> CustomKeycodes { get; init; } = Array.Empty<string>();
    public IReadOnlyDictionary<string, string> MenuTitles { get; init; } = new Dictionary<string, string>();
    public KeyNaming Naming { get; init; } = KeyNaming.Windows;
}

/// <summary>What changed between two states of one keyboard (the Mac's <c>SnapshotDiff.keyboard</c>). Pure: it never talks to a keyboard.</summary>
public static class KeyboardStateDiff
{
    public static List<StateChange> Between(KeyboardState a, KeyboardState b, KeyboardDiffNaming? naming = null)
    {
        var n = naming ?? new KeyboardDiffNaming();
        var list = new List<StateChange>();
        string Key(ushort code) { var main = QmkKeycode.Label(code, n.CustomKeycodes, n.Naming).Main; return string.IsNullOrEmpty(main) ? "none" : main; }

        if ((a.Layers, a.Rows, a.Cols) != (b.Layers, b.Rows, b.Cols))
            list.Add(new("Keys", $"The keyboard's shape changed ({a.Layers} layers of {a.Rows} by {a.Cols}, now {b.Layers} of {b.Rows} by {b.Cols}), so its keys cannot be compared."));
        else
        {
            var per = Math.Max(1, a.Rows * a.Cols);
            for (var i = 0; i < Math.Min(a.Codes.Count, b.Codes.Count); i++)
            {
                if (a.Codes[i] == b.Codes[i]) continue;
                var layer = i / per; var pos = i % per;
                list.Add(new("Keys", $"Layer {layer}, row {pos / Math.Max(1, a.Cols)}, column {pos % Math.Max(1, a.Cols)}: {Key(a.Codes[i])} to {Key(b.Codes[i])}"));
            }
        }
        if (a.NativeActions != null && b.NativeActions != null) list.AddRange(NativeChanges(a.NativeActions, b.NativeActions, n.Naming));
        if (a.Encoders != null && b.Encoders != null && a.Encoders.Count == b.Encoders.Count && a.Layers > 0)
        {
            var perKnob = a.Layers * 2;
            for (var i = 0; i < a.Encoders.Count; i++)
            {
                if (a.Encoders[i] == b.Encoders[i]) continue;
                var knob = i / perKnob; var layer = (i % perKnob) / 2; var turn = i % 2 == 0 ? "left" : "right";
                list.Add(new("Knob", $"Layer {layer}, knob {knob + 1} turn {turn}: {Key(a.Encoders[i])} to {Key(b.Encoders[i])}"));
            }
        }
        foreach (var name in a.MenuValues.Keys.Union(b.MenuValues.Keys).Where(k => k != KeyboardState.SwitchSetting).OrderBy(k => k, StringComparer.Ordinal))
        {
            a.MenuValues.TryGetValue(name, out var x); b.MenuValues.TryGetValue(name, out var y);
            var had = a.MenuValues.ContainsKey(name); var has = b.MenuValues.ContainsKey(name);
            if (had == has && x == y) continue;
            var title = n.MenuTitles.TryGetValue(name, out var t) ? t : name.Replace("id_", "", StringComparison.Ordinal);
            list.Add(new("Lighting and settings", $"{title}: {(had ? x.ToString() : "unknown")} to {(has ? y.ToString() : "unknown")}"));
        }
        if (!a.LayoutOptions.SequenceEqual(b.LayoutOptions))
            list.Add(new("Layout", $"Layout choices [{string.Join(", ", a.LayoutOptions)}] to [{string.Join(", ", b.LayoutOptions)}]"));
        if (a.Keychron != null && b.Keychron != null && !a.Keychron.SameAs(b.Keychron))
        {
            var ka = a.Keychron; var kb = b.Keychron;
            if (ka.DebounceType != kb.DebounceType || ka.DebounceMilliseconds != kb.DebounceMilliseconds)
                list.Add(new("Keychron", $"Debounce: {Debounce(ka)} to {Debounce(kb)}"));
            if (ka.SnapClicks.Count != kb.SnapClicks.Count || ka.SnapClicks.Zip(kb.SnapClicks).Any(p => !p.First.SequenceEqual(p.Second)))
                list.Add(new("Keychron", "Snap click pairs changed"));
            if (ka.BacklightSeconds != kb.BacklightSeconds || ka.SleepSeconds != kb.SleepSeconds)
                list.Add(new("Keychron", $"Wireless power saving: backlight {Seconds(ka.BacklightSeconds)}, sleep {Seconds(ka.SleepSeconds)} to backlight {Seconds(kb.BacklightSeconds)}, sleep {Seconds(kb.SleepSeconds)}"));
        }
        return list;
    }

    private static string Seconds(int? s) => s is int v ? $"{v} s" : "unknown";

    private static string Debounce(KeychronSnapshot k) =>
        k.DebounceType is int t && k.DebounceMilliseconds is int ms
            ? $"{(Enum.IsDefined(typeof(Keychron.DebounceType), (byte)Math.Clamp(t, 0, 255)) ? Keychron.Label((Keychron.DebounceType)(byte)Math.Clamp(t, 0, 255)) : "type " + t)}, {ms} ms"
            : "unknown";

    /// <summary>Native key actions that differ, as words ("Layer 0, row 1, column 2: a native action to a normal key").</summary>
    private static IEnumerable<StateChange> NativeChanges(List<NativeActionEntry> a, List<NativeActionEntry> b, KeyNaming naming)
    {
        string Name(NativeActionEntry? e)
        {
            if (e == null) return "a normal key";
            try
            {
                var bytes = Convert.FromHexString((e.Hex ?? "").Trim());
                return RmkCodec.Decode(bytes) is { } action ? RmkLabels.Name(action, naming) : $"a native action ({bytes.Length} bytes)";
            }
            catch (FormatException) { return "a native action"; }
        }
        var before = a.GroupBy(e => (e.Layer, e.Row, e.Col)).ToDictionary(g => g.Key, g => g.First());
        var after = b.GroupBy(e => (e.Layer, e.Row, e.Col)).ToDictionary(g => g.Key, g => g.First());
        foreach (var pos in before.Keys.Union(after.Keys).OrderBy(p => p.Layer).ThenBy(p => p.Row).ThenBy(p => p.Col))
        {
            before.TryGetValue(pos, out var x); after.TryGetValue(pos, out var y);
            if (string.Equals(x?.Hex, y?.Hex, StringComparison.OrdinalIgnoreCase)) continue;
            yield return new StateChange("Native actions", $"Layer {pos.Layer}, row {pos.Row}, column {pos.Col}: {Name(x)} to {Name(y)}");
        }
    }
}
