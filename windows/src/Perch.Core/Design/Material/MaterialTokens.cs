namespace Perch.Core.Design.Material;

/// <summary>Material 3 Expressive corner radius scale.</summary>
public enum MaterialCorner
{
    None, ExtraSmall, Small, Medium, Large, LargeIncreased, ExtraLarge, ExtraLargeIncreased, ExtraExtraLarge, Full,
}

public static class MaterialCorners
{
    public static double Radius(this MaterialCorner corner, double height) => corner switch
    {
        MaterialCorner.None => 0,
        MaterialCorner.ExtraSmall => 4,
        MaterialCorner.Small => 8,
        MaterialCorner.Medium => 12,
        MaterialCorner.Large => 16,
        MaterialCorner.LargeIncreased => 20,
        MaterialCorner.ExtraLarge => 28,
        MaterialCorner.ExtraLargeIncreased => 32,
        MaterialCorner.ExtraExtraLarge => 48,
        MaterialCorner.Full => height / 2.0,
        _ => 0,
    };
}

public static class MaterialPressMorph
{
    public static double PressedRadius(double radius) => radius switch
    {
        >= 28 => 20,
        >= 20 => 16,
        >= 16 => 12,
        >= 12 => 8,
        >= 8 => 4,
        _ => 4,
    };
}

public static class MaterialStateLayer
{
    public const double Hover = 0.08;
    public const double Focus = 0.10;
    public const double Pressed = 0.10;
    public const double Dragged = 0.16;
    public const double FocusRingThickness = 3.0;
    public const double FocusRingOffset = 2.0;

    /// <summary>Pressed beats focus beats hover; state layers never stack.</summary>
    public static double Opacity(bool hovered, bool focused, bool pressed) =>
        pressed ? Pressed : focused ? Focus : hovered ? Hover : 0.0;

    public static DesignColour Layered(DesignColour content, DesignColour container, double opacity) =>
        opacity <= 0 ? container : new DesignColour(content.R, content.G, content.B, opacity).Over(container);
}

/// <summary>Logical Perch UI roles mapped onto Material 3 roles.</summary>
public static class PerchRoles
{
    public const MaterialRole Window = MaterialRole.Surface;
    public const MaterialRole Card = MaterialRole.SurfaceContainer;
    public const MaterialRole Floating = MaterialRole.SurfaceContainerHigh;
    public const MaterialRole PrimaryText = MaterialRole.OnSurface;
    public const MaterialRole SecondaryText = MaterialRole.OnSurfaceVariant;
    public const MaterialRole TertiaryText = MaterialRole.OnSurfaceVariant;
    public const MaterialRole Accent = MaterialRole.Primary;
    public const MaterialRole FocusRing = MaterialRole.Secondary;
    public const MaterialRole StrongEdge = MaterialRole.Outline;
    public const MaterialRole QuietEdge = MaterialRole.OutlineVariant;
    public const MaterialRole ErrorText = MaterialRole.Error;
}

public enum MaterialTypeRole
{
    DisplayLarge, DisplayMedium, DisplaySmall,
    HeadlineLarge, HeadlineMedium, HeadlineSmall,
    TitleLarge, TitleMedium, TitleSmall,
    BodyLarge, BodyMedium, BodySmall,
    LabelLarge, LabelMedium, LabelSmall,
}

public readonly record struct MaterialTextStyle(double Size, double LineHeight, double Tracking, int Weight, int EmphasisedWeight)
{
    public static MaterialTextStyle Style(MaterialTypeRole role, bool emphasised = false, double minimumSize = 12)
    {
        var row = role switch
        {
            MaterialTypeRole.DisplayLarge => (57.0, 64.0, -0.25, 400, 500),
            MaterialTypeRole.DisplayMedium => (45.0, 52.0, 0.0, 400, 500),
            MaterialTypeRole.DisplaySmall => (36.0, 44.0, 0.0, 400, 500),
            MaterialTypeRole.HeadlineLarge => (32.0, 40.0, 0.0, 400, 500),
            MaterialTypeRole.HeadlineMedium => (28.0, 36.0, 0.0, 400, 500),
            MaterialTypeRole.HeadlineSmall => (24.0, 32.0, 0.0, 400, 500),
            MaterialTypeRole.TitleLarge => (22.0, 28.0, 0.0, 400, 500),
            MaterialTypeRole.TitleMedium => (16.0, 24.0, 0.15, 500, 700),
            MaterialTypeRole.TitleSmall => (14.0, 20.0, 0.1, 500, 700),
            MaterialTypeRole.BodyLarge => (16.0, 24.0, 0.5, 400, 500),
            MaterialTypeRole.BodyMedium => (14.0, 20.0, 0.25, 400, 500),
            MaterialTypeRole.BodySmall => (12.0, 16.0, 0.4, 400, 500),
            MaterialTypeRole.LabelLarge => (14.0, 20.0, 0.1, 500, 700),
            MaterialTypeRole.LabelMedium => (12.0, 16.0, 0.5, 500, 700),
            _ => (11.0, 16.0, 0.5, 500, 700),
        };
        return new MaterialTextStyle(Math.Max(row.Item1, minimumSize), row.Item2, row.Item3, emphasised ? row.Item5 : row.Item4, row.Item5);
    }
}

public static class MaterialTypeMapping
{
    public static MaterialTypeRole RoleFor(string legacyName) => legacyName switch
    {
        "largeTitle" => MaterialTypeRole.HeadlineMedium,
        "title" => MaterialTypeRole.HeadlineSmall,
        "title2" => MaterialTypeRole.TitleLarge,
        "title3" => MaterialTypeRole.TitleMedium,
        "headline" => MaterialTypeRole.TitleSmall,
        "body" => MaterialTypeRole.BodyMedium,
        _ => MaterialTypeRole.BodySmall,
    };
}

public enum MaterialMotionToken
{
    FastSpatial, DefaultSpatial, SlowSpatial,
    FastEffects, DefaultEffects, SlowEffects,
}

public readonly record struct MaterialSpring(double Stiffness, double DampingRatio)
{
    public double ResponseSeconds => 2.0 * Math.PI / Math.Sqrt(Stiffness);

    public static MaterialSpring Spring(MaterialMotionToken token) => token switch
    {
        MaterialMotionToken.FastSpatial => new(800, 0.6),
        MaterialMotionToken.DefaultSpatial => new(380, 0.8),
        MaterialMotionToken.SlowSpatial => new(200, 0.8),
        MaterialMotionToken.FastEffects => new(3800, 1.0),
        MaterialMotionToken.DefaultEffects => new(1600, 1.0),
        _ => new(800, 1.0),
    };
}
