namespace Perch.Core.Design;

// The responsive rules, as numbers (docs/home-design.md): when the window folds its sidebar, how many quick action columns fit, how much a page is padded.
// Plain arithmetic so the Mac and Windows follow the same rules and the rules are tested; the WPF layer only applies them.

public static class ResponsiveLayout
{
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

    /// <summary>How many device chips Home shows on its row: a few fewer in a narrow window.</summary>
    public static int DeviceChipLimit(double windowWidth) => windowWidth > 0 && windowWidth < 700 ? 6 : 8;
}
