using System.Windows;
using Perch.Platform;
using Perch.Windows.Control;
using Perch.Windows.Engine;
using Perch.Windows.Shell;
using Perch.Windows.Tray;
using Wpf.Ui.Appearance;
using Wpf.Ui.Markup;

namespace Perch.Windows;

/// <summary>The WPF application. It has no window of its own at start: Perch lives in the tray and opens its window on demand.</summary>
internal sealed class App : Application
{
    private PerchEngine? engine;
    private FeatureHost? features;
    private TrayIcon? tray;
    private MainWindow? main;
    private readonly string configPath;
    private System.Threading.Timer? handleWatchdog;
    private readonly Perch.Core.Diagnostics.HandleWatch handleWatch = new();

    /// <summary>Set by a second launch; the first instance opens its window when it fires.</summary>
    public static EventWaitHandle? ShowSignal { get; set; }

    /// <summary>Set by <c>Program</c>: this launch found no config (or only the untouched starter one), so the Welcome window greets it once.</summary>
    public static bool FirstRun { get; set; }

    /// <summary>A perch:// link this Perch was started to run (it runs once everything is up).</summary>
    public static string? PendingLink { get; set; }

    /// <summary>The control server and the link door; null until Perch has started normally.</summary>
    public AutomationService? Automation { get; private set; }

    public App(string configPath)
    {
        this.configPath = configPath;
        ShutdownMode = ShutdownMode.OnExplicitShutdown;
        Resources.MergedDictionaries.Add(new ThemesDictionary { Theme = ApplicationTheme.Dark });
        Resources.MergedDictionaries.Add(new ControlsDictionary());
        DispatcherUnhandledException += (_, e) => { Log.Error($"UI exception ({HandleStats.Summary()})", e.Exception); e.Handled = true; };
    }

    public PerchEngine Engine => engine!;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        Exit += (_, _) => Shutdown_();
        try { Start(); }
        catch (Exception ex)
        {
            // Without this the dispatcher handler swallows the failure and a tray-less zombie keeps the single-instance lock.
            Log.Error("Perch failed to start", ex);
            try { Shutdown_(); } catch { }
            MessageBox.Show("Perch could not start:\n\n" + ex.Message + "\n\nThe log has the details.", "Perch", MessageBoxButton.OK, MessageBoxImage.Error);
            Shutdown(1);
        }
    }

    private void Start()
    {
        AppearanceSettings.Load();
        AppearanceSettings.Apply();
        Perch.Platform.Ui.PerchTheme.Install();          // the design tokens (docs/design-system.md), light and dark, following the theme from here on

        // Teach the action planner the kinds the features own before anything is resolved (a plan resolved earlier would be cached as "not available").
        Perch.Logitech.Core.LogitechRegistration.RegisterKinds();
        System.Runtime.CompilerServices.RuntimeHelpers.RunClassConstructor(typeof(Perch.Pointer.PointerFeature).TypeHandle);
        Perch.Macros.MacroActions.Runner = new MacroActionRunner();      // macros run their action steps through the same code as a plain binding
        engine = new PerchEngine(configPath);
        features = new FeatureHost(engine);
        StartShowSignalListener();
        features.Start();     // handlers and filters first, so no press can arrive before something is listening for it
        if (ScreenshotFolder is { } folder)
        {
            _ = SaveScreenshotsAsync(folder);       // the engine stays unstarted: no input hooks, nothing remapped
            return;
        }
        engine.Start();
        if (Environment.GetCommandLineArgs().Contains("--selftest-ui"))
        {
            // Devices (Logitech receivers, keyboards) are found a few seconds after start; give them time so their pages are tested too.
            var wait = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(8) };
            wait.Tick += (_, _) => { wait.Stop(); RunSelfTest(); };
            wait.Start();
            return;
        }
        try { Perch.Windows.Startup.Repair(); } catch (Exception e) { Log.Warn("Could not check the start-at-login entry: " + e.Message); }
        StartNormally();
    }

    /// <summary>Set by <c>Program</c> for <c>--screenshots</c>.</summary>
    public static string? ScreenshotFolder { get; set; }

    private async Task SaveScreenshotsAsync(string folder)
    {
        try
        {
            await Task.Delay(4000);        // let the features list their (made-up) devices
            var window = new MainWindow(engine!, features!);
            await window.SaveScreenshotsAsync(folder);
            var hello = new Pages.WelcomeWindow(() => { }) { WindowStartupLocation = WindowStartupLocation.Manual, Left = -32000, Top = 0, ShowInTaskbar = false };
            hello.Show();
            await Task.Delay(1500);
            if (hello.Content is FrameworkElement root) Shell.MainWindow.Save(root, Path.Combine(folder, "welcome.png"));
        }
        catch (Exception e) { Log.Error("Screenshots failed", e); }
        finally { Quit(); }
    }

    private void RunSelfTest()
    {
        {
            var w = new MainWindow(engine!, features!);
            var report = w.SelfTest();
            var file = Path.Combine(Paths.LogDir, "selftest-ui-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".txt");
            Directory.CreateDirectory(Paths.LogDir);
            File.WriteAllText(file, report);
            Log.Info(report);
            MessageBox.Show(report.Split('\n')[0] + "\n\n" + file, "Perch UI self-test");
            Quit();
        }
    }

    private void StartNormally()
    {
        tray = new TrayIcon(engine!, features!, ShowMain, Quit);
        Automation = new AutomationService(engine!, () => features!.AllDevices());
        Automation.Apply();
        var link = PendingLink;
        if (link != null)
        {
            PendingLink = null;
            Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.ApplicationIdle, new Action(() => _ = Automation.RunLinkAsync(link)));
        }
        if (Environment.GetCommandLineArgs().Contains("--show")) ShowMain();
        else if (FirstRun && !AppearanceSettings.WelcomeShown && link == null)
            Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.ApplicationIdle, new Action(ShowWelcome));
        // Not a DispatcherTimer: that needs a window timer, which is one of the things that fails when the handles run out.
        handleWatchdog = new System.Threading.Timer(_ => CheckHandleCount(), null, TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(5));
        Log.Info("Perch is running");
    }

    private void CheckHandleCount()
    {
        var (user, gdi, os) = HandleStats.Read();
        var (userPeak, gdiPeak) = HandleStats.ReadPeaks();
        if (handleWatch.Note(user, gdi, userPeak, gdiPeak))
            Log.Warn($"High process handle count (handles: USER={user}, GDI={gdi}, OS={os}; peak USER={userPeak}, GDI={gdiPeak}; windows: {HandleStats.Windows()})");
    }

    private Pages.WelcomeWindow? welcome;

    /// <summary>The first-run window (also from Perch Settings): where Perch lives, start at login, and what an ELECOM mouse needs. Opens Perch when it is dismissed with "Start using Perch".</summary>
    public void ShowWelcome()
    {
        if (welcome == null)
        {
            welcome = new Pages.WelcomeWindow(() => ShowMain());
            welcome.Closed += (_, _) => welcome = null;
        }
        welcome.Show();
        if (welcome.WindowState == WindowState.Minimized) welcome.WindowState = WindowState.Normal;
        welcome.Activate();
    }

    private void StartShowSignalListener()
    {
        var signal = ShowSignal;
        if (signal == null) return;
        var t = new Thread(() =>
        {
            while (!shutDown)
            {
                try
                {
                    if (!signal.WaitOne(1000)) continue;
                    Dispatcher.BeginInvoke(() => ShowMain());
                }
                catch (Exception) { return; }
            }
        }) { IsBackground = true, Name = "Perch show-window listener" };
        t.Start();
    }

    public void ShowMain(string? pageId = null)
    {
        if (main == null)
        {
            main = new MainWindow(engine!, features!);
            main.Closed += (_, _) => { main = null; MainWindow = null; };
        }
        MainWindow = main;       // message boxes and dialogs take their owner from here
        main.Show();
        if (main.WindowState == WindowState.Minimized) main.WindowState = WindowState.Normal;
        main.Activate();
        if (pageId != null) main.Navigate(pageId);
    }

    public void CheckForUpdates() => Updates.Check(Quit);

    private void Quit()
    {
        tray?.Dispose();
        main?.Close();
        Shutdown();
    }

    private sealed class MacroActionRunner : Perch.Macros.IMacroActionRunner
    {
        public void Run(Perch.Core.Actions.ActionPlan plan) => Perch.Windows.Actions.ActionRunner.Run(plan);
    }

    private bool shutDown;

    private void Shutdown_()
    {
        if (shutDown) return;
        shutDown = true;
        handleWatchdog?.Dispose();
        handleWatchdog = null;
        try { Automation?.Dispose(); } catch (Exception e) { Log.Error("Automation did not stop cleanly", e); }
        try { features?.Stop(); } catch (Exception e) { Log.Error("Features did not stop cleanly", e); }
        try { engine?.Dispose(); } catch (Exception e) { Log.Error("Shutdown failed", e); }
    }

    /// <summary>Called from the crash handler: put the drivers and devices back as they were.</summary>
    public void EmergencyStop()
    {
        try { Automation?.Dispose(); } catch { }
        try { features?.Stop(); } catch { }
        try { engine?.Dispose(); } catch { }
    }
}
