namespace Perch.Core.Design.Material;

public enum HomeTileKind { Off, On, Action }

/// <summary>v2.13.0 calmer, shorter quick-action tile metrics (matching HomeMaterial.swift).</summary>
public static class HomeTileMetrics
{
    public const double MinWidth = 156;
    public const int MaxColumns = 6;
    public const double Spacing = 12;
    public const double MinHeight = 86;
    public const double PadLeft = 16;
    public const double PadRight = 14;
    public const double PadVertical = 12;
    public const double RowSpace = 4;
    public const double IconSize = 22;
    public const double PlayMarkSize = 22;
    public const int TitleLineLimit = 3;

    public static double Corner(HomeTileKind kind, bool pressed, bool reduceMotion) =>
        pressed && !reduceMotion ? MaterialCorner.Medium.Radius(MinHeight) : MaterialCorner.Large.Radius(MinHeight);
}

public enum HomeAttentionTone { Conflict, Permission, NewDevice }

public static class HomeAttentionMetrics
{
    public const double Corner = 28;

    public static (MaterialRole Container, MaterialRole Content) Roles(HomeAttentionTone tone) => tone switch
    {
        HomeAttentionTone.Permission => (MaterialRole.ErrorContainer, MaterialRole.OnErrorContainer),
        HomeAttentionTone.NewDevice => (MaterialRole.SecondaryContainer, MaterialRole.OnSecondaryContainer),
        _ => (MaterialRole.TertiaryContainer, MaterialRole.OnTertiaryContainer),
    };
}

public static class HomeHubMetrics
{
    public const double SegmentedGap = 2;
    public const double OuterCorner = 16;
    public const double InnerCorner = 4;
    public const double IconContainerSize = 56;
    public const double IconSize = 26;
    public const double Padding = 20;

    public static (double TopLeft, double TopRight, double BottomRight, double BottomLeft) Corners(int index, int count)
    {
        var top = index == 0 ? OuterCorner : InnerCorner;
        var bottom = index == count - 1 ? OuterCorner : InnerCorner;
        return (top, top, bottom, bottom);
    }
}

public static class HomeGreeting
{
    public static string Text(int hour) => hour switch
    {
        >= 5 and <= 11 => "Good morning",
        >= 12 and <= 17 => "Good afternoon",
        _ => "Good evening",
    };
}
