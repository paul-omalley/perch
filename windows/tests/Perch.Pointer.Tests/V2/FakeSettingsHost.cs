using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// The fake settings host the conformance cases run against (docs/conformance/README.md, host fixture "settings"). It keeps values by key (and key@device), so the cases test the
/// module's own rules; the real model plumbing is tested separately (SettingsConfigTests). Same semantics as Tests/RemapperCoreTests/SettingsTestSupport.swift.
/// </summary>
internal sealed class FakeSettingsHost : ISettingsHost
{
    private readonly SettingsRegistry registry;
    public readonly Dictionary<string, JsonNode?> Values = new();
    public readonly HashSet<string> Secrets = new();
    public List<string> Devices = new() { "istPro", "trackpad" };
    public bool ResetAllSupported = true;
    public readonly List<IReadOnlyList<SettingChange>> Applied = new();
    public bool BusyNow;

    public FakeSettingsHost(JsonObject? fixture, SettingsRegistry? registry = null)
    {
        this.registry = registry ?? SettingsRegistry.Standard;
        if (fixture?["values"] is JsonObject v) foreach (var kv in v) Values[kv.Key] = kv.Value?.DeepClone();
        if (fixture?["secrets"] is JsonArray s) foreach (var x in s) Secrets.Add(x!.GetValue<string>());
        if (fixture?["devices"] is JsonArray d) Devices = d.Select(x => x!.GetValue<string>()).ToList();
        if (fixture?["resetAll"] is JsonValue r && r.TryGetValue<bool>(out var b)) ResetAllSupported = b;
    }

    public bool RaisesConfigEvents => false;
    public bool SupportsResetAll => ResetAllSupported;
    public IReadOnlyList<string>? DeviceIds() => Devices;
    public bool? IsSet(string key) => Secrets.Contains(key);
    public string? SaveSafetyCopy(string label) => $"/test/safety/config-before-{label}.json";

    private static string StoreKey(SettingRef r) => r.Device == null ? r.Key : $"{r.Key}@{r.Device}";

    private SettingReading Current(SettingRef r)
    {
        var d = registry.Find(r.Key);
        if (d == null) return new SettingReading(null);
        if (Values.TryGetValue(StoreKey(r), out var v)) return new SettingReading(v?.DeepClone());
        if (r.Device != null && d.InheritsGlobal) return new SettingReading(Values.TryGetValue(r.Key, out var g) ? g?.DeepClone() : d.Default?.DeepClone(), false);
        return new SettingReading(d.Default?.DeepClone(), r.Device == null);
    }

    public IReadOnlyList<SettingReading>? Read(IReadOnlyList<SettingRef> refs) => BusyNow ? null : refs.Select(Current).ToList();

    public (IReadOnlyList<SettingApplied>? Applied, Failure? Failure) Apply(IReadOnlyList<SettingChange> changes, string source)
    {
        Applied.Add(changes);
        var outList = new List<SettingApplied>();
        foreach (var c in changes)
        {
            var before = Current(c.Ref);
            if (c.Value == null) Values.Remove(StoreKey(c.Ref)); else Values[StoreKey(c.Ref)] = c.Value.DeepClone();
            var after = Current(c.Ref);
            outList.Add(new SettingApplied(c.Ref, before.Value, after.Value, !Jx.Same(before.Value, after.Value)));
        }
        return (outList, null);
    }

    public (JsonObject? Result, Failure? Failure) ResetAll(string source)
    {
        Values.Clear();
        return (new JsonObject { ["undo"] = "/test/safety/config-before-reset.json" }, null);
    }
}
