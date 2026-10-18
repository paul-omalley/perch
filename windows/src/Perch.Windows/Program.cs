using Perch.Platform;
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

    [STAThread]
    private static int Main(string[] args)
    {
        // The installer (Velopack) runs the app with special arguments at install, update and uninstall; this handles them and exits.
        // Uninstalling also removes "Start with Windows", so nothing is left behind pointing at a deleted file.
        Velopack.VelopackApp.Build()
            .OnBeforeUninstallFastCallback(_ => { try { Startup.Set(false); } catch { } })
            .Run();

        Log.Init(Paths.LogFile);
        Log.Info($"Perch for Windows {Diagnose.Version} starting ({string.Join(' ', args)})");

        var configPath = Paths.ConfigFile;
        for (var i = 0; i < args.Length - 1; i++) if (args[i] == "--config") configPath = args[i + 1];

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

        using var mutex = new Mutex(true, @"Local\Perch.Windows.SingleInstance", out var first);
        // A second launch asks the running Perch to open its window (the tray icon may be hidden in the overflow area).
        var showSignal = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\Perch.Windows.ShowMain");
        if (!first)
        {
            try { showSignal.Set(); } catch (Exception e) { Log.Warn("Could not signal the running Perch: " + e.Message); }
            return 0;
        }
        App.ShowSignal = showSignal;

        SeedConfigIfMissing(configPath);
        var app = new App(configPath);
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            Log.Error("Unhandled exception; resetting the driver", e.ExceptionObject as Exception);
            try { app.EmergencyStop(); } catch { }
        };
        app.Run();
        Log.Info("Perch exited");
        return 0;
    }
}
