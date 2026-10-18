using System.Windows;
using System.Windows.Controls;
using System.Windows.Shapes;
using System.Windows.Threading;
using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Logitech;

/// <summary>
/// What every Logitech page shares: it is built in code, never throws out of <see cref="Build"/>, and rebuilds itself when the
/// device appears or goes (but not while the person is part-way through changing something).
/// </summary>
internal abstract class LogitechPageBase : PerchPage
{
    protected readonly LogitechService Svc;
    protected readonly IPerchHost Host;
    private ContentControl? holder;
    private PageContext? context;
    private string lastSignature = "";

    protected LogitechPageBase(LogitechService svc, IPerchHost host) { Svc = svc; Host = host; }

    protected abstract string HeaderTitle { get; }
    protected abstract string? HeaderSubtitle { get; }
    protected abstract IEnumerable<UIElement> BuildBody(PageContext ctx);
    /// <summary>What decides whether the page needs rebuilding when the service reports a change.</summary>
    protected abstract string Signature();
    protected virtual bool Busy => false;
    protected virtual void Flush() { }

    public sealed override FrameworkElement Build(PageContext ctx)
    {
        context = ctx;
        holder = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
        Svc.Changed -= OnServiceChanged;
        Svc.Changed += OnServiceChanged;
        Fill();
        return holder;
    }

    /// <summary>Build the page again now (after a change that alters what it should show).</summary>
    protected void Fill()
    {
        if (holder == null || context == null) return;
        try
        {
            lastSignature = Signature();
            holder.Content = Ui.ScrollPage(Ui.PageHeader(HeaderTitle, HeaderSubtitle), BuildBody(context).ToArray());
        }
        catch (Exception e)
        {
            Log.Error("logitech: a page could not be built", e);
            holder.Content = Ui.ScrollPage(Ui.PageHeader(HeaderTitle, HeaderSubtitle),
                Ui.Notice("This page could not be shown. Perch kept running; the log has the details.", StatusTone.Bad));
        }
    }

    private void OnServiceChanged()
    {
        try
        {
            Host.RunOnUi(() =>
            {
                try { if (holder != null && !Busy && Signature() != lastSignature) Fill(); }
                catch (Exception e) { Log.Error("logitech: refreshing a page failed", e); }
            });
        }
        catch (Exception e) { Log.Warn("logitech: could not queue a page refresh: " + e.Message); }
    }

    public sealed override void Closed()
    {
        Svc.Changed -= OnServiceChanged;
        try { Flush(); } catch (Exception e) { Log.Error("logitech: saving a pending change failed", e); }
        holder = null;
    }

    /// <summary>The notices every device page starts with: other software that fights over the device.</summary>
    protected IEnumerable<UIElement> ConflictNotices(string? kind)
    {
        foreach (var w in Conflicts.Warnings(kind, Svc.Running)) yield return Ui.Notice(w, StatusTone.Warning);
    }

    protected string NotFoundText() => Svc.LinkCount == 0
        ? "No Logitech receiver found. Plug in the Bolt or Lightspeed receiver, or switch the device to its receiver. If it is plugged in and this stays, check the Logitech page for what Windows lists."
        : "Not connected. Press a button or move it to wake it, or plug in its receiver.";
}

/// <summary>Makes a change after the last of a burst of edits, so a slider being dragged does not write for every pixel.</summary>
internal sealed class Debounce
{
    private readonly Action<Action> run;
    private readonly int milliseconds;
    private DispatcherTimer? timer;
    private Action? pending;

    public Debounce(Action<Action> run, int milliseconds = 350) { this.run = run; this.milliseconds = milliseconds; }

    public bool IsPending => pending != null;

    /// <summary>Do <paramref name="work"/> once no further call has come for a moment. Call on the UI thread (the timer belongs to it).</summary>
    public void Schedule(Action work)
    {
        pending = work;
        if (timer == null)
        {
            timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(milliseconds) };
            timer.Tick += (_, _) => FlushNow();
        }
        timer.Stop(); timer.Start();
    }

    /// <summary>Do any waiting work now.</summary>
    public void FlushNow()
    {
        timer?.Stop();
        var p = pending; pending = null;
        if (p != null) run(p);
    }
}

internal static class PageParts
{
    /// <summary>A small schematic of a haptic pattern (bursts of vibration along a time line), drawn in the theme's accent colour.</summary>
    public static FrameworkElement Waveform(HapticPattern pattern, double width = 104, double height = 28)
    {
        const double barWidth = 2, gap = 1.5;
        var canvas = new Canvas { Width = width, Height = height, ClipToBounds = true };
        var mid = height / 2;
        var line = new Line { X1 = 0, X2 = width, Y1 = mid, Y2 = mid, StrokeThickness = 0.5, Opacity = 0.35 };
        line.SetResourceReference(Shape.StrokeProperty, "TextFillColorSecondaryBrush");
        canvas.Children.Add(line);
        var bars = Math.Max(1, (int)(width / (barWidth + gap)));
        for (var i = 0; i < bars; i++)
        {
            var t = (i + 0.5) / bars;
            var amplitude = pattern.AmplitudeAt(t);
            if (amplitude <= 0.02) continue;
            var wobble = i % 2 == 0 ? 1.0 : 0.72;       // a touch of alternation so a flat buzz reads as vibration, not a solid block
            var half = Math.Max(1.5, amplitude * wobble * (height / 2 - 2));
            var bar = new Rectangle { Width = barWidth, Height = half * 2, RadiusX = 1, RadiusY = 1 };
            bar.SetResourceReference(Shape.FillProperty, "AccentFillColorDefaultBrush");
            Canvas.SetLeft(bar, i * (barWidth + gap));
            Canvas.SetTop(bar, mid - half);
            canvas.Children.Add(bar);
        }
        return canvas;
    }

    /// <summary>A card for one haptic pattern: its schematic and name. Pressing it plays it.</summary>
    public static UIElement PatternCard(HapticPattern pattern, Action<int> play)
    {
        var name = Ui.Text(pattern.Title, 13, wrap: false);
        var id = Ui.Text(pattern.Id.ToString(), 11, secondary: true, wrap: false);
        id.HorizontalAlignment = HorizontalAlignment.Right;
        var top = new Grid();
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(name, 0); Grid.SetColumn(id, 1);
        top.Children.Add(name); top.Children.Add(id);
        var inner = new StackPanel { HorizontalAlignment = HorizontalAlignment.Stretch };
        var wave = Waveform(pattern);
        wave.HorizontalAlignment = HorizontalAlignment.Center;
        inner.Children.Add(wave);
        inner.Children.Add(top.WithMargin(0, 4, 0, 0));
        var button = new Wpf.Ui.Controls.Button
        {
            Content = inner, Appearance = ControlAppearance.Secondary, Margin = new Thickness(0, 0, 8, 8), Padding = new Thickness(8), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            ToolTip = $"{pattern.Suits}\n(Logitech's name: {pattern.LogiName})",
        };
        button.Click += (_, _) => { try { play(pattern.Id); } catch (Exception e) { Log.Error("logitech: playing a pattern failed", e); } };
        return button;
    }

    public static UIElement PatternGrid(Action<int> play)
    {
        var all = new StackPanel { HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var category in Enum.GetValues<HapticCategory>())
        {
            all.Children.Add(Ui.Text(HapticPattern.CategoryTitle(category), 13, FontWeights.SemiBold, secondary: true).WithMargin(0, 8, 0, 6));
            // As many equal columns as fit, so the cards fill the width of the window however wide it is.
            var grid = new System.Windows.Controls.Primitives.UniformGrid { HorizontalAlignment = HorizontalAlignment.Stretch, Columns = 4 };
            grid.SizeChanged += (_, e) => { var n = Math.Max(1, (int)(e.NewSize.Width / 136)); if (grid.Columns != n) grid.Columns = n; };
            foreach (var p in HapticPattern.In(category)) grid.Children.Add(PatternCard(p, play));
            all.Children.Add(grid);
        }
        return all;
    }

    /// <summary>A read-only value on the right of a row.</summary>
    public static TextBlock Value(string text) => Ui.Text(text, 14, secondary: true, wrap: false);

    public static string Percent(int? pct, bool charging) => pct is { } p ? $"{p}%" + (charging ? " (charging)" : "") : "Not reported";
}
