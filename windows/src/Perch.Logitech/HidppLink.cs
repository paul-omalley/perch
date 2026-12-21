using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Platform.Hid;

namespace Perch.Logitech;

/// <summary>
/// One HID++ connection: a receiver (Bolt, Lightspeed, Unifying) or a Bluetooth device. Requests go out on its 20-byte "long" channel
/// and answers come back on it; a receiver's 7-byte "short" channel is read as well, for its notices that a device has connected or
/// dropped, and for quick error answers from empty slots. Nothing is ever written to the short channel. Reports arrive on the HID
/// reader threads, so everything done in response is quick: answers go straight to the waiting request, and anything else is passed
/// on through <see cref="Notice"/>.
/// </summary>
internal sealed class HidppLink : IDisposable
{
    private readonly HidDevice longDevice;
    private readonly HidDevice? shortDevice;
    private readonly ResponseRouter router = new();
    private int softwareId;
    private int closedRaised;

    /// <summary>Shared by the interfaces of one receiver; see <see cref="Channels.GroupKey"/>.</summary>
    public string Key { get; }
    public string Label { get; }
    public bool IsReceiver { get; }
    public int ProductId { get; }
    public string ConnectionName => Models.ConnectionName(IsReceiver, ProductId);
    public bool IsOpen => longDevice.IsOpen;
    public bool HasShortChannel => shortDevice != null;

    /// <summary>A report that was not the answer to a request: a notification from a device, or a receiver's connection notice. Raised on a reader thread.</summary>
    public event Action<HidppLink, byte[]>? Notice;
    /// <summary>The long channel went away (the receiver was unplugged).</summary>
    public event Action<HidppLink>? Closed;

    private HidppLink(string key, HidInfo longInfo, HidDevice longDevice, HidDevice? shortDevice)
    {
        Key = key;
        Label = longInfo.Product ?? "Logitech";
        IsReceiver = Channels.IsReceiverPage(longInfo.UsagePage);
        ProductId = longInfo.Pid;
        this.longDevice = longDevice;
        this.shortDevice = shortDevice;
    }

    /// <summary>Open the channels of one receiver or device. Null if the long channel will not open (the reason is in <paramref name="error"/>).</summary>
    public static HidppLink? Open(string key, HidInfo longInfo, HidInfo? shortInfo, out int error)
    {
        var longDevice = HidDevice.Open(longInfo, out error, startReading: false);
        if (longDevice == null) return null;
        HidDevice? shortDevice = null;
        if (shortInfo != null)
        {
            shortDevice = HidDevice.Open(shortInfo, out var shortError, startReading: false);
            if (shortDevice == null) Log.Warn($"logitech: could not open the receiver's short channel (error {shortError}); connection notices will come from the rescans instead");
        }
        var link = new HidppLink(key, longInfo, longDevice, shortDevice);
        longDevice.ReportReceived += link.OnLongReport;
        longDevice.Closed += link.RaiseClosed;
        if (shortDevice != null) shortDevice.ReportReceived += link.OnShortReport;
        longDevice.StartReading();
        shortDevice?.StartReading();
        return link;
    }

    private void OnLongReport(byte[] report)
    {
        try
        {
            if (router.TryComplete(report, IsReceiver)) return;
            Notice?.Invoke(this, report);
        }
        catch (Exception e) { Log.Error("logitech: a report from " + Label + " could not be handled", e); }
    }

    private void OnShortReport(byte[] report)
    {
        try
        {
            if (router.TryComplete(report, IsReceiver)) return;          // an error answer for a request we sent
            Notice?.Invoke(this, report);
        }
        catch (Exception e) { Log.Error("logitech: a short report from " + Label + " could not be handled", e); }
    }

    private void RaiseClosed()
    {
        if (Interlocked.Exchange(ref closedRaised, 1) == 1) return;
        try { Closed?.Invoke(this); } catch (Exception e) { Log.Error("logitech: link close handler failed", e); }
    }

    /// <summary>Send one request to a device on this link and wait for its answer (null on an error, a failed write or a timeout).</summary>
    public async Task<byte[]?> Send(byte deviceIndex, byte featureIndex, int function, byte[] parameters, int timeoutMs)
    {
        if (!IsOpen) return null;
        byte sw;
        do
        {
            sw = (byte)((uint)Interlocked.Increment(ref softwareId) % 15 + 1);
        } while (HidppPolicy.ReservedSoftwareIds.Contains(sw));
        var wait = router.Expect(deviceIndex, featureIndex, sw, timeoutMs);
        var ok = false;
        try { ok = longDevice.Write(Hidpp.BuildLong(deviceIndex, featureIndex, function, sw, parameters)); }
        catch (Exception e) { Log.Warn("logitech: write failed: " + e.Message); }
        if (!ok)
        {
            router.Cancel(deviceIndex, featureIndex, sw);
            return null;
        }
        return await wait.ConfigureAwait(false);
    }

    public void Dispose()
    {
        longDevice.ReportReceived -= OnLongReport;
        longDevice.Closed -= RaiseClosed;
        if (shortDevice != null) shortDevice.ReportReceived -= OnShortReport;
        try { shortDevice?.Dispose(); } catch (Exception e) { Log.Warn("logitech: closing the short channel: " + e.Message); }
        try { longDevice.Dispose(); } catch (Exception e) { Log.Warn("logitech: closing the long channel: " + e.Message); }
    }
}
