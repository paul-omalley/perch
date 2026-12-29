using System.Runtime.InteropServices;
using System.Text;
using Perch.Platform.Native;

namespace Perch.Platform.Hid;

/// <summary>One HID interface Windows lists (a top-level collection: a keyboard, a mouse, a vendor channel).</summary>
public sealed class HidInfo
{
    public required string Path { get; init; }
    public ushort Vid { get; init; }
    public ushort Pid { get; init; }
    public ushort UsagePage { get; init; }
    public ushort Usage { get; init; }
    /// <summary>Report sizes in bytes, including the leading report id byte, as Windows reports them.</summary>
    public ushort InputLength { get; init; }
    public ushort OutputLength { get; init; }
    public ushort FeatureLength { get; init; }
    public string? Product { get; init; }
    public string? Serial { get; init; }
    public string? Manufacturer { get; init; }

    public bool IsKeyboardCollection => UsagePage == 1 && Usage == 6;
    public bool IsMouseCollection => UsagePage == 1 && Usage == 2;
    public string Id => $"{Vid:x4}:{Pid:x4}";
    public override string ToString() => $"{Id} {UsagePage:X4}/{Usage:X4} in/out/feature {InputLength}/{OutputLength}/{FeatureLength} {Product}";
}

public static class HidEnumerator
{
    /// <summary>Every present HID interface, described by opening it for query only (which Windows allows for every collection).</summary>
    public static List<HidInfo> List(Func<HidInfo, bool>? filter = null)
    {
        var result = new List<HidInfo>();
        Win32.HidD_GetHidGuid(out var guid);
        foreach (var path in Win32.EnumerateInterfaces(guid))
        {
            var h = Win32.CreateFile(path, 0, Win32.SHARE_RW, IntPtr.Zero, Win32.OPEN_EXISTING, 0, IntPtr.Zero);
            if (h == Win32.InvalidHandle) continue;
            try
            {
                var a = new HIDD_ATTRIBUTES { Size = Marshal.SizeOf<HIDD_ATTRIBUTES>() };
                if (!Win32.HidD_GetAttributes(h, ref a)) continue;
                ushort page = 0, usage = 0, inLen = 0, outLen = 0, featLen = 0;
                if (Win32.HidD_GetPreparsedData(h, out var pp))
                {
                    Win32.HidP_GetCaps(pp, out var caps);
                    page = caps.UsagePage; usage = caps.Usage; inLen = caps.InputReportByteLength; outLen = caps.OutputReportByteLength; featLen = caps.FeatureReportByteLength;
                    Win32.HidD_FreePreparsedData(pp);
                }
                var info = new HidInfo
                {
                    Path = path, Vid = a.VendorID, Pid = a.ProductID, UsagePage = page, Usage = usage,
                    InputLength = inLen, OutputLength = outLen, FeatureLength = featLen,
                    Product = GetString(h, Win32.HidD_GetProductString), Serial = GetString(h, Win32.HidD_GetSerialNumberString),
                    Manufacturer = GetString(h, Win32.HidD_GetManufacturerString),
                };
                if (filter == null || filter(info)) result.Add(info);
            }
            finally { Win32.CloseHandle(h); }
        }
        return result;
    }

    private delegate bool StringGetter(IntPtr h, StringBuilder b, int bytes);

    private static string? GetString(IntPtr h, StringGetter getter)
    {
        var sb = new StringBuilder(128);
        return getter(h, sb, 256) ? sb.ToString() : null;
    }
}

/// <summary>
/// An open HID interface. Reading runs on its own thread (reports arrive through <see cref="ReportReceived"/>); writes and feature
/// reports use a second handle, because a synchronous handle that is busy reading would block a write on the same handle.
/// Report buffers always start with the report id byte (0 when the device does not number its reports), as Windows presents them.
/// </summary>
public sealed class HidDevice : IDisposable
{
    private readonly IntPtr readHandle;
    private readonly IntPtr controlHandle;
    private readonly object writeGate = new();
    private Thread? thread;
    private volatile bool closing;
    private int closedRaised;

    public HidInfo Info { get; }
    public bool IsOpen => !closing;

    /// <summary>An input report arrived. The array is a copy and is yours to keep. Raised on the reader thread.</summary>
    public event Action<byte[]>? ReportReceived;
    /// <summary>The device went away (unplugged, asleep) or was closed.</summary>
    public event Action? Closed;

    private HidDevice(HidInfo info, IntPtr read, IntPtr control) { Info = info; readHandle = read; controlHandle = control; }

    /// <summary>Open an interface for reading and writing. Returns null if Windows refuses (keyboards and mice are locked to ordinary apps).</summary>
    public static HidDevice? Open(HidInfo info, out int error, bool startReading = true)
    {
        error = 0;
        var control = Win32.CreateFile(info.Path, Win32.GENERIC_READ | Win32.GENERIC_WRITE, Win32.SHARE_RW, IntPtr.Zero, Win32.OPEN_EXISTING, 0, IntPtr.Zero);
        if (control == Win32.InvalidHandle) { error = Marshal.GetLastWin32Error(); return null; }
        var read = Win32.CreateFile(info.Path, Win32.GENERIC_READ | Win32.GENERIC_WRITE, Win32.SHARE_RW, IntPtr.Zero, Win32.OPEN_EXISTING, 0, IntPtr.Zero);
        if (read == Win32.InvalidHandle) { error = Marshal.GetLastWin32Error(); Win32.CloseHandle(control); return null; }
        var d = new HidDevice(info, read, control);
        if (startReading && info.InputLength > 0) d.StartReading();
        return d;
    }

    public static HidDevice? Open(HidInfo info, bool startReading = true) => Open(info, out _, startReading);

    public void StartReading()
    {
        if (thread != null) return;
        thread = new Thread(ReadLoop) { IsBackground = true, Name = "HID read " + Info.Id };
        thread.Start();
    }

    private void ReadLoop()
    {
        var buf = new byte[Math.Max((int)Info.InputLength, 8)];
        while (!closing)
        {
            if (!Win32.ReadFile(readHandle, buf, buf.Length, out var n, IntPtr.Zero)) break;
            if (n <= 0) continue;
            var copy = new byte[n];
            Array.Copy(buf, copy, n);
            try { ReportReceived?.Invoke(copy); }
            catch (Exception e) { Log.Error("HID report handler failed on " + Info.Id, e); }
        }
        RaiseClosed();
    }

    private void RaiseClosed()
    {
        if (Interlocked.Exchange(ref closedRaised, 1) == 1) return;
        try { Closed?.Invoke(); } catch (Exception e) { Log.Error("HID closed handler failed", e); }
    }

    /// <summary>
    /// Send an output report. <paramref name="report"/> starts with the report id (0 if none); it is padded with zeros to the
    /// size Windows expects. Returns false if the write failed.
    /// </summary>
    public bool Write(byte[] report)
    {
        if (closing) return false;
        var len = Info.OutputLength > 0 ? Info.OutputLength : report.Length;
        var buf = new byte[Math.Max(len, report.Length)];
        Array.Copy(report, buf, report.Length);
        lock (writeGate)
            return Win32.WriteFile(controlHandle, buf, buf.Length, out _, IntPtr.Zero);
    }

    /// <summary>Send a feature report. <paramref name="report"/> starts with the report id (0 if none).</summary>
    public bool SetFeature(byte[] report)
    {
        if (closing) return false;
        var len = Info.FeatureLength > 0 ? Info.FeatureLength : report.Length;
        var buf = new byte[Math.Max(len, report.Length)];
        Array.Copy(report, buf, report.Length);
        lock (writeGate) return Win32.HidD_SetFeature(controlHandle, buf, buf.Length);
    }

    /// <summary>Read a feature report. The first byte of the result is the report id you asked for. Null on failure.</summary>
    public byte[]? GetFeature(byte reportId)
    {
        if (closing) return null;
        var buf = new byte[Math.Max((int)Info.FeatureLength, 2)];
        buf[0] = reportId;
        lock (writeGate) return Win32.HidD_GetFeature(controlHandle, buf, buf.Length) ? buf : null;
    }

    /// <summary>
    /// Send a request and wait for the matching input report (VIA and HID++ both work this way). Returns null on timeout.
    /// Only one request at a time per device: calls are queued.
    /// </summary>
    public byte[]? Request(byte[] report, Func<byte[], bool> isReply, int timeoutMs = 1000)
    {
        lock (requestGate)
        {
            byte[]? reply = null;
            using var got = new ManualResetEventSlim(false);
            void Handler(byte[] r)
            {
                if (reply == null && isReply(r)) { reply = r; got.Set(); }
            }
            ReportReceived += Handler;
            try
            {
                if (!Write(report)) return null;
                return got.Wait(timeoutMs) ? reply : null;
            }
            finally { ReportReceived -= Handler; }
        }
    }

    private readonly object requestGate = new();

    private int disposedFlag;

    public void Dispose()
    {
        if (Interlocked.Exchange(ref disposedFlag, 1) == 1) return;
        closing = true;
        // Cancel anything pending on both handles first, so a read or a stuck write cannot hold the shutdown up.
        Win32.CancelIoEx(readHandle, IntPtr.Zero);
        Win32.CancelIoEx(controlHandle, IntPtr.Zero);
        var gotGate = Monitor.TryEnter(writeGate, 500);          // never close the control handle in the middle of a write
        try { Win32.CloseHandle(controlHandle); }
        finally { if (gotGate) Monitor.Exit(writeGate); }
        // The read handle is closed after the reader thread has seen the cancellation, so it never reads a freed handle.
        var t = thread;
        if (t != null && t != Thread.CurrentThread)
        {
            if (!t.Join(500)) { Win32.CancelIoEx(readHandle, IntPtr.Zero); t.Join(500); }   // the cancel can be missed if the reader was between reads
        }
        Win32.CloseHandle(readHandle);
        RaiseClosed();
    }
}

/// <summary>
/// Watches for HID interfaces arriving and leaving, once for the whole app (one poll every two seconds), and tells any feature
/// that cares. Features filter the snapshot for the vendor, product or usage they own.
/// </summary>
public sealed class HidWatcher : IDisposable
{
    public static HidWatcher Instance { get; } = new();

    /// <summary>A made-up device list used instead of the real one, only for documentation screenshots.</summary>
    public static IReadOnlyList<HidInfo>? Demo { get; set; }

    private readonly object gate = new();
    private System.Threading.Timer? timer;
    private List<HidInfo> last = new();
    private int started;

    /// <summary>The full list changed. Raised on a thread-pool thread with the new snapshot.</summary>
    public event Action<IReadOnlyList<HidInfo>>? Changed;

    public IReadOnlyList<HidInfo> Snapshot { get { lock (gate) return last; } }

    public void Start()
    {
        if (Interlocked.Exchange(ref started, 1) == 1) return;
        timer = new System.Threading.Timer(_ => { Poll(); try { timer?.Change(2000, Timeout.Infinite); } catch (ObjectDisposedException) { } }, null, 0, Timeout.Infinite);
    }

    /// <summary>Check now rather than waiting for the next poll.</summary>
    public void Poll()
    {
        try
        {
            var now = Demo?.ToList() ?? HidEnumerator.List();
            bool changed;
            lock (gate)
            {
                var a = last.Select(h => h.Path).OrderBy(p => p, StringComparer.OrdinalIgnoreCase);
                var b = now.Select(h => h.Path).OrderBy(p => p, StringComparer.OrdinalIgnoreCase);
                changed = !a.SequenceEqual(b, StringComparer.OrdinalIgnoreCase);
                if (changed) last = now;
            }
            if (changed) Changed?.Invoke(now);
        }
        catch (Exception e) { Log.Warn("HID poll failed: " + e.Message); }
    }

    public void Dispose() { timer?.Dispose(); }
}
