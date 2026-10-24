using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.WindowTools;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Always On Top: pin the front window so it stays above everything else (Windows really does this, for any program), with a shortcut, a thin border that
/// follows the window, and an optional see-through look. The settings are shared with the Mac. Nothing is pinned when Perch starts, and every pinned window
/// is let go when Perch quits.
/// </summary>
internal sealed class AlwaysOnTopPage : PresentingPageBase
{
    private WindowToolsSettings local = new();
    private StackPanel? problemHost;
    private DispatcherTimer? problemTimer;
    private string? lastMessage;
    private bool lastWasProblem;

    public override string Id => "pointer.shared.alwaysontop";
    public override string Title => "Always On Top";
    public override SymbolRegular Icon => SymbolRegular.Pin24;
    public override int Order => 38;
    protected override string Detail => "Keep a window above all the others, such as notes, a timer or a video, while you work in another. Nothing is pinned when Perch starts.";

    private static AlwaysOnTopService? Service => PointerFeature.Current?.Pins;

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        if (s == null) { stop = () => { }; return; }
        s.Changed += changed;
        stop = () => s.Changed -= changed;
    }

    public override void Closed()
    {
        problemTimer?.Stop(); problemTimer = null;
        base.Closed();
    }

    private void W(Action<WindowToolsSettings> change, bool rebuild = false)
    {
        change(local);
        Edit(c => PointerConfig.UpdateWindowTools(c, change));
        if (rebuild) Rebuild();
    }

    protected override IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.WindowTools(Host.Config);
        var s = local;
        var service = Service;
        var pinnedNow = service?.Entries ?? Array.Empty<(long Handle, string Label)>();

        var top = new List<UIElement>();
        if (lastMessage != null) top.Add(Ui.Notice(lastMessage, lastWasProblem ? StatusTone.Warning : StatusTone.Info));
        var buttons = new StackPanel { Orientation = Orientation.Horizontal };
        buttons.Children.Add(Ui.ButtonFor("Pin or unpin the front window", () => Show(service?.Toggle()), SymbolRegular.Pin24, accent: true));
        if (pinnedNow.Count > 0) buttons.Children.Add(Ui.ButtonFor("Unpin all", () => { PointerFeature.UnpinAll(); lastMessage = null; Rebuild(); }));
        top.Add(Ui.Row("Pin the window in front", "Perch uses the last window you were working in when you press this button, so click the window first, or use the shortcut below.", buttons));
        yield return Ui.Section("Always On Top", "This is the real thing: Windows keeps the window above the others. It can also be pinned from the tray menu, from any button (in the Tools actions) and from automation. Perch's own windows, the desktop and the taskbar are never pinned, and a window that already stays on top by itself is left alone.", top.ToArray());

        if (pinnedNow.Count > 0)
        {
            var rows = new List<UIElement>();
            foreach (var (handle, label) in pinnedNow)
            {
                var h = handle;
                rows.Add(Ui.Row(label, null, Ui.ButtonFor("Unpin", () => { service?.Unpin(h); Rebuild(); })));
            }
            yield return Ui.Section("Pinned now", "A pinned window that you close is forgotten.", rows.ToArray());
        }
        else yield return Ui.Section("Pinned now", null, Ui.Caption("Nothing is pinned."));

        problemHost = new StackPanel();
        yield return Ui.Section("Shortcut", null,
            Ui.Row("Shortcut", "Click the box, then press the keys. Press it again to let the window go. Use Ctrl, Alt, Shift or the Windows key with another key.",
                new ShortcutRecorder(s.AlwaysOnTopKeyCode, s.AlwaysOnTopModifiers, (code, mods) =>
                {
                    W(x => { x.AlwaysOnTopKeyCode = code; x.AlwaysOnTopModifiers = mods.ToList(); });
                    CommitNow();
                    ShowProblemSoon();
                })).Anchor("pin.shortcut"),
            problemHost);
        RefreshProblem();

        yield return Ui.Section("Look", "The border and the see-through look change pinned windows as they are pinned, and are undone when a window is let go.",
            Ui.ToggleRow("Draw a border around pinned windows", "A thin coloured line that follows the window, so you can tell which one is pinned.", s.PinBorder, v => W(x => x.PinBorder = v, rebuild: true)),
            s.PinBorder ? EffectsPage.ColourRow("Border colour", "A hex colour such as #0A84FF.", s.PinBorderColor, hex => W(x => x.PinBorderColor.TrySetHex(hex))) : new Grid(),
            PageRows.Slider("See-through", "100% is solid. A lower number lets what is behind the pinned window show through.", 30, 100, Math.Round(Math.Clamp(s.PinOpacity, 0.3, 1) * 100), v => W(x => x.PinOpacity = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5).Anchor("pin.opacity"),
            Ui.ToggleRow("Let clicks go through pinned windows", "Clicks land on whatever is under the pinned window, so you can read it without it getting in the way. Use the shortcut or Unpin to get it back; you cannot click it while this is on.", s.PinClickThrough, v => W(x => x.PinClickThrough = v)));
    }

    private void Show(PinResult? r)
    {
        if (r is { } result) { lastMessage = result.Message; lastWasProblem = !result.Ok; }
        Rebuild();
    }

    private void RefreshProblem()
    {
        if (problemHost == null) return;
        problemHost.Children.Clear();
        if (Service?.ShortcutProblem is { } problem) problemHost.Children.Add(Ui.Notice(problem, StatusTone.Warning));
    }

    private void ShowProblemSoon()
    {
        problemTimer?.Stop();
        problemTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        problemTimer.Tick += (_, _) => { problemTimer?.Stop(); RefreshProblem(); };
        problemTimer.Start();
    }
}
