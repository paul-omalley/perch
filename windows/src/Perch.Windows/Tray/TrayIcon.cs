using Microsoft.Win32;
using Perch.Core.Tray;
using Perch.Platform;
using Perch.Windows.Engine;
using WF = System.Windows.Forms;
using GDI = System.Drawing;
using Perch.Windows.Shell;
using System.Diagnostics;
using Perch.Windows.Pages;

namespace Perch.Windows.Tray;

/// <summary>The icon near the clock. Perch lives here; double-click opens the window. (A classic Windows Forms NotifyIcon: it is the one piece of WinForms left.)</summary>
internal sealed class TrayIcon : IDisposable
{
    private readonly PerchEngine engine;
    private readonly FeatureHost features;
    private readonly WF.ContextMenuStrip menu;
    private readonly WF.NotifyIcon icon;
    private readonly WF.Timer awakeWatch = new() { Interval = 1000 };
    private bool lastAwake, lastLight; private TrayAwakeStyle lastStyle; private TrayPicture lastPicture; private int lastSize;
    private readonly Action settingsChanged, systemChanged;
    private readonly WF.ToolStripMenuItem statusItem = new() { Enabled = false };
    private readonly WF.ToolStripMenuItem elecomItem = new() { Enabled = false };
    private readonly WF.ToolStripMenuItem appItem = new() { Enabled = false };
    private readonly WF.ToolStripMenuItem pauseItem = new("Pause Perch");
    private readonly WF.ToolStripMenuItem stopMacrosItem = new("Stop all macros");
    // The lines for connected devices and what needs attention sit above this separator; they are rebuilt each time the menu opens (the Mac's menuNeedsUpdate).
    private readonly WF.ToolStripSeparator devicesEnd = new();
    private readonly List<WF.ToolStripItem> deviceItems = new();
    private readonly WF.ToolStripMenuItem ringItem = new("Cursor ring") { CheckOnClick = false };
    private readonly WF.ToolStripMenuItem keystrokesItem = new("Keystrokes") { CheckOnClick = false };
    private readonly WF.ToolStripMenuItem keepAwakeItem = new("Keep Awake");
    private readonly WF.ToolStripMenuItem hideDesktopItem = new("Hide Desktop") { CheckOnClick = false };
    private readonly WF.ToolStripMenuItem focusDimItem = new("Focus Dim") { CheckOnClick = false };
    private readonly WF.ToolStripMenuItem mirrorItem = new("Mirror") { CheckOnClick = false };
    private readonly WF.ToolStripMenuItem cursorWrapItem = new("Cursor Wrap") { CheckOnClick = false };
    private readonly WF.ToolStripMenuItem autoHideItem = new("Auto Hide Cursor") { CheckOnClick = false };
    private readonly WF.ToolStripMenuItem alwaysOnTopItem = new("Always On Top");
    private readonly WF.ToolStripMenuItem workspacesItem = new("Workspaces");
    private readonly WF.ToolStripMenuItem zoomDrawItem = new("Zoom and Draw");
    private readonly Action<string?> showPage;

    public TrayIcon(PerchEngine engine, FeatureHost features, Action<string?> show, Action quit)
    {
        this.engine = engine;
        this.features = features;
        showPage = show;
        menu = new WF.ContextMenuStrip();
        menu.Items.Add(statusItem);
        menu.Items.Add(elecomItem);
        menu.Items.Add(appItem);
        menu.Items.Add(devicesEnd);
        menu.Items.Add("Open Perch", null, (_, _) => show(null));
        pauseItem.Click += (_, _) => engine.IsPaused = !engine.IsPaused;
        menu.Items.Add(pauseItem);
        stopMacrosItem.Click += (_, _) => { Perch.Macros.MacrosFeature.StopAll(); Perch.Pointer.PointerFeature.Flash("Macros stopped"); };
        menu.Items.Add(stopMacrosItem);
        ringItem.Click += (_, _) => Perch.Pointer.PointerFeature.ToggleCursorRing();
        menu.Items.Add(ringItem);
        keystrokesItem.Click += (_, _) => Perch.Pointer.PointerFeature.ToggleKeystrokes();
        menu.Items.Add(keystrokesItem);
        menu.Items.Add(keepAwakeItem);
        hideDesktopItem.Click += (_, _) => Perch.Pointer.PointerFeature.ToggleHideDesktop();
        menu.Items.Add(hideDesktopItem);
        focusDimItem.Click += (_, _) => Perch.Pointer.PointerFeature.ToggleFocusDim();
        menu.Items.Add(focusDimItem);
        mirrorItem.Click += (_, _) => Perch.Pointer.PointerFeature.ToggleMirror();
        menu.Items.Add(mirrorItem);
        cursorWrapItem.Click += (_, _) => Perch.Pointer.PointerFeature.ToggleCursorWrap();
        menu.Items.Add(cursorWrapItem);
        autoHideItem.Click += (_, _) => Perch.Pointer.PointerFeature.ToggleAutoHideCursor();
        menu.Items.Add(autoHideItem);
        menu.Items.Add(alwaysOnTopItem);
        menu.Items.Add(workspacesItem);
        menu.Items.Add(zoomDrawItem);
        menu.Items.Add(new WF.ToolStripSeparator());
        menu.Items.Add("Reset ELECOM driver", null, (_, _) => engine.ResetElecom());
        menu.Items.Add("Open logs folder", null, (_, _) => Open(Paths.LogDir));
        menu.Items.Add("Open config folder", null, (_, _) => Open(Paths.DataDir));
        menu.Items.Add(new WF.ToolStripSeparator());
        menu.Items.Add("Quit Perch", null, (_, _) => quit());
        menu.Opening += (_, _) => { RefreshDevices(); Refresh(); };      // the device lines look at running programs, so only when the menu is about to show

        icon = new WF.NotifyIcon { Text = "Perch", ContextMenuStrip = menu, Visible = true };
        RefreshIcon();
        icon.DoubleClick += (_, _) => show(null);
        icon.MouseClick += (_, e) => { if (e.Button == WF.MouseButtons.Left) show(null); };
        engine.StatusChanged += () => engine.RunOnUi(Refresh);
        awakeWatch.Tick += (_, _) => RefreshIcon();
        awakeWatch.Start();
        // Redraw at once when the picture is changed in Settings, and when Windows changes theme or scaling (the timer would notice within a second anyway).
        settingsChanged = () => engine.RunOnUi(RefreshIcon);
        systemChanged = () => engine.RunOnUi(RefreshIcon);
        AppearanceSettings.TrayIconChanged += settingsChanged;
        SystemEvents.UserPreferenceChanged += OnUserPreferenceChanged;
        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
        Refresh();
    }

    private static string Trim(string s, int max) => s.Length <= max ? s : s[..(max - 1)] + "…";

    private void Refresh()
    {
        statusItem.Text = engine.IsPaused ? "Perch is paused" : (engine.HooksInstalled ? "Perch is running" : "Perch: mouse hooks not installed");
        elecomItem.Text = Trim(engine.ElecomStatus, 80);
        appItem.Text = "In front: " + (engine.CurrentApp ?? "unknown");
        RefreshMacros();
        pauseItem.Text = engine.IsPaused ? "Resume Perch" : "Pause Perch";
        ringItem.Checked = Perch.Pointer.PointerFeature.CursorRingOn;
        keystrokesItem.Checked = Perch.Pointer.PointerFeature.KeystrokesOn;
        hideDesktopItem.Checked = Perch.Pointer.PointerFeature.DesktopHidden;
        focusDimItem.Checked = Perch.Pointer.PointerFeature.FocusDimOn;
        mirrorItem.Checked = Perch.Pointer.PointerFeature.MirrorOn;
        cursorWrapItem.Checked = Perch.Pointer.PointerFeature.CursorWrapOn;
        autoHideItem.Checked = Perch.Pointer.PointerFeature.AutoHideCursorOn;
        RefreshKeepAwake();
        RefreshAlwaysOnTop();
        RefreshWorkspaces();
        RefreshZoomDraw();
        RefreshIcon();
        icon.Text = Trim(engine.IsPaused ? "Perch (paused)" : "Perch: " + engine.ElecomStatus, 60);
    }

    /// <summary>Keep Awake's submenu: off, or on with how it ends, and the ways it can be turned on.</summary>
    private void RefreshKeepAwake()
    {
        var on = Perch.Pointer.PointerFeature.KeepAwakeOn;
        keepAwakeItem.Checked = on;
        keepAwakeItem.Text = on ? "Keep Awake (" + Perch.Pointer.PointerFeature.KeepAwakeDescription + ")" : "Keep Awake";
        keepAwakeItem.DropDownItems.Clear();
        if (on) keepAwakeItem.DropDownItems.Add("Turn off", null, (_, _) => Perch.Pointer.PointerFeature.ToggleKeepAwake());
        keepAwakeItem.DropDownItems.Add("Until I turn it off", null, (_, _) => Perch.Pointer.PointerFeature.KeepAwakeFor(null));
        foreach (var minutes in Perch.Pointer.Core.KeepAwakeSettings.DurationChoices)
        {
            var m = minutes;
            keepAwakeItem.DropDownItems.Add(Perch.Pointer.Core.KeepAwakeSettings.Title(m), null, (_, _) => Perch.Pointer.PointerFeature.KeepAwakeFor(m));
        }
        keepAwakeItem.DropDownItems.Add(new WF.ToolStripSeparator());
        keepAwakeItem.DropDownItems.Add("Until a time...", null, (_, _) => AskKeepAwakeUntil());
        var whileApp = new WF.ToolStripMenuItem("While an app is running");
        whileApp.DropDownOpening += (_, _) =>
        {
            whileApp.DropDownItems.Clear();
            var apps = Perch.Pointer.PointerFeature.KeepAwakeApps();
            if (apps.Count == 0) whileApp.DropDownItems.Add(new WF.ToolStripMenuItem("No apps with a window") { Enabled = false });
            foreach (var app in apps.GroupBy(a => a.Name).Select(g => g.First()))
            {
                var a = app;
                whileApp.DropDownItems.Add(Trim(a.Name + " (" + a.Title + ")", 60), null, (_, _) =>
                {
                    if (Perch.Pointer.PointerFeature.KeepAwakeWhile(a.Pid) is { } error) WF.MessageBox.Show(error, "Keep Awake");
                });
            }
        };
        whileApp.DropDownItems.Add("Loading...");
        keepAwakeItem.DropDownItems.Add(whileApp);
    }

    /// <summary>Always On Top's submenu: pin or unpin the window that was in front, and let every pinned window go.</summary>
    private void RefreshAlwaysOnTop()
    {
        var pins = Perch.Pointer.PointerFeature.PinnedWindows;
        alwaysOnTopItem.Checked = pins.Count > 0;
        alwaysOnTopItem.Text = pins.Count > 0 ? "Always On Top (" + Perch.Pointer.PointerFeature.AlwaysOnTopDetail + ")" : "Always On Top";
        alwaysOnTopItem.DropDownItems.Clear();
        alwaysOnTopItem.DropDownItems.Add("Pin or unpin the window I was using", null, (_, _) => Perch.Pointer.PointerFeature.ToggleAlwaysOnTop());
        var unpinAll = new WF.ToolStripMenuItem("Unpin all", null, (_, _) => Perch.Pointer.PointerFeature.UnpinAll()) { Enabled = pins.Count > 0 };
        alwaysOnTopItem.DropDownItems.Add(unpinAll);
        if (pins.Count > 0) alwaysOnTopItem.DropDownItems.Add(new WF.ToolStripSeparator());
        foreach (var (handle, label) in pins)
            alwaysOnTopItem.DropDownItems.Add(new WF.ToolStripMenuItem(Trim(label, 50)) { Enabled = false });
        alwaysOnTopItem.DropDownItems.Add(new WF.ToolStripSeparator());
        alwaysOnTopItem.DropDownItems.Add("Settings...", null, (_, _) => showPage("pointer.shared.alwaysontop"));
    }

    /// <summary>Zoom and Draw's submenu: the three modes (with their shortcuts), ending a break, and the page.</summary>
    private void RefreshZoomDraw()
    {
        var settings = Perch.Pointer.Core.PointerConfig.ZoomTools(engine.Config);
        var breakOn = Perch.Pointer.PointerFeature.BreakRunning;
        zoomDrawItem.Checked = breakOn || Perch.Pointer.PointerFeature.ZoomShowing;
        zoomDrawItem.DropDownItems.Clear();
        WF.ToolStripMenuItem Item(string text, int? code, IEnumerable<string> mods, Action click) =>
            new(text, null, (_, _) => click()) { ShortcutKeyDisplayString = Perch.Pointer.Core.MacKeyMap.Describe(code, mods) };
        void Report((bool Ok, string Message) r) { if (!r.Ok) WF.MessageBox.Show(r.Message, "Zoom and Draw"); }
        // The menu is closing as these are clicked; start the mode a moment later so the menu is not in the snapshot.
        void Later(Func<(bool Ok, string Message)> start)
        {
            var timer = new WF.Timer { Interval = 250 };
            timer.Tick += (_, _) => { timer.Stop(); timer.Dispose(); Report(start()); };
            timer.Start();
        }
        zoomDrawItem.DropDownItems.Add(Item("Zoom", settings.ZoomKeyCode, settings.ZoomModifiers, () => Later(Perch.Pointer.PointerFeature.ShowZoom)));
        zoomDrawItem.DropDownItems.Add(Item("Draw", settings.DrawKeyCode, settings.DrawModifiers, () => Later(Perch.Pointer.PointerFeature.ShowDraw)));
        zoomDrawItem.DropDownItems.Add(Item(breakOn ? "End the break" : $"Start a break ({settings.BreakMinutes} min)", settings.BreakKeyCode, settings.BreakModifiers, () => Later(() => Perch.Pointer.PointerFeature.StartBreak(null, toggle: true))));
        if (!breakOn)
        {
            // "Start a break for" 5, 10, 15, 20 or 30 minutes, as on the Mac (it is not offered while a break is running).
            var lengths = new WF.ToolStripMenuItem("Start a break for");
            foreach (var minutes in TrayMenuText.BreakLengths)
            {
                var m = minutes;
                lengths.DropDownItems.Add(TrayMenuText.BreakLengthTitle(m), null, (_, _) => Later(() => Perch.Pointer.PointerFeature.StartBreak(m, toggle: false)));
            }
            zoomDrawItem.DropDownItems.Add(lengths);
        }
        zoomDrawItem.DropDownItems.Add(new WF.ToolStripSeparator());
        zoomDrawItem.DropDownItems.Add("Settings...", null, (_, _) => showPage("pointer.shared.zoomdraw"));
    }

    /// <summary>Workspaces' submenu: one item per saved workspace (clicking runs it), and a way to the page.</summary>
    private void RefreshWorkspaces()
    {
        workspacesItem.DropDownItems.Clear();
        var running = Perch.Pointer.PointerFeature.WorkspaceRunning;
        var list = Perch.Pointer.PointerFeature.WorkspaceList();
        if (list.Count == 0) workspacesItem.DropDownItems.Add(new WF.ToolStripMenuItem("No workspaces yet") { Enabled = false });
        foreach (var (id, name) in list)
        {
            var workspaceId = id;
            workspacesItem.DropDownItems.Add(new WF.ToolStripMenuItem(Trim(name, 50), null, (_, _) => RunWorkspace(workspaceId)) { Enabled = !running });
        }
        workspacesItem.DropDownItems.Add(new WF.ToolStripSeparator());
        workspacesItem.DropDownItems.Add("Edit workspaces...", null, (_, _) => showPage("pointer.shared.workspaces"));
    }

    private static void RunWorkspace(string id)
    {
        if (Perch.Pointer.PointerFeature.RunWorkspace(id) is { } error) WF.MessageBox.Show(error, "Workspaces");
    }

    /// <summary>
    /// What is connected (with battery where the device reports it), what needs attention (Logi Options+ or ELECOM Mouse Assistant running) and any mouse that
    /// is plugged in but not set up: the top of the Mac's menu. Rebuilt each time the menu opens; the lines are information, except the two you can act on.
    /// </summary>
    private void RefreshDevices()
    {
        foreach (var item in deviceItems) { menu.Items.Remove(item); item.Dispose(); }
        deviceItems.Clear();
        var at = menu.Items.IndexOf(devicesEnd);
        void Add(WF.ToolStripItem item) { menu.Items.Insert(at++, item); deviceItems.Add(item); }
        WF.ToolStripMenuItem Info(string text) => new(Trim(text, 80)) { Enabled = false };

        IReadOnlyList<Perch.Platform.Features.DeviceInfo> devices;
        try { devices = features.Devices(); }
        catch (Exception e) { Log.Warn("The tray could not list devices: " + e.Message); devices = Array.Empty<Perch.Platform.Features.DeviceInfo>(); }
        var connected = devices.Where(HomePage.Connected).ToList();
        if (connected.Count == 0) Add(Info(TrayMenuText.NoDevices));
        foreach (var device in connected)
        {
            var home = HomePage.HomeDevice(device);
            Add(Info(TrayMenuText.DeviceLine(home.Name, home.Battery, home.Charging)));
        }

        // Software that also runs the same devices and so fights with Perch over them.
        bool optionsPlus = false, assistant = false;
        try
        {
            var names = new List<string>();
            foreach (var p in Process.GetProcesses()) { using (p) { try { names.Add(p.ProcessName); } catch (Exception) { } } }
            optionsPlus = Perch.Logitech.Core.Conflicts.Detect(names).OptionsPlus;
            assistant = names.Any(TrayMenuText.IsMouseAssistantProcess);
        }
        catch (Exception e) { Log.Warn("The tray could not list running programs: " + e.Message); }
        if (optionsPlus && connected.Any(d => d.Feature == Perch.Logitech.Core.LogitechRegistration.OwnerId)) Add(Info(TrayMenuText.OptionsPlusWarning));
        if (assistant) Add(new WF.ToolStripMenuItem(TrayMenuText.QuitMouseAssistant, null, (_, _) => Perch.Windows.Elecom.MouseAssistantControl.Quit()));

        // A mouse that is plugged in but not set up yet: Home offers Set up, Ignore and Not now.
        foreach (var device in devices.Where(d => d.Notice != null))
            Add(new WF.ToolStripMenuItem(Trim(TrayMenuText.NewMouseLine(device.Notice!.Heading), 80), null, (_, _) => showPage(null)));
    }

    /// <summary>"Stop all macros" is there only when macros exist, and live only while one is playing.</summary>
    private void RefreshMacros()
    {
        var count = Perch.Macros.Core.MacroStore.Read(engine.Config).Count;
        stopMacrosItem.Visible = TrayMenuText.OffersStopAllMacros(count);
        stopMacrosItem.Enabled = Perch.Macros.MacrosFeature.RunningCount > 0;
    }

    /// <summary>A small box that asks for a time ("5pm", "17:30") and turns Keep Awake on until then.</summary>
    private static void AskKeepAwakeUntil()
    {
        using var form = new WF.Form { Text = "Keep Awake until", FormBorderStyle = WF.FormBorderStyle.FixedDialog, StartPosition = WF.FormStartPosition.CenterScreen, MaximizeBox = false, MinimizeBox = false, ClientSize = new System.Drawing.Size(320, 110), TopMost = true };
        var label = new WF.Label { Text = "Keep the PC awake until (for example 5pm or 17:30):", Left = 12, Top = 12, Width = 296, Height = 32 };
        var box = new WF.TextBox { Left = 12, Top = 48, Width = 296 };
        var ok = new WF.Button { Text = "Keep awake", Left = 12, Top = 76, Width = 120, DialogResult = WF.DialogResult.OK };
        var cancel = new WF.Button { Text = "Cancel", Left = 188, Top = 76, Width = 120, DialogResult = WF.DialogResult.Cancel };
        form.Controls.AddRange(new WF.Control[] { label, box, ok, cancel });
        form.AcceptButton = ok; form.CancelButton = cancel;
        while (form.ShowDialog() == WF.DialogResult.OK)
        {
            if (Perch.Pointer.PointerFeature.KeepAwakeUntil(box.Text) is not { } error) return;
            WF.MessageBox.Show(error, "Keep Awake");
        }
    }

    private static void Open(string path)
    {
        try { Directory.CreateDirectory(path); System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", "\"" + path + "\"") { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) { Log.Error("Could not open " + path, e); }
    }

    private void OnUserPreferenceChanged(object? sender, UserPreferenceChangedEventArgs e) => systemChanged();
    private void OnDisplaySettingsChanged(object? sender, EventArgs e) => systemChanged();

    /// <summary>
    /// The picture near the clock: the chosen one, with Keep Awake's mark when it is on, in white or near-black to suit the taskbar and at the size
    /// Windows wants at the current scaling. Redrawn only when one of those changes.
    /// </summary>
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
        awakeWatch.Stop(); awakeWatch.Dispose();
        AppearanceSettings.TrayIconChanged -= settingsChanged;
        SystemEvents.UserPreferenceChanged -= OnUserPreferenceChanged;
        SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
        icon.Visible = false;
        icon.Dispose();
    }
}
