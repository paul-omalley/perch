using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Interop;
using Perch.Core.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Native;

namespace Perch.Input;

/// <summary>
/// Counts-only access to key presses of keyboards the person chose (Health &gt; Key use). Nothing is read until something asks:
/// Raw Input for keyboards is registered when the first request arrives and removed when the last one is disposed. Each event is
/// reduced to (which keyboard, which key, down or up, when) and handed to the requester, which keeps only totals. No key is
/// delivered while a password field has the focus or when that cannot be told (<see cref="PasswordFocusWatcher"/>), and nothing is
/// ever written to a log from here. Create and use on the UI thread.
/// </summary>
public sealed class RawKeyboardMonitor : IDisposable
{
    private sealed class Request : IDisposable
    {
        public required HashSet<string> Kinds { get; init; }
        public required Action<KeyPress> Sink { get; init; }
        public required RawKeyboardMonitor Owner { get; init; }
        public void Dispose() => Owner.Remove(this);
    }

    private readonly List<Request> requests = new();
    private readonly Dictionary<IntPtr, string?> kinds = new();
    private readonly PasswordFocusWatcher watcher = new();
    private HwndSource? source;

    public IDisposable Add(IReadOnlyCollection<string> wanted, Action<KeyPress> sink)
    {
        var r = new Request { Kinds = new HashSet<string>(wanted, StringComparer.Ordinal), Sink = sink, Owner = this };
        requests.Add(r);
        if (source == null) Open();
        return r;
    }

    private void Remove(Request r)
    {
        requests.Remove(r);
        if (requests.Count == 0) Close();
    }

    private void Open()
    {
        var p = new HwndSourceParameters("Perch keyboard counter") { WindowStyle = 0, ExtendedWindowStyle = 0x80, Width = 0, Height = 0 };
        source = new HwndSource(p);
        source.AddHook(WndProc);
        var dev = new[] { new RAWINPUTDEVICE { UsagePage = 1, Usage = 6, Flags = Win32.RIDEV_INPUTSINK, Target = source.Handle } };
        if (!Win32.RegisterRawInputDevices(dev, 1, (uint)Marshal.SizeOf<RAWINPUTDEVICE>()))
            Log.Warn("Key counting: Raw Input registration failed (error " + Marshal.GetLastWin32Error() + ")");
        watcher.Start();
        Log.Info("Key counting switched on (counts only)");
    }

    private void Close()
    {
        try
        {
            var dev = new[] { new RAWINPUTDEVICE { UsagePage = 1, Usage = 6, Flags = Win32.RIDEV_REMOVE, Target = IntPtr.Zero } };
            Win32.RegisterRawInputDevices(dev, 1, (uint)Marshal.SizeOf<RAWINPUTDEVICE>());
        }
        catch (Exception) { }
        try { source?.RemoveHook(WndProc); source?.Dispose(); } catch (Exception) { }
        source = null;
        kinds.Clear();
        watcher.Dispose();
        Log.Info("Key counting switched off");
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == Win32.WM_INPUT) { try { OnInput(lParam); } catch (Exception) { } }
        return IntPtr.Zero;
    }

    private unsafe void OnInput(IntPtr hRawInput)
    {
        if (requests.Count == 0) return;
        var headerSize = (uint)sizeof(RAWINPUTHEADER);
        var stack = stackalloc byte[128];
        uint size = 128;
        var got = Win32.GetRawInputData(hRawInput, Win32.RID_INPUT, (IntPtr)stack, ref size, headerSize);
        if (got == uint.MaxValue || got < headerSize + 12) return;
        var header = *(RAWINPUTHEADER*)stack;
        if (header.Type != Win32.RIM_TYPEKEYBOARD) return;
        if (!kinds.TryGetValue(header.Device, out var kind)) { kind = Classify(header.Device); kinds[header.Device] = kind; }
        kind ??= "kbd-unknown";       // a keyboard with no USB ids (a laptop's own) can only be asked for as "*"

        // RAWKEYBOARD: MakeCode(2) Flags(2) Reserved(2) VKey(2) Message(4) Extra(4)
        var make = *(ushort*)(stack + headerSize);
        var flags = *(ushort*)(stack + headerSize + 2);
        var vkey = *(ushort*)(stack + headerSize + 6);
        var down = (flags & 1) == 0;
        var e0 = (flags & 2) != 0;

        var interested = false;
        foreach (var r in requests) if (r.Kinds.Contains(kind) || r.Kinds.Contains("*")) { interested = true; break; }
        if (!interested) return;
        if (watcher.PasswordFocusedOrUnknown) return;       // nothing is counted while a password field might have the keyboard
        if (ScanCodeMap.Usage(make, e0, vkey) is not { } usage) return;

        var ns = (ulong)(Stopwatch.GetTimestamp() * (1_000_000_000.0 / Stopwatch.Frequency));
        var press = new KeyPress(kind, usage, down, ns);
        foreach (var r in requests.ToArray()) if (r.Kinds.Contains(kind) || r.Kinds.Contains("*")) { try { r.Sink(press); } catch (Exception) { } }
    }

    /// <summary>The device kind of a keyboard by its USB ids, in the form the keyboards feature uses ("kbd-4f57-4110"); null if it has none.</summary>
    private static string? Classify(IntPtr device)
    {
        uint n = 0;
        Win32.GetRawInputDeviceInfo(device, Win32.RIDI_DEVICENAME, null, ref n);
        if (n == 0) return null;
        var sb = new StringBuilder((int)n);
        Win32.GetRawInputDeviceInfo(device, Win32.RIDI_DEVICENAME, sb, ref n);
        var m = System.Text.RegularExpressions.Regex.Match(sb.ToString().ToLowerInvariant(), @"vid_([0-9a-f]{4})&pid_([0-9a-f]{4})");
        return m.Success ? $"kbd-{m.Groups[1].Value}-{m.Groups[2].Value}" : null;
    }

    public void Dispose() { requests.Clear(); if (source != null) Close(); }
}
