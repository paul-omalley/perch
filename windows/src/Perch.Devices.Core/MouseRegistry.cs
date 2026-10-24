using System.Text.Json;
using System.Text.Json.Serialization;
using Perch.Core.Config;

namespace Perch.Devices.Core;

/// <summary>What Perch knows about a mouse it was not built around (the Mac's DeviceTraits, same JSON).</summary>
public sealed class MouseTraits
{
    public string Name { get; set; } = "";
    public string Maker { get; set; } = "";
    public int VendorID { get; set; }
    public int ProductID { get; set; }
    /// <summary>"logitech", "elecom", "keyboard" or "other".</summary>
    public string Family { get; set; } = "other";
    public int ButtonCount { get; set; } = 3;
    public bool HasScrollWheel { get; set; } = true;
    public bool IsTrackball { get; set; }
    public List<string> ButtonNames { get; set; } = new();
    public string? Photo { get; set; }
    /// <summary>Where the details came from ("USB", "ELECOM Mouse Assistant's catalogue", "chosen by you").</summary>
    public string Source { get; set; } = "USB";
    public Dictionary<string, double[]>? Pins { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

/// <summary>
/// The mice Perch has seen, so a mouse that is unplugged still shows as "not connected", and the mice the person chose to hide.
/// Same file shape as the Mac's devices.json: <c>{"order":[...],"devices":{kind:traits},"ignored":[...]}</c>.
/// </summary>
public sealed class MouseRegistry
{
    internal sealed class FileShape
    {
        public List<string> Order { get; set; } = new();
        public Dictionary<string, MouseTraits> Devices { get; set; } = new();
        public List<string>? Ignored { get; set; }
        [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
    }

    private FileShape data = new();

    /// <summary>The file could not be read, so this run starts empty and the file should be left as it is rather than overwritten.</summary>
    public bool Damaged { get; private set; }

    public IReadOnlyList<string> Order => data.Order;
    public IReadOnlyList<string> Ignored => data.Ignored ?? new List<string>();

    public static MouseRegistry Load(string? json)
    {
        var r = new MouseRegistry();
        if (string.IsNullOrWhiteSpace(json)) return r;
        try
        {
            var shape = ConfigJson.Deserialize<FileShape>(json);
            if (shape != null)
            {
                shape.Order ??= new List<string>();
                shape.Devices ??= new Dictionary<string, MouseTraits>();
                r.data = shape;
                // Anything in the table but not in the order list still counts (the Mac's load does the same).
                foreach (var k in shape.Devices.Keys.Where(k => !shape.Order.Contains(k)).OrderBy(k => k, StringComparer.Ordinal)) shape.Order.Add(k);
                shape.Order.RemoveAll(k => !shape.Devices.ContainsKey(k));
            }
        }
        catch (JsonException) { r.Damaged = true; }
        return r;
    }

    public string ToJson()
    {
        data.Ignored = data.Ignored is { Count: > 0 } ? data.Ignored.OrderBy(k => k, StringComparer.Ordinal).ToList() : null;
        return ConfigJson.Serialize(data);
    }

    public MouseTraits? Get(string kind) => data.Devices.GetValueOrDefault(kind);

    public bool IsIgnored(string kind) => data.Ignored?.Contains(kind) == true;

    /// <summary>Add or replace a mouse. Returns true if anything changed.</summary>
    public bool Register(string kind, MouseTraits traits)
    {
        var old = data.Devices.GetValueOrDefault(kind);
        if (old != null && Same(old, traits)) return false;
        if (old == null) data.Order.Add(kind);
        data.Devices[kind] = traits;
        return true;
    }

    /// <summary>Where a mouse sits in the order, or -1 when it is not known (to put it back in the same place after a Forget is undone).</summary>
    public int IndexOf(string kind) => data.Order.IndexOf(kind);

    /// <summary>Put a forgotten mouse back: its details, its place in the order and whether it was hidden. False if it is known again already.</summary>
    public bool Restore(string kind, MouseTraits traits, int index, bool ignored)
    {
        if (data.Devices.ContainsKey(kind)) return false;
        data.Devices[kind] = traits;
        data.Order.Insert(Math.Clamp(index, 0, data.Order.Count), kind);
        if (ignored) Ignore(kind);
        return true;
    }

    public bool Forget(string kind)
    {
        var had = data.Devices.Remove(kind);
        data.Order.Remove(kind);
        return had;
    }

    public bool Ignore(string kind)
    {
        data.Ignored ??= new List<string>();
        if (data.Ignored.Contains(kind)) return false;
        data.Ignored.Add(kind);
        return true;
    }

    public bool Unignore(string kind) => data.Ignored?.Remove(kind) == true;

    private static bool Same(MouseTraits a, MouseTraits b) =>
        a.Name == b.Name && a.Maker == b.Maker && a.VendorID == b.VendorID && a.ProductID == b.ProductID && a.Family == b.Family &&
        a.ButtonCount == b.ButtonCount && a.HasScrollWheel == b.HasScrollWheel && a.IsTrackball == b.IsTrackball && a.Photo == b.Photo &&
        a.Source == b.Source && a.ButtonNames.SequenceEqual(b.ButtonNames);
}
