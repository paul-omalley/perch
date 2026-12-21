using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>An in-memory settings host over a real AppConfig and ConfigSettings (what the app's host does, without the engine), for tests of the routes against the real model.</summary>
internal sealed class ConfigBackedHost : ISettingsHost
{
    private readonly SettingsRegistry registry = SettingsRegistry.Standard;
    public AppConfig Config = new();
    public readonly Dictionary<string, JsonNode?> Computer = new();
    public readonly HashSet<string> Secrets = new() { "computer.sync.password" };
    public int Writes;
    public bool RaisesConfigEvents => false;
    public bool SupportsResetAll => false;
    public IReadOnlyList<string>? DeviceIds() => new[] { "istPro", "trackpad", "mxMaster3S" };
    public bool? IsSet(string key) => Secrets.Contains(key);
    public string? SaveSafetyCopy(string label) => null;
    public (JsonObject? Result, Failure? Failure) ResetAll(string source) => (null, Failure.Unsupported("wholeConfigReset", "windows", "no"));

    public IReadOnlyList<SettingReading>? Read(IReadOnlyList<SettingRef> refs) => refs.Select(r =>
    {
        var d = registry.Find(r.Key)!;
        return d.ScopeKind == "computer" ? new SettingReading(Computer.TryGetValue(d.Key, out var v) ? v?.DeepClone() : d.Default?.DeepClone()) : ConfigSettings.Read(d, Config, r.Device);
    }).ToList();

    public (IReadOnlyList<SettingApplied>? Applied, Failure? Failure) Apply(IReadOnlyList<SettingChange> changes, string source)
    {
        try
        {
            var copy = PointerConfig.Copy(Config);
            var cfg = changes.Where(c => registry.Find(c.Ref.Key)!.ScopeKind != "computer").Select(c => (registry.Find(c.Ref.Key)!, c.Ref, c.Value)).ToList();
            var results = ConfigSettings.Apply(cfg, copy);
            Config = copy; Writes++;
            var outList = new List<SettingApplied>(); var n = 0;
            foreach (var c in changes)
            {
                var d = registry.Find(c.Ref.Key)!;
                if (d.ScopeKind != "computer") { outList.Add(results[n++]); continue; }
                var before = Computer.TryGetValue(d.Key, out var b) ? b : d.Default;
                Computer[d.Key] = c.Value?.DeepClone();
                outList.Add(new SettingApplied(c.Ref, before?.DeepClone(), c.Value?.DeepClone(), !Jx.Same(before, c.Value)));
            }
            return (outList, null);
        }
        catch (ApiFailure f) { return (null, f.Failure); }
    }
}

public class SettingsConfigTests
{
    private static readonly SettingsRegistry Reg = SettingsRegistry.Standard;

    private static IEnumerable<SettingDescriptor> ConfigKeys() => Reg.Descriptors.Where(d => d.Available("windows") && d.ScopeKind != "computer" && !d.Secret && !d.ReadOnly);

    private static string? DeviceFor(SettingDescriptor d) => d.TakesDevice ? "istPro" : null;

    private static JsonNode? Sample(SettingDescriptor d, bool high)
    {
        switch (d.Type)
        {
            case "bool": return JsonValue.Create(high);
            case "int": case "number": return Jx.Number(high ? d.Max ?? 1 : d.Min ?? 0);
            case "enum": return JsonValue.Create(d.EnumValues[high ? d.EnumValues.Count - 1 : 0].Value);
            case "color": return JsonValue.Create(high ? "#12AB34" : "#FEDCBA80");
            case "string": return JsonValue.Create(high ? "Cream" : "Topre");
            case "list":
                if (d.ItemType == "enum") return new JsonArray(d.EnumValues.Take(high ? 1 : 2).Select(e => (JsonNode?)JsonValue.Create(e.Value)).ToArray());
                if (d.ItemType == "string") return new JsonArray(Enumerable.Range(0, high ? d.MaxItems ?? 1 : 1).Select(i => (JsonNode?)JsonValue.Create($"Heading {i}")).ToArray());
                return new JsonArray(Enumerable.Range(0, d.MaxItems ?? 1).Select(_ => (JsonNode?)Jx.Number(high ? d.Max ?? 1 : d.Min ?? 0)).ToArray());
        }
        return null;
    }

    [Fact]
    public void Every_config_key_round_trips_its_extremes_and_its_default_through_the_real_model()
    {
        foreach (var d in ConfigKeys())
        {
            var config = new AppConfig(); var dev = DeviceFor(d);
            foreach (var value in new[] { Sample(d, true), Sample(d, false), d.Default })
            {
                var v = value;
                var check = SettingValidation.Check(d, v);
                Assert.True(check.Ok, $"{d.Key}: the sample {v?.ToJsonString()} is refused: {check.Problems?.First?.ToJsonString()}");
                var applied = ConfigSettings.Apply(new[] { (d, new SettingRef(d.Key, dev), check.Value) }, config);
                var read = ConfigSettings.Read(d, config, dev).Value;
                var expected = check.Value == null && !d.IsNullable ? d.Default : check.Value;
                Assert.True(Jx.Same(expected, read), $"{d.Key}: stored {check.Value?.ToJsonString()} and read {read?.ToJsonString()}");
                Assert.True(Jx.Same(applied[0].Value, read));
            }
        }
    }

    [Fact]
    public void A_write_through_the_typed_class_keeps_what_it_does_not_know()
    {
        var config = new AppConfig();
        config.Extra = new Dictionary<string, JsonElement> { ["ring"] = JsonSerializer.SerializeToElement(new JsonObject { ["diameter"] = 50, ["someFutureField"] = "keep me" }) };
        ConfigSettings.Apply(new[] { (Reg.Find("ring.glow")!, new SettingRef("ring.glow"), (JsonNode?)Jx.Number(7)) }, config);
        var ring = JsonNode.Parse(config.Extra["ring"].GetRawText())!;
        Assert.Equal("keep me", ring["someFutureField"]!.GetValue<string>());
        Assert.Equal(50, ring["diameter"]!.GetValue<int>());
        Assert.Equal(7, ring["glow"]!.GetValue<double>());
    }

    [Fact]
    public void A_mouses_own_copy_is_made_on_the_first_write_and_dropped_on_reset()
    {
        var config = new AppConfig(); var freeze = Reg.Find("effects.freeze")!;
        Assert.False(ConfigSettings.Read(freeze, config, "trackpad").IsOwn);
        ConfigSettings.Apply(new[] { (freeze, new SettingRef(freeze.Key, "trackpad"), (JsonNode?)JsonValue.Create(true)) }, config);
        Assert.True(ConfigSettings.Read(freeze, config, "trackpad").IsOwn);
        Assert.Equal(false, Jx.Bool(ConfigSettings.Read(freeze, config, null).Value));
        Assert.True(config.Extra!.ContainsKey("deviceOverrides"));
        ConfigSettings.Apply(new[] { (freeze, new SettingRef(freeze.Key, "trackpad"), (JsonNode?)null) }, config);
        Assert.False(ConfigSettings.Read(freeze, config, "trackpad").IsOwn);
        Assert.False(config.Extra!.ContainsKey("deviceOverrides"), "an override equal to the shared value is dropped");
    }

    [Fact]
    public void A_device_record_with_nothing_in_it_is_removed_and_nested_defaults_start_from_the_table()
    {
        var config = new AppConfig(); var tap = Reg.Find("device.trackpad.tapTime")!;
        ConfigSettings.Apply(new[] { (tap, new SettingRef(tap.Key, "trackpad"), (JsonNode?)Jx.Number(0.3)) }, config);
        var rec = JsonNode.Parse(config.Extra!["deviceSettings"].GetRawText())!["trackpad"]!["trackpad"]!;
        Assert.Equal(0.3, rec["tapTime"]!.GetValue<double>());
        Assert.Equal(0.03, rec["tapTravel"]!.GetValue<double>());                  // the rest of the trackpad record starts from the usual values
        var dpi = Reg.Find("device.dpi")!;
        ConfigSettings.Apply(new[] { (dpi, new SettingRef(dpi.Key, "istPro"), (JsonNode?)Jx.Number(800)), (dpi, new SettingRef(dpi.Key, "istPro"), (JsonNode?)null) }, config);
        Assert.False(JsonNode.Parse(config.Extra["deviceSettings"].GetRawText())!.AsObject().ContainsKey("istPro"));
    }

    [Fact]
    public void Colours_are_hex_in_the_api_and_parts_in_the_file_and_round_half_away_from_zero()
    {
        var config = new AppConfig(); var d = Reg.Find("ring.color")!;
        ConfigSettings.Apply(new[] { (d, new SettingRef(d.Key), (JsonNode?)JsonValue.Create("#4D80FF")) }, config);
        var stored = JsonNode.Parse(config.Extra!["ring"].GetRawText())!["color"]!;
        Assert.Equal(77 / 255.0, stored["r"]!.GetValue<double>(), 9);
        Assert.Equal("#4D80FF", Jx.Str(ConfigSettings.Read(d, config, null).Value));
        Assert.Equal("#4D4D4D", new Colour(0.30, 0.30, 0.30).Hex);                  // 76.5 rounds up, as on the Mac
        Assert.Equal("#00000080", new Colour(0, 0, 0, 0.5).Hex);
    }

    [Fact]
    public void Validation_matches_the_swift_rules()
    {
        var dia = Reg.Find("ring.diameter")!;
        Assert.Equal("out-of-range", Jx.Str(SettingValidation.Check(dia, Jx.Number(500)).Problems!.First!["code"]));
        Assert.Equal("wrong-type", Jx.Str(SettingValidation.Check(dia, JsonValue.Create("64")).Problems!.First!["code"]));
        Assert.Equal("not-null", Jx.Str(SettingValidation.Check(dia, null).Problems!.First!["code"]));
        Assert.Equal("ring.diameter must be between 16 and 400.", Jx.Str(SettingValidation.Check(dia, Jx.Number(500)).Problems!.First!["message"]));
        var dpi = Reg.Find("device.dpi")!;
        Assert.Equal("not-a-step", Jx.Str(SettingValidation.Check(dpi, Jx.Number(1625)).Problems!.First!["code"]));
        Assert.True(SettingValidation.Check(Reg.Find("ring.opacity")!, Jx.Number(0.93)).Ok);                     // a slider's step is not a rule
        var frame = Reg.Find("mirror.frameRate")!;
        Assert.False(SettingValidation.Check(frame, Jx.Number(45)).Ok);
        Assert.Equal(true, Jx.Bool(SettingValidation.Coerce(Reg.Find("ring.alwaysOn")!, "ON")));
        Assert.Equal("rhombus", Jx.Str(SettingValidation.Coerce(Reg.Find("ring.shape")!, "RHOMBUS")));
        Assert.Null(SettingValidation.Coerce(Reg.Find("keepAwake.defaultMinutes")!, "unset"));
    }

    // ---- the routes on the real model, and secrets

    private static (V2Runtime Runtime, V2Fixture F) Rig(ISettingsHost host)
    {
        var f = new V2Fixture(withTestModule: false);
        var modules = AutomationModules.All().Select(m => m is SettingsModule ? new SettingsModule(host) : m).ToList();
        var rt = V2Runtime.Create(f.Host, modules, f.Clock, TimeSpan.Zero, null, () => "r_1", () => "j_1");
        rt.Bind(() => V2Fixture.Token, () => V2Fixture.Port);
        return (rt, f);
    }

    private static async Task<(int Status, string Text)> Send(V2Runtime rt, V2Fixture f, string method, string path, object? body = null, Channel channel = Channel.Token)
    {
        var res = await rt.Router.HandleAsync(f.Req(method, path, body, channel));
        return (res.Status, res.Body);
    }

    [Fact]
    public async Task Routes_write_through_the_real_model_and_a_batch_is_one_write()
    {
        var host = new ConfigBackedHost(); var (rt, f) = Rig(host);
        var (s1, t1) = await Send(rt, f, "PUT", "/v2/settings/ring.diameter", new { value = 64 });
        Assert.Equal(200, s1); Assert.Equal(1, host.Writes);
        Assert.Equal(64, JsonNode.Parse(host.Config.Extra!["ring"].GetRawText())!["diameter"]!.GetValue<double>());
        var (s2, t2) = await Send(rt, f, "POST", "/v2/settings:apply", new { changes = new object[] { new { key = "ring.glow", value = 3 }, new { key = "keystrokes.volume", value = 0.5 }, new { key = "effects.freeze", value = true, scope = new { kind = "device", device = "trackpad" } } } });
        Assert.Equal(200, s2); Assert.Equal(2, host.Writes);
        var (s3, _) = await Send(rt, f, "POST", "/v2/settings:apply", new { changes = new object[] { new { key = "ring.glow", value = 4 }, new { key = "ring.shape", value = "hexagon" } } });
        Assert.Equal(422, s3); Assert.Equal(2, host.Writes);
        Assert.Equal(3, ConfigSettings.Read(Reg.Find("ring.glow")!, host.Config, null).Value!.GetValue<double>());
        var (s4, t4) = await Send(rt, f, "GET", "/v2/settings:diff");
        Assert.Equal(200, s4); Assert.Contains("keystrokes.soundVolume", t4);
        _ = t1; _ = t2;
    }

    [Fact]
    public async Task A_secret_is_never_in_any_reply_or_event()
    {
        var host = new ConfigBackedHost(); host.Computer["computer.sync.headers"] = JsonValue.Create("Authorization: Bearer TOPSECRET-1");
        host.Computer["computer.sync.password"] = JsonValue.Create("TOPSECRET-2"); host.Computer["computer.sync.folder"] = JsonValue.Create("https://x.example/p");
        var (rt, f) = Rig(host);
        var texts = new List<string>();
        foreach (var (m, p, b) in new (string, string, object?)[]
        {
            ("GET", "/v2/settings?values=true&platform=all&limit=1000", null), ("GET", "/v2/settings/computer.sync.password", null), ("GET", "/v2/settings/computer.sync.headers", null),
            ("GET", "/v2/settings/computer.automation.token", null), ("GET", "/v2/settings:diff", null), ("GET", "/v2/settings:export?section=computer", null),
            ("PUT", "/v2/settings/computer.sync.password", new { value = "TOPSECRET-3" }), ("DELETE", "/v2/settings/computer.sync.headers", null),
            ("POST", "/v2/settings:validate", new { changes = new object[] { new { key = "computer.sync.password", value = "TOPSECRET-4" } } }),
            ("POST", "/v2/settings:apply", new { changes = new object[] { new { key = "computer.sync.headers", value = "TOPSECRET-5" } } }),
            ("POST", "/v2/settings:reset", new { section = "computer" }), ("GET", "/v2/events", null),
            ("POST", "/v2/settings:import", new { file = new { format = "perch.export", version = 1, kind = "settings", items = new object[] { new { key = "computer.sync.password", value = "TOPSECRET-6" } } } }),
        })
        {
            var (_, text) = await Send(rt, f, m, p, b);
            texts.Add(text);
        }
        foreach (var e in rt.Events.Open(0, EventFilter.All)!.Replay) texts.Add(e.ToJson().ToJsonString());
        foreach (var t in texts) Assert.DoesNotContain("TOPSECRET", t);
        var (_, d) = await Send(rt, f, "GET", "/v2/settings/computer.sync.password");
        Assert.Contains("\"isSet\":true", d);
    }

    [Fact]
    public async Task Tiers_are_per_key_and_a_link_cannot_set_a_guarded_key()
    {
        var host = new ConfigBackedHost(); var (rt, f) = Rig(host);
        Assert.Equal(200, (await Send(rt, f, "PUT", "/v2/settings/ring.diameter", new { value = 60 }, Channel.Link)).Status);
        Assert.Equal(403, (await Send(rt, f, "PUT", "/v2/settings/keepAwake.toggleKeyCode", new { value = 40 }, Channel.Link)).Status);
        Assert.Equal(200, (await Send(rt, f, "PUT", "/v2/settings/keepAwake.toggleKeyCode", new { value = 40 })).Status);
        Assert.Equal(403, (await Send(rt, f, "PUT", "/v2/settings/computer.automation.enabled", new { value = false })).Status);
        Assert.Equal(501, (await Send(rt, f, "POST", "/v2/settings:reset", new { all = true, confirm = true })).Status);
        var (s, text) = await Send(rt, f, "GET", "/v2/capabilities");
        Assert.Contains("\"wholeConfigReset\":{\"available\":false", text);
    }
}
