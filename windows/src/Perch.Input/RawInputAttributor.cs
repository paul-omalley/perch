using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Interop;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Native;

namespace Perch.Input;

/// <summary>
/// Works out which mouse an event came from. Low-level hooks do not say, so this listens to Raw Input (which does)
/// and remembers the most recent mouse (the hook can see an event just before Raw Input reports its device, so the last
/// known mouse is the best guess). It also reports each raw movement (counts, not pixels) for features that need the mouse's own resolution.
/// Only mouse data is read; nothing from keyboards.
/// </summary>
public sealed class RawInputAttributor : IDisposable
{
    // Per raw device: its kind and the registry version it was worked out under (a mouse seen before the Logitech feature has named it must be looked at again).
    private readonly Dictionary<IntPtr, (string? Kind, int Version)> kinds = new();
    private readonly HwndSource source;
    private volatile string? lastKind;
    private string? lastMoveKind;
    private long lastMoveTicks;

    /// <summary>Raised on the UI thread for every raw mouse movement: device kind (or null), dx, dy in the mouse's own counts.</summary>
    public event Action<string?, int, int>? RawMove;

    public RawInputAttributor()
    {
        // A hidden top-level window: it never shows, but gets Raw Input for as long as it lives.
        var p = new HwndSourceParameters("Perch raw input") { WindowStyle = 0, ExtendedWindowStyle = 0x80, Width = 0, Height = 0 };
        source = new HwndSource(p);
        source.AddHook(WndProc);
        var dev = new[] { new RAWINPUTDEVICE { UsagePage = 1, Usage = 2, Flags = Win32.RIDEV_INPUTSINK, Target = source.Handle } };
        if (!Win32.RegisterRawInputDevices(dev, 1, (uint)Marshal.SizeOf<RAWINPUTDEVICE>()))
            Log.Warn("Raw Input registration failed (error " + Marshal.GetLastWin32Error() + "); mouse attribution is off");
    }

    /// <summary>
    /// Whether anything wants <see cref="RawMove"/> right now. Raw movement arrives for every report of every mouse, so it is only
    /// raised while a pointer mode (scroll mode, a gesture, the highlighter) is using it. Attribution still updates either way.
    /// </summary>
    public static volatile bool RawMovesWanted;

    /// <summary>How many other parts of Perch (the polling-rate test) have asked for <see cref="RawMove"/> right now.</summary>
    private static int extraDemand;
    public static void AddRawMoveDemand(int by) => Interlocked.Add(ref extraDemand, by);

    /// <summary>
    /// The device kind of the mouse that last did anything (a move, a click or the wheel). It does not expire: the first wheel notch
    /// or click after a pause still has its mouse. It is null only if no mouse has been seen yet, or the last one is not one Perch names.
    /// </summary>
    public string? RecentKind => lastKind;

    /// <summary>The mouse that last <em>moved</em>, only if that was within 3 seconds, so a touchpad is not blamed on a mouse put down long ago.</summary>
    public string? RecentMoveKind
    {
        get
        {
            var age = (Stopwatch.GetTimestamp() - Interlocked.Read(ref lastMoveTicks)) * 1000.0 / Stopwatch.Frequency;
            return age <= 3000 ? lastMoveKind : null;
        }
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == Win32.WM_INPUT) { try { OnInput(lParam); } catch { } }
        return IntPtr.Zero;
    }

    // RAWINPUT for a mouse is a 24 byte header (on 64 bit) then the RAWMOUSE; a few hundred bytes cover any report.
    private const int StackBytes = 256;

    private unsafe void OnInput(IntPtr hRawInput)
    {
        var headerSize = (uint)sizeof(RAWINPUTHEADER);
        var stack = stackalloc byte[StackBytes];
        uint size = StackBytes;
        byte* data = stack;
        IntPtr heap = IntPtr.Zero;
        try
        {
            var got = Win32.GetRawInputData(hRawInput, Win32.RID_INPUT, (IntPtr)data, ref size, headerSize);
            if (got == uint.MaxValue)
            {
                // Too small for this report (size now says how big): grow once. Rare.
                if (size == 0 || size > 65536) return;
                heap = Marshal.AllocHGlobal((int)size);
                data = (byte*)heap;
                got = Win32.GetRawInputData(hRawInput, Win32.RID_INPUT, (IntPtr)data, ref size, headerSize);
                if (got == uint.MaxValue) return;
            }
            if (got < headerSize + 20) return;
            var header = *(RAWINPUTHEADER*)data;
            if (header.Type != Win32.RIM_TYPEMOUSE) return;
            var registry = DeviceKinds.Version;
            string? kind;
            if (kinds.TryGetValue(header.Device, out var known) && known.Version == registry) kind = known.Kind;
            else { kind = Classify(header.Device, known.Kind, kinds.ContainsKey(header.Device)); kinds[header.Device] = (kind, registry); }
            lastKind = kind;
            // RAWMOUSE follows the header: flags(2) pad(2) buttons(4) rawButtons(4) lastX(4) lastY(4) extra(4)
            var extraInfo = got >= headerSize + 24 ? *(uint*)(data + headerSize + 20) : 0u;
            if (extraInfo == unchecked((uint)Win32.PerchMagic)) return;
            var dx = *(int*)(data + headerSize + 12);
            var dy = *(int*)(data + headerSize + 16);
            var relative = (*(short*)(data + headerSize) & 1) == 0;
            if ((dx != 0 || dy != 0) && relative)
            {
                lastMoveKind = kind;
                Interlocked.Exchange(ref lastMoveTicks, Stopwatch.GetTimestamp());
                if (RawMovesWanted || Volatile.Read(ref extraDemand) > 0) RawMove?.Invoke(kind, dx, dy);
            }
        }
        finally { if (heap != IntPtr.Zero) Marshal.FreeHGlobal(heap); }
    }

    private static string? Classify(IntPtr device, string? previous, bool seenBefore)
    {
        uint n = 0;
        Win32.GetRawInputDeviceInfo(device, Win32.RIDI_DEVICENAME, null, ref n);
        if (n == 0) return null;
        var sb = new StringBuilder((int)n);
        Win32.GetRawInputDeviceInfo(device, Win32.RIDI_DEVICENAME, sb, ref n);
        var name = sb.ToString();
        var kind = KindFromDeviceName(name);
        // Once per mouse: which Perch device a mouse the PC reports is taken to be. This is the first thing to look at when a button of a mouse does nothing.
        if (!seenBefore || kind != previous)
            Log.Info($"Raw Input mouse {(seenBefore ? "re-identified" : "seen")}: {ShortName(name)} is {(kind ?? "not a mouse Perch names")}");
        return kind;
    }

    /// <summary>
    /// ELECOM (vendor 056E) is the IST Pro or the HUGE by product id; Logitech and others use the shared device registry,
    /// and anything else is named by its USB vendor and product, as on the Mac (<c>usb-046d-c08b</c>).
    /// </summary>
    public static string? KindFromDeviceName(string name)
    {
        var s = name.ToLowerInvariant();
        if (s.Contains("elcvirtualbus")) return DeviceKinds.IstPro;
        var m = System.Text.RegularExpressions.Regex.Match(s, @"vid_([0-9a-f]{4})&pid_([0-9a-f]{4})");
        if (!m.Success) return null;
        var vid = m.Groups[1].Value; var pid = m.Groups[2].Value;
        if (vid == "056e")
        {
            if (pid is "01a9" or "018a" or "0200") return DeviceKinds.IstPro;
            if (pid is "010c" or "010d" or "011c" or "019b") return DeviceKinds.Huge;
            return null;
        }
        return DeviceKinds.FromUsb(vid, pid);
    }

    private static string ShortName(string name)
    {
        var m = System.Text.RegularExpressions.Regex.Match(name.ToLowerInvariant(), @"(vid_[0-9a-f]{4}&pid_[0-9a-f]{4}(&mi_[0-9a-f]{2})?)");
        return m.Success ? m.Value : "(unnamed)";
    }

    public void Dispose() { try { source.RemoveHook(WndProc); source.Dispose(); } catch { } }
}
