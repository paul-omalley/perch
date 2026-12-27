using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Core.Config;

/// <summary>
/// What a control does while modifier keys are held. Kept in its own <c>modifierBindings</c> section rather than on
/// <see cref="ButtonBinding"/>, so a build that does not know it leaves it alone instead of running it as a plain click.
/// </summary>
public sealed class ModifierBinding
{
    public Trigger Trigger { get; set; }
    /// <summary>The Mac's names: control, option (Alt), shift, command (the Windows key).</summary>
    public List<string> Modifiers { get; set; } = new();
    public ActionSpec Action { get; set; } = new();
    /// <summary>For a chord: the button that must already be held. Such an entry has no modifiers.</summary>
    public Trigger? Hold { get; set; }
    public string? Device { get; set; }
    public string? App { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

public static class ModifierBindings
{
    public const string Section = "modifierBindings";
    public static readonly IReadOnlyList<string> Names = new[] { "control", "option", "shift", "command" };

    public static List<ModifierBinding> Read(AppConfig config) => config.GetSection<List<ModifierBinding>>(Section) ?? new();

    public static void Write(AppConfig config, List<ModifierBinding> list) => config.SetSection(Section, list);

    /// <summary>
    /// The entries in force with exactly these modifiers held, one per trigger. As with plain bindings, device and app together
    /// beat the app, which beats the device, which beats everywhere.
    /// </summary>
    public static IEnumerable<ModifierBinding> Match(IEnumerable<ModifierBinding> all, string? device, string? app, IReadOnlyCollection<string> held)
    {
        if (held.Count == 0) return Array.Empty<ModifierBinding>();
        return all
            .Where(b => b.Action != null && b.Modifiers is { Count: > 0 } && b.Modifiers.Distinct().Count() == held.Count && b.Modifiers.All(held.Contains))
            .Where(b => (b.Device == null || b.Device == device) && (b.App == null || b.App == app))          
            .GroupBy(b => b.Trigger)
            .Select(g => g.OrderByDescending(b => (b.App != null ? 2 : 0) + (b.Device != null ? 1 : 0)).First());
    }

    /// <summary>The buttons that start a chord here. Their own action waits for the release, so the second button can be pressed.</summary>
    public static IReadOnlyCollection<Trigger> Starters(IEnumerable<ModifierBinding> all, string? device, string? app) =>
        Chords(all, device, app).Select(b => b.Hold!).ToHashSet();

    /// <summary>The chord entries whose held button is down, one per second trigger, narrowest scope first.</summary>
    public static IEnumerable<ModifierBinding> MatchChords(IEnumerable<ModifierBinding> all, string? device, string? app, IReadOnlyCollection<Trigger> down) =>
        Chords(all, device, app).Where(b => down.Contains(b.Hold!))
            .GroupBy(b => b.Trigger)
            .Select(g => g.OrderByDescending(b => (b.App != null ? 2 : 0) + (b.Device != null ? 1 : 0)).First());

    private static IEnumerable<ModifierBinding> Chords(IEnumerable<ModifierBinding> all, string? device, string? app) =>
        all.Where(b => b.Hold != null && b.Hold != b.Trigger && b.Action != null && b.Modifiers is not { Count: > 0 })
           .Where(b => (b.Device == null || b.Device == device) && (b.App == null || b.App == app));

    /// <summary>The bindings in force with these modifiers held: the plain ones, with any modifier entry laid over them.</summary>
    public static ResolvedBindings Overlay(ResolvedBindings plain, IEnumerable<ModifierBinding> matches)
    {
        var map = plain.Pairs.ToDictionary(p => p.Key, p => p.Value);
        foreach (var m in matches)
        {
            if (m.Action.Kind == ActionKinds.Passthrough) map.Remove(m.Trigger);
            else map[m.Trigger] = new ButtonBinding(m.Trigger, m.Action);
        }
        return new ResolvedBindings(map);
    }
}
