namespace Perch.Core.Tray;

/// <summary>
/// The picture Perch shows near the clock. The same eight as the Mac's "Menu bar and Dock" setting (<c>menuBarIcon</c> there), with the same ids,
/// and a preference of this PC only: it is kept in windows-settings.json, never in the synced config.
/// </summary>
public enum TrayPicture { Bird, BirdOnMouse, ColourBird, Bag, BagColour, Mouse, Trackball, Keyboard }

/// <summary>
/// How the tray picture shows that Keep Awake is on (the Mac's <c>menuBarAwakeStyle</c>): the picture sitting on an amber cup, a cup badge, an amber square,
/// or a coffee bean badge. The zip bags fill with coffee beans instead (see <see cref="TrayAwakeStyles.Effective"/>).
/// </summary>
public enum TrayAwakeStyle { OnCup, CupBadge, Solid, Beans, None }

/// <summary>A colour, 0 to 255 a channel.</summary>
public readonly record struct Rgb(byte R, byte G, byte B);

/// <summary>Everything about the tray picture that needs no drawing: the ids, the tolerant reading of the saved setting, which pictures are one colour.</summary>
public static class TrayPictures
{
    /// <summary>The Bird, as on the Mac.</summary>
    public const TrayPicture Default = TrayPicture.Bird;

    /// <summary>The eight pictures in the order the setting lists them (the Mac's order).</summary>
    public static IReadOnlyList<TrayPicture> All { get; } = new[]
    {
        TrayPicture.Bird, TrayPicture.BirdOnMouse, TrayPicture.ColourBird, TrayPicture.Bag, TrayPicture.BagColour, TrayPicture.Mouse, TrayPicture.Trackball, TrayPicture.Keyboard,
    };

    /// <summary>The id saved in windows-settings.json (the Mac's raw values).</summary>
    public static string Id(TrayPicture picture) => picture switch
    {
        TrayPicture.Bird => "bird",
        TrayPicture.BirdOnMouse => "birdOnMouse",
        TrayPicture.ColourBird => "birdColour",
        TrayPicture.Bag => "bag",
        TrayPicture.BagColour => "bagColour",
        TrayPicture.Mouse => "mouse",
        TrayPicture.Trackball => "trackball",
        _ => "keyboard",
    };

    /// <summary>The name shown in the setting.</summary>
    public static string Title(TrayPicture picture) => picture switch
    {
        TrayPicture.Bird => "Bird",
        TrayPicture.BirdOnMouse => "Bird on mouse",
        TrayPicture.ColourBird => "Colour bird",
        TrayPicture.Bag => "Zip bag",
        TrayPicture.BagColour => "Zip bag (colour)",
        TrayPicture.Mouse => "Mouse",
        TrayPicture.Trackball => "Trackball",
        _ => "Keyboard",
    };

    /// <summary>True for the pictures drawn in one ink (white or near-black to suit the taskbar); the colour bird and the colour zip bag keep their colours.</summary>
    public static bool IsMonochrome(TrayPicture picture) => picture is not (TrayPicture.ColourBird or TrayPicture.BagColour);

    /// <summary>True for the five pictures that come from the shipped art (the birds and the zip bags; the others are drawn as shapes).</summary>
    public static bool UsesBirdArt(TrayPicture picture) => picture is TrayPicture.Bird or TrayPicture.BirdOnMouse or TrayPicture.ColourBird or TrayPicture.Bag or TrayPicture.BagColour;

    /// <summary>True for the two zip bags, which have their own picture for Keep Awake: the same bag full of coffee beans.</summary>
    public static bool IsBag(TrayPicture picture) => picture is TrayPicture.Bag or TrayPicture.BagColour;

    /// <summary>
    /// Reads a saved value. It forgives case, spaces, hyphens and underscores, the name as shown ("Bird on mouse") and the American spelling
    /// ("colorbird"). Anything else, or nothing, is the default Bird, so a hand-edited or newer file can never leave the tray blank.
    /// </summary>
    public static TrayPicture Parse(string? text) => TryParse(text, out var picture) ? picture : Default;

    /// <summary>Like <see cref="Parse"/>, but says whether the text was recognised.</summary>
    public static bool TryParse(string? text, out TrayPicture picture)
    {
        picture = Default;
        if (string.IsNullOrWhiteSpace(text)) return false;
        var key = new string(text.Where(char.IsLetterOrDigit).ToArray()).ToLowerInvariant().Replace("color", "colour");
        switch (key)
        {
            case "bird": picture = TrayPicture.Bird; return true;
            case "birdonmouse": case "birdmouse": picture = TrayPicture.BirdOnMouse; return true;
            case "birdcolour": case "colourbird": picture = TrayPicture.ColourBird; return true;
            case "bag": case "zipbag": picture = TrayPicture.Bag; return true;
            case "bagcolour": case "colourbag": case "zipbagcolour": case "colourzipbag": picture = TrayPicture.BagColour; return true;
            case "mouse": picture = TrayPicture.Mouse; return true;
            case "trackball": picture = TrayPicture.Trackball; return true;
            case "keyboard": picture = TrayPicture.Keyboard; return true;
            default: return false;
        }
    }
}

/// <summary>Reads the saved Keep Awake mark style, as forgivingly as the picture.</summary>
public static class TrayAwakeStyles
{
    public const TrayAwakeStyle Default = TrayAwakeStyle.OnCup;

    public static string Title(TrayAwakeStyle style) => style switch
    {
        TrayAwakeStyle.OnCup => "On a cup",
        TrayAwakeStyle.CupBadge => "Cup badge",
        TrayAwakeStyle.Solid => "Solid amber",
        TrayAwakeStyle.Beans => "Coffee beans",
        _ => "No change",
    };

    /// <summary>The styles offered for a picture, as on the Mac: a zip bag fills with beans or stays as it is; every other picture takes any style.</summary>
    public static IReadOnlyList<TrayAwakeStyle> Offered(TrayPicture picture) => TrayPictures.IsBag(picture)
        ? new[] { TrayAwakeStyle.Beans, TrayAwakeStyle.None }
        : new[] { TrayAwakeStyle.OnCup, TrayAwakeStyle.CupBadge, TrayAwakeStyle.Solid, TrayAwakeStyle.Beans, TrayAwakeStyle.None };

    /// <summary>
    /// The style as shown for a picture: on a zip bag any saved style but No change reads as Coffee beans (the Mac's rule), so switching pictures never loses
    /// the saved choice for the others.
    /// </summary>
    public static TrayAwakeStyle Effective(TrayPicture picture, TrayAwakeStyle saved) =>
        TrayPictures.IsBag(picture) && saved != TrayAwakeStyle.None ? TrayAwakeStyle.Beans : saved;

    public static TrayAwakeStyle Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return Default;
        var key = new string(text.Where(char.IsLetterOrDigit).ToArray()).ToLowerInvariant();
        return key switch
        {
            "oncup" or "birdoncup" => TrayAwakeStyle.OnCup,
            "cupbadge" => TrayAwakeStyle.CupBadge,
            "solid" or "solidamber" or "filled" => TrayAwakeStyle.Solid,
            "beans" or "coffeebeans" or "bean" => TrayAwakeStyle.Beans,
            "none" or "nochange" => TrayAwakeStyle.None,
            _ => Default,
        };
    }
}

/// <summary>The colours of the tray picture.</summary>
public static class TrayInk
{
    /// <summary>The amber of Keep Awake's cup and solid square (the Windows tray's old amber, near the Mac's coffee colour).</summary>
    public static readonly Rgb Amber = new(0xEE, 0x8C, 0x24);

    /// <summary>White, for a dark taskbar.</summary>
    public static readonly Rgb White = new(0xFF, 0xFF, 0xFF);

    /// <summary>Near black (not pure, so it sits with Windows' own tray glyphs), for a light taskbar.</summary>
    public static readonly Rgb NearBlack = new(0x1A, 0x1A, 0x1A);

    /// <summary>
    /// Whether the taskbar is light, from the registry value <c>SystemUsesLightTheme</c> (the taskbar and tray follow the system theme, not the apps').
    /// A missing value (older Windows 10) means dark.
    /// </summary>
    public static bool TaskbarIsLight(int? systemUsesLightTheme) => systemUsesLightTheme is { } v && v != 0;

    /// <summary>The ink for the one-colour pictures on a light or a dark taskbar.</summary>
    public static Rgb For(bool lightTaskbar) => lightTaskbar ? NearBlack : White;
}

/// <summary>Which pixel sizes the tray icon is built at.</summary>
public static class TrayIconSizes
{
    /// <summary>The sizes of a tray icon at 100%, 125%, 150% and 200% scaling.</summary>
    public static IReadOnlyList<int> Standard { get; } = new[] { 16, 20, 24, 32 };

    /// <summary>The size to draw for what Windows says the small icon is (the current DPI): sensible limits, 16 if it says nothing useful.</summary>
    public static int For(int smallIconWidth) => smallIconWidth <= 0 ? 16 : Math.Clamp(smallIconWidth, 16, 128);

    /// <summary>The sizes to put in the icon: the four standard ones and the current one, so Windows can pick an exact match.</summary>
    public static IReadOnlyList<int> Set(int current) => Standard.Append(For(current)).Distinct().OrderBy(s => s).ToArray();
}
