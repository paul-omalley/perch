using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using Perch.Pointer.Core;

using Geometry = System.Windows.Media.Geometry;
using Path = System.Windows.Shapes.Path;

namespace Perch.Pointer.Overlay;

/// <summary>
/// How the cursor ring is drawn, in one place: the real ring window and the preview on the Effects page both call this, so the preview is the ring and not a
/// picture of one. The outline is worked out by <see cref="RingMath"/> and drawn as a polygon, so the 3D tilt of a click is a real perspective turn.
/// </summary>
internal static class RingArtwork
{
    public static Color Mix(Color c, double alpha) => Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), c.R, c.G, c.B);

    /// <summary>The blur behind a ring with a glow, or none.</summary>
    public static void ConfigureHalo(Path halo, RingSettings s)
    {
        halo.Effect = s.Glow > 0 ? new BlurEffect { Radius = Math.Max(s.Glow * 0.55, 1), RenderingBias = RenderingBias.Performance } : null;
        halo.Visibility = s.Glow > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    /// <summary>Draw the ring at the given scale and tilt (degrees), in the given colour, centred on (<paramref name="cx"/>, <paramref name="cy"/>).</summary>
    public static void Draw(Path line, Path halo, RingSettings s, double cx, double cy, double scale, double tilt, Color colour, double pulse)
    {
        var radius = s.Diameter / 2 * Math.Max(scale, 0.05) * Math.Max(pulse, 0.05);
        var outline = RingMath.Tilt(RingMath.Outline(s.Shape, radius), tilt, RingMath.PerspectiveDistance(radius));
        var geometry = Polygon(outline, cx, cy);
        line.Data = geometry;
        line.Stroke = new SolidColorBrush(colour);
        line.StrokeThickness = s.Thickness;
        line.StrokeLineJoin = PenLineJoin.Round;
        line.StrokeDashArray = s.Style == RingStyle.Dashed ? new DoubleCollection { RingMath.DashLength, RingMath.DashGap } : null;
        line.StrokeDashCap = PenLineCap.Round;
        line.Fill = s.Fill > 0 ? new SolidColorBrush(Mix(colour, s.Fill)) : null;
        if (s.Glow > 0)
        {
            halo.Data = geometry;
            halo.Stroke = new SolidColorBrush(Mix(colour, 0.9));
            halo.StrokeThickness = s.Thickness + s.Glow * 0.5;
            halo.StrokeLineJoin = PenLineJoin.Round;
        }
    }

    public static Geometry Polygon(PointD[] pts, double cx, double cy)
    {
        var figure = new PathFigure { StartPoint = new Point(cx + pts[0].X, cy + pts[0].Y), IsClosed = true, IsFilled = true };
        figure.Segments.Add(new PolyLineSegment(pts.Skip(1).Select(p => new Point(cx + p.X, cy + p.Y)), true) { IsSmoothJoin = true });
        var g = new PathGeometry();
        g.Figures.Add(figure);
        g.Freeze();
        return g;
    }

    /// <summary>One ripple of a ring spreading out and fading. <paramref name="progress"/> runs from 0 to 1 (at 1 it is hidden).</summary>
    public static void DrawRipple(Path ripple, RingSettings s, double cx, double cy, double progress, Color colour, double startScale)
    {
        if (progress >= 1) { ripple.Visibility = Visibility.Collapsed; return; }
        ripple.Visibility = Visibility.Visible;
        var radius = s.Diameter / 2 * (startScale + (1.8 - startScale) * (1 - Math.Pow(1 - progress, 3)));
        ripple.Data = Polygon(RingMath.Outline(s.Shape, radius), cx, cy);
        ripple.Stroke = new SolidColorBrush(Mix(colour, 0.7 * (1 - progress)));
        ripple.StrokeThickness = Math.Max(s.Thickness * (1 - progress * 0.6), 0.5);
    }
}
