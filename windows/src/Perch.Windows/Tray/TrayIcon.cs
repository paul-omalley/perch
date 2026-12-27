using Perch.Sync.Core;
using Microsoft.Win32;
using Perch.Core.Tray;
using Perch.Platform;
using Perch.Windows.Engine;
using Perch.Windows.Shell;
using GDI = System.Drawing;
using WF = System.Windows.Forms;

namespace Perch.Windows.Tray;

/// <summary>
/// The icon near the clock. Left-click toggles the Material 3 popup panel (<see cref="TrayPopupController"/>);
/// right-click opens a compact native menu (Open Perch, Pause/Resume Perch, Settings, Quit Perch).
/// </summary>
internal sealed class TrayIcon : IDisposable
{
    private readonly PerchEngine engine;
    private readonly WF.ContextMenuStrip menu;
    private readonly WF.NotifyIcon icon;
    private readonly TrayPopupController popup;
    private readonly System.Windows.Threading.DispatcherTimer awakeWatch = new() { Interval = TimeSpan.FromSeconds(1) };
    private readonly WF.ToolStripMenuItem pauseItem = new("Pause Perch");
    private bool lastAwake, lastLight;
    private TrayAwakeStyle lastStyle;
    private TrayPicture lastPicture;
    private int lastSize;
    private readonly Action settingsChanged, systemChanged;

    public TrayPopupController Popup => popup;

    // A native notification, so it shows with every Perch window closed. Raised on the thread that read the battery.
    private void OnBattery(string kind) => engine.RunOnUi(() =>
    {
        try
        {
            var folder = System.IO.Path.Combine(engine.DataDir, "health");
            if (BatteryStores.For(folder).Samples(kind).LastOrDefault() is not { } last || !LowBatteryAlerts.Note(folder, kind, last.Percent, last.Charging)) return;
            icon.ShowBalloonTip(10000, "Low battery", $"{Perch.Core.Config.DeviceKinds.Title(kind)} is at {last.Percent}%.", WF.ToolTipIcon.Warning);
        }
        catch (Exception e) { Log.Error("The low-battery notice failed", e); }
    });

    public TrayIcon(PerchEngine engine, FeatureHost features, Action<string?> show, Action quit)
    {
        this.engine = engine;
        menu = new WF.ContextMenuStrip();
        menu.Items.Add("Open Perch", null, (_, _) => show(null));
        pauseItem.Click += (_, _) => engine.IsPaused = !engine.IsPaused;
        menu.Items.Add(pauseItem);
        menu.Items.Add(new WF.ToolStripSeparator());
        menu.Items.Add("Settings…", null, (_, _) => show(null));
        menu.Items.Add("Check for Updates…", null, (_, _) => (System.Windows.Application.Current as App)?.CheckForUpdates());
        menu.Items.Add("Quit Perch", null, (_, _) => quit());
        menu.Opening += (_, _) =>
        {
            try { pauseItem.Text = engine.IsPaused ? "Resume Perch" : "Pause Perch"; }
            catch (Exception e) { Log.Error("Tray menu opening handler failed", e); }
        };

        icon = new WF.NotifyIcon { Text = "Perch", ContextMenuStrip = menu, Visible = true };
        popup = new TrayPopupController(engine, features, show, quit, () => icon);

        RefreshIcon();
        icon.MouseClick += (_, e) =>
        {
            try
            {
                if (e.Button == WF.MouseButtons.Left)
                    engine.RunOnUi(popup.Toggle);
            }
            catch (Exception ex) { Log.Error("Tray icon click handler failed", ex); }
        };
        engine.StatusChanged += () => engine.RunOnUi(RefreshStatus);
        BatteryStores.Recorded += OnBattery;
        awakeWatch.Tick += (_, _) => RefreshIcon();
        awakeWatch.Start();

        settingsChanged = () => engine.RunOnUi(RefreshIcon);
        systemChanged = () => engine.RunOnUi(RefreshIcon);
        AppearanceSettings.TrayIconChanged += settingsChanged;
        SystemEvents.UserPreferenceChanged += OnUserPreferenceChanged;
        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
        RefreshStatus();
    }

    private static string Trim(string s, int max) => s.Length <= max ? s : s[..(max - 1)] + "…";

    private void RefreshStatus()
    {
        try
        {
            pauseItem.Text = engine.IsPaused ? "Resume Perch" : "Pause Perch";
            RefreshIcon();
            icon.Text = Trim(engine.IsPaused ? "Perch (paused)" : "Perch: " + engine.ElecomStatus, 60);
        }
        catch (Exception e) { Log.Error("Tray status refresh failed", e); }
    }

    private void OnUserPreferenceChanged(object? sender, UserPreferenceChangedEventArgs e) => systemChanged();
    private void OnDisplaySettingsChanged(object? sender, EventArgs e) => systemChanged();

    private void RefreshIcon()
    {
        var awake = Perch.Pointer.PointerFeature.KeepAwakeOn;
        var style = AppearanceSettings.AwakeStyle;
        var picture = AppearanceSettings.TrayPicture;
        var light = TrayIconFactory.TaskbarIsLight();
        var size = TrayIconFactory.SmallIconSize();
        if (awake == lastAwake && style == lastStyle && picture == lastPicture && light == lastLight && size == lastSize && icon.Icon != null) return;
        lastAwake = awake; lastStyle = style; lastPicture = picture; lastLight = light; lastSize = size;
        var old = icon.Icon;
        try { icon.Icon = TrayIconFactory.Make(picture, awake ? style : TrayAwakeStyle.None, light, size); }
        catch (Exception e) { Log.Error("Could not draw the tray icon", e); icon.Icon ??= GDI.SystemIcons.Application; return; }
        if (old != null && !ReferenceEquals(old, GDI.SystemIcons.Application)) old.Dispose();
    }

    public void Dispose()
    {
        awakeWatch.Stop();
        BatteryStores.Recorded -= OnBattery;
        AppearanceSettings.TrayIconChanged -= settingsChanged;
        SystemEvents.UserPreferenceChanged -= OnUserPreferenceChanged;
        SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
        popup.Dispose();
        icon.Visible = false;
        icon.Dispose();
        menu.Dispose();
    }
}
