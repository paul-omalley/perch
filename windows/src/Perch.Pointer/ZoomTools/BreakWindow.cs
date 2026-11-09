using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.ZoomTools;

/// <summary>
/// The break timer: a full-screen countdown on the display the pointer is on, in the settings' background colour, with big digits. Up and Down (or plus and
/// minus) add or take off a minute, Esc ends it, and at zero it says "Break over", counts up how long it has run over (if the setting is on) and plays a system
/// sound once (if the setting is on). The state machine is <see cref="BreakTimer"/> in Perch.Pointer.Core; this window shows it. UI thread only.
/// </summary>
internal sealed class BreakWindow : FullDisplayWindow
{
    [DllImport("winmm.dll", CharSet = CharSet.Unicode)] private static extern bool PlaySound(string? sound, IntPtr module, uint flags);
    private const uint SND_ALIAS = 0x10000, SND_ASYNC = 0x1, SND_NODEFAULT = 0x2;

    private readonly BreakTimer timer = new();
    private readonly ZoomToolsSettings settings;
    private readonly DispatcherTimer tick;
    private readonly TextBlock headline = new() { HorizontalAlignment = HorizontalAlignment.Center, FontFamily = new FontFamily("Segoe UI Semibold, Segoe UI") };
    private readonly TextBlock subline = new() { HorizontalAlignment = HorizontalAlignment.Center, FontFamily = new FontFamily("Segoe UI") };
    private readonly TextBlock hint = new() { HorizontalAlignment = HorizontalAlignment.Center, FontFamily = new FontFamily("Segoe UI"), Opacity = 0.55, Text = "Up and Down change the time.  Esc ends the break." };
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private DispatcherTimer? hintTimer;

    public bool IsExpired => timer.Phase == BreakPhase.Expired;
    public double RemainingSeconds => timer.Remaining(Now);
    /// <summary>How long since it reached zero (0 before that).</summary>
    public double OverSeconds => timer.Elapsed(Now);

    private double Now => clock.Elapsed.TotalSeconds;

    public BreakWindow(MonitorInfo display, ZoomToolsSettings settings, int minutes)
        : base(display, BackgroundBrush(settings))
    {
        this.settings = settings.Clamped();
        System.Windows.Automation.AutomationProperties.SetName(this, "Break timer");
        var light = BreakTimer.UseLightText(this.settings.BreakBackground);
        var text = new SolidColorBrush(light ? Colors.White : Color.FromRgb(20, 20, 20));
        headline.Foreground = text; subline.Foreground = text; hint.Foreground = text;
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        stack.Children.Add(headline); stack.Children.Add(subline);
        var grid = new Grid();
        grid.Children.Add(stack);
        hint.VerticalAlignment = VerticalAlignment.Bottom; hint.Margin = new Thickness(0, 0, 0, 40);
        grid.Children.Add(hint);
        Content = grid;
        Cursor = Cursors.Arrow;

        timer.Start(minutes, Now);
        Refresh(Now);
        tick = new DispatcherTimer(DispatcherPriority.Render, Dispatcher) { Interval = TimeSpan.FromMilliseconds(100) };
        tick.Tick += (_, _) => OnTick();
        tick.Start();
        hintTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(6) };
        hintTimer.Tick += (_, _) => { hintTimer?.Stop(); hint.Visibility = Visibility.Collapsed; };
        hintTimer.Start();

        PreviewKeyDown += OnKey;
        MouseRightButtonDown += (_, e) => { e.Handled = true; CloseQuietly(); };
        Closed += (_, _) => { tick.Stop(); hintTimer?.Stop(); };
    }

    private static Brush BackgroundBrush(ZoomToolsSettings s)
    {
        var c = s.Clamped().BreakBackground;
        var b = new SolidColorBrush(Color.FromRgb((byte)Math.Round(c.R * 255), (byte)Math.Round(c.G * 255), (byte)Math.Round(c.B * 255)));
        b.Freeze();
        return b;
    }

    /// <summary>Digits about a third of the display's height, kept narrow enough for "1:59:59" and for "Break over".</summary>
    protected override void Relayout()
    {
        var h = PixelHeight * Inv; var w = PixelWidth * Inv;
        var size = Math.Min(h * 0.34, w / 5.2);
        headline.FontSize = Math.Max(size, 24);
        subline.FontSize = Math.Max(size * 0.32, 14);
        hint.FontSize = Math.Max(h * 0.022, 12);
        subline.Margin = new Thickness(0, size * 0.1, 0, 0);
    }

    private void Refresh(double now)
    {
        headline.Text = timer.Headline(now);
        var sub = timer.Subline(now, settings.BreakShowElapsed);
        subline.Text = sub ?? "";
        subline.Visibility = sub == null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void OnTick()
    {
        var now = Now;
        if (timer.Tick(now) == BreakTick.JustExpired && timer.TakeSound() && settings.BreakSound) PlayAlias();
        Refresh(now);
    }

    private void PlayAlias()
    {
        try { PlaySound(ZoomToolsSettings.WindowsSoundAlias(settings.BreakSoundName), IntPtr.Zero, SND_ALIAS | SND_ASYNC | SND_NODEFAULT); }
        catch (Exception e) { Log.Warn("Could not play the break sound: " + e.Message); }
    }

    /// <summary>Play the chosen sound now (the settings page's Test button).</summary>
    public static void PlayPreview(string? soundName)
    {
        try { PlaySound(ZoomToolsSettings.WindowsSoundAlias(soundName), IntPtr.Zero, SND_ALIAS | SND_ASYNC | SND_NODEFAULT); }
        catch (Exception e) { Log.Warn("Could not play a sound: " + e.Message); }
    }

    private void OnKey(object sender, KeyEventArgs e)
    {
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        if (key == Key.Escape) { e.Handled = true; CloseQuietly(); return; }
        var minutes = BreakTimer.MinutesForKey(key.ToString());
        if (minutes == 0) return;
        e.Handled = true;
        timer.Adjust(minutes, Now);
        Refresh(Now);
    }
}
