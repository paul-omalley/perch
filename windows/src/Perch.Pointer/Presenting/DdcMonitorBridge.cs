using System.Runtime.InteropServices;
using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Presenting;

/// <summary>
/// Windows DDC/CI monitor bridge over dxva2.dll physical monitor handles. All VCP reads and writes are serialized behind one
/// lock with a short settle delay and a single retry so external monitors do not drop I2C commands.
/// </summary>
internal sealed class WindowsDdcMonitorBridge : IDdcMonitorBridge
{
    private const int SettleDelayMs = 50;
    private readonly object gate = new();

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonitorInfoEx
    {
        public int Size;
        public RECT Monitor;
        public RECT Work;
        public uint Flags;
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

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct PhysicalMonitor
    {
        public IntPtr Handle;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
    }

    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc proc, IntPtr data);

    [DllImport("user32.dll", EntryPoint = "GetMonitorInfoW", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfoEx(IntPtr monitor, ref MonitorInfoEx info);

    [DllImport("user32.dll", EntryPoint = "EnumDisplayDevicesW", CharSet = CharSet.Unicode)]
    private static extern bool EnumDisplayDevices(string? device, uint index, ref DisplayDevice info, uint flags);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint count);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint size, [Out] PhysicalMonitor[] array);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool DestroyPhysicalMonitors(uint size, [In] PhysicalMonitor[] array);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr handle, byte vcpCode, IntPtr pvct, out uint currentValue, out uint maxValue);

    [DllImport("dxva2.dll", SetLastError = true)]
    private static extern bool SetVCPFeature(IntPtr handle, byte vcpCode, uint newValue);

    public IReadOnlyList<DeskKvmMonitorSnapshot> ReadMonitors()
    {
        lock (gate)
        {
            var list = new List<DeskKvmMonitorSnapshot>();
            var number = 0;
            var hdr = HdrByDevice();
            try
            {
                EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (hMonitor, _, _, _) =>
                {
                    number++;
                    var info = new MonitorInfoEx { Size = Marshal.SizeOf<MonitorInfoEx>(), Device = "" };
                    if (!GetMonitorInfoEx(hMonitor, ref info)) return true;

                    var (path, friendly) = MonitorIdentity(info.Device ?? "");
                    var displayId = DisplayIds.Windows(string.IsNullOrEmpty(path) ? (info.Device ?? $"display{number}") : path);
                    var displayName = string.IsNullOrWhiteSpace(friendly) ? $"Display {number}" : friendly.Trim();
                    var isPrimary = (info.Flags & 1) != 0;

                    var snapshot = ReadMonitorVcp(hMonitor, displayId, displayName, isPrimary);
                    list.Add(snapshot with { Hdr = hdr.TryGetValue(info.Device ?? "", out var on) ? on : null });
                    return true;
                }, IntPtr.Zero);
            }
            catch (Exception e)
            {
                Log.Warn("desk-kvm: failed to enumerate monitors: " + e.Message);
            }
            return list;
        }
    }

    public DdcCheck? Check(string displayId, byte vcpCode, int wantedPercent)
    {
        lock (gate)
        {
            Thread.Sleep(150);          // give the monitor time to apply what was just written
            DdcCheck? check = null;
            WithPhysicalMonitor(displayId, handle =>
            {
                if (GetVcpWithRetry(handle, vcpCode, out var raw, out var max)) check = DdcCheck.From(wantedPercent, (int)raw, (int)max);
                return true;
            });
            return check;
        }
    }

    // Whether each display (by its \\.\DISPLAYn name) has HDR on, from the display configuration. Read only.
    [StructLayout(LayoutKind.Sequential)] private struct Luid { public uint Low; public int High; }
    [StructLayout(LayoutKind.Sequential)] private struct PathSource { public Luid Adapter; public uint Id; public uint Mode; public uint Status; }
    [StructLayout(LayoutKind.Sequential)] private struct PathTarget { public Luid Adapter; public uint Id; public uint Mode; public uint Technology; public uint Rotation; public uint Scaling; public uint RefreshTop; public uint RefreshBottom; public uint ScanLine; public int Available; public uint Status; }
    [StructLayout(LayoutKind.Sequential)] private struct PathInfo { public PathSource Source; public PathTarget Target; public uint Flags; }
    [StructLayout(LayoutKind.Sequential, Size = 64)] private struct ModeInfo { public uint Type; }
    [StructLayout(LayoutKind.Sequential)] private struct InfoHeader { public int Type; public int Size; public Luid Adapter; public uint Id; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] private struct SourceName { public InfoHeader Header; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Gdi; }
    [StructLayout(LayoutKind.Sequential)] private struct ColorInfo { public InfoHeader Header; public uint Value; public int Encoding; public uint BitsPerChannel; }

    // Windows 11 24H2 on: says which mode is active, since "advanced colour" is also on for a wide-gamut screen that is not in HDR.
    [StructLayout(LayoutKind.Sequential)] private struct ColorInfo2 { public InfoHeader Header; public uint Value; public int Encoding; public uint BitsPerChannel; public int ActiveMode; }

    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")] private static extern int GetColorInfo2(ref ColorInfo2 info);
    [DllImport("user32.dll")] private static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")] private static extern int QueryDisplayConfig(uint flags, ref uint paths, [Out] PathInfo[] path, ref uint modes, [Out] ModeInfo[] mode, IntPtr topology);
    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")] private static extern int GetSourceName(ref SourceName info);
    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")] private static extern int GetColorInfo(ref ColorInfo info);

    private static Dictionary<string, bool> HdrByDevice()
    {
        var result = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
        try
        {
            const uint activePaths = 2;
            if (GetDisplayConfigBufferSizes(activePaths, out var pathCount, out var modeCount) != 0) return result;
            var paths = new PathInfo[pathCount];
            var modes = new ModeInfo[modeCount];
            if (QueryDisplayConfig(activePaths, ref pathCount, paths, ref modeCount, modes, IntPtr.Zero) != 0) return result;
            for (var i = 0; i < pathCount; i++)
            {
                var name = new SourceName { Header = new InfoHeader { Type = 1, Size = Marshal.SizeOf<SourceName>(), Adapter = paths[i].Source.Adapter, Id = paths[i].Source.Id }, Gdi = "" };
                if (GetSourceName(ref name) != 0) continue;
                const int sdrWideGamutOrHdr = 15, advancedColor = 9, hdrMode = 2;
                var newer = new ColorInfo2 { Header = new InfoHeader { Type = sdrWideGamutOrHdr, Size = Marshal.SizeOf<ColorInfo2>(), Adapter = paths[i].Target.Adapter, Id = paths[i].Target.Id } };
                if (GetColorInfo2(ref newer) == 0) { result[name.Gdi] = newer.ActiveMode == hdrMode; continue; }
                var color = new ColorInfo { Header = new InfoHeader { Type = advancedColor, Size = Marshal.SizeOf<ColorInfo>(), Adapter = paths[i].Target.Adapter, Id = paths[i].Target.Id } };
                if (GetColorInfo(ref color) == 0) result[name.Gdi] = (color.Value & 2) != 0;
            }
        }
        catch (Exception e)
        {
            Log.Warn("desk-kvm: could not read HDR state: " + e.Message);
        }
        return result;
    }

    public bool SetBrightness(string displayId, int percent) =>
        WritePercentVcp(displayId, DdcVcp.Brightness, percent);

    public bool SetContrast(string displayId, int percent) =>
        WritePercentVcp(displayId, DdcVcp.Contrast, percent);

    public bool SetInput(string displayId, int inputCode)
    {
        if (inputCode is < 0 or > 255) return false;
        lock (gate)
        {
            return WithPhysicalMonitor(displayId, handle => SetVcpWithRetry(handle, DdcVcp.InputSource, (uint)inputCode));
        }
    }

    private bool WritePercentVcp(string displayId, byte vcpCode, int percent)
    {
        lock (gate)
        {
            return WithPhysicalMonitor(displayId, handle =>
            {
                var max = 100;
                if (GetVcpWithRetry(handle, vcpCode, out _, out var rawMax) && rawMax > 0)
                    max = (int)rawMax;
                var scaled = DdcInputs.ScalePercentToRaw(percent, max);
                return SetVcpWithRetry(handle, vcpCode, (uint)Math.Max(0, scaled));
            });
        }
    }

    private static DeskKvmMonitorSnapshot ReadMonitorVcp(IntPtr hMonitor, string displayId, string displayName, bool isPrimary)
    {
        if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out var count) || count == 0)
            return new DeskKvmMonitorSnapshot(displayId, displayName, isPrimary, DdcSupported: false);

        var array = new PhysicalMonitor[count];
        try
        {
            if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, array))
                return new DeskKvmMonitorSnapshot(displayId, displayName, isPrimary, DdcSupported: false);

            var pm = array[0];
            var name = !string.IsNullOrWhiteSpace(pm.Description) && !pm.Description.Equals("Generic PnP Monitor", StringComparison.OrdinalIgnoreCase)
                ? pm.Description.Trim()
                : displayName;

            int? brightness = null;
            int? contrast = null;
            int? inputCode = null;
            string? inputName = null;
            var supported = false;

            if (GetVcpWithRetry(pm.Handle, DdcVcp.Brightness, out var bCur, out var bMax))
            {
                supported = true;
                brightness = DdcInputs.ScaleRawToPercent((int)bCur, bMax > 0 ? (int)bMax : 100);
            }
            if (GetVcpWithRetry(pm.Handle, DdcVcp.Contrast, out var cCur, out var cMax))
            {
                supported = true;
                contrast = DdcInputs.ScaleRawToPercent((int)cCur, cMax > 0 ? (int)cMax : 100);
            }
            if (GetVcpWithRetry(pm.Handle, DdcVcp.InputSource, out var iCur, out _))
            {
                supported = true;
                var masked = (int)(iCur & 0xFF);
                inputCode = masked;
                inputName = DdcInputs.Label(masked);
            }

            return new DeskKvmMonitorSnapshot(displayId, name, isPrimary, supported, brightness, contrast, inputCode, inputName);
        }
        catch (Exception e)
        {
            Log.Warn($"desk-kvm: could not read DDC/CI for {displayName}: {e.Message}");
            return new DeskKvmMonitorSnapshot(displayId, displayName, isPrimary, DdcSupported: false);
        }
        finally
        {
            try { DestroyPhysicalMonitors(count, array); }
            catch (Exception e) { Log.Warn("desk-kvm: DestroyPhysicalMonitors failed: " + e.Message); }
        }
    }

    private static bool WithPhysicalMonitor(string displayId, Func<IntPtr, bool> work)
    {
        var matched = false;
        var succeeded = false;
        var number = 0;
        try
        {
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (hMonitor, _, _, _) =>
            {
                number++;
                var info = new MonitorInfoEx { Size = Marshal.SizeOf<MonitorInfoEx>(), Device = "" };
                if (!GetMonitorInfoEx(hMonitor, ref info)) return true;

                var (path, _) = MonitorIdentity(info.Device ?? "");
                var id = DisplayIds.Windows(string.IsNullOrEmpty(path) ? (info.Device ?? $"display{number}") : path);
                if (!string.Equals(id, displayId, StringComparison.OrdinalIgnoreCase)) return true;

                matched = true;
                if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out var count) || count == 0) return false;
                var array = new PhysicalMonitor[count];
                try
                {
                    if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, array)) return false;
                    succeeded = work(array[0].Handle);
                }
                finally
                {
                    try { DestroyPhysicalMonitors(count, array); }
                    catch (Exception e) { Log.Warn("desk-kvm: DestroyPhysicalMonitors failed: " + e.Message); }
                }
                return false;
            }, IntPtr.Zero);
        }
        catch (Exception e)
        {
            Log.Warn($"desk-kvm: DDC/CI write failed for {displayId}: {e.Message}");
        }
        return matched && succeeded;
    }

    private static bool GetVcpWithRetry(IntPtr handle, byte vcpCode, out uint current, out uint max)
    {
        current = 0;
        max = 0;
        for (var attempt = 0; attempt < 2; attempt++)
        {
            if (attempt > 0) Thread.Sleep(SettleDelayMs);
            if (GetVCPFeatureAndVCPFeatureReply(handle, vcpCode, IntPtr.Zero, out current, out max))
            {
                Thread.Sleep(SettleDelayMs);
                return true;
            }
        }
        return false;
    }

    private static bool SetVcpWithRetry(IntPtr handle, byte vcpCode, uint value)
    {
        for (var attempt = 0; attempt < 2; attempt++)
        {
            if (attempt > 0) Thread.Sleep(SettleDelayMs);
            if (SetVCPFeature(handle, vcpCode, value))
            {
                Thread.Sleep(SettleDelayMs);
                return true;
            }
        }
        return false;
    }

    private static (string Path, string Name) MonitorIdentity(string device)
    {
        try
        {
            var d = new DisplayDevice { Size = Marshal.SizeOf<DisplayDevice>(), Name = "", String = "", Id = "", Key = "" };
            if (EnumDisplayDevices(device, 0, ref d, 1 /* EDD_GET_DEVICE_INTERFACE_NAME */))
                return (d.Id ?? "", d.String ?? "");
        }
        catch (Exception) { /* fallback below */ }
        return ("", "");
    }
}
