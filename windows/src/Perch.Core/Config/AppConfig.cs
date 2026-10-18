using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Core.Config;

/// <summary>Bindings that apply only in a narrower scope (one device and/or one app). Same JSON as the Mac.</summary>
public sealed class BindingProfile
{
    public string? Device { get; set; }
    /// <summary>The app this applies to while it is in front. On Windows: the process name in lower case, for example "chrome.exe".</summary>
    public string? App { get; set; }
    public string? AppName { get; set; }
    public List<ButtonBinding> Bindings { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public BindingScope Scope => new(Device, App);
}

/// <summary>Where a set of bindings applies: any device or one, in any app or one.</summary>
public readonly record struct BindingScope(string? Device = null, string? App = null)
{
    public static readonly BindingScope Everything = new();
    public bool IsEverything => Device == null && App == null;
}

/// <summary>
/// The Perch config file. Only what the Windows app uses is modelled; everything else (effects, gate, scroll,
/// device settings and so on) lives in <see cref="Extra"/> and is written back exactly as it was read.
/// </summary>
public sealed class AppConfig
{
    public int Version { get; set; } = 2;
    public List<ButtonBinding> Bindings { get; set; } = new();
    public List<BindingProfile> Profiles { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// <summary>
    /// Read one of the file's other top-level sections (<c>effects</c>, <c>gate</c>, <c>scroll</c>, <c>pointerSpeed</c>, <c>deviceSettings</c>,
    /// <c>deviceOverrides</c>, or a section a feature adds) as a typed object. Null if it is missing or cannot be read.
    /// The typed class should keep a <c>[JsonExtensionData]</c> member so that fields it does not know survive a save.
    /// </summary>
    public T? GetSection<T>(string name) where T : class
    {
        if (Extra == null || !Extra.TryGetValue(name, out var el)) return null;
        try { return el.Deserialize<T>(ConfigJson.Options); } catch (JsonException) { return null; }
    }

    /// <summary>Write one top-level section back. The rest of the file is untouched.</summary>
    public void SetSection<T>(string name, T value) where T : class
    {
        Extra ??= new Dictionary<string, JsonElement>();
        Extra[name] = JsonSerializer.SerializeToElement(value, ConfigJson.Options);
    }

    /// <summary>A small starting point: the IST Pro's Mission Control and window screenshot buttons, as on the Mac.</summary>
    public static AppConfig Starter()
    {
        var c = new AppConfig();
        c.Profiles.Add(new BindingProfile
        {
            Device = DeviceKinds.IstPro,
            Bindings =
            {
                new ButtonBinding(Trigger.Button(6), new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" }, "IST Pro button 7: Task View"),
                new ButtonBinding(Trigger.Button(4), new ActionSpec(ActionKinds.System) { SystemAction = "screenshotWindow" }, "IST Pro button 5: screenshot"),
            },
        });
        return c;
    }

    // ---- scopes and resolution (a port of the Mac's Profiles.swift)

    /// <summary>Most specific first: device and app, the app on any device, the device in any app, then everything.</summary>
    public IReadOnlyList<BindingScope> ScopeChain(BindingScope scope)
    {
        var chain = new List<BindingScope>();
        if (scope.Device != null && scope.App != null) chain.Add(scope);
        if (scope.App != null) chain.Add(new BindingScope(null, scope.App));
        if (scope.Device != null) chain.Add(new BindingScope(scope.Device, null));
        chain.Add(BindingScope.Everything);
        return chain;
    }

    /// <summary>The bindings stored for exactly this scope, with no inheritance.</summary>
    public IReadOnlyList<ButtonBinding> OwnBindings(BindingScope scope)
    {
        if (scope.IsEverything) return Bindings;
        return Profiles.FirstOrDefault(p => p.Scope == scope)?.Bindings ?? new List<ButtonBinding>();
    }

    /// <summary>Replace the bindings stored for exactly this scope. An empty device-only profile is dropped; an app profile is kept.</summary>
    public void SetOwnBindings(IEnumerable<ButtonBinding> list, BindingScope scope, string? appName = null)
    {
        var l = list.ToList();
        if (scope.IsEverything) { Bindings = l; return; }
        var i = Profiles.FindIndex(p => p.Scope == scope);
        if (i >= 0)
        {
            Profiles[i].Bindings = l;
            if (appName != null) Profiles[i].AppName = appName;
            if (l.Count == 0 && scope.App == null) Profiles.RemoveAt(i);
        }
        else if (l.Count > 0 || scope.App != null)
        {
            Profiles.Add(new BindingProfile { Device = scope.Device, App = scope.App, AppName = appName, Bindings = l });
        }
    }

    /// <summary>The scope whose own binding decides <paramref name="trigger"/> when looking from <paramref name="scope"/>.</summary>
    public BindingScope? BindingSource(Trigger trigger, BindingScope scope)
    {
        foreach (var s in ScopeChain(scope))
            if (OwnBindings(s).Any(b => b.Trigger == trigger)) return s;
        return null;
    }

    /// <summary>The binding in force for the trigger as seen from the scope. A passthrough reads as none.</summary>
    public ButtonBinding? EffectiveBinding(Trigger trigger, BindingScope scope)
    {
        var source = BindingSource(trigger, scope);
        if (source == null) return null;
        var b = OwnBindings(source.Value).First(x => x.Trigger == trigger);
        return b.Action.Kind == ActionKinds.Passthrough ? null : b;
    }

    /// <summary>What the trigger would do if the scope had no binding of its own for it.</summary>
    public ButtonBinding? InheritedBinding(Trigger trigger, BindingScope scope)
    {
        if (scope.IsEverything) return null;
        foreach (var s in ScopeChain(scope).Skip(1))
        {
            var b = OwnBindings(s).FirstOrDefault(x => x.Trigger == trigger);
            if (b != null) return b.Action.Kind == ActionKinds.Passthrough ? null : b;
        }
        return null;
    }

    /// <summary>Everything in force for the device while the app is in front.</summary>
    public ResolvedBindings Resolve(string? device, string? app)
    {
        var result = new Dictionary<Trigger, ButtonBinding>();
        foreach (var s in ScopeChain(new BindingScope(device, app)).Reverse())
        {
            foreach (var b in OwnBindings(s))
            {
                if (b.Action.Kind == ActionKinds.Passthrough) result.Remove(b.Trigger);
                else result[b.Trigger] = b;
            }
        }
        return new ResolvedBindings(result);
    }

    /// <summary>The distinct apps that have a profile of their own, for the settings window.</summary>
    public IEnumerable<(string App, string? Name)> KnownApps() =>
        Profiles.Where(p => p.App != null).GroupBy(p => p.App!).Select(g => (g.Key, g.Select(p => p.AppName).FirstOrDefault(n => n != null)));
}

/// <summary>The bindings in force for one device in one app, ready for quick lookups on the hot path.</summary>
public sealed class ResolvedBindings
{
    public static readonly ResolvedBindings Empty = new(new Dictionary<Trigger, ButtonBinding>());

    private readonly Dictionary<Trigger, ButtonBinding> byTrigger;
    public ResolvedBindings(Dictionary<Trigger, ButtonBinding> map) { byTrigger = map; }

    public ButtonBinding? For(Trigger t) => byTrigger.GetValueOrDefault(t);
    public ButtonBinding? ForButton(int hidBit) => For(Trigger.Button(hidBit));
    public ButtonBinding? ForWheel(WheelDirection d) => For(Trigger.WheelNotch(d));
    public ButtonBinding? ForKey(int vk) => For(new Trigger(Trigger.Key, vk));
    public IEnumerable<ButtonBinding> All => byTrigger.Values;
    public IEnumerable<KeyValuePair<Trigger, ButtonBinding>> Pairs => byTrigger;
    public int Count => byTrigger.Count;
}
