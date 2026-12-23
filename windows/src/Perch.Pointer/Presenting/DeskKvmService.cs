using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>
/// Manages cached external monitor DDC/CI state, preset execution (DDC first, opt-in Easy-Switch last), and background
/// execution so the WPF UI thread never blocks on monitor I2C or HID++ requests.
/// </summary>
internal sealed class DeskKvmService : IDisposable
{
    private readonly IPerchHost host;
    private readonly DeskKvmExecutor executor;
    private readonly object stateGate = new();
    private readonly SemaphoreSlim ioGate = new(1, 1);
    private IReadOnlyList<DeskKvmMonitorSnapshot> monitors = Array.Empty<DeskKvmMonitorSnapshot>();
    private string? lastPresetId;
    private string? lastPresetName;
    private bool refreshing;
    private bool disposed;

    public event Action? Changed;

    public DeskKvmService(IPerchHost host, IDdcMonitorBridge? bridge = null)
    {
        this.host = host;
        executor = new DeskKvmExecutor(bridge ?? new WindowsDdcMonitorBridge(), host.SwitchEasySwitchHostAsync);
        _ = RefreshMonitorsAsync();
    }

    public IReadOnlyList<DeskKvmMonitorSnapshot> Monitors
    {
        get { lock (stateGate) return monitors; }
    }

    public bool IsRefreshing
    {
        get { lock (stateGate) return refreshing; }
    }

    public DeskKvmStatus Status
    {
        get
        {
            var settings = PointerConfig.DeskKvm(host.Config);
            lock (stateGate)
            {
                return new DeskKvmStatus(monitors, settings.AllowHostSwitch, settings.Presets.Count, lastPresetId, lastPresetName);
            }
        }
    }

    public IReadOnlyList<EasySwitchDeviceSnapshot> EasySwitchDevices() => host.EasySwitchDevices();

    public async Task RefreshMonitorsAsync()
    {
        if (disposed) return;
        lock (stateGate) refreshing = true;
        RaiseChanged();
        try
        {
            await ioGate.WaitAsync().ConfigureAwait(false);
            try
            {
                var found = await Task.Run(() => executor.ReadMonitors()).ConfigureAwait(false);
                lock (stateGate) monitors = found;
            }
            finally { ioGate.Release(); }
        }
        catch (Exception e)
        {
            Log.Warn("desk-kvm: monitor refresh failed: " + e.Message);
        }
        finally
        {
            lock (stateGate) refreshing = false;
            RaiseChanged();
        }
    }

    public async Task<(bool Ok, string Message)> SetBrightnessAsync(int value, string? display = null)
    {
        await EnsureMonitorsLoadedAsync().ConfigureAwait(false);
        await ioGate.WaitAsync().ConfigureAwait(false);
        try
        {
            var snapshot = Monitors;
            var result = await Task.Run(() => executor.SetBrightnessAsync(value, display, snapshot)).ConfigureAwait(false);
            lock (stateGate) monitors = result.Updated;
            RaiseChanged();
            return (result.Ok, result.Message);
        }
        finally { ioGate.Release(); }
    }

    public async Task<(bool Ok, string Message)> SetContrastAsync(int value, string? display = null)
    {
        await EnsureMonitorsLoadedAsync().ConfigureAwait(false);
        await ioGate.WaitAsync().ConfigureAwait(false);
        try
        {
            var snapshot = Monitors;
            var result = await Task.Run(() => executor.SetContrastAsync(value, display, snapshot)).ConfigureAwait(false);
            lock (stateGate) monitors = result.Updated;
            RaiseChanged();
            return (result.Ok, result.Message);
        }
        finally { ioGate.Release(); }
    }

    public async Task<(bool Ok, string Message)> SetInputAsync(string sourceText, string? display = null)
    {
        if (DdcInputs.Parse(sourceText) is not { } code)
            return (false, "source must be a valid DDC/CI input (for example hdmi1, dp1, usbc, or 0x11).");
        await EnsureMonitorsLoadedAsync().ConfigureAwait(false);
        await ioGate.WaitAsync().ConfigureAwait(false);
        try
        {
            var snapshot = Monitors;
            var result = await Task.Run(() => executor.SetInputAsync(code, display, snapshot)).ConfigureAwait(false);
            lock (stateGate) monitors = result.Updated;
            RaiseChanged();
            return (result.Ok, result.Message);
        }
        finally { ioGate.Release(); }
    }

    public async Task<(bool Ok, string Message)> SwitchHostAsync(int channel, string? deviceKind = null)
    {
        var allow = PointerConfig.DeskKvm(host.Config).AllowHostSwitch;
        var res = await executor.SwitchHostAsync(channel, deviceKind, allow).ConfigureAwait(false);
        RaiseChanged();
        return res;
    }

    public async Task<(bool Ok, string Message)> RunPresetAsync(string query)
    {
        var settings = PointerConfig.DeskKvm(host.Config);
        var preset = DeskKvmNames.Find(query, settings.Presets);
        if (preset == null)
            return (false, $"No Desk KVM preset matched \"{query}\".");
        if (preset.Monitors.Count > 0)
            await EnsureMonitorsLoadedAsync().ConfigureAwait(false);
        await ioGate.WaitAsync().ConfigureAwait(false);
        try
        {
            var snapshot = Monitors;
            var result = await executor.RunPresetAsync(preset, snapshot, settings.AllowHostSwitch).ConfigureAwait(false);
            lock (stateGate)
            {
                monitors = result.Updated;
                if (result.Ok)
                {
                    lastPresetId = preset.Id;
                    lastPresetName = preset.Name;
                }
            }
            RaiseChanged();
            return (result.Ok, result.Message);
        }
        finally { ioGate.Release(); }
    }

    private async Task EnsureMonitorsLoadedAsync()
    {
        if (Monitors.Count > 0) return;
        await RefreshMonitorsAsync().ConfigureAwait(false);
    }

    private void RaiseChanged()
    {
        if (!disposed) Changed?.Invoke();
    }

    public void Dispose()
    {
        disposed = true;
    }
}
