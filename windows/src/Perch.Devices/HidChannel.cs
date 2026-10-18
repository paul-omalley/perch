using Perch.Devices.Core;
using Perch.Platform;
using Perch.Platform.Hid;

namespace Perch.Devices;

/// <summary>
/// A vendor channel of the IST Pro (or its dongle) as a feature-report channel. It is opened only when something is first sent to it
/// (so a channel the first one answered for is never opened at all), for write and read of feature reports only (no input reading).
/// </summary>
internal sealed class HidChannel : IFeatureChannel, IDisposable
{
    private readonly HidInfo info;
    private HidDevice? device;
    private bool tried;

    public HidChannel(HidInfo info) { this.info = info; }

    public string Name => $"{info.UsagePage:X4}/{info.Usage}";
    /// <summary>The Windows error if it would not open (0 if it opened or was not tried).</summary>
    public int OpenError { get; private set; }
    public bool WasOpened => device != null;
    public bool Refused => tried && device == null;

    private HidDevice? Device()
    {
        if (tried) return device;
        tried = true;
        device = HidDevice.Open(info, out var error, startReading: false);
        OpenError = error;
        if (device == null) Log.Warn($"IST Pro channel {info.Id} {Name}: Windows would not open it (error {error})");
        return device;
    }

    public bool SetFeature(byte[] report)
    {
        try { return Device()?.SetFeature(report) ?? false; }
        catch (Exception e) { Log.Warn("IST Pro SetFeature failed: " + e.Message); return false; }
    }

    public byte[]? GetFeature(byte reportId)
    {
        try { return Device()?.GetFeature(reportId); }
        catch (Exception e) { Log.Warn("IST Pro GetFeature failed: " + e.Message); return null; }
    }

    public void Dispose() { try { device?.Dispose(); } catch { } device = null; }
}
