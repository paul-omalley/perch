using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Interop;
using Perch.Core.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Native;
using Perch.Touchpad.Core;

namespace Perch.Touchpad;

/// <summary>What the Touchpad page shows live. Only ever touched on the UI thread.</summary>
internal sealed class TouchpadSnapshot
{
    /// <summary>Fingers on the pad now, palms left out.</summary>
    public int Fingers;
    public double Largest;
    public TouchpadGesture? LastGesture;
    public DateTime LastGestureAt;
    /// <summary>The fingers in the latest frame, for drawing.</summary>
    public IReadOnlyList<TouchpadFinger> Contacts = Array.Empty<TouchpadFinger>();
    /// <summary>At least one report has been read since the feed started.</summary>
    public bool Heard;
    public double WidthMm, HeightMm;
    public bool ReportsSize;
}

/// <summary>
/// Reads the touchpad's HID reports through Raw Input and turns them into gestures. Raw Input is only observed: nothing here can stop
/// the touchpad doing what Windows would do anyway. The hidden window and the registration exist only while <see cref="SetListening"/>
/// is on; everything in the message handler is guarded and returns quickly; finger data is never logged.
/// Create and use on the UI thread.
/// </summary>
internal sealed class TouchpadMonitor : IDisposable
{
    private sealed class PadState
    {
        public IntPtr Preparsed;
        public TouchpadLayout? Layout;
        public string? Problem;
        public TouchpadFrameAssembler? Assembler;
        public readonly TouchpadRecogniser Recogniser = new();
    }

    private readonly IPerchHost host;
    private readonly Dictionary<IntPtr, PadState> pads = new();
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private HwndSource? source;
    private TouchpadSettings settings = new();
    private string? lastLoggedProblem;

    public TouchpadMonitor(IPerchHost host) { this.host = host; }

    public TouchpadSnapshot Snapshot { get; } = new();
    public bool Listening => source != null;
    /// <summary>Whether a recognised gesture goes on to run its action (the page's test strip works without it).</summary>
    public bool FireEnabled { get; set; }
    /// <summary>The first reason a pad could not be read, or null.</summary>
    public string? Problem { get; private set; }
    /// <summary>A gesture was recognised (whether or not anything is bound to it). On the UI thread.</summary>
    public event Action<TouchpadGesture>? GestureRecognised;
    /// <summary>The problem text changed.</summary>
    public event Action? ProblemChanged;

    public void ApplySettings(TouchpadSettings s)
    {
        settings = s;
        foreach (var p in pads.Values) p.Recogniser.Settings = s;
    }

    public void SetListening(bool on)
    {
        if (on == Listening) return;
        if (on) Open(); else Close();
    }

    /// <summary>Register again (a resume can drop the registration) and forget what the pads were doing.</summary>
    public void Refresh()
    {
        if (source == null) return;
        ForgetPads();
        Register();
        ClearSnapshot();
        TouchpadContactBridge.PublishReset();
    }

    private void Open()
    {
        try
        {
            var p = new HwndSourceParameters("Perch touchpad") { WindowStyle = 0, ExtendedWindowStyle = 0x80, Width = 0, Height = 0 };
            source = new HwndSource(p);
            source.AddHook(WndProc);
            if (!Register())
            {
                Close();
                SetProblem("Windows would not let Perch listen to the touchpad");
                return;
            }
            Log.Info("Touchpad: listening switched on");
        }
        catch (Exception e)
        {
            Log.Error("Touchpad: could not start listening", e);
            Close();
            SetProblem("Perch could not start listening to the touchpad");
        }
    }

    private bool Register()
    {
        if (source == null) return false;
        var dev = new[] { new RAWINPUTDEVICE { UsagePage = PtpUsages.TouchPadUsagePage, Usage = PtpUsages.TouchPadUsage, Flags = Win32.RIDEV_INPUTSINK, Target = source.Handle } };
        if (Win32.RegisterRawInputDevices(dev, 1, (uint)Marshal.SizeOf<RAWINPUTDEVICE>())) return true;
        Log.Warn("Touchpad: Raw Input registration failed (error " + Marshal.GetLastWin32Error() + ")");
        return false;
    }

    private void Close()
    {
        try
        {
            var dev = new[] { new RAWINPUTDEVICE { UsagePage = PtpUsages.TouchPadUsagePage, Usage = PtpUsages.TouchPadUsage, Flags = Win32.RIDEV_REMOVE, Target = IntPtr.Zero } };
            Win32.RegisterRawInputDevices(dev, 1, (uint)Marshal.SizeOf<RAWINPUTDEVICE>());
        }
        catch (Exception) { }
        try { source?.RemoveHook(WndProc); source?.Dispose(); } catch (Exception) { }
        var was = source != null;
        source = null;
        ForgetPads();
        ClearSnapshot();
        TouchpadContactBridge.PublishReset();
        Snapshot.Heard = false;
        if (was) Log.Info("Touchpad: listening switched off");
    }

    private void ClearSnapshot()
    {
        Snapshot.Fingers = 0; Snapshot.Largest = 0; Snapshot.Contacts = Array.Empty<TouchpadFinger>();
    }

    private void ForgetPads()
    {
        foreach (var p in pads.Values)
            if (p.Preparsed != IntPtr.Zero) Marshal.FreeHGlobal(p.Preparsed);
        pads.Clear();
        SetProblem(null);
    }

    private void SetProblem(string? text)
    {
        if (text == Problem) return;
        Problem = text;
        try { ProblemChanged?.Invoke(); } catch (Exception e) { Log.Error("Touchpad problem handler failed", e); }
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == Win32.WM_INPUT)
        {
            try { OnInput(lParam); }
            catch (Exception e) { LogOnce("The touchpad feed failed: " + e.GetType().Name); }
        }
        return IntPtr.Zero;      // never handled: Raw Input only observes
    }

    private void LogOnce(string text)
    {
        if (text == lastLoggedProblem) return;
        lastLoggedProblem = text;
        Log.Warn("Touchpad: " + text);
    }

    private unsafe void OnInput(IntPtr hRawInput)
    {
        const int Capacity = 2048;
        var buffer = stackalloc byte[Capacity];
        var headerSize = (uint)sizeof(RAWINPUTHEADER);
        var size = (uint)Capacity;
        var got = Win32.GetRawInputData(hRawInput, Win32.RID_INPUT, (IntPtr)buffer, ref size, headerSize);
        if (got == uint.MaxValue || got < headerSize + 8) return;
        var header = *(RAWINPUTHEADER*)buffer;
        if (header.Type != TouchpadNative.RIM_TYPEHID) return;

        var sizeHid = *(uint*)(buffer + headerSize);
        var count = *(uint*)(buffer + headerSize + 4);
        var data = buffer + headerSize + 8;
        if (sizeHid == 0 || count == 0 || (ulong)headerSize + 8 + (ulong)sizeHid * count > got) return;

        if (!pads.TryGetValue(header.Device, out var pad)) pad = Learn(header.Device);
        if (pad.Assembler == null) return;

        for (uint i = 0; i < count; i++)
        {
            var report = new ReadOnlySpan<byte>(data + i * sizeHid, (int)sizeHid);
            if (pad.Assembler.TryAdd(report, clock.Elapsed.TotalSeconds, out var frame) && frame != null) OnFrame(pad, frame);
        }
    }

    /// <summary>Ask Windows once for a pad's report description and work out its layout.</summary>
    private PadState Learn(IntPtr device)
    {
        var pad = new PadState();
        pad.Recogniser.Settings = settings;
        pads[device] = pad;
        uint size = 0;
        TouchpadNative.GetRawInputDeviceInfo(device, TouchpadNative.RIDI_PREPARSEDDATA, IntPtr.Zero, ref size);
        if (size == 0 || size > 1 << 20) pad.Problem = "Windows gave no description of the touchpad";
        else
        {
            pad.Preparsed = Marshal.AllocHGlobal((int)size);
            if (TouchpadNative.GetRawInputDeviceInfo(device, TouchpadNative.RIDI_PREPARSEDDATA, pad.Preparsed, ref size) == uint.MaxValue)
                pad.Problem = "Windows would not describe the touchpad";
            else
            {
                var result = PadParser.Parse(pad.Preparsed);
                pad.Layout = result.Layout;
                pad.Problem = result.Problem;
            }
        }
        if (pad.Layout != null)
        {
            pad.Assembler = new TouchpadFrameAssembler(pad.Layout);
            var g = pad.Layout.Geometry;
            Snapshot.WidthMm = g.WidthMm; Snapshot.HeightMm = g.HeightMm; Snapshot.ReportsSize = g.ReportsContactSize;
            Log.Info($"Touchpad: layout understood ({pad.Layout.Slots.Count} finger slots, {(g.HasPhysicalSize ? $"{g.WidthMm:0} by {g.HeightMm:0} mm" : "size unknown")}{(g.ReportsContactSize ? ", reports contact size" : "")})");
        }
        else
        {
            Log.Warn("Touchpad: not readable: " + pad.Problem);
            SetProblem("Perch could not read this touchpad (" + pad.Problem + ")");
        }
        return pad;
    }

    private void OnFrame(PadState pad, TouchpadFrame frame)
    {
        Snapshot.Heard = true;
        var events = pad.Recogniser.Process(frame);
        Snapshot.Fingers = pad.Recogniser.FingerCount;
        Snapshot.Largest = pad.Recogniser.LargestSize;
        var touching = frame.Fingers.All(f => f.Touching) ? frame.Fingers : frame.Fingers.Where(f => f.Touching).ToList();
        Snapshot.Contacts = touching;     // a lifting finger is gone from the drawing at once
        if (touching.Count > 0)
        {
            double sx = 0, sy = 0;
            foreach (var f in touching) { sx += f.X; sy += f.Y; }
            TouchpadContactBridge.Publish(new TouchpadContactFrame(touching.Count, sx / touching.Count, sy / touching.Count, frame.Time));
        }
        else TouchpadContactBridge.Publish(new TouchpadContactFrame(0, 0, 0, frame.Time));
        foreach (var e in events)
        {
            Snapshot.LastGesture = e.Gesture;
            Snapshot.LastGestureAt = DateTime.Now;
            try { GestureRecognised?.Invoke(e.Gesture); } catch (Exception ex) { Log.Error("Touchpad gesture handler failed", ex); }
            if (!FireEnabled || host.IsPaused) continue;
            var trigger = e.Gesture.Trigger();
            // Only gestures that do something here and now are sent on, so the log is not full of "no action" lines.
            if (!host.Resolved(TouchpadGestures.DeviceKind).IsBound(trigger)) continue;
            host.Fire(new TriggerEvent(TouchpadGestures.DeviceKind, trigger, true, true));
        }
    }

    public void Dispose() => Close();
}
