using Perch.Platform;
using Perch.Windows.Engine;
using WF = System.Windows.Forms;
using GDI = System.Drawing;

namespace Perch.Windows.Tray;

/// <summary>The icon near the clock. Perch lives here; double-click opens the window. (A classic Windows Forms NotifyIcon: it is the one piece of WinForms left.)</summary>
internal sealed class TrayIcon : IDisposable
{
    private readonly PerchEngine engine;
    private readonly WF.NotifyIcon icon;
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

    public TrayIcon(PerchEngine engine, Action<string?> show, Action quit)
    {
        this.engine = engine;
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
        menu.Items.Add(new WF.ToolStripSeparator());
        menu.Items.Add("Reset ELECOM driver", null, (_, _) => engine.ResetElecom());
        menu.Items.Add("Open logs folder", null, (_, _) => Open(Paths.LogDir));
        menu.Items.Add("Open config folder", null, (_, _) => Open(Paths.DataDir));
        menu.Items.Add(new WF.ToolStripSeparator());
        menu.Items.Add("Quit Perch", null, (_, _) => quit());
        menu.Opening += (_, _) => Refresh();

        icon = new WF.NotifyIcon { Icon = MakeIcon(), Text = "Perch", ContextMenuStrip = menu, Visible = true };
        icon.DoubleClick += (_, _) => show(null);
        icon.MouseClick += (_, e) => { if (e.Button == WF.MouseButtons.Left) show(null); };
        engine.StatusChanged += () => engine.RunOnUi(Refresh);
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
        RefreshKeepAwake();
        icon.Text = Trim(engine.IsPaused ? "Perch (paused)" : "Perch: " + engine.ElecomStatus, 60);
    }

    /// <summary>Keep Awake's submenu: off, or on with how long is left, and the times it can be turned on for.</summary>
    private void RefreshKeepAwake()
    {
        var on = Perch.Pointer.PointerFeature.KeepAwakeOn;
        var end = Perch.Pointer.PointerFeature.KeepAwakeEndsAt;
        keepAwakeItem.Checked = on;
        keepAwakeItem.Text = on ? (end is { } e ? "Keep Awake (" + Perch.Pointer.Core.KeepAwakeSettings.Countdown((int)Math.Ceiling((e - DateTime.Now).TotalSeconds)) + " left)" : "Keep Awake (until turned off)") : "Keep Awake";
        keepAwakeItem.DropDownItems.Clear();
        if (on) keepAwakeItem.DropDownItems.Add("Turn off", null, (_, _) => Perch.Pointer.PointerFeature.ToggleKeepAwake());
        keepAwakeItem.DropDownItems.Add("Until I turn it off", null, (_, _) => Perch.Pointer.PointerFeature.KeepAwakeFor(null));
        foreach (var minutes in Perch.Pointer.Core.KeepAwakeSettings.DurationChoices)
        {
            var m = minutes;
            keepAwakeItem.DropDownItems.Add(Perch.Pointer.Core.KeepAwakeSettings.Title(m), null, (_, _) => Perch.Pointer.PointerFeature.KeepAwakeFor(m));
        }
    }

    private static void Open(string path)
    {
        try { Directory.CreateDirectory(path); System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", "\"" + path + "\"") { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) { Log.Error("Could not open " + path, e); }
    }

    /// <summary>A simple icon drawn in code: a rounded teal square with a white P.</summary>
    private static GDI.Icon MakeIcon()
    {
        using var bmp = new GDI.Bitmap(32, 32);
        using (var g = GDI.Graphics.FromImage(bmp))
        {
            g.SmoothingMode = GDI.Drawing2D.SmoothingMode.AntiAlias;
            g.TextRenderingHint = GDI.Text.TextRenderingHint.AntiAliasGridFit;
            using var path = new GDI.Drawing2D.GraphicsPath();
            path.AddArc(1, 1, 10, 10, 180, 90); path.AddArc(21, 1, 10, 10, 270, 90);
            path.AddArc(21, 21, 10, 10, 0, 90); path.AddArc(1, 21, 10, 10, 90, 90);
            path.CloseFigure();
            using var fill = new GDI.SolidBrush(GDI.Color.FromArgb(0x1E, 0x88, 0xA8));
            g.FillPath(fill, path);
            using var font = new GDI.Font("Segoe UI", 17, GDI.FontStyle.Bold, GDI.GraphicsUnit.Pixel);
            using var white = new GDI.SolidBrush(GDI.Color.White);
            var size = g.MeasureString("P", font);
            g.DrawString("P", font, white, (32 - size.Width) / 2 + 0.5f, (32 - size.Height) / 2 + 1);
        }
        var h = bmp.GetHicon();
        using var temp = GDI.Icon.FromHandle(h);
        return (GDI.Icon)temp.Clone();
    }

    public void Dispose()
    {
        icon.Visible = false;
        icon.Dispose();
    }
}
