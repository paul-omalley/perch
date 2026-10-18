using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using Perch.Keyboards.Core;

namespace Perch.Keyboards;

/// <summary>
/// A flat picture of a keyboard for Home and the sidebar, drawn from its definition (the same key rectangles the Keys page uses), so it never needs the keyboard
/// to be connected, and never reads it. Light: one polygon per half and one rectangle per key. Theme brushes only, so it suits light and dark.
/// </summary>
internal static class KeyboardArt
{
    private const double Unit = 20, Rim = 0.42 * Unit, Margin = Rim + 3;

    /// <summary>A fresh element of the requested height (width follows the keyboard's shape). Null if the definition has no keys.</summary>
    public static FrameworkElement? Build(ViaDefinition definition, IReadOnlyList<int> options, double height)
    {
        var keys = definition.VisibleKeys(options);
        if (keys.Count == 0) return null;
        var picture = KeyboardGeometry.Fit(keys, 100000, 0, padding: Margin, minUnit: Unit, maxUnit: Unit);
        var box = ViaDefinition.Bounds(keys);
        var canvas = new Canvas { Width = picture.Width, Height = picture.Height, IsHitTestVisible = false };

        // The body: a plate behind each half (and the pod, if the board has one).
        foreach (var group in KeyboardGeometry.Groups(keys))
        {
            var hull = KeyboardGeometry.ConvexHull(group.SelectMany(k => k.Corners()));
            if (hull.Count < 3) continue;
            var plate = new Polygon
            {
                Points = new PointCollection(hull.Select(p => new Point(Margin + (p.X - box.X) * Unit, Margin + (p.Y - box.Y) * Unit))),
                StrokeThickness = Rim * 2, StrokeLineJoin = PenLineJoin.Round, Opacity = 0.3,
            };
            plate.SetResourceReference(Shape.FillProperty, "TextFillColorSecondaryBrush");
            plate.SetResourceReference(Shape.StrokeProperty, "TextFillColorSecondaryBrush");
            canvas.Children.Add(plate);
        }

        foreach (var shape in picture.Shapes)
        {
            var cap = new Rectangle { Width = shape.Width, Height = shape.Height, RadiusX = Unit * 0.14, RadiusY = Unit * 0.14, StrokeThickness = 0.8 };
            cap.SetResourceReference(Shape.FillProperty, "CardBackgroundFillColorDefaultBrush");
            cap.SetResourceReference(Shape.StrokeProperty, "CardStrokeColorDefaultBrush");
            Canvas.SetLeft(cap, shape.CenterX - shape.Width / 2);
            Canvas.SetTop(cap, shape.CenterY - shape.Height / 2);
            cap.RenderTransformOrigin = new Point(0.5, 0.5);
            if (shape.Angle != 0) cap.RenderTransform = new RotateTransform(shape.Angle);
            canvas.Children.Add(cap);
        }
        return new Viewbox { Child = canvas, Height = height, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.Both, IsHitTestVisible = false };
    }
}
