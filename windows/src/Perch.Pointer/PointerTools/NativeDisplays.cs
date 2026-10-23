using System.Runtime.InteropServices;
using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;

namespace Perch.Pointer.PointerTools;

/// <summary>The displays as Mouse Jump wants them: where each is on the virtual desktop (physical pixels), what it is called and how big Windows draws it.</summary>
internal static class NativeDisplays
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonitorInfoEx
    {
        public int Size; public RECT Monitor, Work; public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DisplayDevice
    {
        public int Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string String;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key;
    }

    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc proc, IntPtr data);
    [DllImport("user32.dll", EntryPoint = "GetMonitorInfoW", CharSet = CharSet.Unicode)] private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfoEx info);
    [DllImport("user32.dll", EntryPoint = "EnumDisplayDevicesW", CharSet = CharSet.Unicode)] private static extern bool EnumDisplayDevices(string? device, uint index, ref DisplayDevice info, uint flags);
    [DllImport("shcore.dll")] private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);

    /// <summary>The number in a device name such as \\.\DISPLAY2 (2), which is the number Windows shows when it identifies the displays; 0 when there is none.</summary>
    internal static int DeviceNumber(string device)
    {
        var end = device.Length;
        var start = end;
        while (start > 0 && char.IsDigit(device[start - 1])) start--;
        return start < end && int.TryParse(device.AsSpan(start, end - start), out var n) ? n : 0;
    }

    /// <summary>Every display, in the order of their Windows numbers (Display 1 first). Empty when Windows will not say.</summary>
    public static IReadOnlyList<JumpDisplay> Displays()
    {
        var found = new List<(int Number, int Order, JumpDisplay Display)>();
        try
        {
            var order = 0;
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (monitor, _, _, _) =>
            {
                var info = new MonitorInfoEx { Size = Marshal.SizeOf<MonitorInfoEx>(), Device = "" };
                if (!GetMonitorInfo(monitor, ref info)) return true;
                var scale = 1.0;
                try { if (GetDpiForMonitor(monitor, 0, out var dx, out _) == 0 && dx > 0) scale = dx / 96.0; } catch { }
                var r = info.Monitor;
                var number = DeviceNumber(info.Device ?? "");
                found.Add((number, order++, new JumpDisplay(new RectD(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top), "", scale) with { Name = NameOf(info.Device ?? "") }));
                return true;
            }, IntPtr.Zero);
        }
        catch (Exception e) { Log.Warn("Could not list the displays: " + e.Message); }
        var sorted = found.OrderBy(f => f.Number == 0 ? int.MaxValue : f.Number).ThenBy(f => f.Order).Select(f => f.Display).ToList();
        for (var i = 0; i < sorted.Count; i++)
            if (string.IsNullOrWhiteSpace(sorted[i].Name)) sorted[i] = sorted[i] with { Name = "Display " + (i + 1) };
        return sorted;
    }

    /// <summary>
    /// The displays for Workspaces: the same order and names as <see cref="Displays"/>, with each display's usable area (without the taskbar) as well as its
    /// whole area, in physical pixels when the caller is per-monitor DPI aware. Empty when Windows will not say.
    /// </summary>
    public static IReadOnlyList<WorkDisplay> WorkAreas()
    {
        var found = new List<(int Number, int Order, RectD Bounds, RectD Work, string Name, bool Main, double Scale)>();
        try
        {
            var order = 0;
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (monitor, _, _, _) =>
            {
                var info = new MonitorInfoEx { Size = Marshal.SizeOf<MonitorInfoEx>(), Device = "" };
                if (!GetMonitorInfo(monitor, ref info)) return true;
                var scale = 1.0;
                try { if (GetDpiForMonitor(monitor, 0, out var dx, out _) == 0 && dx > 0) scale = dx / 96.0; } catch { }
                var m = info.Monitor; var w = info.Work;
                found.Add((DeviceNumber(info.Device ?? ""), order++,
                    new RectD(m.Left, m.Top, m.Right - m.Left, m.Bottom - m.Top), new RectD(w.Left, w.Top, w.Right - w.Left, w.Bottom - w.Top),
                    NameOf(info.Device ?? ""), (info.Flags & 1) != 0, scale));
                return true;
            }, IntPtr.Zero);
        }
        catch (Exception e) { Log.Warn("Could not list the display areas: " + e.Message); }
        var sorted = found.OrderBy(f => f.Number == 0 ? int.MaxValue : f.Number).ThenBy(f => f.Order).ToList();
        var list = new List<WorkDisplay>();
        for (var i = 0; i < sorted.Count; i++)
        {
            var f = sorted[i];
            list.Add(new WorkDisplay(i, string.IsNullOrWhiteSpace(f.Name) ? "Display " + (i + 1) : f.Name, f.Work, f.Bounds, f.Main, f.Scale));
        }
        return list;
    }

    /// <summary>The name of the screen on a display adapter output ("DELL U2720Q"), or empty.</summary>
    internal static string NameOf(string device)
    {
        try
        {
            var dd = new DisplayDevice { Size = Marshal.SizeOf<DisplayDevice>(), Name = "", String = "", Id = "", Key = "" };
            if (device.Length > 0 && EnumDisplayDevices(device, 0, ref dd, 0) && !string.IsNullOrWhiteSpace(dd.String)) return dd.String.Trim();
        }
        catch { }
        return "";
    }
}
