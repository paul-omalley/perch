using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;

namespace Perch.Platform.Ui;

/// <summary>
/// A page that shows its settings in parts (Effects has a part for the cursor ring, one for the magnifier) implements this so that Search can ask it to
/// open the part an anchor sits in, before the page is scrolled to the row.
/// </summary>
public interface IAnchorAware
{
    /// <summary>Opens whatever part of the page holds <paramref name="anchor"/>. May rebuild the page's content.</summary>
    void Prepare(string anchor);
}

/// <summary>
/// The name a setting's row goes by in Search: <c>.Anchor("ring.size")</c> on the row. After a result is chosen the page is scrolled so the row is in
/// the middle and the row is lit for a moment (<see cref="Reveal"/>). The ids are the ones in <c>SearchCatalog</c> (Perch.Pointer.Core), and a
/// test makes sure every id the catalogue names is attached to a row somewhere in the source.
/// </summary>
public static class Anchors
{
    public static readonly DependencyProperty IdProperty = DependencyProperty.RegisterAttached("Id", typeof(string), typeof(Anchors), new PropertyMetadata(null));

    public static string? GetId(DependencyObject d) => (string?)d.GetValue(IdProperty);
    public static void SetId(DependencyObject d, string? id) => d.SetValue(IdProperty, id);

    /// <summary>Names a row for Search and hands it back, so it chains: <c>Ui.SliderRow(...).Anchor("ring.size")</c>.</summary>
    public static T Anchor<T>(this T row, string id) where T : DependencyObject
    {
        SetId(row, id);
        // The Narrator and the like read the setting's name from the row itself; the anchor stays out of its way.
        return row;
    }

    /// <summary>The element carrying an anchor, searching the whole tree under <paramref name="root"/> (logical children, so rows in a collapsed expander are found too).</summary>
    public static DependencyObject? Find(DependencyObject root, string id)
    {
        if (GetId(root) == id) return root;
        foreach (var child in LogicalTreeHelper.GetChildren(root))
        {
            if (child is DependencyObject d && Find(d, id) is { } found) return found;
        }
        // Some containers (a ContentControl's template) only show their content in the visual tree.
        if (root is Visual or System.Windows.Media.Media3D.Visual3D)
        {
            var count = VisualTreeHelper.GetChildrenCount(root);
            for (var i = 0; i < count; i++)
            {
                if (Find(VisualTreeHelper.GetChild(root, i), id) is { } found) return found;
            }
        }
        return null;
    }

    /// <summary>Every anchor id under a root (for tests and the self-test).</summary>
    public static IEnumerable<string> All(DependencyObject root)
    {
        if (GetId(root) is { } id) yield return id;
        foreach (var child in LogicalTreeHelper.GetChildren(root))
            if (child is DependencyObject d) foreach (var x in All(d)) yield return x;
    }

    /// <summary>
    /// Scrolls the page so the row is in the middle of what is showing and lights it for 2.2 seconds (accent at 16 percent with a 1.5 pixel accent
    /// edge, fading; with reduced motion it simply appears and goes). Waits for the page to have been laid out, then tries a few times because a page
    /// that rebuilds itself (Pointer tools, Keep Awake) may not have its rows yet. Returns false when the anchor was never found.
    /// </summary>
    public static void Reveal(DependencyObject page, string id, Action<bool>? done = null, int attempts = 8)
    {
        var dispatcher = Application.Current?.Dispatcher ?? Dispatcher.CurrentDispatcher;
        void Try(int left)
        {
            try
            {
                if (Find(page, id) is FrameworkElement row && row.IsLoaded && row.ActualHeight > 0)
                {
                    ScrollToCentre(row);
                    Highlight(row);
                    done?.Invoke(true);
                    return;
                }
            }
            catch (Exception e) { Log.Warn("Reveal: " + e.Message); }
            if (left <= 0) { done?.Invoke(false); return; }
            var timer = new DispatcherTimer(DispatcherPriority.Background, dispatcher) { Interval = TimeSpan.FromMilliseconds(60) };
            timer.Tick += (_, _) => { timer.Stop(); Try(left - 1); };
            timer.Start();
        }
        dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(() => Try(attempts)));
    }

    // ---- scrolling

    /// <summary>The scroll position, as a property that can be animated (a ScrollViewer's own offset cannot).</summary>
    public static readonly DependencyProperty VerticalOffsetProperty = DependencyProperty.RegisterAttached("VerticalOffset", typeof(double), typeof(Anchors),
        new PropertyMetadata(0.0, (d, e) => { if (d is ScrollViewer sv) sv.ScrollToVerticalOffset((double)e.NewValue); }));

    private static void ScrollToCentre(FrameworkElement row)
    {
        var scroller = FindAncestor<ScrollViewer>(row);
        if (scroller == null) { row.BringIntoView(); return; }
        var content = scroller.Content as UIElement ?? row;
        var top = row.TranslatePoint(new Point(0, 0), content).Y;
        var target = Math.Clamp(top + row.ActualHeight / 2 - scroller.ViewportHeight / 2, 0, Math.Max(scroller.ScrollableHeight, 0));
        if (PerchMotion.Reduced || Math.Abs(target - scroller.VerticalOffset) < 4)
        {
            scroller.ScrollToVerticalOffset(target);
            return;
        }
        scroller.SetValue(VerticalOffsetProperty, scroller.VerticalOffset);
        var a = new DoubleAnimation { To = target, Duration = PerchMotion.Page, EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
        scroller.BeginAnimation(VerticalOffsetProperty, a);
    }

    private static T? FindAncestor<T>(DependencyObject d) where T : DependencyObject
    {
        for (var p = VisualTreeHelper.GetParent(d) ?? LogicalTreeHelper.GetParent(d); p != null; p = VisualTreeHelper.GetParent(p) ?? LogicalTreeHelper.GetParent(p))
            if (p is T t) return t;
        return null;
    }

    // ---- the glow

    private static void Highlight(FrameworkElement row)
    {
        var layer = AdornerLayer.GetAdornerLayer(row);
        if (layer == null) return;
        var glow = new GlowAdorner(row);
        layer.Add(glow);
        var seconds = 2.2;
        if (PerchMotion.Reduced)
        {
            var t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(seconds) };
            t.Tick += (_, _) => { t.Stop(); layer.Remove(glow); };
            t.Start();
            return;
        }
        var fade = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromSeconds(seconds) };
        fade.KeyFrames.Add(new LinearDoubleKeyFrame(1, KeyTime.FromPercent(0)));
        fade.KeyFrames.Add(new LinearDoubleKeyFrame(1, KeyTime.FromPercent(0.6)));
        fade.KeyFrames.Add(new LinearDoubleKeyFrame(0, KeyTime.FromPercent(1)));
        fade.Completed += (_, _) => { try { layer.Remove(glow); } catch { } };
        glow.BeginAnimation(UIElement.OpacityProperty, fade);
    }

    private sealed class GlowAdorner : Adorner
    {
        public GlowAdorner(UIElement row) : base(row) { IsHitTestVisible = false; }

        protected override void OnRender(DrawingContext dc)
        {
            var accent = PerchTheme.AccentColour;
            var fill = new SolidColorBrush(Color.FromArgb(0x29, accent.R, accent.G, accent.B));
            var edge = new Pen(new SolidColorBrush(accent), 1.5);
            var rect = new Rect(-4, -3, Math.Max(AdornedElement.RenderSize.Width + 8, 0), Math.Max(AdornedElement.RenderSize.Height + 6, 0));
            dc.DrawRoundedRectangle(fill, edge, rect, 10, 10);
        }
    }
}
