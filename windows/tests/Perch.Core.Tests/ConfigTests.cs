using System.Text.Json;
using Perch.Core.Config;
using Xunit;

namespace Perch.Core.Tests;

public class ConfigTests
{
    private static string Fixture(string name) => File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "fixtures", name));

    /// <summary>True if two JSON documents hold the same data, ignoring key order and whitespace.</summary>
    internal static bool SameJson(JsonElement a, JsonElement b)
    {
        if (a.ValueKind != b.ValueKind) return false;
        switch (a.ValueKind)
        {
            case JsonValueKind.Object:
                var pa = a.EnumerateObject().ToDictionary(p => p.Name, p => p.Value);
                var pb = b.EnumerateObject().ToDictionary(p => p.Name, p => p.Value);
                return pa.Count == pb.Count && pa.All(kv => pb.TryGetValue(kv.Key, out var o) && SameJson(kv.Value, o));
            case JsonValueKind.Array:
                var la = a.EnumerateArray().ToList(); var lb = b.EnumerateArray().ToList();
                return la.Count == lb.Count && la.Zip(lb).All(t => SameJson(t.First, t.Second));
            case JsonValueKind.Number: return a.GetDouble() == b.GetDouble();
            default: return a.ToString() == b.ToString();
        }
    }

    [Fact]
    public void MacConfigLoads()
    {
        var c = ConfigStore.Decode(Fixture("mac-config.json"));
        Assert.Equal(2, c.Version);
        Assert.Equal(5, c.Profiles.Count);
        var ist = c.Profiles.Single(p => p.Device == DeviceKinds.IstPro);
        Assert.Equal(7, ist.Bindings.Count);
        var mc = ist.Bindings.Single(b => b.Trigger == Trigger.Button(6));
        Assert.Equal(ActionKinds.System, mc.Action.Kind);
        Assert.Equal("missionControl", mc.Action.SystemAction);
    }

    [Fact]
    public void MacConfigRoundTripsWithoutLosingAnything()
    {
        var original = Fixture("mac-config.json");
        var written = ConfigStore.Encode(ConfigStore.Decode(original));
        using var a = JsonDocument.Parse(original);
        using var b = JsonDocument.Parse(written);
        Assert.True(SameJson(a.RootElement, b.RootElement), "re-written config differs from the original");
    }

    [Fact]
    public void UnknownMembersSurviveEverywhere()
    {
        const string json = """
        {"version":2,"futureTop":{"x":1},"bindings":[{"trigger":{"kind":"hidBit","value":3,"hint":"h"},
         "action":{"kind":"shortcut","keyCode":8,"modifiers":["command"],"preset":"copy","futureField":[1,2]},
         "note":"n","extraBinding":true}],
         "profiles":[{"device":"istPro","app":"chrome.exe","appName":"Chrome","extraProfile":"p","bindings":[]}]}
        """;
        var c = ConfigStore.Decode(json);
        var back = ConfigStore.Encode(c);
        using var a = JsonDocument.Parse(json);
        using var b = JsonDocument.Parse(back);
        // The trigger's unknown member is the one thing the model does not carry (triggers are compared by value).
        var expected = json.Replace(",\"hint\":\"h\"", "");
        using var e = JsonDocument.Parse(expected);
        Assert.True(SameJson(e.RootElement, b.RootElement), back);
    }

    [Fact]
    public void MacTrackpadGestureBindingsSurviveAWindowsSave()
    {
        // The Mac's trackpad gestures are a trigger kind and a device kind Windows does not act on; they must still round-trip untouched.
        const string json = """
        {"version":2,"bindings":[],"profiles":[{"device":"trackpad","bindings":[
          {"trigger":{"kind":"gesture","value":3},"action":{"kind":"system","systemAction":"missionControl"}},
          {"trigger":{"kind":"gesture","value":100},"action":{"kind":"shortcut","keyCode":8,"modifiers":["command"]}}]}]}
        """;
        var back = ConfigStore.Encode(ConfigStore.Decode(json));
        using var a = JsonDocument.Parse(json);
        using var b = JsonDocument.Parse(back);
        Assert.True(SameJson(a.RootElement, b.RootElement), back);
    }

    [Fact]
    public void SaveIsAtomicAndKeepsABackup()
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-test-" + Guid.NewGuid().ToString("N"));
        var path = Path.Combine(dir, "config.json");
        try
        {
            var c = AppConfig.Starter();
            ConfigStore.Save(c, path);
            Assert.True(File.Exists(path));
            c.Bindings.Add(new ButtonBinding(Trigger.Button(3), new ActionSpec(ActionKinds.None)));
            ConfigStore.Save(c, path);
            Assert.True(File.Exists(path + ".bak"));
            Assert.Single(ConfigStore.LoadOrCreate(path).Bindings);
            Assert.False(File.Exists(path + ".tmp"));
        }
        finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    [Fact]
    public void LoadOrCreateWritesTheStarterWhenMissing()
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-test-" + Guid.NewGuid().ToString("N"));
        var path = Path.Combine(dir, "config.json");
        try
        {
            var c = ConfigStore.LoadOrCreate(path);
            Assert.True(File.Exists(path));
            Assert.Contains(c.Profiles, p => p.Device == DeviceKinds.IstPro);
        }
        finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }
}

public class StarterTests
{
    [Fact]
    public void StarterEncodesTheSameEveryTime()
    {
        // Perch compares the config file with this text to tell whether it is still the untouched starter.
        Assert.Equal(Perch.Core.Config.ConfigStore.Encode(Perch.Core.Config.AppConfig.Starter()),
                     Perch.Core.Config.ConfigStore.Encode(Perch.Core.Config.AppConfig.Starter()));
    }
}

public class SectionTests
{
    private sealed class GateLike
    {
        public double StartDistance { get; set; } = 20;
        [System.Text.Json.Serialization.JsonExtensionData] public Dictionary<string, System.Text.Json.JsonElement>? Extra { get; set; }
    }

    [Fact]
    public void SectionsReadAndWriteWithoutTouchingTheRestOrUnknownFields()
    {
        var json = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "fixtures", "mac-config.json"));
        var c = Perch.Core.Config.ConfigStore.Decode(json);
        var gate = c.GetSection<GateLike>("gate")!;
        Assert.Equal(20, gate.StartDistance);
        Assert.NotNull(gate.Extra);                       // holdThreshold and friends are carried, not dropped
        gate.StartDistance = 33;
        c.SetSection("gate", gate);
        var back = Perch.Core.Config.ConfigStore.Decode(Perch.Core.Config.ConfigStore.Encode(c));
        Assert.Equal(33, back.GetSection<GateLike>("gate")!.StartDistance);
        Assert.True(back.GetSection<GateLike>("gate")!.Extra!.ContainsKey("holdThreshold"));
        Assert.NotNull(back.Extra!["effects"].GetRawText());
        Assert.Null(back.GetSection<GateLike>("nope"));
    }
}
