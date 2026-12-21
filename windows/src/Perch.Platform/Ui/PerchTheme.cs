using System.Windows;
using System.Windows.Media;
using Microsoft.Win32;
using Perch.Core.Design;
using Perch.Core.Design.Material;
using Wpf.Ui.Appearance;

namespace Perch.Platform.Ui;

/// <summary>
/// Perch's Material 3 Expressive design tokens as WPF resources: builds a 34-role <see cref="MaterialScheme"/> from the chosen
/// seed colour and palette style (Vivid or Soft), publishes all <c>Mat*Brush</c> keys and <c>PerchFontFamily</c>, and maps
/// all 18 legacy <c>Perch...Brush</c> keys and WPF-UI's control keys onto it. High contrast leaves system colours untouched.
/// </summary>
public static class PerchTheme
{
    // Legacy keys (kept so every existing page adopts Material automatically).
    public const string Window = "PerchWindowBrush", Card = "PerchCardBrush", CardHover = "PerchCardHoverBrush", Hairline = "PerchHairlineBrush",
        Primary = "PerchPrimaryBrush", Secondary = "PerchSecondaryBrush", Tertiary = "PerchTertiaryBrush", SolidSurface = "PerchSolidSurfaceBrush",
        Accent = "PerchAccentBrush", AccentSoft = "PerchAccentSoftBrush", AccentHighlight = "PerchAccentHighlightBrush", OnAccent = "PerchOnAccentBrush",
        HoverFill = "PerchHoverFillBrush", Chip = "PerchChipBrush", Scrim = "PerchScrimBrush", Warning = "PerchWarningBrush", Good = "PerchGoodBrush", Bad = "PerchBadBrush";

    // Font family resource key.
    public const string FontFamilyKey = "PerchFontFamily";

    // Material 3 role brush keys.
    public const string MatPrimary = "MatPrimaryBrush", MatOnPrimary = "MatOnPrimaryBrush",
        MatPrimaryContainer = "MatPrimaryContainerBrush", MatOnPrimaryContainer = "MatOnPrimaryContainerBrush",
        MatSecondary = "MatSecondaryBrush", MatOnSecondary = "MatOnSecondaryBrush",
        MatSecondaryContainer = "MatSecondaryContainerBrush", MatOnSecondaryContainer = "MatOnSecondaryContainerBrush",
        MatTertiary = "MatTertiaryBrush", MatOnTertiary = "MatOnTertiaryBrush",
        MatTertiaryContainer = "MatTertiaryContainerBrush", MatOnTertiaryContainer = "MatOnTertiaryContainerBrush",
        MatError = "MatErrorBrush", MatOnError = "MatOnErrorBrush",
        MatErrorContainer = "MatErrorContainerBrush", MatOnErrorContainer = "MatOnErrorContainerBrush",
        MatSurface = "MatSurfaceBrush", MatOnSurface = "MatOnSurfaceBrush",
        MatSurfaceVariant = "MatSurfaceVariantBrush", MatOnSurfaceVariant = "MatOnSurfaceVariantBrush",
        MatSurfaceDim = "MatSurfaceDimBrush", MatSurfaceBright = "MatSurfaceBrightBrush",
        MatSurfaceContainerLowest = "MatSurfaceContainerLowestBrush", MatSurfaceContainerLow = "MatSurfaceContainerLowBrush",
        MatSurfaceContainer = "MatSurfaceContainerBrush", MatSurfaceContainerHigh = "MatSurfaceContainerHighBrush",
        MatSurfaceContainerHighest = "MatSurfaceContainerHighestBrush",
        MatOutline = "MatOutlineBrush", MatOutlineVariant = "MatOutlineVariantBrush",
        MatInverseSurface = "MatInverseSurfaceBrush", MatInverseOnSurface = "MatInverseOnSurfaceBrush",
        MatInversePrimary = "MatInversePrimaryBrush", MatScrim = "MatScrimBrush", MatShadow = "MatShadowBrush",
        MatHoverOnSurface = "MatHoverOnSurfaceBrush", MatPressOnSurface = "MatPressOnSurfaceBrush",
        MatHoverOnPrimary = "MatHoverOnPrimaryBrush", MatPressOnPrimary = "MatPressOnPrimaryBrush";

    public static readonly Color FallbackAccent = Color.FromRgb(0x4B, 0xB0, 0x4A);

    public static PaletteMode Mode { get; private set; } = PaletteMode.Dark;
    public static ColourSeed Seed { get; set; } = ColourSeeds.Default;
    public static PaletteStyle PaletteStyle { get; set; } = PaletteStyles.Default;
    public static string InterfaceFontId { get; set; } = "system";
    public static MaterialScheme Scheme { get; private set; } = MaterialScheme.Make(DesignColour.FromHex(ColourSeeds.PerchGreenHex), true, MaterialContrast.Standard);
    public static bool HighContrast => SystemParameters.HighContrast;
    public static event Action? Changed;

    private static bool hooked;
    private static bool refreshing;

    private static readonly string[] Overridden =
    {
        "TextFillColorPrimaryBrush", "TextFillColorSecondaryBrush", "TextFillColorTertiaryBrush",
        "CardBackgroundFillColorDefaultBrush", "CardStrokeColorDefaultBrush", "DividerStrokeColorDefaultBrush",
        "SystemAccentColorPrimaryBrush", "AccentFillColorDefaultBrush", "AccentTextFillColorPrimaryBrush",
    };

    public static void Install()
    {
        if (!hooked)
        {
            hooked = true;
            try { ApplicationThemeManager.Changed += (_, _) => { if (!refreshing) Refresh(); }; }
            catch (Exception e) { Log.Warn("PerchTheme: could not follow the theme: " + e.Message); }
            SystemParameters.StaticPropertyChanged += (_, e) =>
            {
                if (e.PropertyName is nameof(SystemParameters.HighContrast))
                    Application.Current?.Dispatcher.BeginInvoke(new Action(Refresh));
            };
            try
            {
                SystemEvents.UserPreferenceChanged += (_, e) =>
                {
                    if (e.Category is UserPreferenceCategory.General or UserPreferenceCategory.Color or UserPreferenceCategory.VisualStyle)
                        Application.Current?.Dispatcher.BeginInvoke(new Action(Refresh));
                };
            }
            catch (Exception e) { Log.Warn("PerchTheme: could not follow accent updates: " + e.Message); }
        }
        Refresh();
    }

    public static Color ToColor(DesignColour c) =>
        Color.FromArgb(
            (byte)Math.Round(Math.Clamp(c.A, 0, 1) * 255),
            (byte)Math.Round(Math.Clamp(c.R, 0, 1) * 255),
            (byte)Math.Round(Math.Clamp(c.G, 0, 1) * 255),
            (byte)Math.Round(Math.Clamp(c.B, 0, 1) * 255));

    private static SolidColorBrush Frozen(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }
    private static SolidColorBrush Frozen(DesignColour c) => Frozen(ToColor(c));
    private static Color Alpha(DesignColour c, double a) { var k = ToColor(c); k.A = (byte)Math.Round(Math.Clamp(a, 0, 1) * 255); return k; }

    private static PaletteMode CurrentMode()
    {
        try { return ApplicationThemeManager.GetAppTheme() == ApplicationTheme.Light ? PaletteMode.Light : PaletteMode.Dark; }
        catch { return PaletteMode.Dark; }
    }

    public static Color AccentColour
    {
        get
        {
            try { var c = ApplicationAccentColorManager.SystemAccent; if (c.A > 0) return c; } catch { }
            return FallbackAccent;
        }
    }

    private static string MatKey(MaterialRole role) => "Mat" + role + "Brush";

    public static void Refresh()
    {
        if (refreshing) return;
        var app = Application.Current;
        if (app == null) return;
        refreshing = true;
        try
        {
            var res = app.Resources;
            Mode = CurrentMode();
            var sys = AccentColour;
            var sysDesign = new DesignColour(sys.R / 255.0, sys.G / 255.0, sys.B / 255.0);
            var dark = Mode == PaletteMode.Dark;
            Scheme = MaterialScheme.Make(Seed, sysDesign, dark, HighContrast, PaletteStyle);
            res[FontFamilyKey] = MaterialFonts.Resolve(InterfaceFontId);

            if (HighContrast)
            {
                foreach (var key in Overridden) res.Remove(key);
                foreach (var role in MaterialScheme.AllRoles) res[MatKey(role)] = SystemColors.WindowBrush;
                res[MatOnPrimary] = SystemColors.HighlightTextBrush;
                res[MatPrimary] = SystemColors.HighlightBrush;
                res[MatOnSurface] = SystemColors.WindowTextBrush;
                res[MatOnSurfaceVariant] = SystemColors.WindowTextBrush;
                res[MatOutline] = SystemColors.WindowTextBrush;
                res[MatOutlineVariant] = SystemColors.WindowTextBrush;
                res[Window] = SystemColors.WindowBrush;
                res[Card] = SystemColors.WindowBrush;
                res[CardHover] = SystemColors.ControlLightBrush;
                res[Hairline] = SystemColors.WindowTextBrush;
                res[Primary] = SystemColors.WindowTextBrush;
                res[Secondary] = SystemColors.WindowTextBrush;
                res[Tertiary] = SystemColors.WindowTextBrush;
                res[SolidSurface] = SystemColors.WindowBrush;
                res[Accent] = SystemColors.HighlightBrush;
                res[AccentSoft] = SystemColors.ControlBrush;
                res[AccentHighlight] = SystemColors.ControlLightBrush;
                res[OnAccent] = SystemColors.HighlightTextBrush;
                res[HoverFill] = SystemColors.ControlLightBrush;
                res[Chip] = SystemColors.ControlBrush;
                res[Scrim] = Frozen(Color.FromArgb(0x70, 0, 0, 0));
                res[Warning] = SystemColors.WindowTextBrush;
                res[Good] = SystemColors.HighlightBrush;
                res[Bad] = SystemColors.WindowTextBrush;
                res[MatHoverOnSurface] = SystemColors.ControlLightBrush;
                res[MatPressOnSurface] = SystemColors.ControlDarkBrush;
                res[MatHoverOnPrimary] = SystemColors.ControlLightBrush;
                res[MatPressOnPrimary] = SystemColors.ControlDarkBrush;
                Changed?.Invoke();
                return;
            }

            foreach (var role in MaterialScheme.AllRoles) res[MatKey(role)] = Frozen(Scheme[role]);

            var onSurface = Scheme[MaterialRole.OnSurface];
            var onPrimary = Scheme[MaterialRole.OnPrimary];
            var primary = Scheme[MaterialRole.Primary];
            var surfaceContainer = Scheme[MaterialRole.SurfaceContainer];

            res[MatHoverOnSurface] = Frozen(Alpha(onSurface, MaterialStateLayer.Hover));
            res[MatPressOnSurface] = Frozen(Alpha(onSurface, MaterialStateLayer.Pressed));
            res[MatHoverOnPrimary] = Frozen(Alpha(onPrimary, MaterialStateLayer.Hover));
            res[MatPressOnPrimary] = Frozen(Alpha(onPrimary, MaterialStateLayer.Pressed));

            // Bridge all 18 legacy PerchTheme keys onto Material 3 roles.
            res[Window] = res[MatSurface];
            res[Card] = res[MatSurfaceContainer];
            res[CardHover] = Frozen(MaterialStateLayer.Layered(onSurface, surfaceContainer, MaterialStateLayer.Hover));
            res[SolidSurface] = res[MatSurfaceContainerHigh];
            res[Hairline] = res[MatOutlineVariant];
            res[Primary] = res[MatOnSurface];
            res[Secondary] = res[MatOnSurfaceVariant];
            res[Tertiary] = res[MatOnSurfaceVariant];
            res[Accent] = res[MatPrimary];
            res[OnAccent] = res[MatOnPrimary];
            res[AccentSoft] = res[MatPrimaryContainer];
            res[AccentHighlight] = res[MatSecondaryContainer];
            res[HoverFill] = res[MatHoverOnSurface];
            res[Chip] = res[MatSurfaceContainerHigh];
            res[Scrim] = Frozen(Alpha(Scheme[MaterialRole.Scrim], 0.32));
            res[Warning] = res[MatTertiary];
            res[Good] = Frozen(Ui.ToneColor(Perch.Platform.Features.StatusTone.Good));
            res[Bad] = res[MatError];

            // Override WPF-UI text, card and accent resources without triggering ApplicationThemeManager.Changed recursion.
            res["TextFillColorPrimaryBrush"] = res[Primary];
            res["TextFillColorSecondaryBrush"] = res[Secondary];
            res["TextFillColorTertiaryBrush"] = res[Tertiary];
            res["CardBackgroundFillColorDefaultBrush"] = res[Card];
            res["CardStrokeColorDefaultBrush"] = res[Hairline];
            res["DividerStrokeColorDefaultBrush"] = res[Hairline];
            res["SystemAccentColorPrimaryBrush"] = res[Accent];
            res["AccentFillColorDefaultBrush"] = res[Accent];
            res["AccentTextFillColorPrimaryBrush"] = res[Accent];

            Changed?.Invoke();
        }
        finally
        {
            refreshing = false;
        }
    }

    public static PerchTextStyle NearestStyle(double size) =>
        PerchTypeScale.All.OrderBy(s => Math.Abs(s.Size - Math.Max(size, PerchTypeScale.MinimumSize))).First();

    public static double ClampSize(double size) => Math.Max(size, PerchTypeScale.MinimumSize);
    public static double TrackingPixels(PerchTextStyle style) => style.Tracking;
}
