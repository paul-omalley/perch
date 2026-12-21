namespace Perch.Core.Design.Material;

/// <summary>Every Material 3 colour role Perch uses (exact macOS MaterialRole order).</summary>
public enum MaterialRole
{
    Primary, OnPrimary, PrimaryContainer, OnPrimaryContainer,
    Secondary, OnSecondary, SecondaryContainer, OnSecondaryContainer,
    Tertiary, OnTertiary, TertiaryContainer, OnTertiaryContainer,
    Error, OnError, ErrorContainer, OnErrorContainer,
    Surface, OnSurface, SurfaceVariant, OnSurfaceVariant,
    SurfaceDim, SurfaceBright,
    SurfaceContainerLowest, SurfaceContainerLow, SurfaceContainer, SurfaceContainerHigh, SurfaceContainerHighest,
    Outline, OutlineVariant,
    InverseSurface, InverseOnSurface, InversePrimary,
    Scrim, Shadow,
}

public enum MaterialContrast
{
    Standard,
    Medium,
    High,
}

public enum MaterialVariant
{
    Vivid,
    TonalSpot,
}

/// <summary>The Appearance palette style setting (matching Mac PaletteStyle).</summary>
public enum PaletteStyle
{
    Vivid,
    Soft,
}

public static class PaletteStyles
{
    public const PaletteStyle Default = PaletteStyle.Vivid;
    public static readonly IReadOnlyList<PaletteStyle> All = new[] { PaletteStyle.Vivid, PaletteStyle.Soft };

    public static MaterialVariant Variant(PaletteStyle style) => style == PaletteStyle.Soft ? MaterialVariant.TonalSpot : MaterialVariant.Vivid;
    public static string Id(PaletteStyle style) => style == PaletteStyle.Soft ? "soft" : "vivid";
    public static string Title(PaletteStyle style) => style == PaletteStyle.Soft ? "Soft" : "Vivid";
    public static string? StoredValue(PaletteStyle style) => style == Default ? null : Id(style);

    public static PaletteStyle Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return Default;
        return text.Trim().ToLowerInvariant() switch
        {
            "soft" or "tonalspot" => PaletteStyle.Soft,
            _ => PaletteStyle.Vivid,
        };
    }
}

/// <summary>The colour seed choices (matching Mac ColourSeed).</summary>
public enum ColourSeed
{
    PerchGreen,
    SystemAccent,
    Violet,
    Ocean,
    Amber,
    Rose,
}

public static class ColourSeeds
{
    public const uint PerchGreenHex = 0x4BB04A;
    public const ColourSeed Default = ColourSeed.PerchGreen;

    public static readonly IReadOnlyList<ColourSeed> All = new[]
    {
        ColourSeed.PerchGreen, ColourSeed.SystemAccent, ColourSeed.Violet, ColourSeed.Ocean, ColourSeed.Amber, ColourSeed.Rose,
    };

    public static readonly IReadOnlyList<uint> PresetSeedHexes = new uint[]
    {
        0x4BB04A, 0x006494, 0xFFC107, 0x984061, 0x6750A4,
    };

    public static string Id(ColourSeed seed) => seed switch
    {
        ColourSeed.SystemAccent => "systemAccent",
        ColourSeed.Violet => "violet",
        ColourSeed.Ocean => "ocean",
        ColourSeed.Amber => "amber",
        ColourSeed.Rose => "rose",
        _ => "perchGreen",
    };

    public static string Title(ColourSeed seed) => seed switch
    {
        ColourSeed.SystemAccent => "System accent",
        ColourSeed.Violet => "Violet",
        ColourSeed.Ocean => "Ocean",
        ColourSeed.Amber => "Amber",
        ColourSeed.Rose => "Rose",
        _ => "Perch green",
    };

    public static uint? FixedHex(ColourSeed seed) => seed switch
    {
        ColourSeed.PerchGreen => 0x4BB04A,
        ColourSeed.Violet => 0x6750A4,
        ColourSeed.Ocean => 0x006494,
        ColourSeed.Amber => 0xFFC107,
        ColourSeed.Rose => 0x984061,
        _ => null,
    };

    public static DesignColour Resolve(ColourSeed seed, DesignColour? systemAccent) =>
        FixedHex(seed) is { } hex ? DesignColour.FromHex(hex) : (systemAccent ?? DesignColour.FromHex(PerchGreenHex));

    public static ColourSeed Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return Default;
        return text.Trim().ToLowerInvariant() switch
        {
            "systemaccent" or "system" => ColourSeed.SystemAccent,
            "violet" => ColourSeed.Violet,
            "ocean" => ColourSeed.Ocean,
            "amber" => ColourSeed.Amber,
            "rose" => ColourSeed.Rose,
            _ => ColourSeed.PerchGreen,
        };
    }
}

/// <summary>A full 34-role Material 3 colour scheme generated from one seed colour.</summary>
public sealed class MaterialScheme : IEquatable<MaterialScheme>
{
    public static readonly IReadOnlyList<MaterialRole> AllRoles = Enum.GetValues<MaterialRole>();
    private readonly Dictionary<MaterialRole, DesignColour> colours;

    private MaterialScheme(Dictionary<MaterialRole, DesignColour> colours) { this.colours = colours; }

    public DesignColour this[MaterialRole role] => colours[role];

    public static MaterialScheme Make(DesignColour seed, bool dark, MaterialContrast contrast, MaterialVariant variant = MaterialVariant.Vivid)
    {
        var resolver = new MaterialSchemeResolver(seed.ToArgb(), dark, Level(contrast), variant);
        var map = new Dictionary<MaterialRole, DesignColour>(AllRoles.Count);
        foreach (var role in AllRoles) map[role] = DesignColour.FromHex(resolver.Argb(role) & 0xFF_FFFFu);
        return new MaterialScheme(map);
    }

    public static MaterialScheme Make(ColourSeed seed, DesignColour? systemAccent, bool dark, bool increaseContrast, PaletteStyle style) =>
        Make(ColourSeeds.Resolve(seed, systemAccent), dark, increaseContrast ? MaterialContrast.High : MaterialContrast.Standard, PaletteStyles.Variant(style));

    private static double Level(MaterialContrast contrast) => contrast switch
    {
        MaterialContrast.Medium => 0.5,
        MaterialContrast.High => 1.0,
        _ => 0.0,
    };

    public bool Equals(MaterialScheme? other)
    {
        if (other == null) return false;
        foreach (var role in AllRoles)
            if (!colours[role].Equals(other.colours[role])) return false;
        return true;
    }

    public override bool Equals(object? obj) => Equals(obj as MaterialScheme);
    public override int GetHashCode() => colours[MaterialRole.Primary].GetHashCode();
}

internal readonly record struct MaterialContrastCurve(double Low, double Normal, double Medium, double High)
{
    public double Value(double level)
    {
        if (level <= -1) return Low;
        if (level < 0) return MaterialMaths.Lerp(Low, Normal, level + 1);
        if (level < 0.5) return MaterialMaths.Lerp(Normal, Medium, level / 0.5);
        if (level < 1) return MaterialMaths.Lerp(Medium, High, (level - 0.5) / 0.5);
        return High;
    }
}

internal enum MaterialPaletteName { Primary, Secondary, Tertiary, Neutral, NeutralVariant, Error }

internal sealed class MaterialRoleRule
{
    public required MaterialPaletteName Palette { get; init; }
    public required Func<bool, double, double> Tone { get; init; }
    public bool IsBackground { get; init; }
    public Func<bool, MaterialRole>? Background { get; init; }
    public MaterialContrastCurve? ContrastCurve { get; init; }
    public (MaterialRole Container, MaterialRole Accent)? DeltaPair { get; init; }

    public static MaterialRoleRule For(MaterialRole role)
    {
        static MaterialRole HighestSurface(bool dark) => dark ? MaterialRole.SurfaceBright : MaterialRole.SurfaceDim;
        var accentCurve = new MaterialContrastCurve(3, 4.5, 7, 7);
        var onAccentCurve = new MaterialContrastCurve(4.5, 7, 11, 21);
        var containerCurve = new MaterialContrastCurve(1, 1, 3, 4.5);
        var onContainerCurve = new MaterialContrastCurve(3, 4.5, 7, 11);
        static Func<bool, double, double> Fixed(double dark, double light) => (isDark, _) => isDark ? dark : light;
        static Func<bool, double, double> Curved(MaterialContrastCurve? dark, MaterialContrastCurve? light, double darkTone = 0, double lightTone = 0) =>
            (isDark, level) => isDark ? (dark?.Value(level) ?? darkTone) : (light?.Value(level) ?? lightTone);
        MaterialRoleRule Accent(MaterialPaletteName p, MaterialRole container, MaterialRole me) => new()
        {
            Palette = p, Tone = Fixed(80, 40), IsBackground = true, Background = HighestSurface,
            ContrastCurve = accentCurve, DeltaPair = (container, me),
        };
        MaterialRoleRule OnAccent(MaterialPaletteName p, MaterialRole on) => new()
        {
            Palette = p, Tone = Fixed(20, 100), Background = _ => on, ContrastCurve = onAccentCurve,
        };
        MaterialRoleRule Container(MaterialPaletteName p, MaterialRole accent) => new()
        {
            Palette = p, Tone = Fixed(30, 90), IsBackground = true, Background = HighestSurface,
            ContrastCurve = containerCurve, DeltaPair = (role, accent),
        };
        MaterialRoleRule OnContainer(MaterialPaletteName p, MaterialRole on) => new()
        {
            Palette = p, Tone = Fixed(90, 30), Background = _ => on, ContrastCurve = onContainerCurve,
        };
        static MaterialRoleRule SurfaceTone(Func<bool, double, double> tone) => new() { Palette = MaterialPaletteName.Neutral, Tone = tone, IsBackground = true };

        return role switch
        {
            MaterialRole.Primary => Accent(MaterialPaletteName.Primary, MaterialRole.PrimaryContainer, role),
            MaterialRole.OnPrimary => OnAccent(MaterialPaletteName.Primary, MaterialRole.Primary),
            MaterialRole.PrimaryContainer => Container(MaterialPaletteName.Primary, MaterialRole.Primary),
            MaterialRole.OnPrimaryContainer => OnContainer(MaterialPaletteName.Primary, MaterialRole.PrimaryContainer),
            MaterialRole.Secondary => Accent(MaterialPaletteName.Secondary, MaterialRole.SecondaryContainer, role),
            MaterialRole.OnSecondary => OnAccent(MaterialPaletteName.Secondary, MaterialRole.Secondary),
            MaterialRole.SecondaryContainer => Container(MaterialPaletteName.Secondary, MaterialRole.Secondary),
            MaterialRole.OnSecondaryContainer => OnContainer(MaterialPaletteName.Secondary, MaterialRole.SecondaryContainer),
            MaterialRole.Tertiary => Accent(MaterialPaletteName.Tertiary, MaterialRole.TertiaryContainer, role),
            MaterialRole.OnTertiary => OnAccent(MaterialPaletteName.Tertiary, MaterialRole.Tertiary),
            MaterialRole.TertiaryContainer => Container(MaterialPaletteName.Tertiary, MaterialRole.Tertiary),
            MaterialRole.OnTertiaryContainer => OnContainer(MaterialPaletteName.Tertiary, MaterialRole.TertiaryContainer),
            MaterialRole.Error => Accent(MaterialPaletteName.Error, MaterialRole.ErrorContainer, role),
            MaterialRole.OnError => OnAccent(MaterialPaletteName.Error, MaterialRole.Error),
            MaterialRole.ErrorContainer => Container(MaterialPaletteName.Error, MaterialRole.Error),
            MaterialRole.OnErrorContainer => OnContainer(MaterialPaletteName.Error, MaterialRole.ErrorContainer),

            MaterialRole.Surface => SurfaceTone(Fixed(6, 98)),
            MaterialRole.SurfaceDim => SurfaceTone(Curved(null, new MaterialContrastCurve(87, 87, 80, 75), 6)),
            MaterialRole.SurfaceBright => SurfaceTone(Curved(new MaterialContrastCurve(24, 24, 29, 34), null, 0, 98)),
            MaterialRole.SurfaceContainerLowest => SurfaceTone(Curved(new MaterialContrastCurve(4, 4, 2, 0), null, 0, 100)),
            MaterialRole.SurfaceContainerLow => SurfaceTone(Curved(new MaterialContrastCurve(10, 10, 11, 12), new MaterialContrastCurve(96, 96, 96, 95))),
            MaterialRole.SurfaceContainer => SurfaceTone(Curved(new MaterialContrastCurve(12, 12, 16, 20), new MaterialContrastCurve(94, 94, 92, 90))),
            MaterialRole.SurfaceContainerHigh => SurfaceTone(Curved(new MaterialContrastCurve(17, 17, 21, 25), new MaterialContrastCurve(92, 92, 88, 85))),
            MaterialRole.SurfaceContainerHighest => SurfaceTone(Curved(new MaterialContrastCurve(22, 22, 26, 30), new MaterialContrastCurve(90, 90, 84, 80))),
            MaterialRole.OnSurface => new MaterialRoleRule
            {
                Palette = MaterialPaletteName.Neutral, Tone = Fixed(90, 10), Background = HighestSurface,
                ContrastCurve = new MaterialContrastCurve(4.5, 7, 11, 21),
            },
            MaterialRole.SurfaceVariant => new MaterialRoleRule { Palette = MaterialPaletteName.NeutralVariant, Tone = Fixed(30, 90), IsBackground = true },
            MaterialRole.OnSurfaceVariant => new MaterialRoleRule
            {
                Palette = MaterialPaletteName.NeutralVariant, Tone = Fixed(80, 30), Background = HighestSurface,
                ContrastCurve = new MaterialContrastCurve(3, 4.5, 7, 11),
            },
            MaterialRole.Outline => new MaterialRoleRule
            {
                Palette = MaterialPaletteName.NeutralVariant, Tone = Fixed(60, 50), Background = HighestSurface,
                ContrastCurve = new MaterialContrastCurve(1.5, 3, 4.5, 7),
            },
            MaterialRole.OutlineVariant => new MaterialRoleRule
            {
                Palette = MaterialPaletteName.NeutralVariant, Tone = Fixed(30, 80), Background = HighestSurface,
                ContrastCurve = new MaterialContrastCurve(1, 1, 3, 4.5),
            },
            MaterialRole.InverseSurface => SurfaceTone(Fixed(90, 20)),
            MaterialRole.InverseOnSurface => new MaterialRoleRule
            {
                Palette = MaterialPaletteName.Neutral, Tone = Fixed(20, 95), Background = _ => MaterialRole.InverseSurface,
                ContrastCurve = new MaterialContrastCurve(4.5, 7, 11, 21),
            },
            MaterialRole.InversePrimary => new MaterialRoleRule
            {
                Palette = MaterialPaletteName.Primary, Tone = Fixed(40, 80), Background = _ => MaterialRole.InverseSurface,
                ContrastCurve = new MaterialContrastCurve(3, 4.5, 7, 7),
            },
            _ => new MaterialRoleRule { Palette = MaterialPaletteName.Neutral, Tone = (_, _) => 0 },
        };
    }
}

internal sealed class MaterialSchemeResolver
{
    private readonly bool dark;
    private readonly double contrastLevel;
    private readonly Dictionary<MaterialPaletteName, MaterialTonalPalette> palettes;
    private readonly Dictionary<MaterialRole, double> tones = new();

    public MaterialSchemeResolver(uint seed, bool dark, double contrastLevel, MaterialVariant variant)
    {
        this.dark = dark;
        this.contrastLevel = contrastLevel;
        var hct = MaterialHct.FromArgb(seed);
        var (primaryChroma, neutralChroma, neutralVariantChroma) = variant == MaterialVariant.Vivid
            ? (Math.Max(48.0, hct.Chroma), 4.0, 8.0)
            : (36.0, 6.0, 8.0);
        palettes = new Dictionary<MaterialPaletteName, MaterialTonalPalette>
        {
            [MaterialPaletteName.Primary] = new(hct.Hue, primaryChroma),
            [MaterialPaletteName.Secondary] = new(hct.Hue, 16),
            [MaterialPaletteName.Tertiary] = new(MaterialMaths.SanitizeDegrees(hct.Hue + 60), 24),
            [MaterialPaletteName.Neutral] = new(hct.Hue, neutralChroma),
            [MaterialPaletteName.NeutralVariant] = new(hct.Hue, neutralVariantChroma),
            [MaterialPaletteName.Error] = new(25, 84),
        };
    }

    public uint Argb(MaterialRole role) => palettes[MaterialRoleRule.For(role).Palette].Argb(Tone(role));

    private double Tone(MaterialRole role)
    {
        if (tones.TryGetValue(role, out var cached)) return cached;
        var answer = ComputeTone(role);
        tones[role] = answer;
        return answer;
    }

    private double ComputeTone(MaterialRole role)
    {
        var rule = MaterialRoleRule.For(role);
        var decreasing = contrastLevel < 0;

        if (rule.DeltaPair is { } pair)
        {
            var nearer = MaterialRoleRule.For(pair.Container);
            var farther = MaterialRoleRule.For(pair.Accent);
            const double delta = 10.0;
            var expansionDir = dark ? 1.0 : -1.0;
            var nTone = nearer.Tone(dark, contrastLevel);
            var fTone = farther.Tone(dark, contrastLevel);

            if (rule.Background != null && nearer.ContrastCurve is { } nCurve && farther.ContrastCurve is { } fCurve)
            {
                var bgTone = Tone(rule.Background(dark));
                var nContrast = nCurve.Value(contrastLevel);
                var fContrast = fCurve.Value(contrastLevel);
                if (MaterialToneContrast.Ratio(bgTone, nTone) < nContrast) nTone = ForegroundTone(bgTone, nContrast);
                if (MaterialToneContrast.Ratio(bgTone, fTone) < fContrast) fTone = ForegroundTone(bgTone, fContrast);
                if (decreasing)
                {
                    nTone = ForegroundTone(bgTone, nContrast);
                    fTone = ForegroundTone(bgTone, fContrast);
                }
            }

            if ((fTone - nTone) * expansionDir < delta)
            {
                fTone = MaterialMaths.Clamp(0, 100, nTone + delta * expansionDir);
                if ((fTone - nTone) * expansionDir < delta)
                    nTone = MaterialMaths.Clamp(0, 100, fTone - delta * expansionDir);
            }

            if (50 <= nTone && nTone < 60)
            {
                if (expansionDir > 0) { nTone = 60; fTone = Math.Max(fTone, nTone + delta * expansionDir); }
                else { nTone = 49; fTone = Math.Min(fTone, nTone + delta * expansionDir); }
            }
            else if (50 <= fTone && fTone < 60)
            {
                fTone = expansionDir > 0 ? 60 : 49;
            }

            return role == pair.Container ? nTone : fTone;
        }

        var answer = rule.Tone(dark, contrastLevel);
        if (rule.Background == null || rule.ContrastCurve is not { } curve) return answer;

        var bg = Tone(rule.Background(dark));
        var desired = curve.Value(contrastLevel);
        if (MaterialToneContrast.Ratio(bg, answer) < desired) answer = ForegroundTone(bg, desired);
        if (decreasing) answer = ForegroundTone(bg, desired);
        if (rule.IsBackground && 50 <= answer && answer < 60)
            answer = MaterialToneContrast.Ratio(49, bg) >= desired ? 49 : 60;
        return answer;
    }

    private static double ForegroundTone(double bgTone, double ratio)
    {
        var lighterTone = MaterialToneContrast.LighterUnsafe(bgTone, ratio);
        var darkerTone = MaterialToneContrast.DarkerUnsafe(bgTone, ratio);
        var lighterRatio = MaterialToneContrast.Ratio(lighterTone, bgTone);
        var darkerRatio = MaterialToneContrast.Ratio(darkerTone, bgTone);
        if (Math.Round(bgTone, MidpointRounding.AwayFromZero) < 60)
        {
            var negligible = Math.Abs(lighterRatio - darkerRatio) < 0.1 && lighterRatio < ratio && darkerRatio < ratio;
            return lighterRatio >= ratio || lighterRatio >= darkerRatio || negligible ? lighterTone : darkerTone;
        }
        return darkerRatio >= ratio || darkerRatio >= lighterRatio ? darkerTone : lighterTone;
    }
}
