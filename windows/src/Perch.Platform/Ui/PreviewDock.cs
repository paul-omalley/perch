using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Perch.Core.Design;

namespace Perch.Platform.Ui;

/// <summary>
/// The dock itself: a solid surface with a hairline over it, a small caption and the preview. It takes no room until a preview is set, so a page whose
/// preview belongs to only one of its parts (the Effects page: the cursor ring's part) can put it away again.
/// </summary>
public sealed class PreviewDockHost : Border
{
    private readonly Grid inner = new() { Margin = new Thickness(Ui.PagePadding, 10, Ui.PagePadding, 12), MaxWidth = Ui.CanvasColumn, HorizontalAlignment = HorizontalAlignment.Stretch };
    private readonly System.Windows.Controls.TextBlock label;
    private readonly RowDefinition previewRow = new() { Height = new GridLength(150) };

    public PreviewDockHost()
    {
        BorderThickness = new Thickness(0, 1, 0, 0);
        SetResourceReference(BackgroundProperty, PerchTheme.Window);
        SetResourceReference(BorderBrushProperty, PerchTheme.Hairline);
        inner.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        inner.RowDefinitions.Add(previewRow);
        label = Ui.Text("", PerchTypeScale.Caption.Size, System.Windows.FontWeights.SemiBold, secondary: true, wrap: false);
        Grid.SetRow(label, 0);
        inner.Children.Add(label);
        Child = inner;
        Visibility = Visibility.Collapsed;
    }

    private FrameworkElement? shown;

    /// <summary>Shows a preview (or puts the dock away for null). <paramref name="caption"/> says what is being shown ("Cursor ring").</summary>
    public void Set(FrameworkElement? preview, string caption = "", double height = 150)
    {
        if (shown != null) inner.Children.Remove(shown);
        shown = preview;
        if (preview == null) { Visibility = Visibility.Collapsed; return; }
        label.Text = "Preview: " + caption;
        previewRow.Height = new GridLength(height);
        preview.HorizontalAlignment = HorizontalAlignment.Center; preview.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetRow(preview, 1);
        inner.Children.Add(preview);
        AutomationProperties.SetName(inner, "Preview of " + caption);
        Visibility = Visibility.Visible;
    }
}

/// <summary>
/// A live preview docked at the foot of a page (the Mac's <c>previewDock</c>): the thing the settings above it change, drawn small and changing as they
/// do, on a solid surface with a hairline over it. The page scrolls above the dock. No camera, permission or overlay is needed: a preview is only a
/// drawing, so it can also stand beside a "Try" button that shows the real overlay on the screen.
/// </summary>
public static class PreviewDock
{
    /// <summary>The page with the preview under it.</summary>
    public static Grid Wrap(UIElement page, FrameworkElement preview, string caption, double height = 150)
    {
        var host = new PreviewDockHost();
        host.Set(preview, caption, height);
        return Wrap(page, host);
    }

    /// <summary>The page with a dock under it that the page fills and empties as it likes.</summary>
    public static Grid Wrap(UIElement page, PreviewDockHost host)
    {
        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Grid.SetRow(page, 0);
        grid.Children.Add(page);
        Grid.SetRow(host, 1);
        grid.Children.Add(host);
        return grid;
    }
}
