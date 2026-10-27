using System.Text.Json.Nodes;
using Microsoft.Win32;
using Perch.Platform;
using Perch.Pointer.Core.V2;
using Perch.Pointer.WindowTools;

namespace Perch.Windows.Control.AutomationV2;

/// <summary>The windows area's part of the host bridge (contract section 15): the displays and windows service, and the <c>display.changed</c> event.</summary>
internal sealed partial class HostBridge
{
    private WindowsAreaHost? windowsArea;
    private DisplayChangeWatcher? displayWatcher;

    /// <summary>Register the windows area's host service (called from <see cref="AutomationHostParts.Attach"/>).</summary>
    public void AttachWindowsArea()
    {
        windowsArea = new WindowsAreaHost(() => { try { return Diagnose.IsElevatedNow(); } catch (Exception) { return false; } });
        Add<IWindowsAreaHost>(windowsArea);
        WindowsModule.Default = windowsArea;                     // the capability checks have no request to read a service from
    }

    /// <summary>Start raising <c>display.changed</c> on the bus (once the runtime exists).</summary>
    public void StartWindowEvents(EventBus events)
    {
        if (windowsArea == null) return;
        displayWatcher?.Dispose();
        displayWatcher = new DisplayChangeWatcher(windowsArea, events);
    }
}

/// <summary>Raises <c>display.changed</c> once when displays are added, removed or rearranged (Windows says so several times in a row: one event for the burst).</summary>
internal sealed class DisplayChangeWatcher : IDisposable
{
    private readonly WindowsAreaHost host;
    private readonly EventBus events;
    private readonly object gate = new();
    private System.Threading.Timer? timer;
    private bool disposed;

    public DisplayChangeWatcher(WindowsAreaHost host, EventBus events)
    {
        this.host = host; this.events = events;
        SystemEvents.DisplaySettingsChanged += OnChanged;
        AppDomain.CurrentDomain.ProcessExit += OnExit;
    }

    private void OnExit(object? sender, EventArgs e) => Dispose();

    private void OnChanged(object? sender, EventArgs e)
    {
        lock (gate)
        {
            if (disposed) return;
            timer?.Dispose();
            timer = new System.Threading.Timer(_ => Raise(), null, 300, Timeout.Infinite);
        }
    }

    private void Raise()
    {
        try { events.Publish("display.changed", WindowsModule.DisplayChangedData(host.Displays())); }
        catch (Exception e) { Log.Warn("Could not raise display.changed: " + e.Message); }
    }

    public void Dispose()
    {
        lock (gate)
        {
            if (disposed) return;
            disposed = true;
            timer?.Dispose(); timer = null;
        }
        SystemEvents.DisplaySettingsChanged -= OnChanged;
        AppDomain.CurrentDomain.ProcessExit -= OnExit;
    }
}
