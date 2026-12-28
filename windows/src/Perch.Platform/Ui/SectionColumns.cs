using System.Windows;
using System.Windows.Controls;
using Perch.Core.Design;

namespace Perch.Platform.Ui;

/// <summary>
/// A page's column: everything spans it, except that a run of sections (<see cref="IsSectionProperty"/>) is set side by side when the window is wide
/// enough, each going to the shortest column so far.
/// </summary>
public sealed class SectionColumns : StackPanel
{
    public static readonly DependencyProperty IsSectionProperty =
        DependencyProperty.RegisterAttached("IsSection", typeof(bool), typeof(SectionColumns), new PropertyMetadata(false));

    public static void SetIsSection(UIElement element, bool value) => element.SetValue(IsSectionProperty, value);
    public static bool GetIsSection(UIElement element) => (bool)element.GetValue(IsSectionProperty);

    private readonly List<(UIElement Child, Rect Slot)> slots = new();

    protected override Size MeasureOverride(Size available)
    {
        if (!double.IsFinite(available.Width)) return base.MeasureOverride(available);
        slots.Clear();
        var width = available.Width;
        double y = 0;
        var children = InternalChildren;
        for (var i = 0; i < children.Count;)
        {
            var child = children[i];
            if (!GetIsSection(child))
            {
                child.Measure(new Size(width, double.PositiveInfinity));
                slots.Add((child, new Rect(0, y, width, child.DesiredSize.Height)));
                y += child.DesiredSize.Height;
                i++;
                continue;
            }
            var run = new List<UIElement>();
            for (; i < children.Count && GetIsSection(children[i]); i++) run.Add(children[i]);
            var shown = run.Count(c => c.Visibility != Visibility.Collapsed);
            var columns = Math.Max(1, Math.Min(ResponsiveLayout.SectionColumns(width), shown));
            var gap = ResponsiveLayout.SectionColumnGap;
            var column = Math.Max(0, (width - gap * (columns - 1)) / columns);
            var bottoms = Enumerable.Repeat(y, columns).ToArray();
            foreach (var section in run)
            {
                section.Measure(new Size(column, double.PositiveInfinity));
                var at = Array.IndexOf(bottoms, bottoms.Min());
                slots.Add((section, new Rect(at * (column + gap), bottoms[at], column, section.DesiredSize.Height)));
                bottoms[at] += section.DesiredSize.Height;
            }
            y = bottoms.Max();
        }
        return new Size(width, y);
    }

    protected override Size ArrangeOverride(Size final)
    {
        if (slots.Count != InternalChildren.Count) return base.ArrangeOverride(final);
        foreach (var (child, slot) in slots) child.Arrange(slot);
        return final;
    }
}
