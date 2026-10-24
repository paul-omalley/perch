using System.Windows;
using System.Windows.Controls;
using Perch.Platform.Ui;
using Slider = System.Windows.Controls.Slider;

namespace Perch.Pointer.Pages;

/// <summary>
/// Rows that use the width they are given. The shared slider row has a fixed 200 pixel slider, which leaves the right half of a wide
/// window empty; here the label takes the left share and the slider stretches across the right, with its value beside it (click it to type one).
/// </summary>
internal static class PageRows
{
    public static Grid Slider(string title, string? description, double min, double max, double value, Action<double> changed,
                              Func<double, string>? format = null, double step = 0, string? unit = null)
    {
        format ??= v => v.ToString("0.##");
        var g = new Grid { MinHeight = 38 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(4, GridUnitType.Star), MinWidth = 160 });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(5, GridUnitType.Star), MinWidth = 220 });
        var left = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 16, 0) };
        left.Children.Add(Ui.Text(title, 14));
        if (!string.IsNullOrEmpty(description)) left.Children.Add(Ui.Text(description!, 12, null, secondary: true).WithMargin(0, 2, 0, 0));
        Grid.SetColumn(left, 0);

        var slider = new Slider { Minimum = min, Maximum = max, Value = Math.Clamp(value, min, max), HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Center };
        if (step > 0) { slider.TickFrequency = step; slider.IsSnapToTickEnabled = true; }
        // The value is a click-to-type field of one fixed width, so the rows line up and the field does not move when it opens for typing.
        var label = TypableSlider.Field(slider, title, format, step, 120, unit);
        label.Margin = new Thickness(12, 0, 0, 0);
        slider.ValueChanged += (_, e) => changed(e.NewValue);
        var right = new Grid { VerticalAlignment = VerticalAlignment.Center };
        right.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        right.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(slider, 0); Grid.SetColumn(label, 1);
        right.Children.Add(slider); right.Children.Add(label);
        Grid.SetColumn(right, 1);
        g.Children.Add(left); g.Children.Add(right);
        Ui.StackWhenNarrow(g, left, right);
        return g;
    }
}
