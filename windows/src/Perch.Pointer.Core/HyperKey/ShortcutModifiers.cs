namespace Perch.Pointer.Core.HyperKey;

public enum ShortcutModifier { Control, Option, Shift, Command }

/// <summary>Normalises and toggles the four modifier names shared with macOS (control, option, shift, command).</summary>
public static class ShortcutModifiers
{
    public static readonly IReadOnlyList<string> Hyper = new[] { "control", "option", "shift", "command" };

    private static readonly ShortcutModifier[] Order =
    {
        ShortcutModifier.Control, ShortcutModifier.Option, ShortcutModifier.Shift, ShortcutModifier.Command,
    };

    public static string RawValue(this ShortcutModifier m) => m switch
    {
        ShortcutModifier.Control => "control",
        ShortcutModifier.Option => "option",
        ShortcutModifier.Shift => "shift",
        ShortcutModifier.Command => "command",
        _ => "control",
    };

    public static string Title(this ShortcutModifier m) => m switch
    {
        ShortcutModifier.Control => "Ctrl",
        ShortcutModifier.Option => "Alt",
        ShortcutModifier.Shift => "Shift",
        ShortcutModifier.Command => "Win",
        _ => "Ctrl",
    };

    private static ShortcutModifier? Fold(string name) => name.Trim().ToLowerInvariant() switch
    {
        "control" or "ctrl" => ShortcutModifier.Control,
        "option" or "alt" => ShortcutModifier.Option,
        "shift" => ShortcutModifier.Shift,
        "command" or "cmd" or "win" or "windows" => ShortcutModifier.Command,
        _ => null,
    };

    public static List<string> Normalised(IEnumerable<string>? names)
    {
        var known = new HashSet<ShortcutModifier>();
        var extra = new List<string>();
        if (names != null)
        {
            foreach (var raw in names)
            {
                if (Fold(raw) is { } m) known.Add(m);
                else
                {
                    var lower = raw.Trim().ToLowerInvariant();
                    if (!string.IsNullOrEmpty(lower) && !extra.Contains(lower, StringComparer.Ordinal))
                        extra.Add(lower);
                }
            }
        }
        var outList = Order.Where(known.Contains).Select(RawValue).ToList();
        outList.AddRange(extra);
        return outList;
    }

    public static bool Contains(IEnumerable<string>? names, ShortcutModifier modifier) =>
        names != null && names.Any(n => Fold(n) == modifier);

    public static List<string> Toggled(IEnumerable<string>? names, ShortcutModifier modifier)
    {
        var list = names?.ToList() ?? new List<string>();
        var known = list.Select(Fold).Where(m => m != null).Select(m => m!.Value).ToHashSet();
        if (!known.Add(modifier)) known.Remove(modifier);
        var extra = Normalised(list).Where(n => Fold(n) == null).ToList();
        var outList = Order.Where(known.Contains).Select(RawValue).ToList();
        outList.AddRange(extra);
        return outList;
    }

    public static bool IsHyper(IEnumerable<string>? names) =>
        Normalised(names).SequenceEqual(Hyper, StringComparer.Ordinal);

    public static List<string> TogglingHyper(IEnumerable<string>? names)
    {
        var list = names?.ToList() ?? new List<string>();
        var knownCount = list.Select(Fold).Where(m => m != null).Select(m => m!.Value).Distinct().Count();
        var extra = Normalised(list).Where(n => Fold(n) == null).ToList();
        return knownCount == Order.Length ? extra : Hyper.Concat(extra).ToList();
    }
}
