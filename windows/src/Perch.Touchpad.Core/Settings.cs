using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using Perch.Core.Config;

namespace Perch.Touchpad.Core;

/// <summary>
/// How the recogniser judges a gesture. Distances are fractions of the pad (0 to 1 across), so they mean the same on any pad.
/// The JSON is exactly the Mac's <c>TrackpadGestureSettings</c>: <c>deviceSettings["trackpad"]["trackpad"]</c> in the config file.
/// Every member is optional on read, and members this version does not know are kept and written back.
/// </summary>
public sealed class TouchpadSettings
{
    /// <summary>A tap is over within this many seconds.</summary>
    [JsonPropertyName("tapTime")] public double TapTime { get; set; } = 0.25;
    /// <summary>Fingers that move further than this are not tapping.</summary>
    [JsonPropertyName("tapTravel")] public double TapTravel { get; set; } = 0.03;
    /// <summary>How far the fingers travel together for a swipe.</summary>
    [JsonPropertyName("swipeDistance")] public double SwipeDistance { get; set; } = 0.12;
    /// <summary>The size of a corner, as a fraction of the pad's width and height.</summary>
    [JsonPropertyName("cornerSize")] public double CornerSize { get; set; } = 0.18;
    /// <summary>
    /// Contacts bigger than this are palms and are ignored. On Windows one unit is a contact 10 mm across (so 3.0 is 30 mm);
    /// a pad that does not report contact size never trips it and relies on the pad's own palm flag instead.
    /// </summary>
    [JsonPropertyName("palmSize")] public double PalmSize { get; set; } = 3.0;
    /// <summary>The fingers of a tap have to land within this many seconds of the first.</summary>
    [JsonPropertyName("tapGroupWindow")] public double TapGroupWindow { get; set; } = 0.12;
    /// <summary>After a gesture, nothing else counts for this long, so one gesture is one event.</summary>
    [JsonPropertyName("debounce")] public double Debounce { get; set; } = 0.25;
    /// <summary>A swipe has to be this many times longer in its own direction than across it.</summary>
    [JsonPropertyName("swipeAxisRatio")] public double SwipeAxisRatio { get; set; } = 2.0;

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public static TouchpadSettings Standard => new();

    public TouchpadSettings Clone()
    {
        var c = (TouchpadSettings)MemberwiseClone();
        c.Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra);
        return c;
    }

    /// <summary>True when every setting has the same value (fields this version does not know are not compared).</summary>
    public bool SameValues(TouchpadSettings o) =>
        TapTime == o.TapTime && TapTravel == o.TapTravel && SwipeDistance == o.SwipeDistance && CornerSize == o.CornerSize &&
        PalmSize == o.PalmSize && TapGroupWindow == o.TapGroupWindow && Debounce == o.Debounce && SwipeAxisRatio == o.SwipeAxisRatio;

    [JsonIgnore] public bool IsStandard => SameValues(Standard);

    /// <summary>A copy with any absurd value (from a hand-edited file) brought back to something the recogniser can work with.</summary>
    public TouchpadSettings Sanitised()
    {
        var c = Clone();
        c.TapTime = Fit(c.TapTime, 0.05, 1.5, 0.25);
        c.TapTravel = Fit(c.TapTravel, 0.005, 0.3, 0.03);
        c.SwipeDistance = Fit(c.SwipeDistance, 0.03, 0.8, 0.12);
        c.CornerSize = Fit(c.CornerSize, 0.05, 0.5, 0.18);
        c.PalmSize = Fit(c.PalmSize, 0.3, 30, 3.0);
        c.TapGroupWindow = Fit(c.TapGroupWindow, 0.02, 0.6, 0.12);
        c.Debounce = Fit(c.Debounce, 0.05, 1.5, 0.25);
        c.SwipeAxisRatio = Fit(c.SwipeAxisRatio, 1.0, 8.0, 2.0);
        return c;
    }

    private static double Fit(double v, double min, double max, double fallback) =>
        double.IsNaN(v) || double.IsInfinity(v) ? fallback : Math.Clamp(v, min, max);
}

/// <summary>
/// The touchpad's parts of the shared config file, in the Mac's shapes: its settings under <c>deviceSettings["trackpad"]["trackpad"]</c>,
/// and its gestures as bindings with a <c>gesture</c> trigger in the "trackpad" device's profiles. Every write goes to a copy of the config
/// and touches only the field it owns.
/// </summary>
public static class TouchpadConfig
{
    public const string DeviceSettingsSection = "deviceSettings", SettingsField = "trackpad";

    /// <summary>A copy of the config that can be edited without touching the live one.</summary>
    public static AppConfig Copy(AppConfig config) => ConfigStore.Decode(ConfigStore.Encode(config));

    private static JsonObject? DeviceSettingsObject(AppConfig c)
    {
        if (c.Extra == null || !c.Extra.TryGetValue(DeviceSettingsSection, out var el) || el.ValueKind != JsonValueKind.Object) return null;
        return JsonNode.Parse(el.GetRawText()) as JsonObject;
    }

    /// <summary>The recogniser's settings (the defaults until one is changed). Values that make no sense are brought back in range.</summary>
    public static TouchpadSettings Settings(AppConfig c)
    {
        try
        {
            var device = DeviceSettingsObject(c)?[TouchpadGestures.DeviceKind] as JsonObject;
            var node = device?[SettingsField];
            if (node is not JsonObject) return new TouchpadSettings();
            return (node.Deserialize<TouchpadSettings>(ConfigJson.Options) ?? new TouchpadSettings()).Sanitised();
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException)
        {
            return new TouchpadSettings();
        }
    }

    /// <summary>
    /// Store the settings. All defaults means there is nothing to keep, so the entry goes (as on the Mac). Everything else in
    /// <c>deviceSettings</c>, including other fields of the "trackpad" entry, is left as it was.
    /// </summary>
    public static void SetSettings(AppConfig c, TouchpadSettings settings)
    {
        var existing = DeviceSettingsObject(c);
        var all = existing ?? new JsonObject();
        var device = all[TouchpadGestures.DeviceKind] as JsonObject ?? new JsonObject();
        if (settings.IsStandard && (settings.Extra == null || settings.Extra.Count == 0)) device.Remove(SettingsField);
        else device[SettingsField] = JsonSerializer.SerializeToNode(settings, ConfigJson.Options);
        if (device.Count == 0) all.Remove(TouchpadGestures.DeviceKind); else all[TouchpadGestures.DeviceKind] = device;
        if (existing == null && all.Count == 0) return;
        c.SetSection(DeviceSettingsSection, all);
    }

    /// <summary>
    /// The gestures that do something on the touchpad in some app. While there are none, Perch does not read the pad at all.
    /// A passthrough ("leave it to Windows") does not count.
    /// </summary>
    public static IReadOnlySet<TouchpadGesture> BoundGestures(AppConfig c)
    {
        var set = new HashSet<TouchpadGesture>();
        void Scan(IEnumerable<ButtonBinding> list)
        {
            foreach (var b in list)
                if (b.Action.Kind != ActionKinds.Passthrough && TouchpadGestures.TryFromTrigger(b.Trigger, out var g)) set.Add(g);
        }
        Scan(c.Bindings);
        foreach (var p in c.Profiles)
            if (p.Device == null || p.Device == TouchpadGestures.DeviceKind) Scan(p.Bindings);
        return set;
    }
}
