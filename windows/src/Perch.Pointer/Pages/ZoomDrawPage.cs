using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.ZoomTools;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Zoom and Draw: a still zoom of the display the pointer is on, drawing on it, and a full-screen break timer, each started by a shortcut, the tray menu, a
/// button or automation. The settings are shared with the Mac (<c>global/zoomTools</c>). Nothing is showing when Perch starts, and nothing listens to the
/// keyboard until a mode is on screen.
/// </summary>
internal sealed class ZoomDrawPage : PresentingPageBase
{
    private ZoomToolsSettings local = new();
    private PenPreview? preview;
    private StackPanel? problemHost;
    private DispatcherTimer? problemTimer;
    private string? lastMessage;

    protected override FrameworkElement? CreateDock()
    {
        preview = new PenPreview();
        preview.Configure(PointerConfig.ZoomTools(Host.Config));
        return preview;
    }
    protected override string DockCaption => "Draw pen";

    public override string Id => "pointer.shared.zoomdraw";
    public override string Title => "Zoom and Draw";
    public override SymbolRegular Icon => SymbolRegular.ZoomIn24;
    public override int Order => 39;
    protected override string Detail => "Freeze the screen, zoom in, draw on it, or put up a break timer, from a shortcut. Nothing is on when Perch starts.";

    private static ZoomToolsService? Service => PointerFeature.Current?.ZoomTools;

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        if (s == null) { stop = () => { }; return; }
        s.Changed += changed;
        stop = () => s.Changed -= changed;
    }

    public override void Closed()
    {
        problemTimer?.Stop(); problemTimer = null;
        base.Closed();
    }

    private void Z(Action<ZoomToolsSettings> change, bool rebuild = false)
    {
        change(local);
        preview?.Configure(local);
        Edit(c => PointerConfig.UpdateZoomTools(c, change));
        if (rebuild) Rebuild();
    }

    private UIElement Shortcut(string title, string description, int? code, IReadOnlyList<string> mods, Action<ZoomToolsSettings, int?, List<string>> store) =>
        Ui.Row(title, description, new ShortcutRecorder(code, mods, (c, m) =>
        {
            Z(x => store(x, c, m.ToList()));
            CommitNow();
            ShowProblemSoon();
        }));

    protected override IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.ZoomTools(Host.Config);
        var s = local;
        var service = Service;

        var tryRows = new List<UIElement>();
        if (lastMessage != null) tryRows.Add(Ui.Notice(lastMessage, StatusTone.Warning));
        var buttons = new StackPanel { Orientation = Orientation.Horizontal };
        buttons.Children.Add(Ui.ButtonFor("Try zoom", () => Run(PointerFeature.ShowZoom()), SymbolRegular.ZoomIn24, accent: true));
        buttons.Children.Add(Ui.ButtonFor("Try draw", () => Run(PointerFeature.ShowDraw()), SymbolRegular.Pen24));
        buttons.Children.Add(Ui.ButtonFor("Live draw", () => Run(PointerFeature.ToggleLiveDraw()), SymbolRegular.Pen24));
        buttons.Children.Add(Ui.ButtonFor(service?.BreakRunning == true ? "End the break" : "Start a break", () => Run(PointerFeature.StartBreak(null, toggle: true)), SymbolRegular.Timer24));
        tryRows.Add(Ui.Row("Try it", "Zoom and Draw take a still picture of the display the pointer is on, so use a shortcut, the tray menu or a button for the real thing. Esc leaves.", buttons));
        yield return Ui.Section("Zoom and Draw", "It can also be started from the tray menu, from any button (in the Tools actions) and from automation: perch zoom show, perch draw show, perch break start --minutes 5.", tryRows.ToArray());

        problemHost = new StackPanel();
        yield return Ui.Section("Shortcuts", "Click a box, then press the keys. Use Ctrl, Alt, Shift or the Windows key with another key. Press a shortcut again to leave its mode.",
            Shortcut("Zoom", "A still picture of the display the pointer is on, zoomed in.", s.ZoomKeyCode, s.ZoomModifiers, (x, c, m) => { x.ZoomKeyCode = c; x.ZoomModifiers = m; }).Anchor("zoom.shortcuts"),
            Shortcut("Draw", "Draw on the picture, or on the screen at normal size when there is no zoom.", s.DrawKeyCode, s.DrawModifiers, (x, c, m) => { x.DrawKeyCode = c; x.DrawModifiers = m; }),
            Shortcut("Break timer", "A full-screen countdown. Press it again to end the break.", s.BreakKeyCode, s.BreakModifiers, (x, c, m) => { x.BreakKeyCode = c; x.BreakModifiers = m; }),
            Shortcut("Live draw", "Draw over the running apps. Press it again to end.", s.LiveKeyCode, s.LiveModifiers, (x, c, m) => { x.LiveKeyCode = c; x.LiveModifiers = m; }).Anchor("draw.live"),
            Shortcut("Live draw: click through", "Switch between drawing and using the apps underneath. The ink stays.", s.LiveThroughKeyCode, s.LiveThroughModifiers, (x, c, m) => { x.LiveThroughKeyCode = c; x.LiveThroughModifiers = m; }),
            Shortcut("Cover boxes", "Show or hide the boxes on your displays.", s.CoverKeyCode, s.CoverModifiers, (x, c, m) => { x.CoverKeyCode = c; x.CoverModifiers = m; }),
            Shortcut("Privacy curtain", "Cover the whole display the pointer is on.", s.CurtainKeyCode, s.CurtainModifiers, (x, c, m) => { x.CurtainKeyCode = c; x.CurtainModifiers = m; }),
            problemHost);
        RefreshProblem();

        var coverButtons = new StackPanel { Orientation = Orientation.Horizontal };
        coverButtons.Children.Add(Ui.ButtonFor("Edit cover boxes", () => Run(PointerFeature.ToggleCoverEdit()), SymbolRegular.EyeOff24));
        coverButtons.Children.Add(Ui.ButtonFor("Show or hide", () => Run(PointerFeature.ToggleCovers()), SymbolRegular.EyeOff24));
        coverButtons.Children.Add(Ui.ButtonFor("Curtain", () => Run(PointerFeature.ToggleCurtain()), SymbolRegular.EyeOff24));
        var curtainText = new System.Windows.Controls.TextBox { Text = s.CurtainText, Width = 280, MaxLength = 200 };
        curtainText.LostFocus += (_, _) => { if (curtainText.Text != local.CurtainText) { Z(x => x.CurtainText = curtainText.Text); CommitNow(); } };
        yield return Ui.Section("Screen share covers", "Solid boxes and a full-screen curtain. Viewers of a whole-display share see them, and so do you. A share of one window or tab does not include them.",
            Ui.Row("Cover boxes", "Drawn on the display the pointer is on and kept on this computer.", coverButtons).Anchor("cover.boxes"),
            Ui.Row("Curtain text", "Esc, a double click or the shortcut takes the curtain down.", curtainText));

        yield return Ui.Section("Zoom", null,
            PageRows.Slider("Start at", "How far the zoom goes in to begin with. The wheel or Up and Down change it by a quarter at a time, from 1x to 8x.", 1.25, 8, Math.Clamp(s.ZoomStartLevel, 1.25, 8),
                v => Z(x => x.ZoomStartLevel = Math.Round(v * 4) / 4), v => $"{v:0.##}x", 0.25).Anchor("zoom.start"),
            Ui.ToggleRow("Ease in and out", "The zoom glides between levels instead of jumping.", s.ZoomAnimates, v => Z(x => x.ZoomAnimates = v)));

        yield return Ui.Section("Pen and text", null,
            EffectsPage.ColourRow("Pen colour", "A hex colour such as #FF0000. Keys R G B O Y P change it while drawing.", s.PenColor, hex => Z(x => x.PenColor.TrySetHex(hex))).Anchor("draw.colour"),
            PageRows.Slider("Pen width", "In pixels on the screen. [ and ] change it while drawing.", 1, 40, Math.Clamp(s.PenWidth, 1, 40), v => Z(x => x.PenWidth = Math.Round(v)), v => $"{v:0} px", 1).Anchor("draw.width"),
            PageRows.Slider("Highlighter strength", "How solid a highlighter stroke is (Shift with a colour key). Lower lets more of the picture show through.", 10, 80, Math.Round(Math.Clamp(s.HighlighterOpacity, 0.1, 0.8) * 100),
                v => Z(x => x.HighlighterOpacity = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5),
            PageRows.Slider("Text size", "In pixels on the screen. The wheel changes it while you type.", 12, 200, Math.Clamp(s.TextSize, 12, 200), v => Z(x => x.TextSize = Math.Round(v / 2) * 2), v => $"{v:0} px", 2));

        yield return Ui.Section("Live draw", "Unlike Draw, the apps keep running underneath. L switches laser ink and N numbered step stamps while you draw.",
            Ui.ToggleRow("Start with laser ink", "Ink that fades away by itself.", s.LiveLaser, v => Z(x => x.LiveLaser = v)),
            PageRows.Slider("Laser ink lasts", "How long a laser stroke stays before it has faded.", LiveInk.MinLaserSeconds, LiveInk.MaxLaserSeconds, Math.Clamp(s.LaserSeconds, LiveInk.MinLaserSeconds, LiveInk.MaxLaserSeconds),
                v => Z(x => x.LaserSeconds = Math.Round(v * 2) / 2), v => $"{v:0.#} s", 0.5));

        var sounds = ZoomToolsSettings.BreakSounds;
        var soundAlias = ZoomToolsSettings.WindowsSoundAlias(s.BreakSoundName);
        var soundIndex = Math.Max(0, sounds.ToList().FindIndex(x => x.Alias == soundAlias));
        var soundRows = new List<UIElement>
        {
            Ui.ToggleRow("Play a sound when the break is over", null, s.BreakSound, v => Z(x => x.BreakSound = v, rebuild: true)),
        };
        if (s.BreakSound)
        {
            var combo = Ui.ComboRow("Sound", "A Windows system sound. The Mac keeps its own sound name in the same setting.", sounds, soundIndex, x => x.Title, x => Z(v => v.BreakSoundName = x.Alias), 220);
            soundRows.Add(combo);
            soundRows.Add(Ui.Row("Listen", null, Ui.ButtonFor("Play it", () => BreakWindow.PlayPreview(local.BreakSoundName))));
        }
        yield return Ui.Section("Break timer", null,
            new UIElement[]
            {
                PageRows.Slider("Minutes", "How long a break starts with. Up and Down add or take off a minute while it runs.", 1, 180, Math.Clamp(s.BreakMinutes, 1, 180), v => Z(x => x.BreakMinutes = (int)Math.Round(v)), v => $"{v:0} min", 1).Anchor("break.length"),
                EffectsPage.ColourRow("Background", "A hex colour such as #000000. The digits are white or black, whichever reads better.", s.BreakBackground, hex => Z(x => x.BreakBackground.TrySetHex(hex))),
                Ui.ToggleRow("Count up after it ends", "After \"Break over\", show how long the break has run over.", s.BreakShowElapsed, v => Z(x => x.BreakShowElapsed = v)),
            }.Concat(soundRows).ToArray());

        yield return Ui.Section("Keys while it is on", null,
            Ui.Text("Zoom: move the mouse to pan. The wheel, Up and Down zoom. A left click starts drawing. Ctrl+C copies the picture, Ctrl+S saves a PNG, Esc or a right click leaves.", 13),
            Ui.Text("Draw: drag to draw. Shift is a straight line, Ctrl a rectangle, Tab an ellipse, Shift+Ctrl an arrow. R G B O Y P pick a colour; Shift with one is a highlighter. [ and ] or Alt+wheel change the width. E erases everything, Ctrl+Z undoes. W is a whiteboard, K a blackboard (again to go back). T is text: click, type, then Esc or Enter; the wheel changes the size. Space puts the pointer in the middle. Esc or a right click leaves drawing (back to the zoom if it started there). Ctrl+C copies and Ctrl+S saves.", 13),
            Ui.Text("Live draw: drag to draw (Shift, Ctrl, Tab and Shift+Ctrl make shapes as in Draw). R G B O Y P pick a colour, [ and ] the width, E erases, Ctrl+Z undoes. L is laser ink, N numbered steps. Space clicks through; use the click-through shortcut or the tray to come back. Esc or a right click ends it.", 13),
            Ui.Text("Break timer: Up and Down (or + and -) add or take off a minute. Esc ends it. At zero it says Break over.", 13));
    }

    private void Run((bool Ok, string Message) result)
    {
        lastMessage = result.Ok ? null : result.Message;
        if (!result.Ok) Rebuild();
    }

    private void RefreshProblem()
    {
        if (problemHost == null) return;
        problemHost.Children.Clear();
        var service = Service;
        foreach (var (what, problem) in new[] { ("Zoom", service?.ZoomShortcutProblem), ("Draw", service?.DrawShortcutProblem), ("Break timer", service?.BreakShortcutProblem), ("Live draw", service?.LiveShortcutProblem), ("Click through", service?.ThroughShortcutProblem), ("Cover boxes", service?.CoverShortcutProblem), ("Privacy curtain", service?.CurtainShortcutProblem) })
            if (problem != null) problemHost.Children.Add(Ui.Notice(what + ": " + problem, StatusTone.Warning));
    }

    private void ShowProblemSoon()
    {
        problemTimer?.Stop();
        problemTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        problemTimer.Tick += (_, _) => { problemTimer?.Stop(); RefreshProblem(); };
        problemTimer.Start();
    }
}
