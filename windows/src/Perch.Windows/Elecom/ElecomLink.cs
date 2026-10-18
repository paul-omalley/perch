using System.Runtime.InteropServices;
using Perch.Core.Elecom;
using Perch.Platform.Native;

namespace Perch.Windows.Elecom;

/// <summary>
/// A thin wrapper over ELECOM's <c>ElecomAgentService.dll</c>, the library Mouse Assistant uses to configure
/// the filter driver. The DLL is loaded from the installed Mouse Assistant folder; Perch never bundles it.
/// </summary>
internal sealed class ElecomLink : IDisposable
{
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct ShortBind { public int Type; public uint Id; }

    private static class Agent
    {
        [DllImport("ElecomAgentService.dll", CallingConvention = CallingConvention.Cdecl, EntryPoint = "g_initialize_link")]
        public static extern ShortBind Initialize(IntPtr device, byte reportId, ushort vendor);

        [DllImport("ElecomAgentService.dll", CallingConvention = CallingConvention.Cdecl, EntryPoint = "g_destroy_link")]
        public static extern int Destroy(uint transmissionId);

        [DllImport("ElecomAgentService.dll", CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode, EntryPoint = "operate_cmd")]
        public static extern int Operate([MarshalAs(UnmanagedType.LPWStr)] string path, uint transmissionId, uint id, IntPtr data, uint length);
    }

    private const string DllName = "ElecomAgentService.dll";
    private static IntPtr loadedHandle = IntPtr.Zero;
    private static bool resolverSet;

    private bool linked;
    public bool IsLinked => linked;

    // Make every [DllImport("ElecomAgentService.dll")] use the copy we loaded from the Mouse Assistant folder,
    // instead of leaving it to the default search (which would not look there).
    private static void EnsureResolver()
    {
        if (resolverSet) return;
        NativeLibrary.SetDllImportResolver(typeof(ElecomLink).Assembly, (name, _, _) =>
            string.Equals(name, DllName, StringComparison.OrdinalIgnoreCase) ? loadedHandle : IntPtr.Zero);
        resolverSet = true;
    }

    /// <summary>Load the DLL and open the link to the virtual bus. Returns null on success, or the reason it failed.</summary>
    public string? Initialize(string dllPath)
    {
        if (linked) return null;
        if (!File.Exists(dllPath)) return $"ELECOM's library was not found at {dllPath}. Install ELECOM Mouse Assistant (it can stay closed).";
        if (!Environment.Is64BitProcess) return "Perch must run as a 64-bit process to use ELECOM's library.";
        try
        {
            Win32.SetDllDirectory(Path.GetDirectoryName(dllPath));          // so the library finds its own neighbours
            if (loadedHandle == IntPtr.Zero)
            {
                if (!NativeLibrary.TryLoad(dllPath, out loadedHandle)) return "Could not load ELECOM's library (is it a 64-bit copy, and are its neighbours present?).";
            }
            EnsureResolver();
            var sb = Agent.Initialize(IntPtr.Zero, 0, ElecomDriverConfig.ProductCode);
            if (sb.Type != ElecomDriverConfig.ProductCode) return "ELECOM's driver did not answer (is the Mouse Assistant driver installed?).";
            linked = true;
            Log.Info($"ELECOM link open (id {sb.Id})");
            return null;
        }
        catch (Exception e)
        {
            Log.Error("ELECOM link failed", e);
            return "ELECOM's library failed to start: " + e.Message;
        }
    }

    /// <summary>Run one driver command. Returns the library's result code (0 is success).</summary>
    public int Command(string path, uint cmd, byte[]? payload = null)
    {
        if (!linked) return -1;
        if (payload == null) return Agent.Operate(path, 0, cmd, IntPtr.Zero, 0);
        var h = GCHandle.Alloc(payload, GCHandleType.Pinned);
        try { return Agent.Operate(path, 0, cmd, h.AddrOfPinnedObject(), (uint)payload.Length); }
        finally { h.Free(); }
    }

    /// <summary>SetFilterHardwareConfig wraps the 33-byte config in a 12-byte header: usage, usage page, pointer.</summary>
    public int SetHardwareConfig(string path, byte[] hardwareConfig, ushort usage = 2, ushort usagePage = 1)
    {
        if (!linked) return -1;
        var h = GCHandle.Alloc(hardwareConfig, GCHandleType.Pinned);
        try
        {
            var wrap = new byte[4 + IntPtr.Size];
            BitConverter.GetBytes(usage).CopyTo(wrap, 0);
            BitConverter.GetBytes(usagePage).CopyTo(wrap, 2);
            BitConverter.GetBytes(h.AddrOfPinnedObject().ToInt64()).AsSpan(0, IntPtr.Size).CopyTo(wrap.AsSpan(4));
            return Command(path, ElecomDriverConfig.CmdSetHardwareConfig, wrap);
        }
        finally { h.Free(); }
    }

    /// <summary>Ask a filter which device it sits on (vendor, product, revision, usage). False if the driver refused.</summary>
    public bool GetDeviceInfo(string path, out ushort vid, out ushort pid, out ushort rev)
    {
        vid = pid = rev = 0;
        if (!linked) return false;
        // The proven sequence points the library at this filter first, then asks about it.
        var h = Command(path, ElecomDriverConfig.CmdSetFilterHandle);
        if (h != 0) { Log.Warn($"SetFilterHandle returned {h} for {path}"); return false; }
        var buf = new byte[10];
        var rc = Command(path, ElecomDriverConfig.CmdGetDeviceInfo, buf);
        if (rc != 0) { Log.Warn($"GetFilterDeviceInfo returned {rc} for {path}"); return false; }
        vid = BitConverter.ToUInt16(buf, 0); pid = BitConverter.ToUInt16(buf, 2); rev = BitConverter.ToUInt16(buf, 4);
        return true;
    }

    public void Dispose()
    {
        if (!linked) return;
        linked = false;
        try { Agent.Destroy(0); } catch (Exception e) { Log.Warn("g_destroy_link failed: " + e.Message); }
    }
}
