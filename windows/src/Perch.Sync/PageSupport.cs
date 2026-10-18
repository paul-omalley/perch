using System.Windows;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Sync.Core;
using Wpf.Ui.Controls;

namespace Perch.Sync;

/// <summary>What every page here does the same way: keep working when something fails, and show a notice instead of an error.</summary>
internal static class PageSupport
{
    public static string Message(Exception e) => e switch
    {
        BackupException or WebDavException => e.Message,
        IOException or UnauthorizedAccessException => "Windows would not let Perch do that: " + e.Message,
        _ => "Something went wrong: " + e.Message,
    };

    /// <summary>Run a button's work; if it fails, say so in words.</summary>
    public static Action Guard(Action work) => () =>
    {
        try { work(); }
        catch (Exception e) { Log.Warn("A button failed: " + e.GetType().Name); Dialogs.Problem(Message(e)); }
    };

    public static Wpf.Ui.Controls.Button Button(string text, Action work, SymbolRegular? icon = null, bool accent = false) => Ui.ButtonFor(text, Guard(work), icon, accent);

    /// <summary>Build a section; if building it throws, a notice takes its place and the rest of the page is untouched.</summary>
    public static UIElement Section(string name, Func<UIElement> build)
    {
        try { return build(); }
        catch (Exception e)
        {
            Log.Warn($"The {name} section could not be built: {e.Message}");
            return Ui.Notice($"The {name} section could not be shown: {e.Message}", StatusTone.Warning);
        }
    }

    public static FrameworkElement NotReady() => Ui.ScrollPage(Ui.PageHeader("Not available"),
        Ui.Notice("Backup and Sync did not start. The log has the reason (General, then Logs).", StatusTone.Warning));

    public static UIElement Heading(string text, params UIElement[] extra)
    {
        var row = new System.Windows.Controls.StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, Margin = new Thickness(2, 0, 0, 4) };
        row.Children.Add(Ui.Text(text, 16, FontWeights.SemiBold, wrap: false));
        foreach (var e in extra) { if (e is FrameworkElement fe) fe.Margin = new Thickness(10, 0, 0, 0); row.Children.Add(e); }
        return row;
    }
}
