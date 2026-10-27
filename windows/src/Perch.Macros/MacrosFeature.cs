using Perch.Macros.Core;
using Perch.Platform;
using Perch.Platform.Features;

namespace Perch.Macros;

/// <summary>How a run ended: <c>completed</c>, <c>stopped</c> (a Stop, a second press, Pause, sleep, a restart) or <c>time-limit</c> (the ten minute cap).</summary>
public sealed record MacroRunSummary(string Ending, int Passes, int DurationMs);

public enum MacroApiStartKind { Started, Busy, Empty, Paused, NotRunning }

/// <summary>
/// Full macros that run from any bound control: a named list of steps (keys, text, waits, clicks, scrolls and ordinary Perch actions),
/// played when a mouse button, wheel notch, trackpad gesture or touchpad gesture bound to the "macro" action is used.
/// The format is shared with the Mac app (docs/perch-macros-format.md).
/// </summary>
public sealed class MacrosFeature : IPerchFeature
{
    private MacroRuntime? runtime;
    private static MacroRuntime? current;

    /// <summary>How many macros are playing now (the tray menu's "Stop all macros" is only live while this is above zero).</summary>
    public static int RunningCount => current?.RunningCount ?? 0;

    /// <summary>Stop every macro that is playing and let go of every key and button they hold (the tray menu's "Stop all macros").</summary>
    public static void StopAll() => current?.StopAll();

    // ---- for the automation API (the macros area): what is playing, start a run and hear how it goes, stop and be sure it has let go

    /// <summary>The ids (lower case) of the macros playing now, from any cause.</summary>
    public static IReadOnlyCollection<string> RunningIds() => current?.RunningIds() ?? Array.Empty<string>();

    /// <summary>Start a macro as a job: once, as a wheel notch would. <see cref="MacroApiStartKind.NotRunning"/> when the feature has not started.</summary>
    public static MacroApiStartKind StartApi(Macro macro, Action<int, int, string> onStep, Action<MacroRunSummary> onEnd) =>
        current?.StartApi(macro, onStep, onEnd) ?? MacroApiStartKind.NotRunning;

    /// <summary>Stop one macro now and wait until every key and button it held is let go. True when it was playing.</summary>
    public static bool StopAndWait(string macroId) => current?.StopAndWait(macroId) ?? false;

    /// <summary>Stop every macro, as "Stop all macros" does, and wait until everything is let go. Returns how many were playing.</summary>
    public static int StopAllAndWait() => current?.StopAllAndWait() ?? 0;

    /// <summary>The old <c>macro.run</c> command: the press of a control that is never held. Returns what the press did (Busy when eight macros are playing), or null when the feature is not running.</summary>
    public static MacroDownOutcome? RunLegacy(Macro macro) => current?.RunLegacy(macro);

    /// <summary>Whether Perch is paused (no macro starts then).</summary>
    public static bool Paused => current?.Paused ?? false;

    // The planner is told about the "macro" kind as soon as the feature exists, which is before any binding is resolved, so a binding
    // made on the Mac (or earlier here) is planned as runnable from the very first lookup.
    static MacrosFeature() => MacroKinds.Register();

    public string Id => MacroKinds.FeatureId;
    public event Action? DevicesChanged { add { } remove { } }

    public void Start(IPerchHost host)
    {
        runtime = new MacroRuntime(host);
        current = runtime;
        runtime.Start();
    }

    public void Stop()
    {
        try { runtime?.Stop(); }
        catch (Exception e) { Log.Error("Macros did not stop cleanly", e); }
        finally { runtime = null; current = null; }
    }

    public IReadOnlyList<DeviceInfo> Devices() => Array.Empty<DeviceInfo>();
    public IEnumerable<PerchPage> PagesFor(DeviceInfo device) => Array.Empty<PerchPage>();
    public IEnumerable<PerchPage> GlobalPages() { yield return new MacrosPage(() => runtime); }
}
