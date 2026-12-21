using System.Windows;
using System.Windows.Controls;
using Perch.Core.Config;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Pointer.Pages;

/// <summary>Slow pointer, scroll mode, smooth scrolling and wheel direction for one mouse (the Mac's settings tab, for the pointer).</summary>
internal sealed class PointerPage : PointerPageBase
{
    /// <summary>Which part of the settings a page shows: a mouse's page has them all, the shared pages one half each.</summary>
    public enum Part { All, Speed, Wheel }

    private readonly Part part;
    private readonly bool shared;

    public PointerPage(Part part = Part.All, bool shared = false) { this.part = part; this.shared = shared; }

    public override string Id => !shared ? "pointer.pointer" : part == Part.Speed ? "pointer.shared.speed" : "pointer.shared.wheel";
    public override string Title => !shared ? "Pointer" : part == Part.Speed ? "Pointer Speed" : "Wheel & Scrolling";
    public override SymbolRegular Icon => part == Part.Wheel ? SymbolRegular.ArrowSort24 : SymbolRegular.CursorHover24;
    public override int Order => shared ? (part == Part.Speed ? 31 : 32) : 10;
    protected override bool IsShared => shared;
    public override string? Subtitle => null;

    private SmoothScrollSettings smooth = new();
    // Made afresh on every build: the shell reuses a page object, and a WPF element can only have one parent.
    private StackPanel smoothBody = new();

    protected override IEnumerable<UIElement> Body()
    {
        var host = Host;
        var pointerSpeed = PointerConfig.PointerSpeed(host.Config, Scope);
        var scroll = PointerConfig.Scroll(host.Config, Scope);
        smooth = (shared ? PointerConfig.SharedWheel(host.Config).SmoothScroll : PointerConfig.SmoothScroll(host.Config, Device))?.Clone() ?? new SmoothScrollSettings();
        smoothBody = new StackPanel();

        yield return OwnSettingsBanner();

        // ---- slow pointer
        if (part != Part.Wheel) yield return Ui.Section("Slow pointer (sniper)", "Hold or toggle a button set to Slow pointer to slow the pointer for fine work. Games and apps that read the mouse directly are not slowed.",
            PageRows.Slider("Speed while slow", "A fraction of normal speed, applied on top of Windows's own pointer acceleration. Lower is finer. A button can override this on the Buttons page.",
                5, 100, Math.Round(pointerSpeed.Factor * 100), v => Edit(c => PointerConfig.UpdatePointerSpeed(c, Scope, s => s.Factor = Math.Round(v) / 100)),
                v => $"{v:0}%", 1).Anchor("pointer.slow"),
            Ui.Row("Try it", "Slows the pointer for 15 seconds so you can feel the speed. Press again to stop early.",
                Ui.ButtonFor("Try it for 15 seconds", () => { CommitNow(); PointerFeature.Current?.TestSlow(Scope); })));

        // ---- scroll mode
        if (part != Part.Speed) yield return Ui.Section("Scroll mode (the ball scrolls)", "Used whenever a button is set to Scroll mode. The pointer stays put while the ball scrolls the page.",
            PageRows.Slider("Speed", "How far the page scrolls for each step of the ball. Raise it for faster scrolling.",
                0.05, 1.5, Math.Round(scroll.Speed / 0.05) * 0.05, v => Edit(c => PointerConfig.UpdateScroll(c, Scope, s => s.Speed = Math.Round(v / 0.05) * 0.05)),
                v => $"{v:0.00} px per count", 0.05).Anchor("wheel.ball"),
            Ui.ToggleRow("Invert vertical direction", null, scroll.InvertVertical, on => Edit(c => PointerConfig.UpdateScroll(c, Scope, s => s.InvertVertical = on))).Anchor("wheel.invert"),
            Ui.ToggleRow("Invert horizontal direction", null, scroll.InvertHorizontal, on => Edit(c => PointerConfig.UpdateScroll(c, Scope, s => s.InvertHorizontal = on))),
            Ui.ToggleRow("Allow sideways scrolling", null, scroll.Horizontal, on => Edit(c => PointerConfig.UpdateScroll(c, Scope, s => s.Horizontal = on))),
            Ui.ToggleRow("Lock to one direction at a time", "Stops a slightly wobbly roll from drifting sideways while you scroll down a page.", scroll.LockAxis,
                on => Edit(c => PointerConfig.UpdateScroll(c, Scope, s => s.LockAxis = on))));

        // ---- smooth scrolling (for this mouse only, or the one every mouse starts from)
        BuildSmooth();
        if (part != Part.Speed) yield return Ui.Section("Smooth scrolling", "Turns each click of the wheel into a smooth glide, so any mouse can feel like a free-spinning wheel. Leave it off for a mouse that already scrolls smoothly. Scrolling with Ctrl, Shift, Alt or Windows held is left alone, so zoom and sideways scroll behave as before.",
            smoothBody);

        if (part != Part.Speed)
            yield return MomentumControls.BuildScrollSection(host.Config, shared ? null : Device, shared, Edit);

        // ---- wheel direction (for this mouse only, or the one every mouse starts from)
        var pref = shared ? PointerConfig.SharedWheel(host.Config).ScrollDirection ?? ScrollDirectionPreference.FollowSystem : PointerConfig.ScrollDirection(host.Config, Device);
        var prefs = new[] { ScrollDirectionPreference.FollowSystem, ScrollDirectionPreference.Natural, ScrollDirectionPreference.Traditional };
        var meaning = Ui.Caption(MeaningOf(pref));
        var combo = Ui.ComboRow("Wheel direction", shared ? "Which way a mouse's wheel goes unless it has chosen for itself. The touchpad is left alone." : "Which way this mouse's wheel goes. Only this mouse is changed; the touchpad and other mice are left alone.",
            prefs, Array.IndexOf(prefs, pref), p => p switch { ScrollDirectionPreference.Natural => "Natural", ScrollDirectionPreference.Traditional => "Traditional", _ => "Follow Windows" },
            p => { meaning.Text = MeaningOf(p); Edit(c => { if (shared) PointerConfig.UpdateSharedWheel(c, w => w.ScrollDirection = p == ScrollDirectionPreference.FollowSystem ? null : p); else PointerConfig.SetScrollDirection(c, Device, p); }); });
        combo.Anchor("wheel.direction");
        if (part != Part.Speed) yield return Ui.Section("Scroll direction", null, combo, meaning.WithMargin(0, 8, 0, 0));

        if (part != Part.Speed && !shared) yield return ScrollTestCard();
    }

    private static string MeaningOf(ScrollDirectionPreference p) => p switch
    {
        ScrollDirectionPreference.Natural => "Natural: the page moves the way the wheel does, like a phone. Rolling toward you moves the page down.",
        ScrollDirectionPreference.Traditional => "Traditional: rolling toward you goes down the page, which is how Windows normally works.",
        _ => "Follow Windows: the wheel is left as Windows has it (traditional).",
    };

    private void SaveSmooth()
    {
        var copy = smooth.Clone();
        Edit(c =>
        {
            if (shared) PointerConfig.UpdateSharedWheel(c, w => w.SmoothScroll = copy.Equals(new SmoothScrollSettings()) ? null : copy);
            else PointerConfig.SetSmoothScroll(c, Device, copy);
        });
    }

    private void BuildSmooth()
    {
        smoothBody.Children.Clear();
        smoothBody.Children.Add(Ui.ToggleRow("Smooth scrolling", null, smooth.Enabled, on =>
        {
            // Switched on from its untouched defaults, it starts as the Smooth preset: clearly eased, not the barely-there Mac default.
            if (on && SmoothPresets.Match(new SmoothScrollSettings(true, smooth.Smoothness, smooth.Distance, smooth.Acceleration)) == SmoothPresets.Subtle) SmoothPresets.Apply(smooth, SmoothPresets.Smooth);
            else smooth.Enabled = on;
            SaveSmooth(); BuildSmooth();
        }).Anchor("wheel.smooth"));
        if (!smooth.Enabled) return;
        void Add(UIElement e) { smoothBody.Children.Add(Ui.Divider()); smoothBody.Children.Add(e); }

        // Presets set the three sliders in one go; the one that matches is highlighted, and "custom" means a mix of your own.
        var current = SmoothPresets.Match(smooth);
        var buttons = new WrapPanel();
        foreach (var preset in SmoothPresets.All)
        {
            var p = preset;
            var b = Ui.ButtonFor(p.Name, () => { SmoothPresets.Apply(smooth, p); SaveSmooth(); BuildSmooth(); });
            if (p == current) b.Appearance = ControlAppearance.Primary;
            b.Margin = new Thickness(0, 2, 8, 2);
            buttons.Children.Add(b);
        }
        Add(Ui.Row("Preset", current == null ? "Custom: your own mix of the sliders below." : "Sets Glide, Distance and Acceleration together.", buttons));

        Add(PageRows.Slider("Glide", "Left is quick and snappy; right keeps gliding after the click, like a free-spinning wheel.",
            0, 1, smooth.Smoothness, v => { smooth.Smoothness = Math.Round(v / 0.05) * 0.05; SaveSmooth(); }, v => $"{v:0.00}", 0.05));
        Add(PageRows.Slider("Distance per click", "1.0x is a normal Windows notch. Apps scroll different amounts for a notch, so tune this to taste.",
            SmoothScrollSettings.MinDistance, SmoothScrollSettings.MaxDistance, smooth.Distance, v => { smooth.Distance = Math.Round(v / 0.1) * 0.1; SaveSmooth(); }, v => $"{v:0.0}x", 0.1));
        Add(PageRows.Slider("Acceleration", "How much further a fast spin of the wheel travels. Several quick clicks add up to a longer, faster glide.",
            0, 1, smooth.Acceleration, v => { smooth.Acceleration = Math.Round(v / 0.05) * 0.05; SaveSmooth(); }, v => $"{v:0.00}", 0.05));
        Add(PageRows.Slider("Smallest wheel step", "Smooth scrolling sends many small wheel steps. A few older apps ignore steps smaller than a full notch (120): if one scrolls choppily or not at all, raise this. Higher is less smooth.",
            SmoothScrollSettings.MinQuantum, SmoothScrollSettings.MaxQuantum, smooth.Quantum, v => { smooth.Quantum = (int)Math.Round(v / 4) * 4; SaveSmooth(); }, v => v >= 120 ? "whole notches" : $"{v:0} of 120", 4));
        Add(TryArea());
    }

    // ---- the Scroll test card: what the wheel did, and why it was or was not smoothed

    private TextBlock? traceText;
    private System.Windows.Threading.DispatcherTimer? traceTimer;
    private Wpf.Ui.Controls.ToggleSwitch? logSwitch;
    private bool syncingLog;

    private UIElement ScrollTestCard()
    {
        var runtime = PointerFeature.Current;
        if (runtime == null) return Ui.Section("Scroll test", null, Ui.Notice("The Pointer feature is not running.", StatusTone.Warning));
        var trace = runtime.WheelTrace;
        trace.SetPageOpen(true);

        traceText = new TextBlock { FontFamily = new System.Windows.Media.FontFamily("Cascadia Mono, Consolas"), FontSize = 12, TextWrapping = TextWrapping.NoWrap };
        traceText.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
        var box = new ScrollViewer { Content = traceText, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, MinHeight = 190 };

        var logRow = Ui.ToggleRow("Log wheel events", "Writes each wheel event (time, mouse, amount, what happened) to the log for two minutes, then switches itself off. Wheel data only.", trace.Logging,
            on => { if (!syncingLog) runtime.SetWheelLogging(on); });
        logSwitch = logRow.Children.OfType<Wpf.Ui.Controls.ToggleSwitch>().FirstOrDefault();

        void Refresh()
        {
            var list = trace.Latest();
            traceText!.Text = list.Count == 0 ? "Scroll the wheel of a mouse over this window to see each notch here." : string.Join(Environment.NewLine, list.Select(WheelTrace.Describe));
            if (logSwitch != null && logSwitch.IsChecked != trace.Logging) { syncingLog = true; logSwitch.IsChecked = trace.Logging; syncingLog = false; }
        }
        Refresh();
        traceTimer?.Stop();
        traceTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
        traceTimer.Tick += (_, _) => Refresh();
        traceTimer.Start();

        return Ui.Section("Scroll test", "The last 12 wheel events from any mouse: when, which mouse Perch thought it was, how much, and whether smoothing took it (and why not). Use it to see what a mouse really sends.",
            Ui.Stack(box), Ui.Row("Clear", null, Ui.ButtonFor("Clear", () => { trace.Clear(); Refresh(); })), logRow);
    }

    public override void Closed()
    {
        base.Closed();
        traceTimer?.Stop(); traceTimer = null;
        PointerFeature.Current?.WheelTrace.SetPageOpen(false);
    }

    /// <summary>A short list to scroll with the mouse being set up, so the settings can be felt as they are changed.</summary>
    private static UIElement TryArea()
    {
        var lines = new StackPanel();
        for (var i = 1; i <= 60; i++)
        {
            var row = new Grid { Margin = new Thickness(0), };
            row.ColumnDefinitions.Add(new ColumnDefinition());
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var label = Ui.Text($"Line {i}", 13);
            var dots = Ui.Text(new string('•', i % 7 + 1), 13, null, secondary: true, wrap: false);
            Grid.SetColumn(dots, 1);
            row.Children.Add(label); row.Children.Add(dots);
            var holder = new Border { Padding = new Thickness(10, 6, 10, 6), Child = row };
            if (i % 2 == 0) holder.SetResourceReference(Border.BackgroundProperty, "ControlFillColorSecondaryBrush");
            lines.Children.Add(holder);
        }
        var scroller = new ScrollViewer { Content = lines, Height = 150, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        return Ui.Stack(Ui.Caption("Try it: scroll here with this mouse").WithMargin(0, 4, 0, 4), Ui.Card(scroller, 0));
    }
}
