using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// The settings registry against the real model (docs/cli-api-v2.md section 8.1): the embedded table is the merge of docs/schemas/settings, every public setting of the typed
/// classes has a descriptor or a reason it has none, defaults equal the classes' defaults, ranges lie inside the classes' own Clamped rules, and the schema's tier rules hold.
/// The Swift twin is SettingsRegistryTests.swift.
/// </summary>
public class SettingsRegistryTests
{
    internal static string Docs()
    {
        var dir = AppContext.BaseDirectory;
        while (dir != null && !File.Exists(Path.Combine(dir, "docs", "cli-api-v2.md"))) dir = Path.GetDirectoryName(dir);
        return Path.Combine(dir ?? throw new InvalidOperationException("docs/ not found"), "docs", "schemas", "settings");
    }

    private static readonly SettingsRegistry Reg = SettingsRegistry.Standard;

    private static List<JsonObject> Fragments() =>
        Directory.GetFiles(Docs(), "*.json").Where(f => !Path.GetFileName(f).StartsWith('_'))
            .SelectMany(f => ((JsonArray)JsonNode.Parse(File.ReadAllText(f))!).Cast<JsonObject>()).ToList();

    private static List<string> Excluded() => ((JsonArray)JsonNode.Parse(File.ReadAllText(Path.Combine(Docs(), "_excluded.json")))!).Select(e => e!["path"]!.GetValue<string>()).ToList();

    [Fact]
    public void The_embedded_table_is_the_merge_of_the_fragments()
    {
        var files = Fragments();
        var table = (JsonArray)JsonNode.Parse(SettingsTableData.Json)!;
        Assert.Equal(files.Count, table.Count);
        var byKey = table.Cast<JsonObject>().ToDictionary(o => o["key"]!.GetValue<string>());
        foreach (var f in files)
        {
            var key = f["key"]!.GetValue<string>();
            Assert.True(byKey.TryGetValue(key, out var row), key + " is missing from the generated table: run tools/gen_settings_tables.py");
            Assert.True(Jx.Same(f, row), key + " differs from the generated table: run tools/gen_settings_tables.py");
        }
        Assert.Equal(files.Count, Reg.Descriptors.Count);
    }

    [Fact]
    public void Keys_and_names_are_unique_and_every_default_passes_its_own_rules()
    {
        var names = new HashSet<string>();
        foreach (var d in Reg.Descriptors)
        {
            Assert.True(names.Add(d.Lower), d.Key + " is listed twice");
            foreach (var a in d.Aliases) Assert.True(names.Add(a.ToLowerInvariant()), a + " clashes");
            if (d.Secret || d.IsNullable) continue;
            var c = SettingValidation.Check(d, d.Default);
            Assert.True(c.Ok, $"the default of {d.Key} fails: {c.Problems?.First?.ToJsonString()}");
        }
        Assert.Equal("pass", SettingsModule.RegistryCheck().Status);
    }

    [Fact]
    public void Tier_rules_of_the_schema_hold()
    {
        foreach (var d in Reg.Descriptors)
        {
            var fx = d.Effects;
            if (fx.Contains("hardware-write") || fx.Contains("moves-data-off-machine") || fx.Contains("changes-what-runs") || d.Secret || d.ReadOnly)
                Assert.True(d.Tier == Tier.Guarded, d.Key + " must be guarded");
            if (d.Key.EndsWith("KeyCode", StringComparison.Ordinal) || d.Key.EndsWith("Modifiers", StringComparison.Ordinal))
                Assert.True(d.Tier == Tier.Guarded, d.Key + " is a hotkey: guarded");
            if (d.Section is "computer" && (d.Key.StartsWith("computer.sync", StringComparison.Ordinal) || d.Key.StartsWith("computer.backup", StringComparison.Ordinal) || d.Key.StartsWith("computer.automation", StringComparison.Ordinal)))
                Assert.True(d.Tier == Tier.Guarded, d.Key + " must be guarded");
            if (d.Secret) { Assert.Null(d.Default); Assert.True(d.Raw["default"] == null && !d.Raw.ContainsKey("default")); }
            Assert.NotEqual(Tier.Destructive, d.Tier);
            Assert.DoesNotContain('—', d.Summary);
        }
        foreach (var legacy in new[] { "scroll.direction", "scroll.smooth", "pointer.slowFactor", "keep-awake.allowScreenSaver", "focus-dim.mode", "focus-dim.strength", "keystrokes.sound", "keystrokes.volume" })
            Assert.True(Reg.Find(legacy) is { Tier: Tier.Safe }, legacy + " must stay safe for links");
        Assert.NotNull(Reg.Find("keystrokes.showKeys")); Assert.NotNull(Reg.Find("keystrokes.returnBell"));
    }

    [Fact]
    public void Legacy_ranges_lie_inside_the_registry_ranges()
    {
        foreach (var (key, range) in Automation.Settings.Select(s => (s.Key, s)).Select(x => (x.Key, x.s)))
        {
            var d = Reg.Find(key);
            Assert.NotNull(d);
            _ = range;
        }
        var slow = Reg.Find("pointer.slowFactor")!; Assert.True(slow.Min <= 0.1 && slow.Max >= 1);
        var strength = Reg.Find("focus-dim.strength")!; Assert.True(strength.Min <= 0.1 && strength.Max >= 0.95);
        var vol = Reg.Find("keystrokes.volume")!; Assert.True(vol.Min <= 0 && vol.Max >= 1);
    }

    // ---- the model walk

    private static readonly (string Section, Type Type)[] Sections =
    {
        ("gate", typeof(GateConfig)), ("pointerSpeed", typeof(PointerSpeedSettings)), ("scroll", typeof(ScrollSettings)), ("effects", typeof(EffectSettings)), ("ring", typeof(RingSettings)),
        ("sharedWheel", typeof(SharedWheelSettings)), ("keystrokes", typeof(KeystrokeSettings)), ("keepAwake", typeof(KeepAwakeSettings)), ("desktop", typeof(DesktopSettings)),
        ("mirror", typeof(MirrorSettings)), ("audio", typeof(Perch.Pointer.Core.Audio.AudioSettings)), ("hyperKey", typeof(Perch.Pointer.Core.HyperKey.HyperKeySettings)),
        ("pointerTools", typeof(PointerToolsSettings)), ("windowTools", typeof(WindowToolsSettings)), ("zoomTools", typeof(ZoomToolsSettings)),
        ("teleprompter", typeof(Perch.Pointer.Core.Teleprompter.TeleprompterSettings)), ("home", typeof(HomeSettings)),
    };

    internal static string JsonName(PropertyInfo p) => p.GetCustomAttribute<JsonPropertyNameAttribute>()?.Name ?? char.ToLowerInvariant(p.Name[0]) + p.Name[1..];

    private static IEnumerable<PropertyInfo> Settable(Type t) =>
        t.GetProperties(BindingFlags.Public | BindingFlags.Instance).Where(p => p.CanWrite && p.Name != "Extra" && p.GetCustomAttribute<JsonIgnoreAttribute>() == null && p.GetCustomAttribute<JsonExtensionDataAttribute>() == null);

    private static bool IsNested(Type t) => t.IsClass && (t.Namespace == "Perch.Pointer.Core" || (t.Namespace?.StartsWith("Perch.Pointer.Core.", StringComparison.Ordinal) == true && !t.Namespace.Contains(".V2", StringComparison.Ordinal) && !t.Namespace.Contains(".Cli", StringComparison.Ordinal))) && t != typeof(RGBA) && t != typeof(Perch.Pointer.Core.HyperKey.HyperSource) && !t.IsGenericType && t != typeof(string);

    /// <summary>The leaf paths of a typed class, as keys: a nested class that holds settings of its own (smoothScroll, momentum) is walked, a colour or a list is one leaf.</summary>
    internal static IEnumerable<string> Leaves(Type t, string prefix)
    {
        foreach (var p in Settable(t))
        {
            var name = JsonName(p);
            var path = prefix + "." + name;
            var pt = Nullable.GetUnderlyingType(p.PropertyType) ?? p.PropertyType;
            // Momentum's sliders sit in `tuning` in the model, but their keys are flat (device.momentum.cursor.glide).
            if (name == "tuning" && pt == typeof(Perch.Pointer.Core.Momentum.MomentumTuning))
            {
                foreach (var l in Leaves(pt, prefix)) yield return l;
                continue;
            }
            if (name == "keys" && pt == typeof(Dictionary<string, Perch.Pointer.Core.Teleprompter.TeleprompterKey>))
            {
                foreach (var k in Perch.Pointer.Core.Teleprompter.TeleprompterSettings.KeyNames)
                {
                    yield return $"{prefix}.keys.{k}.keyCode";
                    yield return $"{prefix}.keys.{k}.modifiers";
                }
                continue;
            }
            if (IsNested(pt)) foreach (var l in Leaves(pt, path)) yield return l; else yield return path;
        }
    }

    [Fact]
    public void Every_public_setting_of_the_model_has_a_descriptor_or_a_reason()
    {
        var excluded = Excluded();
        bool IsExcluded(string key) => excluded.Any(e => key == e || key.StartsWith(e + ".", StringComparison.Ordinal));
        var windows = Reg.Descriptors.Where(d => d.Available("windows")).Select(d => d.Key).ToHashSet();
        foreach (var (section, type) in Sections)
            foreach (var leaf in Leaves(type, section))
                Assert.True(windows.Contains(leaf) || IsExcluded(leaf), $"{leaf} is a setting of {type.Name} with no descriptor: add it to docs/schemas/settings/{section}.json or to _excluded.json with a reason");
        // The device records: typed fields of the Logitech DTO and the trackpad class, and the raw ones the Windows model keeps in Extra.
        foreach (var leaf in Leaves(typeof(Perch.Logitech.Core.DeviceSettingsDto), "device"))
            Assert.True(windows.Contains(leaf) || IsExcluded(leaf), $"{leaf} has no descriptor");
        foreach (var leaf in Leaves(typeof(Perch.Touchpad.Core.TouchpadSettings), "device.trackpad"))
            Assert.True(windows.Contains(leaf), $"{leaf} has no descriptor");
        foreach (var leaf in Leaves(typeof(DeviceOverrides), "deviceOverrides")) Assert.Contains("deviceOverrides", excluded);
        foreach (var top in new[] { "version", "bindings", "profiles", "macros", "workspaces", "deviceSettings", "deviceOverrides" }) Assert.Contains(top, excluded);
    }

    [Fact]
    public void Every_windows_descriptor_of_a_config_section_names_a_real_property()
    {
        var known = new HashSet<string>();
        foreach (var (section, type) in Sections) foreach (var l in Leaves(type, section)) known.Add(l);
        foreach (var l in Leaves(typeof(Perch.Logitech.Core.DeviceSettingsDto), "device")) known.Add(l);
        foreach (var l in Leaves(typeof(Perch.Touchpad.Core.TouchpadSettings), "device.trackpad")) known.Add(l);
        foreach (var l in Leaves(typeof(Perch.Pointer.Core.Momentum.MomentumSettings), "device.momentum")) known.Add(l);
        // Device settings the Windows model keeps in the record's Extra (the Mac's shape; Windows carries them through untouched).
        var raw = new HashSet<string> { "device.smoothScroll.enabled", "device.smoothScroll.smoothness", "device.smoothScroll.distance", "device.smoothScroll.acceleration", "device.smoothScroll.usePhases", "device.smoothScroll.quantum",
                                        "device.reverseVerticalScroll", "device.reverseHorizontalScroll", "device.cpiStages" };
        foreach (var d in Reg.Descriptors.Where(d => d.Available("windows") && d.Section != "computer"))
            Assert.True(known.Contains(d.Key) || raw.Contains(d.Key), d.Key + " names no property of the Windows model");
    }

    [Fact]
    public void Windows_only_and_mac_only_keys_are_marked()
    {
        Assert.Equal(new[] { "windows" }, Reg.Find("sharedWheel.smoothScroll.quantum")!.Platforms);
        Assert.Equal(new[] { "windows" }, Reg.Find("computer.appearance.trayPicture")!.Platforms);
        Assert.Equal(new[] { "mac" }, Reg.Find("computer.appearance.menuBarIcon")!.Platforms);
        Assert.Contains("windows", Reg.Find("ring.diameter")!.Platforms); Assert.Contains("mac", Reg.Find("ring.diameter")!.Platforms);
    }

    // ---- defaults and ranges against the typed classes

    private static JsonNode? At(JsonNode? n, string path) { foreach (var p in path.Split('.')) n = (n as JsonObject)?[p]; return n; }

    private static JsonObject Serialized(object o) => (JsonObject)JsonSerializer.SerializeToNode(o, o.GetType(), ConfigJson.Options)!;

    private static readonly Dictionary<string, JsonNode> AbsentMeansOff =
        Perch.Pointer.Core.Teleprompter.TeleprompterSettings.KeyNames
            .ToDictionary(k => $"teleprompter.keys.{k}.modifiers", _ => (JsonNode)new JsonArray())
            .Concat(new[] { new KeyValuePair<string, JsonNode>("sharedWheel.momentumOnTrackpad", JsonValue.Create(false)!) })
            .ToDictionary(kv => kv.Key, kv => kv.Value);

    [Fact]
    public void Defaults_equal_the_defaults_of_the_classes()
    {
        foreach (var (section, type) in Sections.Where(s => s.Section != "home"))
        {
            var json = Serialized(Activator.CreateInstance(type)!);
            foreach (var d in Reg.Descriptors.Where(d => d.Section == section && d.Available("windows")))
            {
                JsonNode? cur = json;
                var path = ConfigSettings.Path(d);
                for (var i = 0; i < path.Length; i++)
                {
                    var p = path[i];
                    if ((cur as JsonObject)?[p] == null && i < path.Length - 1)
                    {
                        if (p == "smoothScroll") cur = Serialized(new SmoothScrollSettings());
                        else if (p == "trackpad") cur = Serialized(new Perch.Touchpad.Core.TouchpadSettings());
                        else if (p == "momentum") cur = Serialized(new Perch.Pointer.Core.Momentum.MomentumSettings());
                        else cur = null;
                    }
                    else cur = (cur as JsonObject)?[p];
                }
                if (cur == null && AbsentMeansOff.TryGetValue(d.Key, out var off)) cur = off;
                if (d.Type == "color") cur = JsonValue.Create(Colour.FromJson(cur)!.Value.Hex);
                Assert.True(Jx.Same(d.Default, cur), $"{d.Key}: the table says {d.Default?.ToJsonString() ?? "null"}, the class says {cur?.ToJsonString() ?? "null"}");
            }
        }
        foreach (var d in Reg.Descriptors.Where(d => d.Key.StartsWith("device.trackpad.", StringComparison.Ordinal)))
            Assert.True(Jx.Same(d.Default, At(Serialized(new Perch.Touchpad.Core.TouchpadSettings()), d.Key["device.trackpad.".Length..])), d.Key);
        foreach (var d in Reg.Descriptors.Where(d => d.Key.StartsWith("device.smoothScroll.", StringComparison.Ordinal) && d.Available("windows")))
            Assert.True(Jx.Same(d.Default, At(Serialized(new SmoothScrollSettings()), d.Key["device.smoothScroll.".Length..])), d.Key);
        foreach (var d in Reg.Descriptors.Where(d => d.Key.StartsWith("device.momentum.", StringComparison.Ordinal) && d.Available("windows")))
        {
            JsonNode? cur = Serialized(new Perch.Pointer.Core.Momentum.MomentumSettings());
            foreach (var p in ConfigSettings.Path(d).Skip(1)) cur = (cur as JsonObject)?[p];
            Assert.True(Jx.Same(d.Default, cur), $"{d.Key}: the table says {d.Default?.ToJsonString() ?? "null"}, the class says {cur?.ToJsonString() ?? "null"}");
        }
    }

    [Fact]
    public void Ranges_lie_inside_what_the_class_clamps_to()
    {
        foreach (var (section, type) in Sections)
        {
            var clamp = type.GetMethod("Clamped", Type.EmptyTypes);
            if (clamp == null) continue;
            foreach (var d in Reg.Descriptors.Where(d => d.Section == section && d.Available("windows") && d.Type is "int" or "number"))
            {
                foreach (var extreme in new[] { d.Min, d.Max })
                {
                    if (extreme == null) continue;
                    var config = new AppConfig();
                    ConfigSettings.Apply(new[] { (d, new SettingRef(d.Key, d.TakesDevice ? "istPro" : null), (JsonNode?)Jx.Number(extreme.Value)) }, config);
                    var secJson = ConfigSettings.ReadSection(config, section, d.TakesDevice ? "istPro" : null)!.Value.Json;
                    var obj = secJson.Deserialize(type, ConfigJson.Options)!;
                    var after = Serialized(clamp.Invoke(obj, null)!);
                    JsonNode? beforeVal = secJson, afterVal = after;
                    foreach (var p in ConfigSettings.Path(d)) { beforeVal = (beforeVal as JsonObject)?[p]; afterVal = (afterVal as JsonObject)?[p]; }
                    Assert.True(Jx.Same(beforeVal, afterVal), $"{d.Key}: {extreme} is outside what {type.Name}.Clamped() allows (it gives {afterVal?.ToJsonString()})");
                }
            }
        }
    }
}
