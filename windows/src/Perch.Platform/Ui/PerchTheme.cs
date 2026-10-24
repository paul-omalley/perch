using System.Windows;
using System.Windows.Media;
using Perch.Core.Design;
using Wpf.Ui.Appearance;

namespace Perch.Platform.Ui;

/// <summary>
/// Perch's design tokens as WPF resources (docs/design-system.md): the palette from <see cref="PerchPalette"/> in light and dark, built into brushes
/// that live in the application's resources under the <c>Perch...Brush</c> keys, and the type scale from <see cref="PerchTypeScale"/>.
///
/// The three text and surface keys WPF-UI's own controls and every older page already look up (<c>TextFillColorSecondaryBrush</c>,
/// <c>TextFillColorTertiaryBrush</c>, <c>CardBackgroundFillColorDefaultBrush</c>, <c>CardStrokeColorDefaultBrush</c>, <c>DividerStrokeColorDefaultBrush</c>)
/// are overridden with the Perch values, so secondary and tertiary text hold 4.5 to 1 against the window and the card everywhere without each page
/// being touched. The overrides sit directly in <c>Application.Resources</c>, above the theme dictionaries WPF-UI swaps, so a light or dark change
/// only has to be followed by <see cref="Refresh"/> (this hooks itself to the theme change). In a Windows high contrast theme nothing is overridden:
/// the system's own colours win.
/// </summary>
public static class PerchTheme
{
    // ---- the keys

    public const string Window = "PerchWindowBrush", Card = "PerchCardBrush", CardHover = "PerchCardHoverBrush", Hairline = "PerchHairlineBrush",
        Primary = "PerchPrimaryBrush", Secondary = "PerchSecondaryBrush", Tertiary = "PerchTertiaryBrush", SolidSurface = "PerchSolidSurfaceBrush",
        Accent = "PerchAccentBrush", AccentSoft = "PerchAccentSoftBrush", AccentHighlight = "PerchAccentHighlightBrush", OnAccent = "PerchOnAccentBrush",
        HoverFill = "PerchHoverFillBrush", Chip = "PerchChipBrush", Scrim = "PerchScrimBrush", Warning = "PerchWarningBrush", Good = "PerchGoodBrush", Bad = "PerchBadBrush";

    /// <summary>The green the Mac measured (#4BB04A), used when the system accent cannot be read.</summary>
    public static readonly Color FallbackAccent = Color.FromRgb(0x4B, 0xB0, 0x4A);

    /// <summary>The mode the tokens were last built for.</summary>
    public static PaletteMode Mode { get; private set; } = PaletteMode.Dark;

    /// <summary>True while Windows is in a high contrast theme (Perch then stays out of the colours).</summary>
    public static bool HighContrast => SystemParameters.HighContrast;

    /// <summary>Raised after the tokens were rebuilt (a light or dark change, or a new accent colour), for a window that draws with them by hand.</summary>
    public static event Action? Changed;

    private static bool hooked;

    private static readonly string[] Overridden =
    {
        "TextFillColorSecondaryBrush", "TextFillColorTertiaryBrush", "CardBackgroundFillColorDefaultBrush", "CardStrokeColorDefaultBrush", "DividerStrokeColorDefaultBrush",
    };

    /// <summary>Hooks the theme change and builds the tokens now. Call once, after the theme has been applied, on the UI thread.</summary>
    public static void Install()
    {
        if (!hooked)
        {
            hooked = true;
            try { ApplicationThemeManager.Changed += (_, _) => Refresh(); } catch (Exception e) { Log.Warn("PerchTheme: could not follow the theme: " + e.Message); }
            SystemParameters.StaticPropertyChanged += (_, e) =>
            {
                if (e.PropertyName is nameof(SystemParameters.HighContrast)) Application.Current?.Dispatcher.BeginInvoke(new Action(Refresh));
            };
        }
        Refresh();
    }

    public static Color ToColor(DesignColour c) =>
        Color.FromArgb((byte)Math.Round(Math.Clamp(c.A, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.R, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.G, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.B, 0, 1) * 255));

    private static SolidColorBrush Frozen(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }

    private static PaletteMode CurrentMode()
    {
        try { return ApplicationThemeManager.GetAppTheme() == ApplicationTheme.Light ? PaletteMode.Light : PaletteMode.Dark; }
        catch { return PaletteMode.Dark; }
    }

    /// <summary>The system accent (or the green fallback).</summary>
    public static Color AccentColour
    {
        get
        {
            try { var c = ApplicationAccentColorManager.SystemAccent; if (c.A > 0) return c; } catch { }
            return FallbackAccent;
        }
    }

    /// <summary>Rebuilds every token for the theme that is in force. Safe to call at any time.</summary>
    public static void Refresh()
    {
        var app = Application.Current;
        if (app == null) return;
        var res = app.Resources;
        Mode = CurrentMode();
        var accent = AccentColour;
        res[Accent] = Frozen(accent);
        res[AccentSoft] = Frozen(Color.FromArgb(0x24, accent.R, accent.G, accent.B));           // accent at 14 percent: a hub's symbol square
        res[AccentHighlight] = Frozen(Color.FromArgb(0x29, accent.R, accent.G, accent.B));       // 16 percent: a row lit by a search result
        res[OnAccent] = Frozen(Colors.White);
        res[Warning] = Frozen(Ui.ToneColor(Perch.Platform.Features.StatusTone.Warning));
        res[Good] = Frozen(Ui.ToneColor(Perch.Platform.Features.StatusTone.Good));
        res[Bad] = Frozen(Ui.ToneColor(Perch.Platform.Features.StatusTone.Bad));

        if (HighContrast)
        {
            // The system's colours, not ours: map the tokens onto them and stop overriding WPF-UI's.
            foreach (var key in Overridden) res.Remove(key);
            res[Window] = SystemColors.WindowBrush; res[Card] = SystemColors.WindowBrush; res[CardHover] = SystemColors.ControlLightBrush;
            res[Hairline] = SystemColors.WindowTextBrush; res[Primary] = SystemColors.WindowTextBrush; res[Secondary] = SystemColors.WindowTextBrush;
            res[Tertiary] = SystemColors.WindowTextBrush; res[SolidSurface] = SystemColors.WindowBrush; res[HoverFill] = SystemColors.ControlLightBrush;
            res[Chip] = SystemColors.ControlBrush; res[Scrim] = Frozen(Color.FromArgb(0x70, 0, 0, 0));
            Changed?.Invoke();
            return;
        }

        var mode = Mode;
        var surfaces = PerchPalette.Surfaces(mode);
        var primary = PerchPalette.Primary(mode);
        var windowColour = surfaces[0].Colour; var cardColour = surfaces[1].Colour; var hovered = surfaces[2].Colour;
        var hairline = new DesignColour(primary.R, primary.G, primary.B, 0.07);
        var secondary = ToColor(PerchPalette.Secondary(mode)); var tertiary = ToColor(PerchPalette.Tertiary(mode));

        res[Window] = Frozen(ToColor(windowColour));
        res[Card] = Frozen(ToColor(cardColour));
        res[CardHover] = Frozen(ToColor(hovered));
        res[Hairline] = Frozen(ToColor(hairline));
        res[Primary] = Frozen(ToColor(primary));
        res[Secondary] = Frozen(secondary);
        res[Tertiary] = Frozen(tertiary);
        res[SolidSurface] = Frozen(ToColor(PerchPalette.SolidSurface(mode)));
        res[HoverFill] = Frozen(ToColor(new DesignColour(primary.R, primary.G, primary.B, 0.05)));
        res[Chip] = Frozen(ToColor(new DesignColour(primary.R, primary.G, primary.B, 0.07)));
        res[Scrim] = Frozen(Color.FromArgb(0x3D, 0, 0, 0));                                              // 24 percent black

        // The keys WPF-UI and the existing pages already use, now with the contrast-checked values.
        res["TextFillColorSecondaryBrush"] = res[Secondary];
        res["TextFillColorTertiaryBrush"] = res[Tertiary];
        res["CardBackgroundFillColorDefaultBrush"] = res[Card];
        res["CardStrokeColorDefaultBrush"] = res[Hairline];
        res["DividerStrokeColorDefaultBrush"] = res[Hairline];
        Changed?.Invoke();
    }

    // ---- type

    /// <summary>The style a given size belongs to, for pages that still ask for a size: the nearest of the scale, never under 12.</summary>
    public static PerchTextStyle NearestStyle(double size) =>
        PerchTypeScale.All.OrderBy(s => Math.Abs(s.Size - Math.Max(size, PerchTypeScale.MinimumSize))).First();

    /// <summary>A size, never under the 12 point minimum.</summary>
    public static double ClampSize(double size) => Math.Max(size, PerchTypeScale.MinimumSize);

    /// <summary>The tracking, in WPF units (device independent pixels), for a style.</summary>
    public static double TrackingPixels(PerchTextStyle style) => style.Tracking;
}
