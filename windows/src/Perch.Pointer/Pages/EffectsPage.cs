using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Pointer.Pages;

/// <summary>
/// The effects (the Mac's Effects tab), for one mouse or, as a page of its own, for every mouse: which effects take turns, how the
/// pointer behaves while a button is held, how a held button starts one, and a settings page for each effect (Spotlight, Magnifier,
/// Cursor ring) with a way back. The shared page edits the settings every mouse starts from. The cursor ring is one setting for the
/// whole PC, so the same ring page appears everywhere.
/// </summary>
internal sealed class EffectsPage : PointerPageBase, IAnchorAware
{
    private enum Sub { Spotlight, Magnifier, Ring }

    private readonly bool shared;
    // Made afresh on every build: the shell reuses a page object, and a WPF element can only have one parent.
    private StackPanel container = new();
    private Sub? shown;
    private string zoomSignature = "";
    private Action? unsubscribe;
    private DispatcherTimer? problemTimer;
    private StackPanel? problemHost;
    private PreviewDockHost? dockHost;
    private RingPreview? ringPreview;
    private RingSettings ringLocal = new();

    public EffectsPage(bool shared = false) { this.shared = shared; }

    public override string Id => shared ? "pointer.shared.effects" : "pointer.effects";
    public override string Title => "Effects";
    public override SymbolRegular Icon => SymbolRegular.Sparkle24;
    public override int Order => shared ? 30 : 20;
    protected override bool IsShared => shared;

    protected override IEnumerable<UIElement> Body()
    {
        container = new StackPanel();
        dockHost = DockHost = new PreviewDockHost();
        Show(null);
        // A zoom changed with the wheel while this page is open shows here as it happens.
        unsubscribe?.Invoke();
        Action changed = OnConfigChanged;
        Host.ConfigChanged += changed;
        unsubscribe = () => Host.ConfigChanged -= changed;
        yield return container;
    }

    /// <summary>Show the overview, or one effect's settings. Pending edits are saved first, so the page is built from what was just changed.</summary>
    private void Show(Sub? sub)
    {
        CommitNow();
        shown = sub;
        zoomSignature = ZoomSignature();
        container.Children.Clear();
        IEnumerable<UIElement> content;
        try { content = (sub == null ? Overview() : Detail(sub.Value)).ToList(); }
        catch (Exception e) { Log.Error("The effects page failed to build", e); content = new[] { Ui.Notice("This part could not be shown: " + e.Message, StatusTone.Bad) }; }
        foreach (var e in content) container.Children.Add(e);
        // The cursor ring's part has a preview under it, drawn by the real ring code; the other parts have none.
        if (sub == Sub.Ring)
        {
            ringLocal = PointerConfig.Ring(Host.Config).Clone();
            ringPreview = new RingPreview();
            ringPreview.Configure(ringLocal);
            dockHost?.Set(ringPreview, "Cursor ring", 150);
        }
        else { ringPreview = null; dockHost?.Set(null); }
    }

    /// <summary>Search chose a setting on this page: open the part that holds it (the ring's settings, the magnifier's, or the list).</summary>
    public void Prepare(string anchor)
    {
        if (anchor.StartsWith("ring.", StringComparison.Ordinal)) Show(Sub.Ring);
        else if (anchor.StartsWith("magnifier.", StringComparison.Ordinal)) Show(Sub.Magnifier);
        else Show(null);
    }

    /// <summary>What this page is showing, as the config holds it now: the zoom (which the wheel changes while the page is open) and the ring and effect settings (which a sync from another machine can change).</summary>
    private string ZoomSignature() => $"{PointerConfig.Effects(Host.Config, Scope).Magnification:0.00}|{PointerConfig.Ring(Host.Config).MagnifierScale:0.00}|{Perch.Core.Config.ConfigJson.Serialize(PointerConfig.Ring(Host.Config))}|{Perch.Core.Config.ConfigJson.Serialize(PointerConfig.Effects(Host.Config, Scope))}";

    private void OnConfigChanged()
    {
        // Only a change from somewhere else counts: not an edit still waiting to be saved, nor one this page has just saved.
        Host.RunOnUi(() =>
        {
            if (HasPendingEdits) return;
            if (Environment.TickCount64 - LastCommitTick < 700) { zoomSignature = ZoomSignature(); return; }      // our own edit: the page already shows it
            if (ZoomSignature() != zoomSignature) Show(shown);
        });
    }

    public override void Closed()
    {
        problemTimer?.Stop(); problemTimer = null;
        unsubscribe?.Invoke(); unsubscribe = null;
        base.Closed();
    }

    private EffectSettings Fx() => PointerConfig.Effects(Host.Config, Scope);
    private void Fx(Action<EffectSettings> change) => Edit(c => PointerConfig.UpdateEffects(c, Scope, change));
    private void Gate(Action<GateConfig> change) => Edit(c => PointerConfig.UpdateGate(c, Scope, change));
    private void Ring(Action<RingSettings> change)
    {
        Edit(c => PointerConfig.UpdateRing(c, change));
        // The preview follows at once; the change is saved a moment later.
        change(ringLocal);
        ringPreview?.Configure(ringLocal);
    }

    // ---- the overview

    private IEnumerable<UIElement> Overview()
    {
        var fx = Fx();
        var gate = PointerConfig.Gate(Host.Config, Scope);
        var ringAlwaysOn = PointerConfig.Ring(Host.Config).AlwaysOn;

        yield return OwnSettingsBanner();

        var modes = new[] { PointerMode.HighlightFirst, PointerMode.CursorFirst };
        yield return Ui.Section("Highlighter in hold mode", "Toggle mode always follows the pointer, since nothing is being held.",
            Ui.ComboRow("While the button is held", null, modes, Array.IndexOf(modes, fx.PointerMode),
                m => m == PointerMode.HighlightFirst ? "Freeze the pointer, the effect moves" : "The pointer moves, the effect follows",
                m => Fx(e => e.PointerMode = m), 330));

        // Which effects take turns. At least one always stays on; the switches show what the file now says.
        var selected = fx.Selected.ToList();
        var switches = new Dictionary<EffectKind, ToggleSwitch>();
        var syncing = false;
        void Changed(EffectKind kind, bool on)
        {
            if (syncing) return;
            selected = EffectSelection.Toggle(selected, kind, on);
            var result = selected.ToList();
            Fx(e => e.Selected = result.ToList());
            syncing = true;
            foreach (var (k, sw) in switches) sw.IsChecked = selected.Contains(k);
            syncing = false;
        }
        UIElement EffectRow(EffectKind kind, string title, string detail, Sub page)
        {
            var sw = new ToggleSwitch { IsChecked = selected.Contains(kind), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(12, 0, 0, 0) };
            if (kind == EffectKind.Ring && ringAlwaysOn) { sw.IsEnabled = false; detail = "On all the time, so it is not one of the effects that take turns."; }
            sw.Checked += (_, _) => Changed(kind, true);
            sw.Unchecked += (_, _) => Changed(kind, false);
            switches[kind] = sw;
            var preview = Ui.ButtonFor("Preview", () => Preview(kind));
            preview.Margin = new Thickness(0, 0, 8, 0);
            var settings = Ui.ButtonFor("Settings", () => Show(page), SymbolRegular.ChevronRight24);
            return Ui.Row(title, detail, Ui.Horizontal(preview, settings, sw));
        }
        yield return Ui.Section("Effects", "A double click or double press cycles through the ticked effects, in this order. Preview shows one for three seconds, following your pointer.",
            EffectRow(EffectKind.Vignette, "Spotlight", "Dims the screen around the pointer.", Sub.Spotlight).Anchor("effects.spotlight"),
            EffectRow(EffectKind.Magnifier, "Magnifier", "A lens that magnifies the screen around the pointer.", Sub.Magnifier).Anchor("effects.magnifier"),
            EffectRow(EffectKind.Ring, "Cursor ring", "A ring around the pointer, with its own magnifier.", Sub.Ring));

        yield return Ui.Section("Behaviour", null,
            PageRows.Slider("Fade in and out", null, 0.05, 1.5, fx.FadeDuration, v => Fx(e => e.FadeDuration = Math.Round(v / 0.05) * 0.05), v => $"{v:0.00} s", 0.05),
            Ui.ToggleRow("Keep the effect after releasing the button (hold mode)", "A click, a key (Return, Space, Esc, Backspace, arrows) or moving the pointer takes it away.", fx.Freeze, on => Fx(e => e.Freeze = on)),
            Ui.ToggleRow("Centre the pointer when an effect starts", null, fx.CenterOnStart, on => Fx(e => e.CenterOnStart = on)),
            Ui.ToggleRow("Confine the effect to the screen it started on", null, fx.Boxing, on => Fx(e => e.Boxing = on)));

        yield return Ui.Section("Timing and sensitivity", "How a held button starts an effect. The counts are raw steps from the mouse, so they depend on the mouse.",
            PageRows.Slider("Movement before a held button starts the effect", "Logi uses 20.", 5, 100, gate.StartDistance, v => Gate(g => g.StartDistance = Math.Round(v)), v => $"{v:0} counts", 1),
            PageRows.Slider("Hold time before it starts on its own", null, 0.2, 1.5, gate.HoldThreshold, v => Gate(g => g.HoldThreshold = Math.Round(v / 0.05) * 0.05), v => $"{v:0.00} s", 0.05),
            PageRows.Slider("Double press window (hold mode)", null, 0.3, 2, gate.DoublePressWindow, v => Gate(g => g.DoublePressWindow = Math.Round(v / 0.05) * 0.05), v => $"{v:0.00} s", 0.05),
            PageRows.Slider("Double click window (toggle mode)", "Turning an effect off waits this long to see if a second click is coming.", 0.2, 1, gate.ToggleClickWindow,
                v => Gate(g => g.ToggleClickWindow = Math.Round(v / 0.05) * 0.05), v => $"{v:0.00} s", 0.05));
    }

    private void Preview(EffectKind kind)
    {
        CommitNow();
        PointerFeature.Current?.Preview(Scope, kind);
    }

    // ---- one effect's settings

    private IEnumerable<UIElement> Detail(Sub sub)
    {
        var effect = sub switch { Sub.Spotlight => EffectKind.Vignette, Sub.Magnifier => EffectKind.Magnifier, _ => EffectKind.Ring };
        var title = sub switch { Sub.Spotlight => "Spotlight", Sub.Magnifier => "Magnifier", _ => "Cursor ring" };
        yield return Ui.BackLink("Effects", () => Show(null));
        var preview = Ui.ButtonFor("Preview", () => Preview(effect));
        yield return Ui.Section(null, sub == Sub.Ring ? "The cursor ring is the same on every device." : null,
            Ui.Row(title, "Shows it on the screen for three seconds, following your pointer.", preview));
        switch (sub)
        {
            case Sub.Spotlight: foreach (var e in SpotlightSettings()) yield return e; break;
            case Sub.Magnifier: foreach (var e in MagnifierSettings()) yield return e; break;
            default: foreach (var e in RingSettingsSections()) yield return e; break;
        }
    }

    private IEnumerable<UIElement> SpotlightSettings()
    {
        var fx = Fx();
        yield return Ui.Section("Spotlight", null,
            PageRows.Slider("Size", "Hole diameter, as a share of the screen height.", 10, 100, fx.VignetteDiameterPercent, v => Fx(e => e.VignetteDiameterPercent = Math.Round(v)), v => $"{v:0}%", 1),
            PageRows.Slider("Dimming", null, 10, 100, Math.Round(fx.VignetteColor.A * 100), v => Fx(e => e.VignetteColor.A = Math.Round(v) / 100), v => $"{v:0}%", 1),
            ColourRow("Colour", "A hex colour such as #000000.", fx.VignetteColor, hex => Fx(e => e.VignetteColor.TrySetHex(hex))),
            Ui.ToggleRow("Dim only the screen the pointer is on", null, fx.OnlyCurrentScreen, on => Fx(e => e.OnlyCurrentScreen = on)));
    }

    private static readonly ScrollZoomMode[] ScrollModes = { ScrollZoomMode.Off, ScrollZoomMode.WithShift, ScrollZoomMode.WhileOpen };
    private static string ScrollModeName(ScrollZoomMode m) => m switch
    {
        ScrollZoomMode.Off => "Never",
        ScrollZoomMode.WithShift => "Only while Shift is held",
        _ => "Whenever the lens is open",
    };

    private IEnumerable<UIElement> MagnifierSettings()
    {
        var fx = Fx();
        var liveRates = PageRows.Slider("Frame rate", "Higher is smoother and uses more power. The lens follows the pointer on every frame at any rate.",
            10, 60, fx.LiveFrameRate, v => Fx(e => e.LiveFrameRate = Math.Round(v / 5) * 5), v => $"{v:0} fps", 5);
        var liveHost = new StackPanel();
        void ShowLive(bool live)
        {
            liveHost.Children.Clear();
            if (live)
            {
                liveHost.Children.Add(liveRates);
                liveHost.Children.Add(Ui.ToggleRow("Show the pointer inside the lens", "The pointer is drawn into the magnified picture, so it grows with it.", Fx().LensShowsCursor, on => Fx(e => e.LensShowsCursor = on)));
            }
            else liveHost.Children.Add(Ui.Caption("Off gives a single frozen snapshot, taken when the lens appears.").WithMargin(0, 6, 0, 0));
        }
        ShowLive(fx.MagnifierLive);
        var shapes = new[] { LensShape.Circle, LensShape.RoundedSquare, LensShape.Squircle, LensShape.Rhombus };
        yield return Ui.Section("Magnifier", "A screen share of the whole display shows the lens.",
            Ui.ComboRow("Lens shape", null, shapes, Array.IndexOf(shapes, fx.MagnifierShape), s => s switch { LensShape.Circle => "Circle", LensShape.RoundedSquare => "Rounded square", LensShape.Squircle => "Squircle", _ => "Diamond" }, s => Fx(e => e.MagnifierShape = s), 200),
            Ui.ComboRow("Scroll wheel or two-finger scroll changes the zoom", "While the lens is showing. With Shift held, an ordinary scroll still scrolls the page.", ScrollModes, Array.IndexOf(ScrollModes, fx.MagnifierScrollMode), ScrollModeName,
                m => Fx(e => { e.MagnifierScrollMode = m; e.MagnifierScrollZoom = m == ScrollZoomMode.WhileOpen; }), 230),
            PageRows.Slider("Size", "Lens diameter, as a share of the screen height.", 10, 100, fx.MagnifierDiameterPercent, v => Fx(e => e.MagnifierDiameterPercent = Math.Round(v)), v => $"{v:0}%", 1).Anchor("magnifier.size"),
            PageRows.Slider("Magnification", null, 1.25, 8, fx.Magnification, v => Fx(e => e.Magnification = Math.Round(v / 0.25) * 0.25), v => $"{v:0.00}x", 0.25).Anchor("magnifier.magnification"),
            ColourRow("Rim colour", "A hex colour such as #FFFFFF. A black band always sits outside it.", fx.MagnifierColor, hex => Fx(e => e.MagnifierColor.TrySetHex(hex))),
            Ui.ToggleRow("Show the picture as sharp pixels", "For the frozen snapshot, and for a live lens only where Windows cannot make one itself.", fx.MagnifierCrisp, on => Fx(e => e.MagnifierCrisp = on)),
            Ui.ToggleRow("Live: update as the screen changes", null, fx.MagnifierLive, on => { Fx(e => e.MagnifierLive = on); ShowLive(on); }).Anchor("magnifier.live"),
            liveHost);
    }

    // ---- the cursor ring

    private static readonly RingShape[] Shapes = { RingShape.Square, RingShape.Squircle, RingShape.Rhombus, RingShape.Circle };
    private static readonly ClickBehavior[] Clicks = { ClickBehavior.Shrink, ClickBehavior.Grow, ClickBehavior.None };
    private static readonly HideBehavior[] Hides = { HideBehavior.Never, HideBehavior.WhenResting, HideBehavior.WhenMoving };
    private static readonly AttentionBehavior[] Attentions = { AttentionBehavior.Never, AttentionBehavior.Sometimes, AttentionBehavior.Often };

    /// <summary>A row of named values that set one slider's number in one go (Tiny, Small, Large and so on).</summary>
    private UIElement Presets(string title, (string Name, double Value)[] presets, double current, Action<RingSettings, double> apply)
    {
        var wrap = new WrapPanel();
        foreach (var (name, value) in presets)
        {
            var v = value;
            var b = Ui.ButtonFor(name, () => { Ring(r => apply(r, v)); Show(Sub.Ring); });
            if (Math.Abs(v - current) < 0.01) b.Appearance = ControlAppearance.Primary;
            b.Margin = new Thickness(0, 2, 6, 2);
            wrap.Children.Add(b);
        }
        return Ui.Row(title, null, wrap);
    }

    /// <summary>The key combination that turns the ring on and off from anywhere, like the tray menu and the Home switch. Shared with the Mac, which keeps its own key code.</summary>
    private UIElement ShortcutRow(RingSettings r) =>
        Ui.Row("Shortcut to turn the ring on and off", "Click the box, then press the keys. Use Ctrl, Alt, Shift or the Windows key with another key. Alt is Option on a Mac, and the Windows key is Command.",
            new ShortcutRecorder(r.ToggleKeyCode, r.ToggleModifiers, (code, mods) =>
            {
                Ring(x => { x.ToggleKeyCode = code; x.ToggleModifiers = mods.ToList(); });
                CommitNow();
                ShowProblemSoon();
            }));

    private UIElement ShortcutProblemHost()
    {
        problemHost = new StackPanel();
        RefreshProblem();
        return problemHost;
    }

    /// <summary>Tell the person when the shortcut did not take (another program has it). Windows says so a moment after the setting is saved.</summary>
    private void RefreshProblem()
    {
        if (problemHost == null) return;
        problemHost.Children.Clear();
        if (PointerFeature.Current?.RingShortcutProblem is { } problem) problemHost.Children.Add(Ui.Notice(problem, StatusTone.Warning));
    }

    private void ShowProblemSoon()
    {
        problemTimer?.Stop();
        problemTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        problemTimer.Tick += (_, _) => { problemTimer?.Stop(); RefreshProblem(); };
        problemTimer.Start();
    }

    private IEnumerable<UIElement> RingSettingsSections()
    {
        var r = PointerConfig.Ring(Host.Config);

        yield return Ui.Section("Cursor ring", "Preview shows it for three seconds. The ring is drawn in a small window that follows the pointer.",
            Ui.ToggleRow("Cursor ring always on", r.AlwaysOn
                ? "The ring is on all the time, so it is not one of the effects that take turns when you double press. Turn this off to put it back in the cycle."
                : "Off: the ring only appears when it is the effect you have chosen. Turn this on to keep it permanently, as a separate thing from the effects. The tray menu and any button can also turn it on and off.",
                r.AlwaysOn, on => { Ring(x => x.AlwaysOn = on); Show(Sub.Ring); }).Anchor("ring.always-on"),
            ShortcutRow(r),
            ShortcutProblemHost());

        yield return Ui.Section("Ring look", null,
            Ui.ComboRow("Shape", null, Shapes, Array.IndexOf(Shapes, r.Shape), s => s == RingShape.Circle ? "Ellipse" : s.ToString(), s => Ring(x => x.Shape = s)),
            Ui.ComboRow("Line", null, new[] { RingStyle.Solid, RingStyle.Dashed }, r.Style == RingStyle.Solid ? 0 : 1, s => s.ToString(), s => Ring(x => x.Style = s)),
            PageRows.Slider("Size", null, RingSettings.SliderMinDiameter, 160, r.Diameter, v => Ring(x => x.Diameter = Math.Round(v)), v => $"{v:0} pt", 1).Anchor("ring.size"),
            Presets("Size presets", RingSettings.SizePresets, r.Diameter, (x, v) => x.Diameter = v),
            PageRows.Slider("Border weight", null, 1, 24, r.Thickness, v => Ring(x => x.Thickness = Math.Round(v * 2) / 2), v => $"{v:0.0} pt", 0.5).Anchor("ring.thickness"),
            Presets("Weight presets", RingSettings.WeightPresets, r.Thickness, (x, v) => x.Thickness = v),
            PageRows.Slider("Glow", null, 0, 40, r.Glow, v => Ring(x => x.Glow = Math.Round(v)), v => v < 0.5 ? "none" : $"{v:0} pt", 1).Anchor("ring.glow"),
            Presets("Glow presets", RingSettings.GlowPresets, r.Glow, (x, v) => x.Glow = v),
            PageRows.Slider("Opacity", null, 10, 100, Math.Round(r.Opacity * 100), v => Ring(x => x.Opacity = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5),
            PageRows.Slider("Tint inside the ring", null, 0, 50, Math.Round(r.Fill * 100), v => Ring(x => x.Fill = Math.Round(v) / 100), v => $"{v:0}%", 1));

        var colours = new List<UIElement> { Ui.ToggleRow("Use the Windows accent colour", "Follows the accent colour you chose in Windows.", r.UseAccent, on => { Ring(x => x.UseAccent = on); Show(Sub.Ring); }).Anchor("ring.colour") };
        if (!r.UseAccent) colours.Add(ColourRow("Ring colour", "A hex colour such as #FFC71A.", r.Color, hex => Ring(x => x.Color.TrySetHex(hex))));
        colours.Add(Ui.ToggleRow("A different colour for the left button", null, r.LeftClickColorEnabled, on => { Ring(x => x.LeftClickColorEnabled = on); Show(Sub.Ring); }));
        if (r.LeftClickColorEnabled) colours.Add(ColourRow("Left button colour", null, r.LeftClickColor, hex => Ring(x => x.LeftClickColor.TrySetHex(hex))));
        colours.Add(Ui.ToggleRow("A different colour for the right button", null, r.RightClickColorEnabled, on => { Ring(x => x.RightClickColorEnabled = on); Show(Sub.Ring); }));
        if (r.RightClickColorEnabled) colours.Add(ColourRow("Right button colour", null, r.RightClickColor, hex => Ring(x => x.RightClickColor.TrySetHex(hex))));
        yield return Ui.Section("Ring colour", null, colours.ToArray());

        var clicks = new List<UIElement>
        {
            Ui.ComboRow("When a button is down", null, Clicks, Array.IndexOf(Clicks, r.ClickBehavior), c => c == ClickBehavior.None ? "Nothing" : c.ToString(),
                c => { Ring(x => x.ClickBehavior = c); Show(Sub.Ring); }).Anchor("ring.clicks"),
        };
        if (r.ClickBehavior == ClickBehavior.Shrink)
            clicks.Add(PageRows.Slider("Shrinks to", null, 40, 100, Math.Round(r.PressedScale * 100), v => Ring(x => x.PressedScale = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5));
        clicks.Add(Ui.ToggleRow("Tilt in 3D", "The left side dips for the left button, the right side for the right.", r.ClickUsesPerspective, on => Ring(x => x.ClickUsesPerspective = on)));
        clicks.Add(Ui.ToggleRow("Send out a ripple when a button is let go", null, r.Ripple, on => Ring(x => x.Ripple = on)));
        yield return Ui.Section("Ring clicks", null, clicks.ToArray());

        yield return Ui.Section("Showing and hiding the ring", null,
            Ui.ComboRow("Hide the ring", null, Hides, Array.IndexOf(Hides, r.Hide),
                h => h switch { HideBehavior.WhenResting => "When the pointer rests", HideBehavior.WhenMoving => "While the pointer moves", _ => "Never" }, h => Ring(x => x.Hide = h), 230).Anchor("ring.hide"),
            Ui.ComboRow("Beg for attention while the pointer rests", null, Attentions, Array.IndexOf(Attentions, r.Attention), a => a.ToString(), a => Ring(x => x.Attention = a)),
            Ui.ComboRow("When it appears", null, new[] { PulseBehavior.Animated, PulseBehavior.Still }, r.Pulse == PulseBehavior.Animated ? 0 : 1, p => p == PulseBehavior.Animated ? "Pulse" : "Just appear", p => Ring(x => x.Pulse = p)));

        var magnifier = new List<UIElement> { Ui.ToggleRow("Magnify while a key is held", null, r.MagnifierEnabled, on => { Ring(x => x.MagnifierEnabled = on); Show(Sub.Ring); }).Anchor("ring.magnifier") };
        if (r.MagnifierEnabled)
        {
            var keys = MagnifierKeys.Offered;
            var key = Array.IndexOf(keys, r.MagnifierKey);
            magnifier.Add(Ui.ComboRow("Hold", "Any mouse button or key can open it too: on the Buttons page choose \"Cursor ring magnifier\" for it, held or as a toggle.", keys, key < 0 ? keys.Length - 1 : key, k => k.Title(), k => Ring(x => x.MagnifierKey = k), 260));
            magnifier.Add(PageRows.Slider("Lens size", null, RingSettings.SliderMinLensLength, 700, r.MagnifierLength, v => Ring(x => x.MagnifierLength = Math.Round(v / 10) * 10), v => $"{v:0} pt", 10));
            magnifier.Add(Presets("Lens size presets", RingSettings.LensSizePresets, r.MagnifierLength, (x, v) => x.MagnifierLength = v));
            magnifier.Add(PageRows.Slider("Zoom", null, RingSettings.MinMagnification, RingSettings.MaxMagnification, r.MagnifierScale, v => Ring(x => x.MagnifierScale = Math.Round(v / 0.25) * 0.25), v => $"{v:0.00}x", 0.25));
            magnifier.Add(Presets("Zoom presets", RingSettings.ScalePresets, r.MagnifierScale, (x, v) => x.MagnifierScale = v));
            magnifier.Add(Ui.ComboRow("Picture", "Only where Windows cannot make a live magnifier itself.", new[] { MagnifierQuality.Crisp, MagnifierQuality.Smooth }, r.MagnifierQuality == MagnifierQuality.Crisp ? 0 : 1,
                q => q == MagnifierQuality.Crisp ? "Crisp (sharp pixels)" : "Smooth", q => Ring(x => x.MagnifierQuality = q), 220));
            magnifier.Add(Ui.ComboRow("Scroll wheel or two-finger scroll changes the zoom", null, ScrollModes, Array.IndexOf(ScrollModes, r.MagnifierScrollZoom), ScrollModeName, m => Ring(x => x.MagnifierScrollZoom = m), 230));
        }
        yield return Ui.Section("Cursor ring magnifier", "Hold the key and a lens opens that magnifies the screen under the pointer; let go and it closes. It opens only while the ring is on (shown at all times, or running as the effect you chose). Perch stops Alt and the Windows key from opening a menu or Start when they only open the lens. On a keyboard layout with AltGr, Right Alt is also how you type some characters, so Right Ctrl may suit you better there.",
            magnifier.ToArray());
    }

    /// <summary>A colour as a swatch that opens a picker (hue strip, saturation and brightness square, hex box) and a hex box beside it. Typing a colour that cannot be read puts the old one back, and clicking in and out of a box without changing it writes nothing (it must not put an old colour back over one that arrived by sync).</summary>
    internal static UIElement ColourRow(string title, string? description, RGBA colour, Action<string> changed) =>
        Ui.Row(title, description, new ColourPicker(colour.ToHex(), changed));
}
