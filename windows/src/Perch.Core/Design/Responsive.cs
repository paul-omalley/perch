namespace Perch.Core.Design;

// The responsive rules, as numbers (docs/home-design.md): when the window folds its sidebar, how many quick action columns fit, how much a page is padded.
// Plain arithmetic so the Mac and Windows follow the same rules and the rules are tested; the WPF layer only applies them.

public static class ResponsiveLayout
{
    /// <summary>The narrowest a column of settings sections can be, and the space between two.</summary>
    public const double SectionColumnMinimum = 520, SectionColumnGap = 18;

    /// <summary>How many columns of sections a page this wide takes: one to three.</summary>
    public static int SectionColumns(double width) =>
        double.IsFinite(width) ? (int)Math.Clamp((width + SectionColumnGap) / (SectionColumnMinimum + SectionColumnGap), 1, 3) : 1;

    /// <summary>The smallest the window can be (the Mac's is 640 by 520 too).</summary>
    public const double MinimumWindowWidth = 640, MinimumWindowHeight = 520;
    /// <summary>The size the window opens at.</summary>
    public const double OpeningWidth = 1280, OpeningHeight = 800;
    /// <summary>Under this window width the sidebar folds into a drawer behind a menu button.</summary>
    public const double SidebarFoldsBelow = 860;
    /// <summary>Under this page width the side padding is 16 instead of 24.</summary>
    public const double NarrowPage = 560;
    /// <summary>Under this row width a label and its control stack instead of sitting side by side.</summary>
    public const double NarrowRow = 520;
    /// <summary>Under this page width the Buttons page puts its two halves one above the other.</summary>
    public const double ButtonsStackBelow = 700;
    /// <summary>Under this page width the Macros editor puts a step's fields under its type.</summary>
    public const double MacroStepStackBelow = 620;

    public static bool SidebarFolds(double windowWidth) => windowWidth > 0 && windowWidth < SidebarFoldsBelow;

    /// <summary>The side padding of a page that is this wide: 24, or 16 when narrow.</summary>
    public static double SidePadding(double pageWidth) => pageWidth < NarrowPage ? 16 : 24;

    /// <summary>How many tiles of at least <paramref name="minTile"/> fit in a width with <paramref name="spacing"/> between them (always at least one).</summary>
    public static int Columns(double width, double minTile, double spacing) =>
        double.IsInfinity(width) || width <= 0 ? 1 : Math.Max(1, (int)Math.Floor((width + spacing) / (minTile + spacing)));

    /// <summary>How wide each tile is: as wide as the room allows, never more than <paramref name="maxTile"/>.</summary>
    public static double TileWidth(double width, int columns, double maxTile, double spacing) =>
        Math.Min(maxTile, (width - spacing * (columns - 1)) / Math.Max(columns, 1));

    /// <summary>
    /// The height of each row of a tile grid: the tallest tile in the row, and never less than <paramref name="minHeight"/>. A tile is as tall as its
    /// text needs (a fixed height cut the quick actions' status line off), so the rows follow what was measured.
    /// </summary>
    public static double[] RowHeights(IReadOnlyList<double> desired, int columns, double minHeight)
    {
        var rows = columns <= 0 ? 0 : (int)Math.Ceiling(desired.Count / (double)columns);
        var heights = new double[rows];
        for (var i = 0; i < rows; i++) heights[i] = minHeight;
        for (var i = 0; i < desired.Count; i++) heights[i / columns] = Math.Max(heights[i / columns], desired[i]);
        return heights;
    }

    /// <summary>How many device chips Home shows on its row: a few fewer in a narrow window.</summary>
    public static int DeviceChipLimit(double windowWidth) => windowWidth > 0 && windowWidth < 700 ? 6 : 8;
}

/// <summary>
/// Where the window shows its sidebar, as rules (the Mac's: <c>SettingsWindow.apply</c> folds the sidebar away unless a device's workspace is open).
/// Home, the three hubs and every page that is not about one device are full width with a back button over the page; a device's pages have the
/// sidebar (the way back, the device, its pages) and the back button lives at its top instead. In a narrow window the sidebar is a drawer, so
/// the back button stays over the page too, where it can be reached with the drawer shut.
/// </summary>
public static class ShellLayout
{
    public const string HomeId = "home", PresentingHub = "hub.presenting", DevicesHub = "hub.devices",
        InputHub = "hub.input", DesktopHub = "hub.desktop", MediaHub = "hub.media", PerchHub = "hub.perch";

    /// <summary>Whether the device sidebar shows: only on a page of a device, and only while that device is known.</summary>
    public static bool ShowsSidebar(bool isDevicePage, bool hasDevice) => isDevicePage && hasDevice;

    /// <summary>Whether the back bar over the page shows: on every page but Home, except where the sidebar's own back button is in view.</summary>
    public static bool ShowsBackBar(bool isHome, bool sidebarShown, bool narrow) => !isHome && (!sidebarShown || narrow);

    /// <summary>Whether the sidebar's menu button (which opens the drawer) shows: only in a narrow window, and only where there is a sidebar.</summary>
    public static bool ShowsMenuButton(bool sidebarShown, bool narrow) => sidebarShown && narrow;

    /// <summary>The width the sidebar column takes: nothing when there is no sidebar, or when it is a drawer.</summary>
    public static double SidebarColumn(bool sidebarShown, bool narrow, double sidebarWidth) => sidebarShown && !narrow ? sidebarWidth : 0;

    /// <summary>The pages Mouse &amp; keyboard opens.</summary>
    public static readonly IReadOnlySet<string> InputPages = new HashSet<string>
    {
        "pointer.shared.speed", "pointer.shared.wheel", "pointer.shared.tools", "pointer.shared.keyboard", "macros", "keyboards.keytester", "keyboards.typing",
    };

    /// <summary>The pages Presenting opens.</summary>
    public static readonly IReadOnlySet<string> PresentingPages = new HashSet<string>
    {
        "pointer.shared.effects", "pointer.shared.zoomdraw", "pointer.shared.teleprompter", "pointer.shared.talktimer", "pointer.shared.mirror", "pointer.shared.keystrokes", "pointer.shared.scenes",
    };

    /// <summary>The pages Desktop &amp; windows opens.</summary>
    public static readonly IReadOnlySet<string> DesktopPages = new HashSet<string>
    {
        "pointer.shared.workspaces", "pointer.shared.alwaysontop", "pointer.shared.desktop", "pointer.shared.keepawake",
    };

    /// <summary>The pages Sound &amp; displays opens.</summary>
    public static readonly IReadOnlySet<string> MediaPages = new HashSet<string> { "pointer.shared.audio", "pointer.shared.deskkvm" };

    /// <summary>The pages Perch opens: its own settings.</summary>
    public static readonly IReadOnlySet<string> PerchPages = new HashSet<string> { "automation", "sync.backup", "general" };

    /// <summary>The pages Your devices opens under "Manage" (they used to be reached only from the sidebar): the mice Perch has seen, and the Logitech receivers.</summary>
    public static readonly IReadOnlySet<string> DevicesPages = new HashSet<string> { "devices.mice", "logitech.overview" };

    /// <summary>The hub a page belongs to, which is where Back goes from it when it was opened with no history; Home for anything else.</summary>
    public static string ParentOf(string id)
    {
        if (id == HomeId) return HomeId;
        if (id.StartsWith("hub.", StringComparison.Ordinal)) return HomeId;
        if (PresentingPages.Contains(id)) return PresentingHub;
        if (InputPages.Contains(id)) return InputHub;
        if (DesktopPages.Contains(id)) return DesktopHub;
        if (MediaPages.Contains(id)) return MediaHub;
        if (PerchPages.Contains(id)) return PerchHub;
        if (DevicesPages.Contains(id)) return DevicesHub;
        return HomeId;
    }
}
