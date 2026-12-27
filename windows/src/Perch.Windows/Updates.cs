using System.Diagnostics;
using System.Net.Http;
using System.Windows;
using Perch.Platform;
using Perch.Pointer.Core;
using Velopack;
using Velopack.Sources;

namespace Perch.Windows;

/// <summary>
/// "Check for Updates": asks GitHub only when the user does, and installs only after they say so. The installing is Velopack's,
/// from the update files attached to the newest "v*-windows" release.
/// </summary>
internal static class Updates
{
    private const string Api = "https://api.github.com/repos/paul-omalley/perch/releases?per_page=100";
    private const string Page = "https://github.com/paul-omalley/perch/releases";
    private static bool busy;

    public static async void Check(Action quit)
    {
        if (busy) return;
        busy = true;
        try { await Run(quit); }
        catch (Exception e)
        {
            Log.Warn("Update check: " + e.Message);
            Say("Perch could not check for updates.\n\n" + e.Message);
        }
        finally { busy = false; }
    }

    private static async Task Run(Action quit)
    {
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("Perch");
        var latest = ReleaseFeed.LatestWindows(await http.GetStringAsync(Api));
        if (latest == null || !Version.TryParse(Diagnose.Version.Split('+', '-')[0], out var current) || latest.Version <= new Version(current.Major, current.Minor, Math.Max(current.Build, 0)))
        {
            Say($"You have Perch {Diagnose.Version}. No newer version is published.");
            return;
        }

        UpdateManager? manager = null;
        if (latest.Assets.TryGetValue("releases.win.json", out var feed))
            manager = new UpdateManager(new SimpleWebSource(feed[..(feed.LastIndexOf('/') + 1)]));
        var info = manager is { IsInstalled: true } ? await manager.CheckForUpdatesAsync() : null;
        if (manager == null || info == null)
        {
            // A release without update files, or a copy of Perch that was not put there by the installer.
            if (Ask($"Perch {latest.Version} is available. This copy cannot update itself to it.\n\nOpen the download page?")) Open(Page);
            return;
        }
        if (!Ask($"Perch {latest.Version} is available; you have {Diagnose.Version}.\n\nDownload it and restart Perch?")) return;
        await manager.DownloadUpdatesAsync(info);
        manager.WaitExitThenApplyUpdates(info.TargetFullRelease, silent: false, restart: true);
        quit();       // the normal way out, so hooks and hidden windows are put back before the files change
    }

    private static void Say(string text) => MessageBox.Show(text, "Perch", MessageBoxButton.OK, MessageBoxImage.Information);
    private static bool Ask(string text) => MessageBox.Show(text, "Perch", MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes;
    private static void Open(string url) => Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
}
