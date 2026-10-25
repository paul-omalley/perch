using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Ui;
using Perch.Sync.Core;

namespace Perch.Sync;

/// <summary>A keyboard's picture and its base layer as last read from it: what the key use heat map and the never-pressed list need.</summary>
internal sealed record HealthBoard(ViaDefinition Definition, LastKeysData Keys, IReadOnlyList<ViaKey> VisibleKeys)
{
    public IReadOnlyList<int> BaseLayer => Keys.Layer(0);
}

/// <summary>
/// Reads, without opening the keyboard, what Perch.Keyboards already keeps on disk: the keys it last read (<c>keyboard-state\vvvv-pppp.last-keys</c>) and the
/// board's definition. The Mac draws the heat map from the live keymap; here it is the last read one, so a keyboard Perch has never read has no picture yet
/// (it is read whenever its Keys page is opened). Never throws; null when anything is missing.
/// </summary>
internal static class HealthKeyboard
{
    public static HealthBoard? Load(string dataDir, string kind)
    {
        try
        {
            if (ViaDefinitionImport.IdsOfKind(kind) is not { } ids) return null;
            var keys = LastKeysFile.Load(dataDir, ids.VendorId, ids.ProductId);
            if (keys == null || keys.Layer(0).Count == 0) return null;
            var definition = FindDefinition(dataDir, ids.VendorId, ids.ProductId);
            if (definition == null) return null;
            var visible = definition.VisibleKeys(keys.Options).Where(k => k.Row >= 0 && k.Row < keys.Rows && k.Col >= 0 && k.Col < keys.Cols).ToList();
            return visible.Count == 0 ? null : new HealthBoard(definition, keys, visible);
        }
        catch (Exception e) { Log.Warn("The key use picture could not be prepared: " + e.GetType().Name); return null; }
    }

    /// <summary>The same places Perch.Keyboards looks: a Vial board's own kept definition first, then the user's folder, the one beside Perch.exe, Documents, and what is built in.</summary>
    private static ViaDefinition? FindDefinition(string dataDir, int vendorId, int productId)
    {
        var userFolder = Path.Combine(dataDir, "keyboard-definitions");
        try
        {
            if (Directory.Exists(userFolder))
            {
                var prefix = $"vial-{vendorId:x4}-{productId:x4}-";
                var kept = Directory.GetFiles(userFolder, prefix + "*.json").Where(f => VialCache.IsCacheFile(Path.GetFileName(f))).OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
                if (kept != null && ViaDefinition.TryParse(File.ReadAllBytes(kept)) is { } cached) return cached;
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        var folders = new List<string> { userFolder, Path.Combine(AppContext.BaseDirectory, "KeyboardDefs") };
        try
        {
            var docs = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            if (!string.IsNullOrEmpty(docs)) folders.Add(Path.Combine(docs, "Perch", "keyboard-definitions"));
        }
        catch (Exception) { }
        return DefinitionLocator.Find(vendorId, productId, folders)?.Definition;
    }

    /// <summary>
    /// The board drawn with each key tinted by how often it was pressed (orange is busier; the base layer only). A key's tooltip says its count. Colours that
    /// are not the heat come from the theme, so it follows light and dark.
    /// </summary>
    public static FrameworkElement HeatCanvas(HealthBoard board, IReadOnlyDictionary<int, int> presses)
    {
        var rows = board.Keys.Rows; var cols = board.Keys.Cols;
        var codes = board.Keys.Codes;
        var heat = KeyHeat.Heat(presses, codes, 0, rows, cols);
        var total = presses.Values.Sum();
        var picture = KeyboardGeometry.Fit(board.VisibleKeys, 700, 300);
        var canvas = new Canvas { Width = picture.Width, Height = picture.Height };
        foreach (var shape in picture.Shapes)
        {
            var index = shape.Key.Row * cols + shape.Key.Col;
            var code = index < board.BaseLayer.Count ? board.BaseLayer[index] : 0;
            var label = QmkKeycode.Label((ushort)code).Main;
            var cap = new Border { Width = shape.Width, Height = shape.Height, CornerRadius = new CornerRadius(Math.Max(2, picture.Unit * 0.12)), BorderThickness = new Thickness(1), SnapsToDevicePixels = true };
            cap.SetResourceReference(Border.BackgroundProperty, "ControlFillColorDefaultBrush");
            cap.SetResourceReference(Border.BorderBrushProperty, "ControlStrokeColorDefaultBrush");
            Canvas.SetLeft(cap, shape.CenterX - shape.Width / 2);
            Canvas.SetTop(cap, shape.CenterY - shape.Height / 2);
            cap.RenderTransformOrigin = new Point(0.5, 0.5);
            if (shape.Angle != 0) cap.RenderTransform = new RotateTransform(shape.Angle);

            var inner = new Grid();
            var h = heat.TryGetValue(index, out var v) ? v : 0;
            var (a, r, g, b) = KeyHeatReport.Colour(h);
            if (a > 0) inner.Children.Add(new Border { Background = new SolidColorBrush(Color.FromArgb(a, r, g, b)), CornerRadius = cap.CornerRadius });
            var text = new TextBlock
            {
                Text = label, TextAlignment = TextAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center,
                FontSize = Math.Max(7, Math.Min(13, picture.Unit * 0.28)), Margin = new Thickness(1),
            };
            text.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
            inner.Children.Add(text);
            cap.Child = inner;

            var usage = KeyHeat.TapUsage(code);
            var count = usage is { } u && presses.TryGetValue(u, out var n) ? n : 0;
            cap.ToolTip = count == 0 ? $"{label}: not pressed in this period" : $"{label}: {count:N0} presses" + (total > 0 ? $" ({(double)count / total * 100:0.0}% of all)" : "");
            System.Windows.Automation.AutomationProperties.SetName(cap, $"Key {label}, {count} presses");
            canvas.Children.Add(cap);
        }
        return new Viewbox { Child = canvas, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.Both, MaxWidth = picture.Width * 1.8, MaxHeight = picture.Height * 1.8, HorizontalAlignment = HorizontalAlignment.Center };
    }

    /// <summary>The labels of keys on the base layer that were not pressed (at most <see cref="KeyHeatReport.NeverPressedLimit"/>), the Mac's "Never pressed" line.</summary>
    public static List<string> NeverPressed(HealthBoard board, IReadOnlyDictionary<int, int> presses)
    {
        var positions = KeyHeat.Unused(presses, board.Keys.Codes, 0, board.Keys.Rows, board.Keys.Cols);
        return positions.Take(KeyHeatReport.NeverPressedLimit).Select(p => QmkKeycode.Label((ushort)board.BaseLayer[p]).Main).ToList();
    }
}
