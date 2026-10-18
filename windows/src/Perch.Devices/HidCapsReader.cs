using System.Runtime.InteropServices;
using Perch.Platform.Native;

namespace Perch.Devices;

/// <summary>
/// Reads two things Perch.Platform's HID layer does not report: the highest button a mouse interface declares, and which report ids an
/// interface's feature reports use. It opens the interface for query only (no read or write access, which Windows allows for every
/// collection, mouse and keyboard included) and asks the HID parser. Every failure gives null, and the callers carry on without the answer.
/// </summary>
internal static class HidCapsReader
{
    // HIDP_BUTTON_CAPS and HIDP_VALUE_CAPS are both 72 bytes: usage page at 0, report id at 2, IsRange at 12, and the usage (or usage range) at 56.
    private const int CapsSize = 72;
    private const int StatusSuccess = 0x00110000;
    private const int Input = 0, Feature = 2;

    [DllImport("hid.dll")] private static extern int HidP_GetButtonCaps(int reportType, [Out] byte[] caps, ref ushort length, IntPtr preparsed);
    [DllImport("hid.dll")] private static extern int HidP_GetValueCaps(int reportType, [Out] byte[] caps, ref ushort length, IntPtr preparsed);

    /// <summary>The highest button number (usage page 9) the interface's input reports declare. Null if it could not be read.</summary>
    public static int? MaxButton(string path)
    {
        try
        {
            return WithPreparsed(path, (pp, caps) =>
            {
                var count = (ushort)caps.NumberInputButtonCaps;
                if (count == 0) return (int?)0;
                var buf = Read(true, Input, count, pp, out var got);
                if (buf == null) return null;
                var max = 0;
                for (var i = 0; i < got; i++)
                {
                    var o = i * CapsSize;
                    if (BitConverter.ToUInt16(buf, o) != 9) continue;
                    var isRange = buf[o + 12] != 0;
                    max = Math.Max(max, isRange ? BitConverter.ToUInt16(buf, o + 58) : BitConverter.ToUInt16(buf, o + 56));
                }
                return max is >= 0 and <= 64 ? max : null;
            });
        }
        catch (Exception) { return null; }
    }

    /// <summary>Do the interface's input reports carry pointer movement (generic desktop X and Y)? Null if it could not be read.</summary>
    public static bool? HasXY(string path)
    {
        try
        {
            return WithPreparsed(path, (pp, caps) =>
            {
                var count = (ushort)caps.NumberInputValueCaps;
                if (count == 0) return (bool?)false;
                var buf = Read(false, Input, count, pp, out var got);
                if (buf == null) return null;
                bool x = false, y = false;
                for (var i = 0; i < got; i++)
                {
                    var o = i * CapsSize;
                    if (BitConverter.ToUInt16(buf, o) != 1) continue;
                    var isRange = buf[o + 12] != 0;
                    int lo = BitConverter.ToUInt16(buf, o + 56), hi = isRange ? BitConverter.ToUInt16(buf, o + 58) : lo;
                    if (lo <= 0x30 && 0x30 <= hi) x = true;
                    if (lo <= 0x31 && 0x31 <= hi) y = true;
                }
                return x && y;
            });
        }
        catch (Exception) { return null; }
    }

    /// <summary>The report ids the interface's feature reports use. Null if they could not be read (or came back empty, which cannot be trusted).</summary>
    public static int[]? FeatureReportIds(string path)
    {
        try
        {
            return WithPreparsed(path, (pp, caps) =>
            {
                var ids = new HashSet<int>();
                if (caps.NumberFeatureButtonCaps > 0)
                {
                    var b = Read(true, Feature, (ushort)caps.NumberFeatureButtonCaps, pp, out var n);
                    if (b == null) return null;
                    for (var i = 0; i < n; i++) ids.Add(b[i * CapsSize + 2]);
                }
                if (caps.NumberFeatureValueCaps > 0)
                {
                    var v = Read(false, Feature, (ushort)caps.NumberFeatureValueCaps, pp, out var n);
                    if (v == null) return null;
                    for (var i = 0; i < n; i++) ids.Add(v[i * CapsSize + 2]);
                }
                return ids.Count == 0 ? null : ids.OrderBy(i => i).ToArray();
            });
        }
        catch (Exception) { return null; }
    }

    private static byte[]? Read(bool buttons, int type, ushort count, IntPtr pp, out int got)
    {
        got = 0;
        var buf = new byte[CapsSize * count];
        var length = count;
        var status = buttons ? HidP_GetButtonCaps(type, buf, ref length, pp) : HidP_GetValueCaps(type, buf, ref length, pp);
        if (status != StatusSuccess || length > count) return null;
        got = length;
        return buf;
    }

    private static T? WithPreparsed<T>(string path, Func<IntPtr, HIDP_CAPS, T?> work)
    {
        var h = Win32.CreateFile(path, 0, Win32.SHARE_RW, IntPtr.Zero, Win32.OPEN_EXISTING, 0, IntPtr.Zero);
        if (h == Win32.InvalidHandle) return default;
        try
        {
            if (!Win32.HidD_GetPreparsedData(h, out var pp)) return default;
            try
            {
                Win32.HidP_GetCaps(pp, out var caps);
                return work(pp, caps);
            }
            finally { Win32.HidD_FreePreparsedData(pp); }
        }
        finally { Win32.CloseHandle(h); }
    }
}
