using System.Windows;
using System.Windows.Controls;

namespace Perch.Platform.Ui;

/// <summary>
/// A grid of tiles that follows the width (the Mac's adaptive <c>LazyVGrid</c>): as many columns as fit at the minimum width, each tile as wide as
/// the room allows up to the maximum, the same fixed height, never a horizontal scroll and a tile never wider than the maximum. Home's quick actions
/// are 150 to 240 wide, 12 apart and 66 tall, which is about four across at the usual window width and two when it is narrow.
/// </summary>
public sealed class AdaptiveGrid : Panel
{
    public double MinTileWidth { get; set; } = 150;
    public double MaxTileWidth { get; set; } = 240;
    public double TileHeight { get; set; } = 66;
    public double Spacing { get; set; } = 12;

    /// <summary>How many columns fit in a width.</summary>
    public static int Columns(double width, double min, double spacing) => Perch.Core.Design.ResponsiveLayout.Columns(width, min, spacing);

    /// <summary>How wide each tile is for a width and a column count.</summary>
    public static double TileWidth(double width, int columns, double max, double spacing) => Perch.Core.Design.ResponsiveLayout.TileWidth(width, columns, max, spacing);

    protected override Size MeasureOverride(Size available)
    {
        var width = double.IsInfinity(available.Width) ? MaxTileWidth * 4 : available.Width;
        var columns = Columns(width, MinTileWidth, Spacing);
        var tile = TileWidth(width, columns, MaxTileWidth, Spacing);
        foreach (UIElement child in InternalChildren) child.Measure(new Size(tile, TileHeight));
        var rows = (int)Math.Ceiling(InternalChildren.Count / (double)columns);
        var used = Math.Min(columns, Math.Max(InternalChildren.Count, 1));
        return new Size(used * tile + Spacing * (used - 1), rows == 0 ? 0 : rows * TileHeight + (rows - 1) * Spacing);
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var columns = Columns(finalSize.Width, MinTileWidth, Spacing);
        var tile = TileWidth(finalSize.Width, columns, MaxTileWidth, Spacing);
        for (var i = 0; i < InternalChildren.Count; i++)
        {
            var row = i / columns; var col = i % columns;
            InternalChildren[i].Arrange(new Rect(col * (tile + Spacing), row * (TileHeight + Spacing), tile, TileHeight));
        }
        return finalSize;
    }
}

/// <summary>Wraps chips (or anything small) onto new lines, 6 apart both ways, so nothing runs off the edge of a hub row.</summary>
public sealed class ChipFlow : Panel
{
    public double Spacing { get; set; } = 6;
    public double LineSpacing { get; set; } = 6;

    protected override Size MeasureOverride(Size available)
    {
        var (frames, size) = Layout(available.Width, measure: true);
        _ = frames;
        return size;
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var (frames, _) = Layout(finalSize.Width, measure: false);
        for (var i = 0; i < InternalChildren.Count; i++) InternalChildren[i].Arrange(frames[i]);
        return finalSize;
    }

    private (Rect[] Frames, Size Size) Layout(double width, bool measure)
    {
        var frames = new Rect[InternalChildren.Count];
        double x = 0, y = 0, lineHeight = 0, widest = 0;
        for (var i = 0; i < InternalChildren.Count; i++)
        {
            var child = InternalChildren[i];
            if (measure) child.Measure(new Size(double.IsInfinity(width) ? double.PositiveInfinity : width, double.PositiveInfinity));
            var size = child.DesiredSize;
            if (x > 0 && x + size.Width > width) { x = 0; y += lineHeight + LineSpacing; lineHeight = 0; }
            frames[i] = new Rect(x, y, size.Width, size.Height);
            x += size.Width + Spacing;
            lineHeight = Math.Max(lineHeight, size.Height);
            widest = Math.Max(widest, x - Spacing);
        }
        return (frames, new Size(widest, frames.Length == 0 ? 0 : y + lineHeight));
    }
}
