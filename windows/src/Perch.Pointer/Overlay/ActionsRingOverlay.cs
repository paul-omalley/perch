using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Pointer.Overlay;

/// <summary>
/// 304x304 DIP borderless topmost click-through Material 3 radial overlay for the Actions Ring.
/// Renders up to 8 bubbles clockwise from straight up (Windows Y-down coordinates).
/// </summary>
internal sealed class ActionsRingOverlay
{
    public const double Size = 304;
    private const double BubbleSize = 56;

    private Window? window;
    private Canvas? canvas;
    private TextBlock? centerLabel;
    private readonly List<(Border Bubble, TextBlock Label)> bubbles = new();
    private IReadOnlyList<string> labels = Array.Empty<string>();
    private int? highlighted;

    public void Show(PointD centreDip, ActionsRingSession session, IReadOnlyList<string> slotLabels)
    {
        EnsureWindow();
        labels = slotLabels;
        highlighted = null;
        canvas!.Children.Clear();
        bubbles.Clear();

        var mid = Size / 2.0;
        var backdrop = new Ellipse
        {
            Width = 248,
            Height = 248,
            Opacity = 0.88,
            StrokeThickness = 1,
        };
        backdrop.SetResourceReference(Shape.FillProperty, PerchTheme.MatSurfaceContainer);
        backdrop.SetResourceReference(Shape.StrokeProperty, PerchTheme.MatOutlineVariant);
        Canvas.SetLeft(backdrop, mid - 124);
        Canvas.SetTop(backdrop, mid - 124);
        canvas.Children.Add(backdrop);

        var centerPlate = new Border
        {
            Width = 96,
            Height = 44,
            CornerRadius = new CornerRadius(22),
            Padding = new Thickness(8, 2, 8, 2),
        };
        centerPlate.SetResourceReference(Border.BackgroundProperty, PerchTheme.MatSurfaceContainerHigh);
        centerLabel = new TextBlock
        {
            Text = "Cancel",
            FontSize = 12,
            FontWeight = FontWeights.Medium,
            TextAlignment = TextAlignment.Center,
            TextWrapping = TextWrapping.Wrap,
            VerticalAlignment = VerticalAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
        };
        centerLabel.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
        centerPlate.Child = centerLabel;
        Canvas.SetLeft(centerPlate, mid - 48);
        Canvas.SetTop(centerPlate, mid - 22);
        canvas.Children.Add(centerPlate);

        for (var i = 0; i < session.Geometry.SlotCount; i++)
        {
            var offset = session.Geometry.BubbleCentre(i);
            var text = i < slotLabels.Count ? slotLabels[i] : "";
            var shortText = string.IsNullOrWhiteSpace(text) ? "" : (text.Length <= 8 ? text : text[..7] + "…");

            var lbl = new TextBlock
            {
                Text = shortText,
                FontSize = 10.5,
                FontWeight = FontWeights.Medium,
                TextAlignment = TextAlignment.Center,
                TextWrapping = TextWrapping.Wrap,
                VerticalAlignment = VerticalAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Center,
                Margin = new Thickness(3),
            };
            var bubble = new Border
            {
                Width = BubbleSize,
                Height = BubbleSize,
                CornerRadius = new CornerRadius(BubbleSize / 2.0),
                BorderThickness = new Thickness(1),
                Child = lbl,
                Opacity = string.IsNullOrWhiteSpace(text) ? 0.35 : 1.0,
            };
            Canvas.SetLeft(bubble, mid + offset.X - BubbleSize / 2.0);
            Canvas.SetTop(bubble, mid + offset.Y - BubbleSize / 2.0);
            canvas.Children.Add(bubble);
            bubbles.Add((bubble, lbl));
        }

        UpdateHighlight(null);
        window!.Left = centreDip.X - mid;
        window.Top = centreDip.Y - mid;
        window.Show();
    }

    public void UpdateHighlight(int? slot)
    {
        highlighted = slot;
        for (var i = 0; i < bubbles.Count; i++)
        {
            var active = slot == i;
            bubbles[i].Bubble.SetResourceReference(Border.BackgroundProperty, active ? PerchTheme.MatPrimary : PerchTheme.MatSurfaceContainerHighest);
            bubbles[i].Bubble.SetResourceReference(Border.BorderBrushProperty, active ? PerchTheme.MatPrimary : PerchTheme.MatOutlineVariant);
            bubbles[i].Label.SetResourceReference(TextBlock.ForegroundProperty, active ? PerchTheme.MatOnPrimary : PerchTheme.MatOnSurface);
        }
        if (centerLabel != null)
        {
            if (slot is { } idx && idx >= 0 && idx < labels.Count && !string.IsNullOrWhiteSpace(labels[idx]))
            {
                centerLabel.Text = labels[idx];
                centerLabel.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurface);
            }
            else
            {
                centerLabel.Text = "Release to cancel";
                centerLabel.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
            }
        }
    }

    public void Hide()
    {
        highlighted = null;
        if (window != null && window.IsVisible) window.Hide();
    }

    public void Dispose()
    {
        window?.Close();
        window = null;
    }

    private void EnsureWindow()
    {
        if (window != null) return;
        canvas = new Canvas { Width = Size, Height = Size, IsHitTestVisible = false };
        window = new Window
        {
            WindowStyle = WindowStyle.None,
            AllowsTransparency = true,
            Background = Brushes.Transparent,
            Topmost = true,
            ShowInTaskbar = false,
            ShowActivated = false,
            Focusable = false,
            ResizeMode = ResizeMode.NoResize,
            Width = Size,
            Height = Size,
            Content = canvas,
        };
        window.SetResourceReference(System.Windows.Documents.TextElement.FontFamilyProperty, PerchTheme.FontFamilyKey);
        window.SourceInitialized += (_, _) =>
        {
            var hwnd = new WindowInteropHelper(window).Handle;
            if (hwnd == IntPtr.Zero) return;
            var style = GetWindowLong(hwnd, GWL_EXSTYLE);
            SetWindowLong(hwnd, GWL_EXSTYLE, style | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
        };
    }

    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TRANSPARENT = 0x20;
    private const int WS_EX_TOOLWINDOW = 0x80;
    private const int WS_EX_NOACTIVATE = 0x08000000;

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll")]
    private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
}
