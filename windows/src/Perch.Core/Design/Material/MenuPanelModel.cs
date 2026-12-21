namespace Perch.Core.Design.Material;

public static class MenuPanelMetrics
{
    public const double Width = 340;
    public const double RowHeight = 44;
    public const double RowHeightWithDetail = 56;
    public const double RowCorner = 12;
    public const double Corner = 16;
    public const double Padding = 8;
    public const double SectionGap = 8;
    public const double IconSize = 20;
    public const double LeadingSpace = 12;
    public const double TrailingSpace = 12;
    public const double BetweenSpace = 12;
    public const double ShadowMargin = 14;
}

public sealed record RectD(double X, double Y, double Width, double Height)
{
    public double Left => X;
    public double Top => Y;
    public double Right => X + Width;
    public double Bottom => Y + Height;
}

/// <summary>Navigation stack for drill-in subpages in the popup tray panel.</summary>
public sealed class MenuPanelNavigation
{
    private readonly List<string> path = new();
    public IReadOnlyList<string> Path => path;
    public string? Current => path.Count == 0 ? null : path[^1];

    public void Open(string pageId)
    {
        if (Current == pageId) return;
        path.Add(pageId);
    }

    public bool Back()
    {
        if (path.Count == 0) return false;
        path.RemoveAt(path.Count - 1);
        return true;
    }

    public bool Escape() => Back();

    public void Reset() => path.Clear();

    public void Reconcile(IReadOnlySet<string> existingPages)
    {
        for (var i = 0; i < path.Count; i++)
        {
            if (!existingPages.Contains(path[i]))
            {
                path.RemoveRange(i, path.Count - i);
                return;
            }
        }
    }
}

/// <summary>Roving focus helper for tray panel rows across live refreshes.</summary>
public static class MenuPanelFocus
{
    public static int Move(int current, int delta, int count)
    {
        if (count <= 0) return -1;
        if (current < 0) return delta >= 0 ? 0 : count - 1;
        return ((current + delta) % count + count) % count;
    }

    public static string? Survivor(string? previousId, IReadOnlyList<string> ids)
    {
        if (ids.Count == 0) return null;
        if (previousId != null && ids.Contains(previousId)) return previousId;
        return ids[0];
    }
}

/// <summary>Places the WPF tray panel anchored near the notification area on any monitor/taskbar edge.</summary>
public static class WindowsTrayPlacement
{
    public const double Gap = 4;
    public const double Margin = 8;

    public static (double Left, double Top) Place(
        double panelWidth, double panelHeight,
        RectD anchor, RectD screenBounds, RectD workArea)
    {
        double left, top;
        var anchorCenterX = anchor.X + anchor.Width / 2.0;
        var anchorCenterY = anchor.Y + anchor.Height / 2.0;

        double minLeft = workArea.Left + Margin;
        double maxLeft = Math.Max(minLeft, workArea.Right - Margin - panelWidth);
        double minTop = workArea.Top + Margin;
        double maxTop = Math.Max(minTop, workArea.Bottom - Margin - panelHeight);

        if (workArea.Bottom < screenBounds.Bottom)
        {
            // Taskbar at bottom.
            left = anchorCenterX - panelWidth / 2.0;
            top = workArea.Bottom - Gap - panelHeight;
            maxTop = Math.Max(minTop, workArea.Bottom - Gap - panelHeight);
        }
        else if (workArea.Top > screenBounds.Top)
        {
            // Taskbar at top.
            left = anchorCenterX - panelWidth / 2.0;
            top = workArea.Top + Gap;
            minTop = workArea.Top + Gap;
            maxTop = Math.Max(minTop, workArea.Bottom - Margin - panelHeight);
        }
        else if (workArea.Left > screenBounds.Left)
        {
            // Taskbar at left.
            left = workArea.Left + Gap;
            top = anchorCenterY - panelHeight / 2.0;
            minLeft = workArea.Left + Gap;
            maxLeft = Math.Max(minLeft, workArea.Right - Margin - panelWidth);
        }
        else if (workArea.Right < screenBounds.Right)
        {
            // Taskbar at right.
            left = workArea.Right - Gap - panelWidth;
            top = anchorCenterY - panelHeight / 2.0;
            maxLeft = Math.Max(minLeft, workArea.Right - Gap - panelWidth);
        }
        else
        {
            left = anchorCenterX - panelWidth / 2.0;
            top = workArea.Bottom - Gap - panelHeight;
            maxTop = Math.Max(minTop, workArea.Bottom - Gap - panelHeight);
        }

        left = Math.Clamp(left, minLeft, maxLeft);
        top = Math.Clamp(top, minTop, maxTop);
        return (left, top);
    }
}

public static class TitleBarDoubleClick
{
    public static bool ToggleMaximize(bool isMaximized, bool canMaximize, out bool nextMaximized)
    {
        nextMaximized = isMaximized;
        if (!canMaximize) return false;
        nextMaximized = !isMaximized;
        return true;
    }
}
