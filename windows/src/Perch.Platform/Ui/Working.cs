using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Perch.Core.Design;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Platform.Ui;

/// <summary>
/// The working state (the Mac's <c>AsyncActionButton</c>): a command that takes a noticeable moment (Keep Awake starting, the camera starting, running a
/// workspace, a backup, a sync, a firmware read) shows a small spinner in place of its icon the moment it is pressed, ignores a second press, says
/// "Working" to a screen reader, and keeps the spinner at least a quarter of a second so a fast command does not flicker.
/// </summary>
public static class Working
{
    /// <summary>A small indeterminate spinner. With animations off in Windows it is still shown (a ring that does not turn), so the state is not lost.</summary>
    public static ProgressRing Ring(double size = 16)
    {
        var ring = new ProgressRing { IsIndeterminate = true, Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(ring, "Working");
        return ring;
    }

    /// <summary>A button that runs <paramref name="work"/> and shows the spinner while it does.</summary>
    public static Button Button(string text, Func<Task> work, SymbolRegular? icon = null, bool accent = false)
    {
        var slot = new ContentControl { Margin = new Thickness(0, 0, icon == null ? 0 : 8, 0), VerticalAlignment = VerticalAlignment.Center, Focusable = false };
        SymbolIcon? symbol = icon == null ? null : new SymbolIcon(icon.Value) { FontSize = 16 };
        slot.Content = symbol;
        slot.Width = icon == null ? 0 : 16;
        var label = new TextBlock { Text = text, VerticalAlignment = VerticalAlignment.Center };
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(slot); row.Children.Add(label);
        var b = new Button
        {
            Content = row, Appearance = accent ? ControlAppearance.Primary : ControlAppearance.Secondary, MinWidth = 80, Margin = new Thickness(0, 0, 8, 0),
        };
        AutomationProperties.SetName(b, text);
        var busy = false;
        b.Click += async (_, _) =>
        {
            if (busy) return;
            busy = true;
            slot.Content = Ring(16); slot.Width = 16; slot.Margin = new Thickness(0, 0, 8, 0);
            b.IsEnabled = false;
            AutomationProperties.SetItemStatus(b, "Working");
            var started = DateTime.UtcNow;
            // Let the spinner be drawn before work that holds the UI thread (a backup writing a file) begins.
            try { await System.Windows.Threading.Dispatcher.Yield(System.Windows.Threading.DispatcherPriority.Background); await work(); }
            catch (Exception e) { Log.Error("Button work failed: " + text, e); }
            var left = PerchMotionTokens.MinimumWorkingSeconds - (DateTime.UtcNow - started).TotalSeconds;
            if (left > 0) await Task.Delay(TimeSpan.FromSeconds(left));
            slot.Content = symbol; slot.Width = icon == null ? 0 : 16; slot.Margin = new Thickness(0, 0, icon == null ? 0 : 8, 0);
            b.IsEnabled = true;
            AutomationProperties.SetItemStatus(b, "");
            busy = false;
        };
        return b;
    }

    /// <summary>A disabled button that is already working (a sync under way): the spinner and what it is doing, drawn when the page is built.</summary>
    public static Button Busy(string text, SymbolRegular? icon = null)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        var ring = Ring(16);
        ring.Margin = new Thickness(0, 0, 8, 0);
        row.Children.Add(ring);
        row.Children.Add(new TextBlock { Text = text, VerticalAlignment = VerticalAlignment.Center });
        var b = new Button { Content = row, Appearance = ControlAppearance.Secondary, MinWidth = 80, Margin = new Thickness(0, 0, 8, 0), IsEnabled = false };
        AutomationProperties.SetName(b, text);
        AutomationProperties.SetItemStatus(b, "Working");
        return b;
    }
}
