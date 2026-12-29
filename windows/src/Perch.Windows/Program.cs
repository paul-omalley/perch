using Perch.Platform;
using Perch.Platform.Hid;
using Perch.Windows.Control;
using Perch.Windows.Elecom;

namespace Perch.Windows;

internal static class Program
{
    /// <summary>
    /// First run only: if there is no config yet, or the one there is still the untouched starter file, and a
    /// config.seed.json sits beside Perch.exe, start from that. A config the user has edited is never replaced.
    /// </summary>
    private static void SeedConfigIfMissing(string configPath)
    {
        try
        {
            var seed = Path.Combine(AppContext.BaseDirectory, "config.seed.json");
            if (!File.Exists(seed)) return;
            if (File.Exists(configPath))
            {
                var untouched = File.ReadAllText(configPath).Trim() == Perch.Core.Config.ConfigStore.Encode(Perch.Core.Config.AppConfig.Starter()).Trim();
                if (!untouched) return;
                File.Copy(configPath, configPath + ".starter.bak", overwrite: true);
            }
            Directory.CreateDirectory(Path.GetDirectoryName(configPath)!);
            File.Copy(seed, configPath, overwrite: true);
            Log.Info("Started from config.seed.json");
        }
        catch (Exception e) { Log.Warn("Could not use config.seed.json: " + e.Message); }
    }

    /// <summary>
    /// True when there is no config yet, or it is still the untouched starter file (the same test the seeding uses). Existing installs are not greeted again:
    /// the Mac shows its welcome window until it has been dismissed once, but there it also has permissions to ask for, which Windows does not.
    /// </summary>
    private static bool IsFirstRun(string configPath)
    {
        try
        {
            if (!File.Exists(configPath)) return true;
            return File.ReadAllText(configPath).Trim() == Perch.Core.Config.ConfigStore.Encode(Perch.Core.Config.AppConfig.Starter()).Trim();
        }
        catch (Exception) { return false; }
    }

    /// <summary>The perch:// link this launch is for: the word after --link, or a bare perch:// argument.</summary>
    private static string? FindLink(string[] args)
    {
        for (var i = 0; i < args.Length; i++)
        {
            if (args[i] == "--link" && i + 1 < args.Length) return args[i + 1];
            if (args[i].StartsWith("perch://", StringComparison.OrdinalIgnoreCase)) return args[i];
        }
        return null;
    }

    [STAThread]
    private static int Main(string[] args)
    {
        // The installer (Velopack) runs the app with special arguments at install, update and uninstall; this handles them and exits.
        // Uninstalling also removes "Start with Windows", so nothing is left behind pointing at a deleted file.
        Velopack.VelopackApp.Build()
            .OnBeforeUninstallFastCallback(_ =>
            {
                try { Startup.Set(false); } catch { }
                try { ProtocolRegistration.Remove(); ProtocolRegistration.RemoveFromPath(); } catch { }
            })
            .Run();

        Log.Init(Paths.LogFile);
        Log.Info($"Perch for Windows {Diagnose.Version} starting ({string.Join(' ', args)})");

        var configPath = Paths.ConfigFile;
        for (var i = 0; i < args.Length; i++)
        {
            if ((args[i] == "--config" || args[i] == "--config-file") && i + 1 < args.Length) { configPath = args[++i]; }
            else if (args[i].StartsWith("--config=", StringComparison.Ordinal)) { configPath = args[i]["--config=".Length..]; }
            else if (args[i].StartsWith("--config-file=", StringComparison.Ordinal)) { configPath = args[i]["--config-file=".Length..]; }
        }

        if (args.Contains("--reset-driver"))
        {
            var msg = ElecomEngine.ResetEverything();
            Log.Info(msg);
            System.Windows.MessageBox.Show(msg, "Perch", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
            return 0;
        }

        if (args.Contains("--diagnose"))
        {
            var report = Diagnose.Build(null);
            var file = Path.Combine(Paths.LogDir, "diagnose-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".txt");
            Directory.CreateDirectory(Paths.LogDir);
            File.WriteAllText(file, report);
            System.Windows.MessageBox.Show("Report written to:\n" + file, "Perch", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
            return 0;
        }

        // Read-only check of Vial support on a real keyboard: --vial-check <prefix> writes <prefix>-report.txt (see Perch.Keyboards.VialSelfCheck). Add --quiet for no message box.
        var vialCheck = Array.IndexOf(args, "--vial-check");
        if (vialCheck >= 0)
        {
            var prefix = vialCheck + 1 < args.Length && !args[vialCheck + 1].StartsWith("--", StringComparison.Ordinal)
                ? args[vialCheck + 1]
                : Path.Combine(Paths.LogDir, "vial-check-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"));
            var result = Perch.Keyboards.VialSelfCheck.Run(prefix, out var reportPath);
            Log.Info($"Vial check finished with code {result}: {reportPath}");
            if (!args.Contains("--quiet"))
                System.Windows.MessageBox.Show((result == 0 ? "Report written to:\n" : result == 1 ? "No Vial keyboard answered. Report written to:\n" : "The check had a problem. Report written to:\n") + reportPath,
                    "Perch", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
            return result;
        }

        // Check of Always On Top and Workspaces that touches no real window: --window-tools-check <prefix> writes <prefix>-report.txt (see Perch.Pointer.Core.WindowToolsCheck). Add --quiet for no message box.
        var toolsCheck = Array.IndexOf(args, "--window-tools-check");
        if (toolsCheck >= 0)
        {
            var prefix = toolsCheck + 1 < args.Length && !args[toolsCheck + 1].StartsWith("--", StringComparison.Ordinal)
                ? args[toolsCheck + 1]
                : Path.Combine(Paths.LogDir, "window-tools-check-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"));
            var result = Perch.Pointer.WindowTools.WindowToolsDiagnostics.Run(prefix, out var reportPath, Diagnose.Version);
            Log.Info($"Window tools check finished with code {result}: {reportPath}");
            if (!args.Contains("--quiet"))
                System.Windows.MessageBox.Show((result == 0 ? "All checks passed. Report written to:\n" : "Some checks failed or the report could not be written. Report:\n") + reportPath,
                    "Perch", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
            return result;
        }

        // Check of Zoom, Draw and the break timer that shows no overlay: --zoom-check <prefix> writes <prefix>-report.txt (see Perch.Pointer.Core.ZoomToolsCheck). Add --quiet for no message box.
        var zoomCheck = Array.IndexOf(args, "--zoom-check");
        if (zoomCheck >= 0)
        {
            var prefix = zoomCheck + 1 < args.Length && !args[zoomCheck + 1].StartsWith("--", StringComparison.Ordinal)
                ? args[zoomCheck + 1]
                : Path.Combine(Paths.LogDir, "zoom-check-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"));
            var result = Perch.Pointer.ZoomTools.ZoomToolsDiagnostics.Run(prefix, out var reportPath, Diagnose.Version);
            Log.Info($"Zoom check finished with code {result}: {reportPath}");
            if (!args.Contains("--quiet"))
                System.Windows.MessageBox.Show((result == 0 ? "All checks passed. Report written to:\n" : "Some checks failed or the report could not be written. Report:\n") + reportPath,
                    "Perch", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
            return result;
        }

        // Check of Hide Desktop: --desktop-check <prefix> writes <prefix>-report.txt describing Explorer's desktop windows (see Perch.Pointer.Presenting.DesktopDiagnostics).
        // Add --try to hide the icons and show them again once through the real code, and --quiet for no message box.
        var desktopCheck = Array.IndexOf(args, "--desktop-check");
        if (desktopCheck >= 0)
        {
            var prefix = desktopCheck + 1 < args.Length && !args[desktopCheck + 1].StartsWith("--", StringComparison.Ordinal)
                ? args[desktopCheck + 1]
                : Path.Combine(Paths.LogDir, "desktop-check-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"));
            var result = Perch.Pointer.Presenting.DesktopDiagnostics.Run(prefix, args.Contains("--try"), out var reportPath, Diagnose.Version);
            Log.Info($"Desktop check finished with code {result}: {reportPath}");
            if (!args.Contains("--quiet"))
                System.Windows.MessageBox.Show((result == 0 ? "Report written to:\n" : "Hide Desktop did not work as expected. Report written to:\n") + reportPath,
                    "Perch", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
            return result;
        }

        // Read-only audio endpoint check: --audio-check [prefix]
        var audioCheck = Array.IndexOf(args, "--audio-check");
        if (audioCheck >= 0)
        {
            var prefix = audioCheck + 1 < args.Length && !args[audioCheck + 1].StartsWith("--", StringComparison.Ordinal)
                ? args[audioCheck + 1]
                : Path.Combine(Paths.LogDir, "audio-check-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"));
            var reportPath = prefix + "-report.txt";
            Directory.CreateDirectory(Path.GetDirectoryName(reportPath)!);
            var report = Perch.Pointer.Audio.AudioService.BuildDiagnosticReport(Diagnose.Version);
            File.WriteAllText(reportPath, report);
            Log.Info($"Audio check written to {reportPath}");
            if (!args.Contains("--quiet"))
                System.Windows.MessageBox.Show("Report written to:\n" + reportPath, "Perch", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
            return 0;
        }

        // Read-only Elgato Wave Link WebSocket probe: --wavelink-probe [prefix]
        var waveProbe = Array.IndexOf(args, "--wavelink-probe");
        if (waveProbe >= 0)
        {
            var prefix = waveProbe + 1 < args.Length && !args[waveProbe + 1].StartsWith("--", StringComparison.Ordinal)
                ? args[waveProbe + 1]
                : Path.Combine(Paths.LogDir, "wavelink-probe-" + DateTime.Now.ToString("yyyyMMdd-HHmmss"));
            var reportPath = prefix + "-report.txt";
            Directory.CreateDirectory(Path.GetDirectoryName(reportPath)!);
            var report = Perch.Pointer.Audio.WaveLinkClient.ProbeAsync().GetAwaiter().GetResult();
            File.WriteAllText(reportPath, report);
            Log.Info($"Wave Link probe written to {reportPath}");
            if (!args.Contains("--quiet"))
                System.Windows.MessageBox.Show("Report written to:\n" + reportPath, "Perch", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
            return 0;
        }

        // A perch:// link (the protocol handler runs Perch.exe --link "perch://..."): hand it to the running Perch and leave without a window.
        var link = FindLink(args);
        if (link != null && AutomationService.TryForward(link)) return 0;

        // Screenshots for the docs: a made-up data folder and mouse list, no input hooks, and it may run beside your own Perch.
        var shots = Array.IndexOf(args, "--screenshots");
        if (shots >= 0)
        {
            if (shots + 1 >= args.Length || string.IsNullOrEmpty(Environment.GetEnvironmentVariable("PERCH_REGISTRY_DIR")))
            {
                Log.Warn("--screenshots needs an output folder and PERCH_REGISTRY_DIR pointing at a throwaway folder");
                return 2;
            }
            configPath = Paths.ConfigFile;
            App.ScreenshotFolder = Path.GetFullPath(args[shots + 1]);
            HidWatcher.Demo = new[]
            {
                new HidInfo { Path = @"\\?\hid#demo_istpro", Vid = 0x056E, Pid = 0x01A9, UsagePage = 1, Usage = 2, Product = "ELECOM IST PRO" },
            };
            SeedConfigIfMissing(configPath);
            new App(configPath).Run();
            return 0;
        }

        using var mutex = new Mutex(true, @"Local\Perch.Windows.SingleInstance", out var first);
        // A second launch asks the running Perch to open its window (the tray icon may be hidden in the overflow area).
        var showSignal = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\Perch.Windows.ShowMain");
        if (!first)
        {
            if (link != null)
            {
                // Perch is starting up and not listening yet: try a few more times, quietly.
                for (var i = 0; i < 8 && !AutomationService.TryForward(link); i++) Thread.Sleep(500);
                return 0;
            }
            if (args.Contains("--selftest-ui"))
            {
                Log.Info("UI self-test skipped: another Perch instance is already running");
                if (!args.Contains("--quiet"))
                    System.Windows.MessageBox.Show("Perch is already running. Quit Perch from the tray first, then run the UI self-test again.", "Perch UI self-test",
                        System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Information);
                return 1;
            }
            try { showSignal.Set(); } catch (Exception e) { Log.Warn("Could not signal the running Perch: " + e.Message); }
            return 0;
        }
        App.ShowSignal = showSignal;
        App.PendingLink = link;

        App.FirstRun = IsFirstRun(configPath);              // before the starter file is written: it decides whether the Welcome window greets this run
        SeedConfigIfMissing(configPath);
        System.Windows.Forms.Application.SetUnhandledExceptionMode(System.Windows.Forms.UnhandledExceptionMode.CatchException);
        System.Windows.Forms.Application.ThreadException += (_, e) =>
            Log.Error($"WinForms UI exception ({HandleStats.Summary()})", e.Exception);
        var app = new App(configPath);
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            Log.Error($"Unhandled exception; resetting the driver ({HandleStats.Summary()})", e.ExceptionObject as Exception);
            try { app.EmergencyStop(); } catch { }
        };
        app.Run();
        Log.Info("Perch exited");
        return 0;
    }
}
