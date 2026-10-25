using System.Text.Json;
using Perch.Keyboards.Core;

namespace Perch.Sync.Core;

/// <summary>Where a waiting keyboard's macros are kept: not in the file with the rest (they can hold passwords), but in the secret store, encrypted for this Windows account.</summary>
public interface IMacroVault
{
    MacroBlob? Load(string kind);
    /// <summary>Keep these (or, with null, forget them).</summary>
    void Save(string kind, MacroBlob? macros);
}

/// <summary>
/// A keyboard's settings that arrived from a backup or another machine and are waiting for a decision. Perch never writes to a keyboard by itself: the person applies
/// them (through the verified restore path) or keeps what the keyboard has. <see cref="Item"/> is the <c>keyboard/&lt;id&gt;</c> item exactly as it arrived, so sending it back
/// changes nothing.
/// </summary>
public sealed record PendingKeyboard(JsonElement Item, string Source, DateTimeOffset Date, bool HasMacros)
{
    public KeyboardState? State => KeyboardState.FromElement(Item);
    public string Name => Item.Str("name") ?? "A keyboard";
}

/// <summary>The waiting keyboards, on disk (<c>sync\pending-keyboards.json</c>). The macros that came with one are kept separately in an <see cref="IMacroVault"/>.</summary>
public sealed class PendingKeyboardStore
{
    private readonly string? path;
    private readonly IMacroVault? vault;
    private readonly SortedDictionary<string, PendingKeyboard> items = new(StringComparer.Ordinal);
    private readonly Dictionary<string, MacroBlob> memoryMacros = new(StringComparer.Ordinal);
    private readonly object gate = new();

    public PendingKeyboardStore(string? path = null, IMacroVault? vault = null)
    {
        this.path = path; this.vault = vault;
        Load();
    }

    /// <summary>The waiting keyboards now, as a copy that is safe to walk while another thread decides one (a sync round runs on its own thread).</summary>
    public IReadOnlyDictionary<string, PendingKeyboard> Items { get { lock (gate) return new SortedDictionary<string, PendingKeyboard>(items, StringComparer.Ordinal); } }

    public MacroBlob? Macros(string kind)
    {
        lock (gate)
        {
            if (!items.TryGetValue(kind, out var p) || !p.HasMacros) return null;
            if (memoryMacros.TryGetValue(kind, out var m)) return m;
            return vault?.Load(kind);
        }
    }

    /// <summary>Keep this keyboard waiting, with the macros that came with it (null for none).</summary>
    public void Set(string kind, PendingKeyboard pending, MacroBlob? macros)
    {
        lock (gate)
        {
            items[kind] = pending with { HasMacros = macros != null };
            if (macros != null) memoryMacros[kind] = macros; else memoryMacros.Remove(kind);
            vault?.Save(kind, macros);
            Save();
        }
    }

    public bool Remove(string kind)
    {
        lock (gate)
        {
            if (!items.Remove(kind)) return false;
            memoryMacros.Remove(kind);
            vault?.Save(kind, null);
            Save();
            return true;
        }
    }

    private void Load()
    {
        if (path == null || !File.Exists(path)) return;
        try
        {
            var root = PerchJson.Parse(File.ReadAllBytes(path));
            if (root.ValueKind != JsonValueKind.Object) return;
            foreach (var p in root.EnumerateObject())
            {
                if (p.Value.Prop("state") is not { ValueKind: JsonValueKind.Object } state) continue;
                PerchJson.TryParseDate(p.Value.Str("date"), out var date);
                var has = p.Value.Prop("hasMacros") is { ValueKind: JsonValueKind.True };
                items[p.Name] = new PendingKeyboard(state.Clone(), p.Value.Str("source") ?? "another machine", date == default ? DateTimeOffset.UtcNow : date, has);
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { items.Clear(); }
    }

    private void Save()
    {
        if (path == null) return;
        try
        {
            if (items.Count == 0) { if (File.Exists(path)) File.Delete(path); return; }
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
            var o = new System.Text.Json.Nodes.JsonObject();
            foreach (var (k, v) in items)
                o[k] = PerchJson.Obj(("state", PerchJson.Node(v.Item)), ("source", v.Source), ("date", PerchJson.FormatDate(v.Date)), ("hasMacros", v.HasMacros));
            var temp = path + ".tmp";
            File.WriteAllBytes(temp, PerchJson.WriteBytes(PerchJson.ToElement(o)));
            File.Move(temp, path, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { /* a waiting keyboard only costs the person one more look at it */ }
    }
}
