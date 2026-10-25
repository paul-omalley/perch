using System.Diagnostics;
using Perch.Core.Tray;
using Perch.Platform;

namespace Perch.Windows.Elecom;

/// <summary>
/// ELECOM's own Mouse Assistant takes the ELECOM mouse's buttons while it runs, so a press would do what Perch says and what Mouse Assistant says (and Perch
/// stands down from the driver until it exits). This is the Mac's "quit it" button: ask it to close the way its close button does, and after two seconds end
/// whatever is still running. Called from the tray menu and from the card on Home.
/// </summary>
internal static class MouseAssistantControl
{
    public static void Quit()
    {
        var asked = 0;
        foreach (var p in Process.GetProcesses())
        {
            using (p)
            {
                try { if (TrayMenuText.IsMouseAssistantProcess(p.ProcessName)) { asked++; p.CloseMainWindow(); } }
                catch (Exception e) { Log.Warn("Could not ask Mouse Assistant to close: " + e.Message); }
            }
        }
        Log.Info($"Asked ELECOM Mouse Assistant to quit ({asked} process(es))");
        Perch.Pointer.PointerFeature.Flash(TrayMenuText.AskedMouseAssistantToQuit);
        _ = Task.Run(async () =>
        {
            await Task.Delay(2000).ConfigureAwait(false);
            foreach (var p in Process.GetProcesses())
            {
                using (p)
                {
                    // A process that Windows will not let Perch end (it runs as administrator, say) stays: the tray and Home keep saying it is running.
                    try { if (TrayMenuText.IsMouseAssistantProcess(p.ProcessName) && !p.HasExited) p.Kill(); }
                    catch (Exception e) { Log.Warn("Could not end Mouse Assistant: " + e.Message); }
                }
            }
        });
    }
}
