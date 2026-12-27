using System.Diagnostics;
using System.Net.Http;
using System.Windows;
using Perch.Platform;
using Perch.Pointer.Core;
using Velopack;
using Velopack.Sources;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using MessageBox = System.Windows.MessageBox;
using MessageBoxButton = System.Windows.MessageBoxButton;
using MessageBoxResult = System.Windows.MessageBoxResult;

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
        if (busy) { Say("Perch is already checking for updates."); return; }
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
        ToastCenter.Show($"Downloading Perch {latest.Version}. It restarts when ready.", SymbolRegular.ArrowDownload24);
        await manager.DownloadUpdatesAsync(info);
        manager.WaitExitThenApplyUpdates(info.TargetFullRelease, silent: false, restart: true, restartArgs: ConfigArguments(Environment.GetCommandLineArgs()));
        quit();       // the normal way out, so hooks and hidden windows are put back before the files change
    }

    /// <summary>The restarted copy keeps a config chosen on the command line. A link is not repeated.</summary>
    private static string[] ConfigArguments(string[] args)
    {
        var at = Array.FindIndex(args, a => a is "--config" or "--config-file");
        return at >= 0 && at + 1 < args.Length ? new[] { args[at], args[at + 1] } : Array.Empty<string>();
    }

    private static void Say(string text) => Box(text, MessageBoxButton.OK, MessageBoxImage.Information);
    private static bool Ask(string text) => Box(text, MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes;

    /// <summary>A tray app has no window in front, so the box gets a topmost owner or it can open unseen.</summary>
    private static MessageBoxResult Box(string text, MessageBoxButton buttons, MessageBoxImage image)
    {
        var owner = new Window { Style = null, Width = 0, Height = 0, WindowStyle = WindowStyle.None, ShowInTaskbar = false, Topmost = true, WindowStartupLocation = WindowStartupLocation.CenterScreen };
        owner.Show();
        owner.Activate();
        try { return MessageBox.Show(owner, text, "Perch", buttons, image); }
        finally { owner.Close(); }
    }

    private static void Open(string url) => Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
}
