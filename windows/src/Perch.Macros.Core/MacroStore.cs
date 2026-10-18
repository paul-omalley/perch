using System.Text.Json;
using Perch.Core.Config;

namespace Perch.Macros.Core;

/// <summary>Where a binding refers to a macro, and whether that macro exists.</summary>
public sealed record MacroReference(string MacroId, string? Device, string? App, Trigger Trigger, bool Exists);

/// <summary>Reads and writes the <c>macros</c> section of the config, and finds the bindings that use them.</summary>
public static class MacroStore
{
    public const string Section = "macros";

    /// <summary>
    /// All stored macros, in file order. A macro that cannot be read (a field of the wrong kind) comes back as an
    /// <see cref="Macro.IsUnreadable"/> placeholder that is written back exactly as it was, so a save never loses it.
    /// </summary>
    public static List<Macro> Read(AppConfig config)
    {
        var raw = config.GetSection<List<JsonElement>>(Section);
        var list = new List<Macro>();
        if (raw == null) return list;
        foreach (var el in raw)
        {
            try
            {
                var m = el.Deserialize<Macro>(ConfigJson.Options);
                if (m == null) throw new JsonException("empty");
                list.Add(m);
            }
            catch (Exception e) when (e is JsonException or InvalidOperationException)
            {
                string id = "", name = "Unreadable macro";
                if (el.ValueKind == JsonValueKind.Object)
                {
                    if (el.TryGetProperty("id", out var i) && i.ValueKind == JsonValueKind.String) id = i.GetString() ?? "";
                    if (el.TryGetProperty("name", out var n) && n.ValueKind == JsonValueKind.String) name = n.GetString() ?? name;
                }
                list.Add(new Macro { Id = id, Name = name, UnreadableOriginal = el.Clone() });
            }
        }
        return list;
    }

    /// <summary>True if there is a <c>macros</c> section that is not an array. It is left alone rather than replaced.</summary>
    public static bool SectionIsUnreadable(AppConfig config) =>
        config.Extra != null && config.Extra.TryGetValue(Section, out var el) && el.ValueKind is not (JsonValueKind.Array or JsonValueKind.Null or JsonValueKind.Undefined);

    /// <summary>Put the macros into the config's <c>macros</c> section. The rest of the config is untouched.</summary>
    public static void Write(AppConfig config, IEnumerable<Macro> macros)
    {
        var elements = new List<JsonElement>();
        foreach (var m in macros)
            elements.Add(m.UnreadableOriginal ?? JsonSerializer.SerializeToElement(m, ConfigJson.Options));
        config.SetSection(Section, elements);
    }

    /// <summary>
    /// A copy of the config with the macros changed by <paramref name="change"/>. Edit a copy and hand it to the host; never the live config.
    /// </summary>
    public static AppConfig Edit(AppConfig current, Action<List<Macro>> change)
    {
        var copy = ConfigStore.Decode(ConfigStore.Encode(current));
        var macros = Read(copy);
        change(macros);
        Write(copy, macros);
        return copy;
    }

    public static Macro? Find(AppConfig config, string? id) => Find(Read(config), id);

    public static Macro? Find(IEnumerable<Macro> macros, string? id) =>
        string.IsNullOrEmpty(id) ? null : macros.FirstOrDefault(m => string.Equals(m.Id, id, StringComparison.OrdinalIgnoreCase));

    public static string NewId() => Guid.NewGuid().ToString("D").ToLowerInvariant();

    public static Macro NewMacro(IEnumerable<string> takenNames) => new()
    {
        Id = NewId(),
        Name = UniqueName("New macro", takenNames),
        Mode = MacroModes.Once,
        IfRunning = MacroIfRunning.Ignore,
    };

    /// <summary>A copy with a new id and a name such as "Sign off copy".</summary>
    public static Macro Duplicate(Macro source, IEnumerable<string> takenNames)
    {
        var copy = source.Clone();
        copy.UnreadableOriginal = null;
        copy.Id = NewId();
        copy.Name = UniqueName((string.IsNullOrWhiteSpace(source.Name) ? "Macro" : source.Name.Trim()) + " copy", takenNames);
        return copy;
    }

    public static string UniqueName(string baseName, IEnumerable<string> existing)
    {
        var taken = new HashSet<string>(existing.Select(n => n.Trim()), StringComparer.OrdinalIgnoreCase);
        if (!taken.Contains(baseName)) return baseName;
        for (var i = 2; ; i++)
        {
            var candidate = $"{baseName} {i}";
            if (!taken.Contains(candidate)) return candidate;
        }
    }

    /// <summary>The name to show for a macro in a list or picker.</summary>
    public static string DisplayName(Macro m) => string.IsNullOrWhiteSpace(m.Name) ? "Untitled macro" : m.Name.Trim();

    // ---- bindings that run macros

    /// <summary>Every binding in the config (any device, any app) whose action runs a macro, including the halves of a short and long press.</summary>
    public static List<MacroReference> References(AppConfig config)
    {
        var known = new HashSet<string>(Read(config).Select(m => m.Id), StringComparer.OrdinalIgnoreCase);
        var result = new List<MacroReference>();
        foreach (var b in config.Bindings) Collect(b, null, null, known, result);
        foreach (var p in config.Profiles)
            foreach (var b in p.Bindings) Collect(b, p.Device, p.App, known, result);
        return result;
    }

    /// <summary>The bindings whose macro is not in the config (deleted, or never synced here).</summary>
    public static List<MacroReference> MissingReferences(AppConfig config) => References(config).Where(r => !r.Exists).ToList();

    /// <summary>How many bindings run this macro.</summary>
    public static int UseCount(AppConfig config, string macroId) =>
        References(config).Count(r => string.Equals(r.MacroId, macroId, StringComparison.OrdinalIgnoreCase));

    private static void Collect(ButtonBinding b, string? device, string? app, HashSet<string> known, List<MacroReference> result)
    {
        foreach (var spec in Specs(b.Action))
            if (spec.Kind == MacroKinds.Kind)
            {
                var id = spec.Target ?? "";
                result.Add(new MacroReference(id, device, app, b.Trigger, known.Contains(id)));
            }
    }

    private static IEnumerable<ActionSpec> Specs(ActionSpec a)
    {
        yield return a;
        if (a.Press == null) yield break;
        foreach (var half in a.Press.Actions.Values)
            foreach (var inner in Specs(half)) yield return inner;
    }

    /// <summary>What to call a macro action in the action picker: "Run macro: Sign off", or "Macro not found".</summary>
    public static string Title(AppConfig config, ActionSpec action)
    {
        if (action.Kind != MacroKinds.Kind) return action.Kind;
        var m = Find(config, action.Target);
        return m == null ? "Macro not found" : "Run macro: " + DisplayName(m);
    }
}
