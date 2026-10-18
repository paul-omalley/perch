using Perch.Macros.Core;
using Perch.Platform;
using Perch.Platform.Features;

namespace Perch.Macros;

/// <summary>
/// Full macros that run from any bound control: a named list of steps (keys, text, waits, clicks, scrolls and ordinary Perch actions),
/// played when a mouse button, wheel notch, trackpad gesture or touchpad gesture bound to the "macro" action is used.
/// The format is shared with the Mac app (docs/perch-macros-format.md).
/// </summary>
public sealed class MacrosFeature : IPerchFeature
{
    private MacroRuntime? runtime;

    // The planner is told about the "macro" kind as soon as the feature exists, which is before any binding is resolved, so a binding
    // made on the Mac (or earlier here) is planned as runnable from the very first lookup.
    static MacrosFeature() => MacroKinds.Register();

    public string Id => MacroKinds.FeatureId;
    public event Action? DevicesChanged { add { } remove { } }

    public void Start(IPerchHost host)
    {
        runtime = new MacroRuntime(host);
        runtime.Start();
    }

    public void Stop()
    {
        try { runtime?.Stop(); }
        catch (Exception e) { Log.Error("Macros did not stop cleanly", e); }
        finally { runtime = null; }
    }

    public IReadOnlyList<DeviceInfo> Devices() => Array.Empty<DeviceInfo>();
    public IEnumerable<PerchPage> PagesFor(DeviceInfo device) => Array.Empty<PerchPage>();
    public IEnumerable<PerchPage> GlobalPages() { yield return new MacrosPage(() => runtime); }
}
