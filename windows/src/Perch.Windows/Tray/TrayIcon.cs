using Perch.Platform;
using Perch.Windows.Engine;
using WF = System.Windows.Forms;
using GDI = System.Drawing;
using System.Runtime.InteropServices;
using Perch.Windows.Shell;

namespace Perch.Windows.Tray;

/// <summary>The icon near the clock. Perch lives here; double-click opens the window. (A classic Windows Forms NotifyIcon: it is the one piece of WinForms left.)</summary>
internal sealed class TrayIcon : IDisposable
{
    private readonly PerchEngine engine;
    private readonly WF.NotifyIcon icon;
    private readonly WF.Timer awakeWatch = new() { Interval = 1000 };
    private bool lastAwake; private TrayAwakeStyle lastStyle;
    private readonly WF.ToolStripMenuItem statusItem = new() { Enabled = false };
    private readonly WF.ToolStripMenuItem elecomItem = new() { Enabled = false };
    private readonly WF.ToolStripMenuItem appItem = new() { Enabled = false };
    private readonly WF.ToolStripMenuItem pauseItem = new("Pause Perch");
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

    public TrayIcon(PerchEngine engine, Action<string?> show, Action quit)
    {
        this.engine = engine;
        showPage = show;
        var menu = new WF.ContextMenuStrip();
        menu.Items.Add(statusItem);
        menu.Items.Add(elecomItem);
        menu.Items.Add(appItem);
        menu.Items.Add(new WF.ToolStripSeparator());
        menu.Items.Add("Open Perch", null, (_, _) => show(null));
        pauseItem.Click += (_, _) => engine.IsPaused = !engine.IsPaused;
        menu.Items.Add(pauseItem);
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
        menu.Opening += (_, _) => Refresh();

        icon = new WF.NotifyIcon { Icon = MakeIcon(TrayAwakeStyle.None), Text = "Perch", ContextMenuStrip = menu, Visible = true };
        icon.DoubleClick += (_, _) => show(null);
        icon.MouseClick += (_, e) => { if (e.Button == WF.MouseButtons.Left) show(null); };
        engine.StatusChanged += () => engine.RunOnUi(Refresh);
        awakeWatch.Tick += (_, _) => RefreshIcon();
        awakeWatch.Start();
        Refresh();
    }

    private static string Trim(string s, int max) => s.Length <= max ? s : s[..(max - 1)] + "…";

    private void Refresh()
    {
        statusItem.Text = engine.IsPaused ? "Perch is paused" : (engine.HooksInstalled ? "Perch is running" : "Perch: mouse hooks not installed");
        elecomItem.Text = Trim(engine.ElecomStatus, 80);
        appItem.Text = "In front: " + (engine.CurrentApp ?? "unknown");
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

    /// <summary>The picture near the clock: the plain icon, or the one with Keep Awake's mark when it is on.</summary>
    private void RefreshIcon()
    {
        var awake = Perch.Pointer.PointerFeature.KeepAwakeOn;
        var style = AppearanceSettings.AwakeStyle;
        if (awake == lastAwake && style == lastStyle && icon.Icon != null) return;
        lastAwake = awake; lastStyle = style;
        var old = icon.Icon;
        icon.Icon = MakeIcon(awake ? style : TrayAwakeStyle.None);
        old?.Dispose();
    }

    [DllImport("user32.dll")] private static extern bool DestroyIcon(IntPtr handle);

    private static readonly GDI.Color Teal = GDI.Color.FromArgb(0x1E, 0x88, 0xA8);
    private static readonly GDI.Color Amber = GDI.Color.FromArgb(0xEE, 0x8C, 0x24);

    private static GDI.Drawing2D.GraphicsPath Rounded(float x, float y, float w, float h, float r)
    {
        var path = new GDI.Drawing2D.GraphicsPath();
        path.AddArc(x, y, 2 * r, 2 * r, 180, 90); path.AddArc(x + w - 2 * r, y, 2 * r, 2 * r, 270, 90);
        path.AddArc(x + w - 2 * r, y + h - 2 * r, 2 * r, 2 * r, 0, 90); path.AddArc(x, y + h - 2 * r, 2 * r, 2 * r, 90, 90);
        path.CloseFigure();
        return path;
    }

    /// <summary>The Perch square with its white P, drawn into a box of the given size.</summary>
    private static void DrawPerch(GDI.Graphics g, GDI.RectangleF box, GDI.Color fill)
    {
        var k = box.Width / 32f;
        using var path = Rounded(box.X + k, box.Y + k, box.Width - 2 * k, box.Height - 2 * k, 5 * k);
        using var brush = new GDI.SolidBrush(fill);
        g.FillPath(brush, path);
        using var font = new GDI.Font("Segoe UI", 17 * k, GDI.FontStyle.Bold, GDI.GraphicsUnit.Pixel);
        using var white = new GDI.SolidBrush(GDI.Color.White);
        var size = g.MeasureString("P", font);
        g.DrawString("P", font, white, box.X + (box.Width - size.Width) / 2 + 0.5f * k, box.Y + (box.Height - size.Height) / 2 + k);
    }

    /// <summary>A small coffee cup (body, rim and handle) fitted into the box.</summary>
    private static void DrawCup(GDI.Graphics g, GDI.RectangleF box, GDI.Color ink)
    {
        var bodyW = box.Width * 0.76f;
        var left = box.X; var right = box.X + bodyW; var top = box.Y; var bottom = box.Bottom;
        using var brush = new GDI.SolidBrush(ink);
        var pts = new[]
        {
            new GDI.PointF(left, top), new GDI.PointF(right, top), new GDI.PointF(right - bodyW * 0.12f, bottom - box.Height * 0.12f),
            new GDI.PointF(right - bodyW * 0.3f, bottom), new GDI.PointF(left + bodyW * 0.3f, bottom), new GDI.PointF(left + bodyW * 0.12f, bottom - box.Height * 0.12f),
        };
        g.FillPolygon(brush, pts);
        using var pen = new GDI.Pen(ink, Math.Max(box.Height * 0.17f, 1.5f));
        g.DrawArc(pen, right - bodyW * 0.18f, top + box.Height * 0.14f, box.Width * 0.3f, box.Height * 0.52f, -90, 180);
    }

    /// <summary>The icon drawn in code: a rounded teal square with a white P, or the same with Keep Awake's mark.</summary>
    private static GDI.Icon MakeIcon(TrayAwakeStyle awake)
    {
        using var bmp = new GDI.Bitmap(32, 32);
        using (var g = GDI.Graphics.FromImage(bmp))
        {
            g.SmoothingMode = GDI.Drawing2D.SmoothingMode.AntiAlias;
            g.TextRenderingHint = GDI.Text.TextRenderingHint.AntiAliasGridFit;
            switch (awake)
            {
                case TrayAwakeStyle.OnCup:
                    DrawPerch(g, new GDI.RectangleF(8, 0, 17, 17), Teal);
                    DrawCup(g, new GDI.RectangleF(3, 15, 23, 15), Amber);
                    break;
                case TrayAwakeStyle.CupBadge:
                    DrawPerch(g, new GDI.RectangleF(0, 0, 32, 32), Teal);
                    using (var ring = new GDI.SolidBrush(GDI.Color.FromArgb(0x20, 0x20, 0x20))) g.FillEllipse(ring, 12, 12, 20, 20);
                    using (var disc = new GDI.SolidBrush(Amber)) g.FillEllipse(disc, 13.5f, 13.5f, 17, 17);
                    DrawCup(g, new GDI.RectangleF(16.2f, 17.5f, 11.5f, 9.5f), GDI.Color.White);
                    break;
                case TrayAwakeStyle.Solid:
                    DrawPerch(g, new GDI.RectangleF(0, 0, 32, 32), Amber);
                    break;
                default:
                    DrawPerch(g, new GDI.RectangleF(0, 0, 32, 32), Teal);
                    break;
            }
        }
        var h = bmp.GetHicon();
        try { using var temp = GDI.Icon.FromHandle(h); return (GDI.Icon)temp.Clone(); }
        finally { DestroyIcon(h); }
    }

    public void Dispose()
    {
        awakeWatch.Stop(); awakeWatch.Dispose();
        icon.Visible = false;
        icon.Dispose();
    }
}
