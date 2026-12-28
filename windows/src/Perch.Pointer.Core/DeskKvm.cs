using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// Desk KVM Mode: DDC/CI monitor brightness, contrast and input source control, opt-in Logitech Easy-Switch host switching,
// and named Desk KVM presets. All types here are pure and platform-independent so they share one JSON contract with macOS
// (config section "deskKvm", sync item "global/deskKvm").

public static class DdcVcp
{
    public const byte Brightness = 0x10;
    public const byte Contrast = 0x12;
    public const byte InputSource = 0x60;
}

public sealed record DdcInputSource(int Code, string Id, string Name, IReadOnlyList<string> Aliases);

public static class DdcInputs
{
    public static readonly IReadOnlyList<DdcInputSource> All = new DdcInputSource[]
    {
        new(0x01, "vga1", "VGA 1", new[] { "vga", "vga-1", "vga 1" }),
        new(0x03, "dvi1", "DVI 1", new[] { "dvi", "dvi-1", "dvi 1" }),
        new(0x04, "dvi2", "DVI 2", new[] { "dvi-2", "dvi 2" }),
        new(0x0F, "dp1", "DisplayPort 1", new[] { "dp", "dp-1", "dp 1", "displayport", "displayport-1", "displayport 1" }),
        new(0x10, "dp2", "DisplayPort 2", new[] { "dp-2", "dp 2", "displayport-2", "displayport 2" }),
        new(0x11, "hdmi1", "HDMI 1", new[] { "hdmi", "hdmi-1", "hdmi 1" }),
        new(0x12, "hdmi2", "HDMI 2", new[] { "hdmi-2", "hdmi 2" }),
        new(0x13, "hdmi3", "HDMI 3", new[] { "hdmi-3", "hdmi 3" }),
        new(0x1B, "usbc", "USB-C", new[] { "usb-c", "usb c", "type-c", "thunderbolt", "dp-alt" }),
    };

    public static int? Parse(int code) => code is >= 0 and <= 255 ? code : null;

    public static int? Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var norm = text.Trim().ToLowerInvariant();
        foreach (var item in All)
        {
            if (item.Id == norm || item.Name.ToLowerInvariant() == norm || item.Aliases.Contains(norm))
                return item.Code;
        }
        if (norm.StartsWith("0x", StringComparison.Ordinal) &&
            int.TryParse(norm.AsSpan(2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var hex))
            return Parse(hex);
        if (int.TryParse(norm, NumberStyles.Integer, CultureInfo.InvariantCulture, out var dec))
            return Parse(dec);
        return null;
    }

    public static int? Parse(JsonNode? node)
    {
        if (node is not JsonValue v) return null;
        if (v.TryGetValue<string>(out var s)) return Parse(s);
        if (v.TryGetValue<int>(out var i)) return Parse(i);
        if (v.TryGetValue<long>(out var l) && l is >= 0 and <= 255) return (int)l;
        if (v.TryGetValue<double>(out var d) && d == Math.Truncate(d) && d is >= 0 and <= 255) return (int)d;
        return null;
    }

    public static string CanonicalId(int code) =>
        All.FirstOrDefault(x => x.Code == code)?.Id ?? $"0x{code:X2}";

    public static string Label(int code) =>
        All.FirstOrDefault(x => x.Code == code)?.Name ?? $"Input 0x{code:X2}";

    public static int ClampPercent(int value) => Math.Clamp(value, 0, 100);

    public static int ScalePercentToRaw(int percent, int max)
    {
        var clamped = ClampPercent(percent);
        var effectiveMax = max > 0 ? max : 100;
        return (int)Math.Round(clamped * effectiveMax / 100.0);
    }

    public static int ScaleRawToPercent(int raw, int max)
    {
        if (max <= 0) return ClampPercent(raw);
        return ClampPercent((int)Math.Round(raw * 100.0 / max));
    }
}

/// <summary>Pure DDC/CI I2C packet builder and reply parser (used directly on Apple Silicon IOAVService and tested on both platforms).</summary>
public static class DdcPacket
{
    public const byte ChipAddress = 0x37;
    public const byte DataAddress = 0x51;
    public const byte ReplySource = 0x6E;
    public const byte HostReplySeed = 0x50;

    public static byte[] BuildWrite(byte vcpCode, ushort value)
    {
        var hi = (byte)(value >> 8);
        var lo = (byte)(value & 0xFF);
        var checksum = (byte)(ReplySource ^ DataAddress ^ 0x84 ^ 0x03 ^ vcpCode ^ hi ^ lo);
        return new byte[] { 0x84, 0x03, vcpCode, hi, lo, checksum };
    }

    public static byte[] BuildRead(byte vcpCode)
    {
        var checksum = (byte)(ReplySource ^ DataAddress ^ 0x82 ^ 0x01 ^ vcpCode);
        return new byte[] { 0x82, 0x01, vcpCode, checksum };
    }

    public static (int Current, int Max)? ParseReadReply(byte[] reply, byte expectedVcp)
    {
        if (reply.Length < 11) return null;
        if (reply[0] != ReplySource || reply[2] != 0x02 || reply[3] != 0x00 || reply[4] != expectedVcp) return null;
        byte xor = HostReplySeed;
        for (var i = 0; i < 10; i++) xor ^= reply[i];
        if (xor != reply[10]) return null;
        var max = (reply[6] << 8) | reply[7];
        var current = (reply[8] << 8) | reply[9];
        if (expectedVcp == DdcVcp.InputSource) current &= 0xFF;
        return (current, max);
    }
}

public sealed class DeskKvmMonitorAction : IEquatable<DeskKvmMonitorAction>
{
    public string Display { get; set; } = "all";
    public int? Brightness { get; set; }
    public int? Contrast { get; set; }
    public string? Input { get; set; }

    public DeskKvmMonitorAction Clone() => new()
    {
        Display = Display,
        Brightness = Brightness,
        Contrast = Contrast,
        Input = Input,
    };

    public bool Equals(DeskKvmMonitorAction? o) =>
        o != null &&
        string.Equals(Display, o.Display, StringComparison.Ordinal) &&
        Brightness == o.Brightness &&
        Contrast == o.Contrast &&
        string.Equals(Input, o.Input, StringComparison.Ordinal);

    public override bool Equals(object? obj) => Equals(obj as DeskKvmMonitorAction);
    public override int GetHashCode() => HashCode.Combine(Display, Brightness, Contrast, Input);
}

public sealed class DeskKvmPreset : IEquatable<DeskKvmPreset>
{
    public static readonly IReadOnlyList<string> AllowedIcons = new[]
    {
        "display.2", "display", "sun.max", "moon", "bolt", "sparkles", "rectangle.connected.to.line.below",
    };

    public string Id { get; set; } = NewId();
    public string Name { get; set; } = "New preset";
    public string Icon { get; set; } = "display.2";
    public List<DeskKvmMonitorAction> Monitors { get; set; } = new();
    /// <summary>Optional 1-based Easy-Switch host channel (1 to 3). Requires DeskKvmSettings.AllowHostSwitch.</summary>
    public int? EasySwitchHost { get; set; }
    /// <summary>Optional device kind or name filter for Easy-Switch switching.</summary>
    public string? EasySwitchDevice { get; set; }

    [JsonIgnore]
    public string SafeIcon => AllowedIcons.Contains(Icon) ? Icon : "display.2";

    public static string NewId() => Guid.NewGuid().ToString("N")[..8];

    public DeskKvmPreset Clone() => new()
    {
        Id = Id,
        Name = Name,
        Icon = Icon,
        Monitors = Monitors.Select(m => m.Clone()).ToList(),
        EasySwitchHost = EasySwitchHost,
        EasySwitchDevice = EasySwitchDevice,
    };

    public string Summary()
    {
        var parts = new List<string>();
        foreach (var m in Monitors)
        {
            var items = new List<string>();
            if (m.Input != null && DdcInputs.Parse(m.Input) is { } code) items.Add(DdcInputs.Label(code));
            if (m.Brightness is { } b) items.Add($"Brightness {DdcInputs.ClampPercent(b)}%");
            if (m.Contrast is { } c) items.Add($"Contrast {DdcInputs.ClampPercent(c)}%");
            if (items.Count > 0) parts.Add(string.Join(", ", items));
        }
        if (EasySwitchHost is >= 1 and <= 3) parts.Add($"Channel {EasySwitchHost}");
        return parts.Count == 0 ? "No changes configured" : string.Join("; ", parts);
    }

    public bool Equals(DeskKvmPreset? o) =>
        o != null &&
        string.Equals(Id, o.Id, StringComparison.Ordinal) &&
        string.Equals(Name, o.Name, StringComparison.Ordinal) &&
        string.Equals(Icon, o.Icon, StringComparison.Ordinal) &&
        Monitors.SequenceEqual(o.Monitors) &&
        EasySwitchHost == o.EasySwitchHost &&
        string.Equals(EasySwitchDevice, o.EasySwitchDevice, StringComparison.Ordinal);

    public override bool Equals(object? obj) => Equals(obj as DeskKvmPreset);
    public override int GetHashCode() => HashCode.Combine(Id, Name, Icon, Monitors.Count, EasySwitchHost);
}

[JsonConverter(typeof(DeskKvmSettingsConverter))]
public sealed class DeskKvmSettings : IEquatable<DeskKvmSettings>
{
    public bool AllowHostSwitch { get; set; }
    public List<DeskKvmPreset> Presets { get; set; } = new();
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public DeskKvmSettings Clone() => new()
    {
        AllowHostSwitch = AllowHostSwitch,
        Presets = Presets.Select(p => p.Clone()).ToList(),
        Extra = TolerantJson.CloneExtra(Extra),
    };

    public bool Equals(DeskKvmSettings? o) =>
        o != null &&
        AllowHostSwitch == o.AllowHostSwitch &&
        Presets.SequenceEqual(o.Presets) &&
        TolerantJson.SameExtra(Extra, o.Extra);

    public override bool Equals(object? obj) => Equals(obj as DeskKvmSettings);
    public override int GetHashCode() => HashCode.Combine(AllowHostSwitch, Presets.Count);
}

internal sealed class DeskKvmSettingsConverter : JsonConverter<DeskKvmSettings>
{
    public override DeskKvmSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var s = new DeskKvmSettings();
        if (doc.RootElement.ValueKind != JsonValueKind.Object) return s;
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            switch (p.Name)
            {
                case "allowHostSwitch":
                    if (p.Value.ValueKind is JsonValueKind.True or JsonValueKind.False) s.AllowHostSwitch = p.Value.GetBoolean();
                    break;
                case "presets":
                    if (p.Value.ValueKind != JsonValueKind.Array) break;
                    foreach (var item in p.Value.EnumerateArray())
                    {
                        if (item.ValueKind != JsonValueKind.Object) continue;
                        if (ReadPreset(item) is { } preset) s.Presets.Add(preset);
                    }
                    break;
                default:
                    (s.Extra ??= new Dictionary<string, JsonElement>())[p.Name] = p.Value.Clone();
                    break;
            }
        }
        return s;
    }

    private static DeskKvmPreset? ReadPreset(JsonElement el)
    {
        var preset = new DeskKvmPreset();
        foreach (var p in el.EnumerateObject())
        {
            switch (p.Name)
            {
                case "id":
                    if (p.Value.ValueKind == JsonValueKind.String && p.Value.GetString() is { Length: > 0 } id) preset.Id = id;
                    break;
                case "name":
                    if (p.Value.ValueKind == JsonValueKind.String && p.Value.GetString() is { } name) preset.Name = name;
                    break;
                case "icon":
                    if (p.Value.ValueKind == JsonValueKind.String && p.Value.GetString() is { } icon) preset.Icon = icon;
                    break;
                case "easySwitchHost":
                    if (p.Value.ValueKind == JsonValueKind.Number && p.Value.TryGetInt32(out var host) && host is >= 1 and <= 3)
                        preset.EasySwitchHost = host;
                    break;
                case "easySwitchDevice":
                    if (p.Value.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(p.Value.GetString()))
                        preset.EasySwitchDevice = p.Value.GetString();
                    break;
                case "monitors":
                    if (p.Value.ValueKind != JsonValueKind.Array) break;
                    foreach (var mEl in p.Value.EnumerateArray())
                    {
                        if (mEl.ValueKind != JsonValueKind.Object) continue;
                        var m = new DeskKvmMonitorAction();
                        foreach (var mp in mEl.EnumerateObject())
                        {
                            switch (mp.Name)
                            {
                                case "display":
                                    if (mp.Value.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(mp.Value.GetString()))
                                        m.Display = mp.Value.GetString()!;
                                    break;
                                case "brightness":
                                    if (mp.Value.ValueKind == JsonValueKind.Number && mp.Value.TryGetInt32(out var b))
                                        m.Brightness = DdcInputs.ClampPercent(b);
                                    break;
                                case "contrast":
                                    if (mp.Value.ValueKind == JsonValueKind.Number && mp.Value.TryGetInt32(out var c))
                                        m.Contrast = DdcInputs.ClampPercent(c);
                                    break;
                                case "input":
                                    if (mp.Value.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(mp.Value.GetString()))
                                        m.Input = mp.Value.GetString();
                                    break;
                            }
                        }
                        preset.Monitors.Add(m);
                    }
                    break;
            }
        }
        return preset;
    }

    public override void Write(Utf8JsonWriter w, DeskKvmSettings s, JsonSerializerOptions options)
    {
        w.WriteStartObject();
        w.WriteBoolean("allowHostSwitch", s.AllowHostSwitch);
        w.WriteStartArray("presets");
        foreach (var preset in s.Presets)
        {
            w.WriteStartObject();
            w.WriteString("id", preset.Id);
            w.WriteString("name", preset.Name);
            w.WriteString("icon", preset.SafeIcon);
            w.WriteStartArray("monitors");
            foreach (var m in preset.Monitors)
            {
                w.WriteStartObject();
                w.WriteString("display", string.IsNullOrWhiteSpace(m.Display) ? "all" : m.Display);
                if (m.Brightness is { } b) w.WriteNumber("brightness", DdcInputs.ClampPercent(b));
                if (m.Contrast is { } c) w.WriteNumber("contrast", DdcInputs.ClampPercent(c));
                if (!string.IsNullOrWhiteSpace(m.Input)) w.WriteString("input", m.Input);
                w.WriteEndObject();
            }
            w.WriteEndArray();
            if (preset.EasySwitchHost is >= 1 and <= 3) w.WriteNumber("easySwitchHost", preset.EasySwitchHost.Value);
            if (!string.IsNullOrWhiteSpace(preset.EasySwitchDevice)) w.WriteString("easySwitchDevice", preset.EasySwitchDevice);
            w.WriteEndObject();
        }
        w.WriteEndArray();
        TolerantJson.WriteExtra(w, s.Extra);
        w.WriteEndObject();
    }
}

public sealed record DeskKvmMonitorSnapshot(
    string Id,
    string Name,
    bool IsPrimary,
    bool DdcSupported,
    int? Brightness = null,
    int? Contrast = null,
    int? InputCode = null,
    string? InputName = null,
    bool? Hdr = null)
{
    public JsonObject ToJson()
    {
        var o = new JsonObject
        {
            ["id"] = Id,
            ["name"] = Name,
            ["isPrimary"] = IsPrimary,
            ["ddcSupported"] = DdcSupported,
        };
        if (Brightness is { } b) o["brightness"] = b;
        if (Contrast is { } c) o["contrast"] = c;
        if (InputCode is { } code) o["inputCode"] = code;
        if (InputName != null) o["inputName"] = InputName;
        if (Hdr is { } hdr) o["hdr"] = hdr;
        return o;
    }

    public static DeskKvmMonitorSnapshot? FromJson(JsonNode? n)
    {
        if (n is not JsonObject o) return null;
        var id = o["id"]?.GetValue<string>();
        var name = o["name"]?.GetValue<string>();
        if (string.IsNullOrEmpty(id) || string.IsNullOrEmpty(name)) return null;
        return new DeskKvmMonitorSnapshot(
            id,
            name,
            o["isPrimary"]?.GetValue<bool>() ?? false,
            o["ddcSupported"]?.GetValue<bool>() ?? false,
            o["brightness"] is JsonValue bv && bv.TryGetValue<int>(out var b) ? b : null,
            o["contrast"] is JsonValue cv && cv.TryGetValue<int>(out var c) ? c : null,
            o["inputCode"] is JsonValue iv && iv.TryGetValue<int>(out var ic) ? ic : null,
            o["inputName"]?.GetValue<string>(), o["hdr"] is JsonValue h && h.TryGetValue<bool>(out var on) ? on : null);
    }
}

public sealed record DeskKvmEasySwitchHost(int Index, bool Paired, string BusTitle, string? Name);

public sealed record DeskKvmEasySwitchDevice(string Kind, string Name, int Count, int Current, IReadOnlyList<DeskKvmEasySwitchHost> Hosts);

public sealed record DeskKvmStatus(
    IReadOnlyList<DeskKvmMonitorSnapshot> Monitors,
    bool AllowHostSwitch,
    int PresetCount,
    string? LastPresetId = null,
    string? LastPresetName = null)
{
    public static readonly DeskKvmStatus Empty = new(Array.Empty<DeskKvmMonitorSnapshot>(), false, 0);

    public JsonObject ToJson()
    {
        var o = new JsonObject
        {
            ["monitors"] = new JsonArray(Monitors.Select(m => (JsonNode?)m.ToJson()).ToArray()),
            ["allowHostSwitch"] = AllowHostSwitch,
            ["presetCount"] = PresetCount,
        };
        if (LastPresetId != null) o["lastPresetId"] = LastPresetId;
        if (LastPresetName != null) o["lastPresetName"] = LastPresetName;
        return o;
    }

    public static DeskKvmStatus? FromJson(JsonNode? n)
    {
        if (n is not JsonObject o) return null;
        var monitors = new List<DeskKvmMonitorSnapshot>();
        if (o["monitors"] is JsonArray arr)
        {
            foreach (var item in arr)
                if (DeskKvmMonitorSnapshot.FromJson(item) is { } m) monitors.Add(m);
        }
        return new DeskKvmStatus(
            monitors,
            o["allowHostSwitch"]?.GetValue<bool>() ?? false,
            o["presetCount"] is JsonValue pv && pv.TryGetValue<int>(out var pc) ? pc : 0,
            o["lastPresetId"]?.GetValue<string>(),
            o["lastPresetName"]?.GetValue<string>());
    }
}

public static class DeskKvmNames
{
    public static DeskKvmPreset? Find(string? query, IReadOnlyList<DeskKvmPreset> presets)
    {
        var q = query?.Trim() ?? "";
        if (q.Length == 0) return null;
        var byId = presets.FirstOrDefault(p => string.Equals(p.Id, q, StringComparison.OrdinalIgnoreCase));
        if (byId != null) return byId;
        var exact = presets.FirstOrDefault(p => string.Equals(p.Name, q, StringComparison.OrdinalIgnoreCase));
        if (exact != null) return exact;
        var matches = presets.Where(p => p.Name.StartsWith(q, StringComparison.OrdinalIgnoreCase)).ToList();
        if (matches.Count == 1) return matches[0];
        var contains = presets.Where(p => p.Name.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();
        return contains.Count == 1 ? contains[0] : null;
    }

    public static string Unique(string baseName, IReadOnlyList<DeskKvmPreset> existing)
    {
        var names = existing.Select(p => p.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);
        if (!names.Contains(baseName)) return baseName;
        for (var i = 2; ; i++)
        {
            var candidate = $"{baseName} {i}";
            if (!names.Contains(candidate)) return candidate;
        }
    }
}

public static class DeskKvmPresets
{
    public static DeskKvmPreset SwitchToMac(IReadOnlyList<DeskKvmPreset> existing) => new()
    {
        Name = DeskKvmNames.Unique("Switch to Mac", existing),
        Icon = "display.2",
        Monitors = new List<DeskKvmMonitorAction> { new() { Display = "all", Input = "usbc" } },
        EasySwitchHost = 1,
    };

    public static DeskKvmPreset SwitchToPc(IReadOnlyList<DeskKvmPreset> existing) => new()
    {
        Name = DeskKvmNames.Unique("Switch to PC", existing),
        Icon = "display",
        Monitors = new List<DeskKvmMonitorAction> { new() { Display = "all", Input = "dp1" } },
        EasySwitchHost = 2,
    };

    public static DeskKvmPreset BrightDay(IReadOnlyList<DeskKvmPreset> existing) => new()
    {
        Name = DeskKvmNames.Unique("Bright Day", existing),
        Icon = "sun.max",
        Monitors = new List<DeskKvmMonitorAction> { new() { Display = "all", Brightness = 85, Contrast = 75 } },
    };

    public static DeskKvmPreset Evening(IReadOnlyList<DeskKvmPreset> existing) => new()
    {
        Name = DeskKvmNames.Unique("Evening", existing),
        Icon = "moon",
        Monitors = new List<DeskKvmMonitorAction> { new() { Display = "all", Brightness = 35, Contrast = 65 } },
    };
}

public enum DeskKvmStepKind { Brightness, Contrast, Input, EasySwitch }

public sealed record DeskKvmStep(
    DeskKvmStepKind Kind,
    string? DisplayId,
    string? DisplayName,
    int Value,
    string? DeviceKind = null);

public sealed record DeskKvmPlan(IReadOnlyList<DeskKvmStep> Steps, IReadOnlyList<string> Warnings);

public static class DeskKvmPlanner
{
    public static IReadOnlyList<DeskKvmMonitorSnapshot> ResolveMonitors(string? selector, IReadOnlyList<DeskKvmMonitorSnapshot> monitors)
    {
        var q = selector?.Trim() ?? "";
        var supported = monitors.Where(m => m.DdcSupported).ToList();
        if (q.Length == 0 || string.Equals(q, "all", StringComparison.OrdinalIgnoreCase) || q == "*")
            return supported.Count > 0 ? supported : monitors;
        var byId = monitors.FirstOrDefault(m => string.Equals(m.Id, q, StringComparison.OrdinalIgnoreCase));
        if (byId != null) return new[] { byId };
        var byExactName = monitors.Where(m => string.Equals(m.Name, q, StringComparison.OrdinalIgnoreCase)).ToList();
        if (byExactName.Count > 0) return byExactName;
        // Before substrings: "2" means the second monitor, not one with a 2 in its model name.
        if (int.TryParse(q, NumberStyles.Integer, CultureInfo.InvariantCulture, out var index) && index >= 1 && index <= monitors.Count)
            return new[] { monitors[index - 1] };
        var bySubstring = monitors.Where(m => m.Name.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();
        if (bySubstring.Count > 0) return bySubstring;
        return Array.Empty<DeskKvmMonitorSnapshot>();
    }

    /// <summary>
    /// Builds an execution plan that always puts DDC/CI monitor changes first and Logitech Easy-Switch host switching last,
    /// because switching Easy-Switch disconnects the mouse from this computer immediately.
    /// </summary>
    public static DeskKvmPlan Plan(DeskKvmPreset preset, IReadOnlyList<DeskKvmMonitorSnapshot> monitors, bool allowHostSwitch)
    {
        var steps = new List<DeskKvmStep>();
        var warnings = new List<string>();
        foreach (var action in preset.Monitors)
        {
            var targets = ResolveMonitors(action.Display, monitors);
            if (targets.Count == 0)
            {
                if (action.Brightness != null || action.Contrast != null || !string.IsNullOrWhiteSpace(action.Input))
                    warnings.Add($"No monitor matched \"{action.Display}\".");
                continue;
            }
            foreach (var target in targets)
            {
                if (!target.DdcSupported)
                {
                    warnings.Add($"{target.Name} does not support DDC/CI.");
                    continue;
                }
                if (action.Brightness is { } b)
                    steps.Add(new DeskKvmStep(DeskKvmStepKind.Brightness, target.Id, target.Name, DdcInputs.ClampPercent(b)));
                if (action.Contrast is { } c)
                    steps.Add(new DeskKvmStep(DeskKvmStepKind.Contrast, target.Id, target.Name, DdcInputs.ClampPercent(c)));
                if (!string.IsNullOrWhiteSpace(action.Input))
                {
                    if (DdcInputs.Parse(action.Input) is { } code)
                        steps.Add(new DeskKvmStep(DeskKvmStepKind.Input, target.Id, target.Name, code));
                    else
                        warnings.Add($"Unknown input source \"{action.Input}\".");
                }
            }
        }
        if (preset.EasySwitchHost is { } channel)
        {
            if (channel is < 1 or > 3)
                warnings.Add($"Easy-Switch channel {channel} is out of range (1 to 3).");
            else if (!allowHostSwitch)
                warnings.Add("Easy-Switch host switching was skipped because it is turned off in Desk KVM settings.");
            else
                steps.Add(new DeskKvmStep(DeskKvmStepKind.EasySwitch, null, null, channel, preset.EasySwitchDevice));
        }
        return new DeskKvmPlan(steps, warnings);
    }
}

/// <summary>A value read back after a write. It is compared in the monitor's own steps, which can be coarser than a percent.</summary>
public sealed record DdcCheck(bool Took, int Percent)
{
    public static DdcCheck From(int wantedPercent, int raw, int max)
    {
        var top = max > 0 ? max : 100;
        return new(Math.Abs(raw - DdcInputs.ScalePercentToRaw(wantedPercent, top)) <= Math.Max(1, top / 50), DdcInputs.ScaleRawToPercent(raw, top));
    }
}

public interface IDdcMonitorBridge
{
    IReadOnlyList<DeskKvmMonitorSnapshot> ReadMonitors();
    bool SetBrightness(string displayId, int percent);
    bool SetContrast(string displayId, int percent);
    bool SetInput(string displayId, int inputCode);
    /// <summary>Whether the monitor now holds what was written, and what it holds; null when the bridge cannot ask.</summary>
    DdcCheck? Check(string displayId, byte vcpCode, int wantedPercent) => null;
}

/// <summary>Executes Desk KVM monitor changes and presets (always DDC/CI first, opt-in Easy-Switch last).</summary>
public sealed class DeskKvmExecutor
{
    private readonly IDdcMonitorBridge bridge;
    private readonly Func<int, string?, bool, Task<(bool Ok, string Message)>> switchHost;

    public DeskKvmExecutor(IDdcMonitorBridge bridge, Func<int, string?, bool, Task<(bool Ok, string Message)>> switchHost)
    {
        this.bridge = bridge;
        this.switchHost = switchHost;
    }

    public IReadOnlyList<DeskKvmMonitorSnapshot> ReadMonitors() => bridge.ReadMonitors();

    public Task<(bool Ok, string Message, IReadOnlyList<DeskKvmMonitorSnapshot> Updated)> SetBrightnessAsync(
        int value, string? display, IReadOnlyList<DeskKvmMonitorSnapshot> cached)
    {
        var clamped = DdcInputs.ClampPercent(value);
        var targets = DeskKvmPlanner.ResolveMonitors(display, cached);
        if (targets.Count == 0)
            return Task.FromResult<(bool, string, IReadOnlyList<DeskKvmMonitorSnapshot>)>((false, "No matching monitor found.", cached));
        var updated = cached.ToList();
        var applied = 0;
        var ignored = new List<DeskKvmMonitorSnapshot>();
        foreach (var target in targets.Where(t => t.DdcSupported))
        {
            if (!bridge.SetBrightness(target.Id, clamped)) continue;
            var check = bridge.Check(target.Id, DdcVcp.Brightness, clamped);
            if (check is not { Took: false })
            {
                applied++;
                Replace(updated, target with { Brightness = clamped });
            }
            else
            {
                ignored.Add(target);
                Replace(updated, target with { Brightness = check.Percent });
            }
        }
        return Task.FromResult<(bool, string, IReadOnlyList<DeskKvmMonitorSnapshot>)>(
            applied > 0
                ? (true, $"Brightness set to {clamped}% on {applied} {(applied == 1 ? "monitor" : "monitors")}.{string.Concat(ignored.Select(m => " " + Ignored(m, "brightness")))}", updated)
                : (false, ignored.Count > 0 ? string.Join(" ", ignored.Select(m => Ignored(m, "brightness"))) : "No connected monitor accepted the brightness change over DDC/CI.", updated));
    }

    public Task<(bool Ok, string Message, IReadOnlyList<DeskKvmMonitorSnapshot> Updated)> SetContrastAsync(
        int value, string? display, IReadOnlyList<DeskKvmMonitorSnapshot> cached)
    {
        var clamped = DdcInputs.ClampPercent(value);
        var targets = DeskKvmPlanner.ResolveMonitors(display, cached);
        if (targets.Count == 0)
            return Task.FromResult<(bool, string, IReadOnlyList<DeskKvmMonitorSnapshot>)>((false, "No matching monitor found.", cached));
        var updated = cached.ToList();
        var applied = 0;
        var ignored = new List<DeskKvmMonitorSnapshot>();
        foreach (var target in targets.Where(t => t.DdcSupported))
        {
            if (!bridge.SetContrast(target.Id, clamped)) continue;
            var check = bridge.Check(target.Id, DdcVcp.Contrast, clamped);
            if (check is not { Took: false })
            {
                applied++;
                Replace(updated, target with { Contrast = clamped });
            }
            else
            {
                ignored.Add(target);
                Replace(updated, target with { Contrast = check.Percent });
            }
        }
        return Task.FromResult<(bool, string, IReadOnlyList<DeskKvmMonitorSnapshot>)>(
            applied > 0
                ? (true, $"Contrast set to {clamped}% on {applied} {(applied == 1 ? "monitor" : "monitors")}.{string.Concat(ignored.Select(m => " " + Ignored(m, "contrast")))}", updated)
                : (false, ignored.Count > 0 ? string.Join(" ", ignored.Select(m => Ignored(m, "contrast"))) : "No connected monitor accepted the contrast change over DDC/CI.", updated));
    }

    public Task<(bool Ok, string Message, IReadOnlyList<DeskKvmMonitorSnapshot> Updated)> SetInputAsync(
        int inputCode, string? display, IReadOnlyList<DeskKvmMonitorSnapshot> cached)
    {
        var targets = DeskKvmPlanner.ResolveMonitors(display, cached);
        if (targets.Count == 0)
            return Task.FromResult<(bool, string, IReadOnlyList<DeskKvmMonitorSnapshot>)>((false, "No matching monitor found.", cached));
        var label = DdcInputs.Label(inputCode);
        var updated = cached.ToList();
        var applied = 0;
        foreach (var target in targets.Where(t => t.DdcSupported))
        {
            if (bridge.SetInput(target.Id, inputCode))
            {
                applied++;
                Replace(updated, target with { InputCode = inputCode, InputName = label });
            }
        }
        return Task.FromResult<(bool, string, IReadOnlyList<DeskKvmMonitorSnapshot>)>(
            applied > 0
                ? (true, $"Switched {applied} {(applied == 1 ? "monitor" : "monitors")} to {label}.", updated)
                : (false, $"No connected monitor accepted switching to {label} over DDC/CI.", updated));
    }

    public Task<(bool Ok, string Message)> SwitchHostAsync(int channel, string? deviceKind, bool allowHostSwitch)
    {
        if (!allowHostSwitch)
            return Task.FromResult((false, "Easy-Switch host switching is turned off in Desk KVM settings."));
        if (channel is < 1 or > 3)
            return Task.FromResult((false, "channel is a whole number from 1 to 3."));
        return switchHost(channel - 1, deviceKind, true);
    }

    public async Task<(bool Ok, string Message, IReadOnlyList<DeskKvmMonitorSnapshot> Updated)> RunPresetAsync(
        DeskKvmPreset preset, IReadOnlyList<DeskKvmMonitorSnapshot> cached, bool allowHostSwitch)
    {
        var plan = DeskKvmPlanner.Plan(preset, cached, allowHostSwitch);
        var updated = cached.ToList();
        var done = 0;
        var notes = new List<string>(plan.Warnings);
        var anyFailed = false;

        foreach (var step in plan.Steps)
        {
            switch (step.Kind)
            {
                case DeskKvmStepKind.Brightness when step.DisplayId != null:
                    if (bridge.SetBrightness(step.DisplayId, step.Value) && bridge.Check(step.DisplayId, DdcVcp.Brightness, step.Value) is not { Took: false })
                    {
                        done++;
                        UpdateById(updated, step.DisplayId, m => m with { Brightness = step.Value });
                    }
                    else
                    {
                        anyFailed = true;
                        notes.Add(updated.FirstOrDefault(m => m.Id == step.DisplayId) is { Hdr: true } locked ? Ignored(locked, "brightness") : $"Could not set brightness on {step.DisplayName ?? step.DisplayId}.");
                    }
                    break;
                case DeskKvmStepKind.Contrast when step.DisplayId != null:
                    if (bridge.SetContrast(step.DisplayId, step.Value) && bridge.Check(step.DisplayId, DdcVcp.Contrast, step.Value) is not { Took: false })
                    {
                        done++;
                        UpdateById(updated, step.DisplayId, m => m with { Contrast = step.Value });
                    }
                    else
                    {
                        anyFailed = true;
                        notes.Add(updated.FirstOrDefault(m => m.Id == step.DisplayId) is { Hdr: true } locked ? Ignored(locked, "contrast") : $"Could not set contrast on {step.DisplayName ?? step.DisplayId}.");
                    }
                    break;
                case DeskKvmStepKind.Input when step.DisplayId != null:
                    if (bridge.SetInput(step.DisplayId, step.Value))
                    {
                        done++;
                        UpdateById(updated, step.DisplayId, m => m with { InputCode = step.Value, InputName = DdcInputs.Label(step.Value) });
                    }
                    else
                    {
                        anyFailed = true;
                        notes.Add($"Could not switch input on {step.DisplayName ?? step.DisplayId}.");
                    }
                    break;
                case DeskKvmStepKind.EasySwitch:
                    var (ok, msg) = await SwitchHostAsync(step.Value, step.DeviceKind, allowHostSwitch).ConfigureAwait(false);
                    if (ok) done++;
                    else { anyFailed = true; notes.Add(msg); }
                    break;
            }
        }

        if (done == 0)
        {
            var reason = notes.Count > 0 ? string.Join(" ", notes) : "No actions ran for this preset.";
            return (false, reason, updated);
        }
        var summary = notes.Count > 0
            ? $"Ran {preset.Name} ({done} applied; {string.Join(" ", notes)})"
            : $"Ran {preset.Name}";
        return (!anyFailed || done > 0, summary, updated);
    }

    private static string Ignored(DeskKvmMonitorSnapshot monitor, string what) =>
        $"{monitor.Name} didn't take the {what} change{(monitor.Hdr == true ? " (HDR is on, which usually locks it)" : "")}.";

    private static void Replace(List<DeskKvmMonitorSnapshot> list, DeskKvmMonitorSnapshot updated)
    {
        var idx = list.FindIndex(m => string.Equals(m.Id, updated.Id, StringComparison.OrdinalIgnoreCase));
        if (idx >= 0) list[idx] = updated;
    }

    private static void UpdateById(List<DeskKvmMonitorSnapshot> list, string id, Func<DeskKvmMonitorSnapshot, DeskKvmMonitorSnapshot> edit)
    {
        var idx = list.FindIndex(m => string.Equals(m.Id, id, StringComparison.OrdinalIgnoreCase));
        if (idx >= 0) list[idx] = edit(list[idx]);
    }
}
