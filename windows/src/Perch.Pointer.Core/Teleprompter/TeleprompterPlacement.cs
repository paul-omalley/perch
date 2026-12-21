using System.Globalization;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>A rectangle in screen pixels with a top-left origin (Windows' own), so placement is tested with no WPF.</summary>
public readonly record struct Frame(double X, double Y, double Width, double Height)
{
    public double Right => X + Width;
    public double Bottom => Y + Height;
    public double MidX => X + Width / 2;
    public Frame Offset(double dx, double dy) => new(X + dx, Y + dy, Width, Height);

    public Frame? Intersection(Frame o)
    {
        double x = Math.Max(X, o.X), y = Math.Max(Y, o.Y), r = Math.Min(Right, o.Right), b = Math.Min(Bottom, o.Bottom);
        return r > x && b > y ? new Frame(x, y, r - x, b - y) : null;
    }
}

/// <summary>
/// Where the teleprompter window goes (a port of TeleprompterPlacement.swift, with Windows' top-left origin: the Mac's "maxY" top is Y here). The window
/// remembers a frame per display; a remembered frame is always clamped onto the display it is shown on, so it can never be left off screen.
/// </summary>
public static class TeleprompterPlacement
{
    public const double MinWidth = 240, MinHeight = 120, DefaultWidth = 720, DefaultHeight = 320;

    /// <summary>The window centred at the top of the display's work area: where the camera is on a laptop.</summary>
    public static Frame TopCentre(double width, double height, Frame visible)
    {
        var w = Math.Min(Math.Max(width, MinWidth), visible.Width);
        var h = Math.Min(Math.Max(height, MinHeight), visible.Height);
        return new Frame(Math.Round(visible.MidX - w / 2, MidpointRounding.AwayFromZero), visible.Y, w, h);
    }

    /// <summary>The first frame on a display: under the camera when snapping, otherwise centred a little below the top.</summary>
    public static Frame DefaultFrame(Frame visible, bool snapToTop)
    {
        var top = TopCentre(DefaultWidth, DefaultHeight, visible);
        if (snapToTop) return top;
        return Clamp(top.Offset(0, Math.Round(visible.Height * 0.08, MidpointRounding.AwayFromZero)), visible);
    }

    /// <summary>The frame moved (and if need be shrunk, never below the minimum unless the display is smaller) so all of it is on the display.</summary>
    public static Frame Clamp(Frame frame, Frame visible)
    {
        var w = Math.Min(Math.Max(frame.Width, MinWidth), visible.Width);
        var h = Math.Min(Math.Max(frame.Height, MinHeight), visible.Height);
        var x = Math.Min(Math.Max(frame.X, visible.X), visible.Right - w);
        var y = Math.Min(Math.Max(frame.Y, visible.Y), visible.Bottom - h);
        return new Frame(x, y, w, h);
    }

    /// <summary>The index of the display that holds the largest part of the frame, or null when it is on none of them.</summary>
    public static int? BestDisplay(Frame frame, IReadOnlyList<Frame> visibles)
    {
        int? best = null; double bestArea = 0;
        for (var i = 0; i < visibles.Count; i++)
        {
            if (frame.Intersection(visibles[i]) is not { } r) continue;
            var area = r.Width * r.Height;
            if (best == null || area > bestArea) { best = i; bestArea = area; }
        }
        return best;
    }

    /// <summary>The frame to show on a display: the remembered one clamped onto it (moved under the camera, keeping its size, when snapping), or the default.</summary>
    public static Frame Restore(Frame? saved, Frame visible, bool snapToTop)
    {
        if (saved is not { } s || !IsUsable(s)) return DefaultFrame(visible, snapToTop);
        return snapToTop ? TopCentre(s.Width, s.Height, visible) : Clamp(s, visible);
    }

    /// <summary>A frame as text for the preferences ("x,y,w,h"), and back. Anything that does not read as four finite numbers is null.</summary>
    public static string Encode(Frame f) => string.Join(",", new[] { f.X, f.Y, f.Width, f.Height }.Select(v => v.ToString("R", CultureInfo.InvariantCulture)));

    public static Frame? Decode(string text)
    {
        var parts = text.Split(',').Select(p => double.TryParse(p.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? (double?)d : null).ToList();
        if (parts.Count != 4 || parts.Any(p => p is null || !double.IsFinite(p.Value))) return null;
        var r = new Frame(parts[0]!.Value, parts[1]!.Value, parts[2]!.Value, parts[3]!.Value);
        return IsUsable(r) ? r : null;
    }

    private static bool IsUsable(Frame r) => double.IsFinite(r.X) && double.IsFinite(r.Y) && double.IsFinite(r.Width) && double.IsFinite(r.Height) && r.Width > 0 && r.Height > 0;
}
