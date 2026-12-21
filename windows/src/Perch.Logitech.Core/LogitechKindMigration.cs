using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Logitech.Core;

/// <summary>Migrates a generic logi-mx-master-4 record onto the built-in mxMaster4 kind.</summary>
public static class LogitechKindMigration
{
    public sealed record Rule(string From, string To, IReadOnlyDictionary<int, int> HidBitToControl);

    public static readonly IReadOnlyList<Rule> Rules = new[]
    {
        new Rule("logi-mx-master-4", DeviceKinds.MxMaster4, new Dictionary<int, int>
        {
            [2] = LogitechControls.MiddleClick,
            [3] = LogitechControls.Back,
            [4] = LogitechControls.Forward,
        }),
    };

    public sealed record Outcome(
        AppConfig Config,
        IReadOnlyList<string> Forget,
        IReadOnlyList<string> Dropped,
        IReadOnlyList<string> Unmapped);

    public static Outcome? Migrate(AppConfig config, IReadOnlySet<string> registeredLogitechKinds, IReadOnlySet<string>? declined = null)
    {
        var due = Rules.Where(r => registeredLogitechKinds.Contains(r.From) && (declined == null || !declined.Contains(r.From))).ToList();
        if (due.Count == 0) return null;

        var copy = ConfigStore.Decode(ConfigStore.Encode(config));
        var forget = new List<string>();
        var dropped = new List<string>();
        var unmapped = new List<string>();

        foreach (var rule in due)
        {
            Apply(rule, copy, dropped, unmapped);
            forget.Add(rule.From);
        }
        return new Outcome(copy, forget, dropped, unmapped);
    }

    public static string ToastText(Outcome outcome)
    {
        const string baseText = "MX Master 4 settings moved to the built-in model";
        return outcome.Unmapped.Count == 0 ? baseText : baseText + ". Not moved: " + string.Join("; ", outcome.Unmapped);
    }

    private static void Apply(Rule rule, AppConfig config, List<string> dropped, List<string> unmapped)
    {
        var raw = DeviceSettingsStore.ReadRaw(config);
        if (raw.Remove(rule.From, out var fromSettings))
        {
            var merged = Fill(raw.TryGetValue(rule.To, out var existing) ? existing : null, fromSettings);
            if (merged is JsonObject obj)
            {
                obj.Remove("runOnMouse");
                if (obj.Count > 0) raw[rule.To] = ConfigJson.Deserialize<System.Text.Json.JsonElement>(obj.ToJsonString());
            }
            config.SetSection(DeviceSettingsStore.SectionName, raw);
        }

        var moving = config.Profiles.Where(p => p.Device == rule.From).ToList();
        if (moving.Count == 0) return;
        var profiles = config.Profiles.Where(p => p.Device != rule.From).ToList();

        foreach (var source in moving)
        {
            var scope = source.App == null ? "all apps" : (source.AppName ?? source.App);
            var target = profiles.FirstOrDefault(p => p.Device == rule.To && p.App == source.App);
            var isNew = target == null;
            target ??= new BindingProfile { Device = rule.To, App = source.App, AppName = source.AppName };
            var taken = target.Bindings.Select(b => b.Trigger).ToHashSet();

            foreach (var binding in source.Bindings)
            {
                var trigger = binding.Trigger;
                if (trigger.Kind == Trigger.HidBit)
                {
                    if (trigger.Value is 0 or 1)
                    {
                        dropped.Add($"Button {trigger.Value + 1} (hidBit-{trigger.Value}) in {scope}");
                        continue;
                    }
                    if (!rule.HidBitToControl.TryGetValue(trigger.Value, out var cid))
                    {
                        unmapped.Add($"Button {trigger.Value + 1} (hidBit-{trigger.Value}) in {scope}");
                        continue;
                    }
                    trigger = new Trigger(Trigger.Control, cid);
                }
                if (!taken.Add(trigger))
                {
                    dropped.Add($"{trigger} in {scope}: the MX Master 4 already has a binding for it");
                    continue;
                }
                target.Bindings.Add(new ButtonBinding(trigger, binding.Action));
            }
            if (isNew && target.Bindings.Count > 0) profiles.Add(target);
        }
        config.Profiles = profiles;
    }

    private static JsonNode? Fill(System.Text.Json.JsonElement? target, System.Text.Json.JsonElement source)
    {
        var sObj = JsonNode.Parse(source.GetRawText()) as JsonObject ?? new JsonObject();
        if (target is not { } t) return sObj;
        var tObj = JsonNode.Parse(t.GetRawText()) as JsonObject ?? new JsonObject();
        foreach (var (k, v) in tObj.ToList())
            sObj[k] = v?.DeepClone();
        return sObj;
    }
}
