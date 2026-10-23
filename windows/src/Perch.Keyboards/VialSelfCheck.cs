using System.Text;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Hid;

namespace Perch.Keyboards;

/// <summary>
/// <c>Perch.exe --vial-check &lt;prefix&gt;</c>: finds the first raw-HID keyboard that answers the Vial question, reads its definition, lock state and keymap, and writes
/// <c>&lt;prefix&gt;-report.txt</c>. Read only: every packet goes through a filter that refuses anything that could change a keyboard (the report counts what was sent), so
/// running it cannot unlock, lock or change a thing. For checking Vial support on a real keyboard.
/// </summary>
public static class VialSelfCheck
{
    private static bool PerchRunning()
    {
        try { using var m = Mutex.OpenExisting(@"Local\Perch.Windows.SingleInstance"); return true; }
        catch (Exception) { return false; }
    }

    /// <summary>Run the check and write the report. Returns 0 if a Vial keyboard was found and read, 1 if none answered, 2 if the check itself failed.</summary>
    public static int Run(string prefix, out string reportPath)
    {
        reportPath = prefix + "-report.txt";
        var sb = new StringBuilder();
        void L(string s = "") => sb.AppendLine(s);
        var code = 1;
        try
        {
            sb.Append(VialReport.Header(DateTime.Now, PerchRunning()));
            L();
            var channels = HidEnumerator.List(h => h.UsagePage == Via.UsagePage && h.Usage == Via.Usage && h.Vid != 0);
            L($"Raw-HID keyboards found: {channels.Count}");
            foreach (var c in channels) L($"  {c.Id}  {c.Product}  ({c.Manufacturer})");
            L();
            foreach (var info in channels)
            {
                HidDevice? device = null;
                HidViaTransport? hid = null;
                try
                {
                    device = HidDevice.Open(info, out var error);
                    if (device == null) { L($"{info.Id}: could not be opened (Windows error {error}); skipped."); continue; }
                    hid = new HidViaTransport(device);
                    var transport = new ReadOnlyViaTransport(hid);
                    var via = new ViaSession(transport);
                    var vial = new VialSession(via);
                    var identity = vial.Probe();
                    if (identity == null) { L($"{info.Id}: does not answer as Vial (a plain VIA keyboard, or silent); skipped."); continue; }
                    code = VialReport.Describe(info.Id, info.Product, identity, vial, via, L) ? 0 : 2;
                    L();
                    L(VialReport.Footer(transport));
                    break;
                }
                finally
                {
                    try { hid?.Dispose(); device?.Dispose(); } catch (Exception) { }
                }
            }
            if (code == 1) L("No keyboard answered as Vial.");
        }
        catch (Exception e)
        {
            L();
            L("The check failed: " + e);
            code = 2;
        }
        try
        {
            var dir = Path.GetDirectoryName(Path.GetFullPath(reportPath));
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.WriteAllText(reportPath, sb.ToString());
        }
        catch (Exception e) { Log.Warn("Vial check: could not write the report: " + e.Message); code = 2; }
        return code;
    }
}
