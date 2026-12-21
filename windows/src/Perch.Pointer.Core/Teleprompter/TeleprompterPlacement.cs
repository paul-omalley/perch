using System.Globalization;

namespace Perch.Pointer.Core.Teleprompter;

public readonly record struct PrompterSize(double Width, double Height);

public readonly record struct PrompterRect(double X, double Y, double Width, double Height)
{
    public double MinX => X;
    public double MinY => Y;
    public double MaxX => X + Width;
    public double MaxY => Y + Height;
    public double MidX => X + Width / 2.0;
    public double MidY => Y + Height / 2.0;
    public bool IsEmpty => Width <= 0 || Height <= 0;

    public static readonly PrompterRect Zero = new(0, 0, 0, 0);

    public PrompterRect OffsetBy(double dx, double dy) => new(X + dx, Y + dy, Width, Height);

    public PrompterRect Intersection(PrompterRect other)
    {
        var x0 = Math.Max(MinX, other.MinX);
        var y0 = Math.Max(MinY, other.MinY);
        var x1 = Math.Min(MaxX, other.MaxX);
        var y1 = Math.Min(MaxY, other.MaxY);
        return x1 > x0 && y1 > y0 ? new PrompterRect(x0, y0, x1 - x0, y1 - y0) : Zero;
    }
}

/// <summary>
/// Pure placement maths for the teleprompter window in Windows screen coordinates (origin at the top left,
/// Y growing downward). Remembered frames are always clamped onto a connected display.
/// </summary>
public static class TeleprompterPlacement
{
    public static readonly PrompterSize MinimumSize = new(240, 120);
    public static readonly PrompterSize DefaultSize = new(720, 320);

    public static PrompterRect TopCentre(PrompterSize size, PrompterRect visible)
    {
        var w = Math.Min(Math.Max(size.Width, MinimumSize.Width), visible.Width);
        var h = Math.Min(Math.Max(size.Height, MinimumSize.Height), visible.Height);
        var x = Math.Round(visible.MidX - w / 2.0);
        return new PrompterRect(x, visible.Y, w, h);
    }

    public static PrompterRect DefaultFrame(PrompterRect visible, bool snapToTop)
    {
        var top = TopCentre(DefaultSize, visible);
        if (snapToTop) return top;
        return Clamp(top.OffsetBy(0, Math.Round(visible.Height * 0.08)), visible);
    }

    public static PrompterRect Clamp(PrompterRect frame, PrompterRect visible)
    {
        var w = Math.Min(Math.Max(frame.Width, MinimumSize.Width), visible.Width);
        var h = Math.Min(Math.Max(frame.Height, MinimumSize.Height), visible.Height);
        var x = Math.Min(Math.Max(frame.MinX, visible.MinX), visible.MaxX - w);
        var y = Math.Min(Math.Max(frame.MinY, visible.MinY), visible.MaxY - h);
        return new PrompterRect(x, y, w, h);
    }

    public static int? BestDisplay(PrompterRect frame, IReadOnlyList<PrompterRect> visibles)
    {
        int? bestIndex = null;
        double bestArea = 0;
        for (var i = 0; i < visibles.Count; i++)
        {
            var r = frame.Intersection(visibles[i]);
            if (r.IsEmpty) continue;
            var area = r.Width * r.Height;
            if (bestIndex == null || area > bestArea)
            {
                bestIndex = i;
                bestArea = area;
            }
        }
        return bestIndex;
    }

    public static PrompterRect Restore(PrompterRect? saved, PrompterRect visible, bool snapToTop)
    {
        if (saved is not { } s || !IsUsable(s))
            return DefaultFrame(visible, snapToTop);
        return snapToTop ? TopCentre(new PrompterSize(s.Width, s.Height), visible) : Clamp(s, visible);
    }

    public static string Encode(PrompterRect frame) =>
        string.Join(",", new[] { frame.MinX, frame.MinY, frame.Width, frame.Height }
            .Select(v => v.ToString("R", CultureInfo.InvariantCulture)));

    public static PrompterRect? Decode(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var parts = text.Split(',');
        if (parts.Length != 4) return null;
        var nums = new double[4];
        for (var i = 0; i < 4; i++)
        {
            if (!double.TryParse(parts[i].Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out nums[i]) || !double.IsFinite(nums[i]))
                return null;
        }
        var r = new PrompterRect(nums[0], nums[1], nums[2], nums[3]);
        return IsUsable(r) ? r : null;
    }

    private static bool IsUsable(PrompterRect r) =>
        double.IsFinite(r.X) && double.IsFinite(r.Y) && double.IsFinite(r.Width) && double.IsFinite(r.Height)
        && r.Width > 0 && r.Height > 0;
}
