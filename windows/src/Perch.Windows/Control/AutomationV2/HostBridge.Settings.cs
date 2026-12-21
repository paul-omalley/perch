using System.Windows;
using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Core.Tray;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Sync;
using Perch.Windows.Engine;
using Perch.Windows.Shell;

namespace Perch.Windows.Control.AutomationV2;

/// <summary>
/// The settings area's view of the running Windows app (docs/cli-api-v2.md section 15.1). A config write copies the live config, applies the whole batch to the copy with
/// <see cref="ConfigSettings"/>, and hands it to <c>PerchEngine.UpdateConfig</c> once: the same call the settings window makes, so saving, Reapply, sync and undo hooks all run.
/// The per-computer keys go through <see cref="AppearanceSettings"/> and the Backup and Sync services, as their pages do. Secrets are only asked whether they are set.
/// </summary>
internal sealed class SettingsHostPart : ISettingsHost
{
    private readonly PerchEngine engine;
    private readonly SettingsRegistry registry = SettingsRegistry.Standard;

    public SettingsHostPart(PerchEngine engine) { this.engine = engine; }

    /// <summary>True while this part is inside UpdateConfig, so the engine's ConfigChanged hook (which raises setting.changed with no keys) leaves the event to the module, which knows the keys.</summary>
    [ThreadStatic] public static bool Writing;

    public bool RaisesConfigEvents => false;
    public bool SupportsResetAll => false;
    public string? SaveSafetyCopy(string label) => null;
    public (JsonObject? Result, Failure? Failure) ResetAll(string source) =>
        (null, Failure.Unsupported("wholeConfigReset", "windows", "Resetting the whole config is not built on Windows yet."));

    private static T? OnUi<T>(Func<T> work)
    {
        var dispatcher = Application.Current?.Dispatcher;
        if (dispatcher == null) return default;
        if (dispatcher.CheckAccess()) return work();
        var tcs = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        dispatcher.BeginInvoke(() => { try { tcs.SetResult(work()); } catch (Exception e) { tcs.SetException(e); } });
        return tcs.Task.Wait(TimeSpan.FromSeconds(10)) ? tcs.Task.Result : default;
    }

    public IReadOnlyList<string>? DeviceIds()
    {
        var c = engine.Config;
        var ids = new SortedSet<string>(StringComparer.Ordinal);
        foreach (var f in typeof(DeviceKinds).GetFields().Where(f => f.IsLiteral && f.FieldType == typeof(string))) ids.Add((string)f.GetRawConstantValue()!);
        ids.Add("trackpad");
        foreach (var section in new[] { "deviceSettings", "deviceOverrides" })
            if (c.Extra != null && c.Extra.TryGetValue(section, out var el) && el.ValueKind == System.Text.Json.JsonValueKind.Object) foreach (var p in el.EnumerateObject()) ids.Add(p.Name);
        return ids.ToList();
    }

    // ---- reading

    public IReadOnlyList<SettingReading>? Read(IReadOnlyList<SettingRef> refs)
    {
        var config = engine.Config;
        var list = new List<SettingReading>();
        foreach (var r in refs)
        {
            var d = registry.Find(r.Key);
            if (d == null) { list.Add(new SettingReading(null)); continue; }
            if (d.ScopeKind == "computer")
            {
                var v = OnUi(() => ReadComputer(d.Key));
                list.Add(new SettingReading(v ?? d.Default?.DeepClone()));
            }
            else list.Add(ConfigSettings.Read(d, config, r.Device));
        }
        return list;
    }

    public bool? IsSet(string key) => key switch
    {
        "computer.automation.token" => File.Exists(Path.Combine(Perch.Platform.Paths.DataDir, "automation.token")),
        "computer.sync.password" or "computer.sync.headers" or "computer.backup.passphrase" => SyncPreferences.IsSecretSet(key["computer.".Length..]),
        _ => null,
    };

    private static string CamelName(string pascal) => char.ToLowerInvariant(pascal[0]) + pascal[1..];

    private static JsonNode? ReadComputer(string key)
    {
        switch (key)
        {
            case "computer.appearance.mode": return CamelName(AppearanceSettings.Mode.ToString());
            case "computer.appearance.trayPicture": return CamelName(AppearanceSettings.TrayPicture.ToString());
            case "computer.appearance.trayAwakeStyle": return CamelName(AppearanceSettings.AwakeStyle.ToString());
            case "computer.appearance.colourSeed": return Perch.Core.Design.Material.ColourSeeds.Id(AppearanceSettings.ColourSeed);
            case "computer.appearance.paletteStyle": return Perch.Core.Design.Material.PaletteStyles.Id(AppearanceSettings.PaletteStyle);
            case "computer.appearance.interfaceFont": return AppearanceSettings.InterfaceFont;
            case "computer.automation.enabled": return AppearanceSettings.AutomationEnabled;
            case "computer.automation.links": return AppearanceSettings.LinksEnabled;
            case "computer.automation.linksAny": return AppearanceSettings.LinksRunAny;
        }
        if (key.StartsWith("computer.sync.", StringComparison.Ordinal) || key.StartsWith("computer.backup.", StringComparison.Ordinal))
        {
            if (!SyncPreferences.TryGet(key["computer.".Length..], out var v)) return null;
            return v switch { null => null, bool b => b, int i => i, string s => s, _ => null };
        }
        return null;
    }

    private static Failure? WriteComputer(string key, JsonNode? value)
    {
        string? text = Jx.Str(value);
        switch (key)
        {
            case "computer.appearance.mode":
                if (Enum.TryParse<AppearanceMode>(text, true, out var mode)) { AppearanceSettings.Set(mode); return null; }
                break;
            case "computer.appearance.trayPicture":
                if (TrayPictures.TryParse(text, out var picture)) { AppearanceSettings.SetTrayPicture(picture); return null; }
                break;
            case "computer.appearance.trayAwakeStyle":
                if (Enum.TryParse<TrayAwakeStyle>(text, true, out var style)) { AppearanceSettings.SetAwakeStyle(style); return null; }
                break;
            case "computer.appearance.colourSeed":
                AppearanceSettings.SetColourSeed(Perch.Core.Design.Material.ColourSeeds.Parse(text));
                return null;
            case "computer.appearance.paletteStyle":
                AppearanceSettings.SetPaletteStyle(Perch.Core.Design.Material.PaletteStyles.Parse(text));
                return null;
            case "computer.appearance.interfaceFont":
                if (!string.IsNullOrWhiteSpace(text)) { AppearanceSettings.SetInterfaceFont(text); return null; }
                break;
            default:
            {
                object? v = value == null ? null : Jx.Bool(value) is { } b ? b : Jx.Int(value) is { } i ? i : text;
                if ((key.StartsWith("computer.sync.", StringComparison.Ordinal) || key.StartsWith("computer.backup.", StringComparison.Ordinal)) && SyncPreferences.TrySet(key["computer.".Length..], v)) return null;
                return new Failure(ErrorCode.NotRunning, "Backup and Sync has not started yet.", null, "Try again in a moment.");
            }
        }
        return new Failure(ErrorCode.Internal, $"{key} could not be stored.");
    }

    // ---- writing

    public (IReadOnlyList<SettingApplied>? Applied, Failure? Failure) Apply(IReadOnlyList<SettingChange> changes, string source)
    {
        var outcome = OnUi<(IReadOnlyList<SettingApplied>?, Failure?)>(() =>
        {
            try
            {
                var copy = PointerConfig.Copy(engine.Config);
                var applied = new SettingApplied[changes.Count];
                var configChanges = new List<(SettingDescriptor, SettingRef, JsonNode?)>(); var at = new List<int>();
                for (var i = 0; i < changes.Count; i++)
                {
                    var d = registry.Find(changes[i].Ref.Key)!;
                    if (d.ScopeKind == "computer") continue;
                    configChanges.Add((d, changes[i].Ref, changes[i].Value)); at.Add(i);
                }
                var results = ConfigSettings.Apply(configChanges, copy);
                for (var n = 0; n < at.Count; n++) applied[at[n]] = results[n];
                if (results.Any(r => r.Changed))
                {
                    Writing = true;
                    try { engine.UpdateConfig(copy); } finally { Writing = false; }
                }
                for (var i = 0; i < changes.Count; i++)
                {
                    var d = registry.Find(changes[i].Ref.Key)!;
                    if (d.ScopeKind != "computer") continue;
                    var before = ReadComputer(d.Key);
                    var target = changes[i].Value == null ? d.Default?.DeepClone() : changes[i].Value;
                    if (!Jx.Same(before, target) && WriteComputer(d.Key, target) is { } f) return (null, f);
                    var after = ReadComputer(d.Key);
                    applied[i] = new SettingApplied(changes[i].Ref, before, after, !Jx.Same(before, after));
                }
                return (applied, null);
            }
            catch (ApiFailure f) { return (null, f.Failure); }
        });
        return outcome.Item2 != null || outcome.Item1 != null ? outcome : (null, new Failure(ErrorCode.Busy, "Perch's main thread did not answer in time.", null, "Try again in a moment."));
    }
}
