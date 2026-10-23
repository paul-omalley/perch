namespace Perch.Keyboards.Core;

/// <summary>A matrix position that the current layout options do not draw a key for, though the keyboard still has a switch there.</summary>
public sealed record HiddenKey(ViaKey Key, int Group, int Choice, string OptionName, bool IsTrackball)
{
    public int Row => Key.Row;
    public int Col => Key.Col;

    /// <summary>"Trackball tap" for the ball's own key, else the position in words.</summary>
    public string Title => IsTrackball ? "Trackball tap" : $"Row {Row}, column {Col}";
}

/// <summary>
/// Layout options can hide keys (the Velvet's "Right trackball instead of key" hides matrix key 7,1). A hidden key is still bound to something and must stay editable,
/// so the pages draw it where it sits (when it is the trackball's tap key) or in a strip under the drawing (any other).
/// </summary>
public static class ViaHiddenKeys
{
    /// <summary>The keys the options in force hide, one per matrix position, in matrix order. A position that the options draw some other key at is not hidden.</summary>
    public static List<HiddenKey> Find(ViaDefinition definition, IReadOnlyList<int> options, VialExtras? extras = null)
    {
        var visible = definition.VisibleKeys(options).Select(k => (k.Row, k.Col)).ToHashSet();
        var found = new Dictionary<(int, int), HiddenKey>();
        foreach (var group in definition.OptionKeys.Keys.OrderBy(g => g))
        {
            var chosen = group < options.Count ? options[group] : 0;
            foreach (var (choice, keys) in definition.OptionKeys[group].OrderBy(c => c.Key))
            {
                if (choice == chosen) continue;
                foreach (var key in keys)
                {
                    if (key.Decal || key.Ei != null || visible.Contains((key.Row, key.Col)) || found.ContainsKey((key.Row, key.Col))) continue;
                    var name = group < definition.Labels.Count ? definition.Labels[group].Name : "";
                    found[(key.Row, key.Col)] = new HiddenKey(key, group, choice, name, MentionsTrackball(definition, extras, group));
                }
            }
        }
        return found.Values.OrderBy(h => h.Row).ThenBy(h => h.Col).ToList();
    }

    /// <summary>Does the hiding option's label, or a Vial setting linked to that option by <c>layoutOption</c>, talk about a trackball?</summary>
    public static bool MentionsTrackball(ViaDefinition definition, VialExtras? extras, int group)
    {
        static bool Has(string? s) => s != null && s.Contains("trackball", StringComparison.OrdinalIgnoreCase);
        if (group < definition.Labels.Count && (Has(definition.Labels[group].Name) || definition.Labels[group].Choices.Any(Has))) return true;
        return extras?.Settings.SelectMany(g => g.Fields).Any(f => f.LayoutOption == group && Has(f.Title)) == true;
    }
}
