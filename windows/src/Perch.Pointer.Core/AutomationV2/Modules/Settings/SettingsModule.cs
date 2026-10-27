using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The settings area (docs/cli-api-v2.md sections 8 and 15): the descriptor registry and its routes. Pure: it reaches the app only through <see cref="ISettingsHost"/>, so the same
/// code and the same conformance cases run against a fake host. The app's host sets <see cref="Ambient"/> (one runtime per app run); tests give the module a host directly.
/// </summary>
public sealed class SettingsModule : IAutomationModule
{
    /// <summary>The host the running app provides. Null until the app has attached one: then the area reports it is not available, as the stub did.</summary>
    public static volatile ISettingsHost? Ambient;

    private readonly ISettingsHost? fixedHost;
    private readonly SettingsRegistry registry;

    public SettingsModule() : this(null, null) { }
    public SettingsModule(ISettingsHost? host, SettingsRegistry? registry = null) { fixedHost = host; this.registry = registry ?? SettingsRegistry.Standard; }

    public string Id => "settings";

    private ISettingsHost? Host => fixedHost ?? Ambient;

    public void Register(ModuleBuilder b)
    {
        b.Area(() => Host == null ? new Capability(false, "The settings area is not built yet.") : new Capability(true));
        b.Feature("wholeConfigReset", () => Host?.SupportsResetAll == true ? new Capability(true) : new Capability(false, "Resetting the whole config is not built on Windows yet."));
        b.Feature("settingsRegistry", () => Host == null ? new Capability(false, "The settings area is not built yet.") : new Capability(true, null, $"{registry.Descriptors.Count} settings"));
        b.JobKind("setting.set");
        b.EventType("setting.changed");
        b.DoctorChecks(_ => Task.FromResult<IEnumerable<DoctorCheck>>(new[] { RegistryCheck(registry) }));

        var r = new SettingsRoutes(() => Host, registry);
        foreach (var route in r.Routes()) b.Route(route);
    }

    /// <summary>The doctor check settings.registry: every default in the table passes its own rules, and every name is unique.</summary>
    public static DoctorCheck RegistryCheck(SettingsRegistry? registry = null)
    {
        registry ??= SettingsRegistry.Standard;
        var problems = new List<string>(); var seen = new HashSet<string>();
        foreach (var d in registry.Descriptors)
        {
            if (!seen.Add(d.Lower)) problems.Add($"{d.Key} is listed twice.");
            if (d.Secret || d.IsNullable) continue;
            var c = SettingValidation.Check(d, d.Default);
            if (!c.Ok) problems.Add($"The default of {d.Key} is not allowed: {Jx.Str(c.Problems!.First?["message"])}");
        }
        if (registry.Descriptors.Count == 0) problems.Add("The settings table is empty.");
        if (problems.Count == 0) return DoctorCheck.Pass("settings.registry", "Settings registry", $"{registry.Descriptors.Count} settings described.");
        return new DoctorCheck("settings.registry", "fail", "Settings registry", problems[0], new JsonObject { ["problems"] = Jx.Strings(problems) }, new DoctorRemediation("This is a bug in this build of Perch."));
    }
}
