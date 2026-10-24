using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Threading;
using Perch.Core.Config;
using Perch.Core.Design;
using Perch.Platform.Features;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Platform.Ui;

/// <summary>One toast: what it says, its icon, and the button it offers (an Undo).</summary>
public sealed record ToastItem(string Text, SymbolRegular Symbol, string? ActionTitle, Action? Action, double Seconds)
{
    public Guid Id { get; } = Guid.NewGuid();
}

/// <summary>
/// A short message that floats at the bottom of the window and goes away by itself: "Backed up", "Ran Find my pointer". Two and a half seconds, or six
/// when there is something to press. A deletion that can be taken back stays for ten seconds with an Undo button (<see cref="OfferUndo"/>), which is how
/// Perch avoids "are you sure?" for anything it can restore exactly. A newer toast replaces the older one, so the change stays and the chance to undo
/// it goes (the same as Mail or Explorer). The same centre serves every window: each window that wants toasts puts a <see cref="ToastHost"/> in it.
/// </summary>
public static class ToastCenter
{
    public static ToastItem? Current { get; private set; }
    public static event Action? Changed;
    private static DispatcherTimer? timer;

    public static void Show(string text, SymbolRegular symbol = SymbolRegular.CheckmarkCircle24, string? actionTitle = null, Action? action = null) =>
        Present(new ToastItem(text, symbol, actionTitle, action, action == null ? 2.5 : 6.0));

    /// <summary>"Deleted Coding" with an Undo button for ten seconds. <paramref name="undo"/> must put everything back exactly as it was.</summary>
    public static void OfferUndo(string text, Action undo, SymbolRegular symbol = SymbolRegular.Delete24) =>
        Present(new ToastItem(text, symbol, "Undo", undo, PerchMotionTokens.UndoSeconds));

    private static void Present(ToastItem toast)
    {
        Run(() =>
        {
            Current = toast;
            timer?.Stop();
            timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(toast.Seconds) };
            timer.Tick += (_, _) => { timer?.Stop(); if (Current?.Id == toast.Id) { Current = null; Changed?.Invoke(); } };
            timer.Start();
            Changed?.Invoke();
        });
    }

    public static void Dismiss() => Run(() => { timer?.Stop(); Current = null; Changed?.Invoke(); });

    /// <summary>The toast's button was pressed: do what it offers, then let it go.</summary>
    public static void Perform(ToastItem toast)
    {
        try { toast.Action?.Invoke(); }
        catch (Exception e) { Log.Error("A toast's action failed", e); }
        if (Current?.Id == toast.Id) Dismiss();
    }

    private static void Run(Action work)
    {
        var d = Application.Current?.Dispatcher;
        if (d == null || d.CheckAccess()) work(); else d.BeginInvoke(work);
    }
}

/// <summary>
/// Shows <see cref="ToastCenter"/>'s current toast as a capsule at the bottom centre of whatever it is placed over. It takes no room when there is
/// no toast and never blocks a click on what is under it (only the capsule itself is hit). The text is a live region, so a screen reader says it, and
/// an Undo toast says that Undo is there for ten seconds.
/// </summary>
public sealed class ToastHost : Grid
{
    private readonly Border capsule = new();
    private readonly TextBlock text = new() { TextWrapping = TextWrapping.Wrap, MaxWidth = 460, VerticalAlignment = VerticalAlignment.Center };
    private readonly SymbolIcon icon = new() { FontSize = 16, VerticalAlignment = VerticalAlignment.Center };
    private readonly Button action = new() { Appearance = ControlAppearance.Transparent, Padding = new Thickness(10, 3, 10, 3), FontWeight = FontWeights.SemiBold };
    private ToastItem? shown;

    public ToastHost()
    {
        IsHitTestVisible = false;
        VerticalAlignment = VerticalAlignment.Bottom; HorizontalAlignment = HorizontalAlignment.Center;
        Margin = new Thickness(16, 0, 16, 22);
        Visibility = Visibility.Collapsed;
        icon.SetResourceReference(Control.ForegroundProperty, PerchTheme.Secondary);
        text.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Primary);
        text.FontSize = PerchTypeScale.Callout.Size;
        AutomationProperties.SetLiveSetting(text, AutomationLiveSetting.Polite);
        action.Click += (_, _) => { if (shown != null) ToastCenter.Perform(shown); };
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        icon.Margin = new Thickness(0, 0, 10, 0);
        row.Children.Add(icon); row.Children.Add(text); row.Children.Add(action);
        capsule.Child = row;
        capsule.CornerRadius = new CornerRadius(22);
        capsule.Padding = new Thickness(16, 8, 8, 8);
        capsule.BorderThickness = new Thickness(1);
        capsule.IsHitTestVisible = true;
        capsule.SetResourceReference(Border.BackgroundProperty, PerchTheme.SolidSurface);
        capsule.SetResourceReference(Border.BorderBrushProperty, PerchTheme.Hairline);
        capsule.Effect = new DropShadowEffect { BlurRadius = 24, ShadowDepth = 4, Direction = 270, Opacity = 0.18, Color = Colors.Black };
        capsule.RenderTransform = new TranslateTransform();
        Children.Add(capsule);
        Loaded += (_, _) => { ToastCenter.Changed += Update; Update(); };
        Unloaded += (_, _) => ToastCenter.Changed -= Update;
    }

    private void Update()
    {
        var now = ToastCenter.Current;
        if (now == null)
        {
            if (shown == null) return;
            shown = null;
            PerchMotion.Fade(capsule, 0, completed: () => { if (shown == null) { Visibility = Visibility.Collapsed; IsHitTestVisible = false; } });
            return;
        }
        var fresh = shown == null;
        shown = now;
        text.Text = now.Text;
        icon.Symbol = now.Symbol;
        action.Visibility = now.ActionTitle == null ? Visibility.Collapsed : Visibility.Visible;
        action.Content = now.ActionTitle ?? "";
        AutomationProperties.SetName(action, now.ActionTitle == "Undo" ? "Undo: " + now.Text : now.ActionTitle ?? "");
        AutomationProperties.SetHelpText(capsule, now.ActionTitle == "Undo" ? $"Undo is available for {(int)now.Seconds} seconds." : "");
        Visibility = Visibility.Visible;
        IsHitTestVisible = true;
        if (fresh || capsule.Opacity < 1)
        {
            capsule.Opacity = 0;
            var move = (TranslateTransform)capsule.RenderTransform;
            if (!PerchMotion.Reduced) { move.Y = 14; PerchMotion.To(move, TranslateTransform.YProperty, 0, PerchMotion.State); }
            PerchMotion.Fade(capsule, 1, PerchMotion.State);
        }
        Announce();
    }

    /// <summary>Tell a screen reader. The live region does most of it; this raises the event for the readers that wait for one.</summary>
    private void Announce()
    {
        try
        {
            var peer = UIElementAutomationPeer.FromElement(text) ?? UIElementAutomationPeer.CreatePeerForElement(text);
            peer?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        }
        catch (Exception e) { Log.Warn("Toast announcement: " + e.Message); }
    }
}

/// <summary>
/// A change to the configuration that can be taken back: it acts at once and offers Undo for ten seconds. The edit works on a copy of the live
/// config and returns what puts the replaced parts back (usually <c>undo.Restore</c> of a <c>ConfigUndo</c> from <c>ConfigEdits</c>), or null when
/// there was nothing to do (then nothing is saved and no toast shows). Undo restores only those parts, so something changed elsewhere in the
/// meantime stays.
/// </summary>
public static class UndoableEdit
{
    public static AppConfig Copy(AppConfig config) => ConfigStore.Decode(ConfigStore.Encode(config));

    /// <summary>
    /// Offers Undo for a change that has already been made (by a service that saves for itself): <paramref name="restore"/> puts the replaced parts back into a
    /// copy of the live config, which is then saved. Capture what you are about to replace first (<c>ConfigUndo.Capture</c>), make the change, then call this.
    /// </summary>
    public static void Offer(IPerchHost host, string message, Action<AppConfig> restore, SymbolRegular symbol = SymbolRegular.Delete24, Action? afterUndo = null)
    {
        ToastCenter.OfferUndo(message, () =>
        {
            var back = Copy(host.Config);
            restore(back);
            host.UpdateConfig(back);
            afterUndo?.Invoke();
        }, symbol);
    }

    public static bool Do(IPerchHost host, string message, Func<AppConfig, Action<AppConfig>?> edit, SymbolRegular symbol = SymbolRegular.Delete24, Action? afterUndo = null)
    {
        try
        {
            var changed = Copy(host.Config);
            var restore = edit(changed);
            if (restore == null) return false;
            host.UpdateConfig(changed);
            ToastCenter.OfferUndo(message, () =>
            {
                var back = Copy(host.Config);
                restore(back);
                host.UpdateConfig(back);
                afterUndo?.Invoke();
            }, symbol);
            return true;
        }
        catch (Exception e)
        {
            Log.Error("Could not make the change: " + message, e);
            return false;
        }
    }
}
