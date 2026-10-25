using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Keyboards.Core;

namespace Perch.Sync.Core;

/// <summary>
/// The keyboards in a backup or the synced copy: the <c>keyboard/&lt;id&gt;</c> items, as the Mac writes them. This PC reports what each keyboard last showed (from its History) or,
/// if one arrived and has not been dealt with, that waiting copy (so not deciding never sends the old state back over the newer one), and it never writes a keyboard by itself: what
/// arrives is set aside as <see cref="PendingKeyboards"/> for the person to apply or decline. Pure: the keyboards feature and History are reached through the functions passed in.
/// </summary>
public static class KeyboardItems
{
    public const string Prefix = "keyboard/";

    public static bool Is(string key) => key.StartsWith(Prefix, StringComparison.Ordinal);
    public static string Kind(string key) => key[Prefix.Length..];
    public static string Key(string kind) => Prefix + kind;

    /// <summary>
    /// The keyboard items this PC reports. A keyboard that is waiting for a decision reports its waiting state. Otherwise a keyboard that has been read reports that: reusing the copy
    /// another machine last held (name and all) when it says the same thing, so a name that differs between the Mac and this PC is never mistaken for a change.
    /// </summary>
    public static Dictionary<string, JsonElement> Local(PendingKeyboardStore pending, IEnumerable<string> hardwareKinds, Func<string, KeyboardState?> hardware,
                                                         Func<string, string> title, IReadOnlyDictionary<string, JsonElement> held)
    {
        var items = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var (kind, p) in pending.Items) items[Key(kind)] = p.Item.Clone();
        foreach (var kind in hardwareKinds)
        {
            if (items.ContainsKey(Key(kind)) || hardware(kind) is not { } state) continue;
            held.TryGetValue(Key(kind), out var other);
            if (other.ValueKind == JsonValueKind.Object && KeyboardState.FromElement(other) is { } theirs && theirs.SameAs(state, KeyboardRestorePlan.RoundingTolerance)) items[Key(kind)] = other.Clone();
            else items[Key(kind)] = state.ToSyncElement(other.ValueKind == JsonValueKind.Object ? (other.Str("name") ?? title(kind)) : title(kind));
        }
        return items;
    }

    /// <summary>
    /// Put keyboard items from a backup or another machine aside for a decision (the Mac's <c>PerchItems.apply</c>): one that says what the keyboard already holds clears any waiting copy,
    /// one that is already waiting is left, and anything else becomes (or replaces) a waiting keyboard. Returns the keyboards now waiting because of this. Macros that came with it
    /// (a sealed backup) wait with it.
    /// </summary>
    public static List<string> SetAside(IReadOnlyDictionary<string, JsonElement> items, PendingKeyboardStore pending, Func<string, KeyboardState?> hardware,
                                        string source, IReadOnlyDictionary<string, MacroBlob>? macros, DateTimeOffset now)
    {
        var waiting = new List<string>();
        foreach (var key in items.Keys.Where(Is).OrderBy(k => k, StringComparer.Ordinal))
        {
            var kind = Kind(key);
            if (KeyboardState.FromElement(items[key]) is not { } remote) continue;
            MacroBlob? withMacros = null;
            macros?.TryGetValue(kind, out withMacros);
            if (remote.SameAs(hardware(kind), KeyboardRestorePlan.RoundingTolerance) && withMacros == null) { pending.Remove(kind); continue; }
            pending.Items.TryGetValue(kind, out var existing);
            if (existing?.State?.SameAs(remote) == true && withMacros == null) continue;
            var keep = withMacros ?? (existing != null ? pending.Macros(kind) : null);
            pending.Set(kind, new PendingKeyboard(items[key].Clone(), source, now, keep != null), keep);
            waiting.Add(kind);
        }
        return waiting;
    }
}

/// <summary>
/// A mouse's name as sync carries it (<c>registry/&lt;id&gt;</c>): what it is called, its maker and its button names. Its ids, photo, pin positions and where it was learned from stay on
/// each machine. This PC applies a name that arrives to a mouse it knows, and reports a name only for a mouse another machine has already named, so a mouse named on one machine
/// shows its name on the other.
/// </summary>
public static class RegistryItems
{
    public const string Prefix = "registry/";

    public static bool Is(string key) => key.StartsWith(Prefix, StringComparison.Ordinal);
    public static string Kind(string key) => key[Prefix.Length..];
    public static string Key(string kind) => Prefix + kind;

    public sealed record Names(string Name, string Maker, IReadOnlyList<string> ButtonNames);

    public static Names? Read(JsonElement item)
    {
        if (item.ValueKind != JsonValueKind.Object || item.Str("name") is not { } name) return null;
        var buttons = item.Prop("buttonNames") is { ValueKind: JsonValueKind.Array } a
            ? a.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.String).Select(x => x.GetString() ?? "").ToList() : new List<string>();
        return new Names(name, item.Str("maker") ?? "", buttons);
    }

    /// <summary>The item as another machine held it, with this PC's name, maker and button names put over theirs (anything else in it is kept as it was).</summary>
    public static JsonElement Overlay(JsonElement held, Names mine)
    {
        var o = held.ValueKind == JsonValueKind.Object && PerchJson.Node(held) is JsonObject copy ? copy : new JsonObject();
        o["name"] = mine.Name; o["maker"] = mine.Maker;
        var arr = new JsonArray();
        foreach (var b in mine.ButtonNames) arr.Add(b);
        o["buttonNames"] = arr;
        return PerchJson.ToElement(o);
    }

    /// <summary>The names this PC reports: for each mouse another machine has named (it is in <paramref name="held"/>) and that this PC knows, this PC's own names.</summary>
    public static Dictionary<string, JsonElement> Local(IReadOnlyDictionary<string, JsonElement> held, Func<string, Names?> mine)
    {
        var items = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var (key, value) in held)
        {
            if (!Is(key) || mine(Kind(key)) is not { } names) continue;
            var theirs = Read(value);
            items[key] = theirs != null && theirs.Name == names.Name && theirs.Maker == names.Maker && theirs.ButtonNames.SequenceEqual(names.ButtonNames) ? value.Clone() : Overlay(value, names);
        }
        return items;
    }

    /// <summary>The names in these items that differ from what this PC holds for a mouse it knows: what to apply.</summary>
    public static List<(string Kind, Names Names)> ToApply(IReadOnlyDictionary<string, JsonElement> items, Func<string, Names?> mine)
    {
        var list = new List<(string, Names)>();
        foreach (var key in items.Keys.Where(Is).OrderBy(k => k, StringComparer.Ordinal))
        {
            var kind = Kind(key);
            if (mine(kind) is not { } have || Read(items[key]) is not { } want) continue;
            if (want.Name.Trim().Length == 0) continue;
            if (want.Name != have.Name || want.Maker != have.Maker || !want.ButtonNames.SequenceEqual(have.ButtonNames)) list.Add((kind, want));
        }
        return list;
    }
}
