using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Platform.Features;

namespace Perch.Logitech;

/// <summary>
/// Logitech HID++ over Bolt and Lightspeed (and Bluetooth, where Windows allows): MX Master 3S, Spotlight, Spotlight 2, G PRO X2
/// Superstrike, and any other Logitech mouse by the name it reports. Diverts the controls that have a binding, reads and writes the
/// device settings the person chooses, and plays haptic patterns.
/// </summary>
public sealed class LogitechFeature : IPerchFeature
{
    private LogitechService? service;
    private IPerchHost? host;

    public string Id => LogitechRegistration.OwnerId;

    /// <summary>Raised when a device arrives, leaves or changes what the Home page shows. May be raised on any thread (the shell moves it to the UI thread).</summary>
    public event Action? DevicesChanged;

    public void Start(IPerchHost host)
    {
        this.host = host;
        try
        {
            service = new LogitechService(host);
            service.Changed += () => DevicesChanged?.Invoke();
            service.Start();                       // returns quickly: the slow work is on the thread pool
        }
        catch (Exception e)
        {
            Log.Error("logitech: could not start", e);
            service = null;
        }
    }

    public void Stop()
    {
        try { service?.Stop(); }
        catch (Exception e) { Log.Error("logitech: could not stop cleanly", e); }
    }

    public IReadOnlyList<DeviceInfo> Devices()
    {
        try { return service?.Devices() ?? Array.Empty<DeviceInfo>(); }
        catch (Exception e) { Log.Error("logitech: listing devices failed", e); return Array.Empty<DeviceInfo>(); }
    }

    public IEnumerable<PerchPage> PagesFor(DeviceInfo device)
    {
        if (service == null || host == null || device.Feature != Id) return Array.Empty<PerchPage>();
        return new PerchPage[] { new LogitechSettingsPage(service, host, device.Kind), new LogitechControlsPage(service, host, device.Kind) };
    }

    public IEnumerable<PerchPage> GlobalPages()
    {
        if (service == null || host == null) return Array.Empty<PerchPage>();
        return new PerchPage[] { new LogitechOverviewPage(service, host) };
    }
}
