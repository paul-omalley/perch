using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Pointer tools (the Mac's Pointer tools page): Cursor Wrap, Auto Hide Cursor, Find my pointer (the double-tap spotlight) and Mouse Jump. One setting for the whole PC,
/// shared with the Mac. All four are off until they are turned on.
/// </summary>
internal sealed class PointerToolsPage : PointerPageBase
{
    private StackPanel container = new();      // made again by every Build (the shell builds the same page object each time it is opened)
    private PointerToolsSettings local = new();
    private FindMyPointerPreview? preview;
    protected override string DockCaption => "Find my pointer";
    protected override double DockHeight => 190;
    private readonly Dispatcher ui = System.Windows.Application.Current.Dispatcher;
    private Action? unsubscribe;
    private DispatcherTimer? problemTimer;
    private StackPanel? problemHost;

    public override string Id => "pointer.shared.tools";
    public override string Title => "Pointer tools";
    public override SymbolRegular Icon => SymbolRegular.CursorClick24;
    public override int Order => 37;
    public override string? Subtitle => "Wrap the pointer around the screen edges, hide it while you type, find it with a circle of light, and jump it between displays. All are off until you turn them on.";
    protected override bool IsShared => true;

    private static readonly SpotlightKey[] Keys = { SpotlightKey.Control, SpotlightKey.Option, SpotlightKey.Shift, SpotlightKey.Command };

    protected override IEnumerable<UIElement> Body()
    {
        preview = new FindMyPointerPreview();
        preview.Configure(PointerConfig.PointerTools(Host.Config));
        Dock = preview;
        container = new StackPanel();
        Rebuild();
        unsubscribe?.Invoke();
        // Something else switched a tool on or off (the tray menu, Home, a button or automation): show it. Not for this page's own saves, which would rebuild it under a slider being dragged.
        void OnConfig()
        {
            if (HasPendingEdits || Environment.TickCount64 - LastCommitTick < 700) return;
            ui.BeginInvoke(new Action(Rebuild));
        }
        Host.ConfigChanged += OnConfig;
        unsubscribe = () => Host.ConfigChanged -= OnConfig;
        yield return container;
    }

    public override void Closed()
    {
        problemTimer?.Stop(); problemTimer = null;
        unsubscribe?.Invoke(); unsubscribe = null;
        base.Closed();
    }

    private void Rebuild()
    {
        CommitNow();
        container.Children.Clear();
        UIElement[] parts;
        try { parts = Sections().ToArray(); }
        catch (Exception e) { Log.Error("The pointer tools page failed to build", e); parts = new[] { Ui.Notice("This part could not be shown: " + e.Message, StatusTone.Bad) }; }
        foreach (var p in parts) container.Children.Add(p);
    }

    private void T(Action<PointerToolsSettings> change, bool rebuild = false)
    {
        change(local);
        preview?.Configure(local);
        Edit(c => PointerConfig.UpdatePointerTools(c, change));
        if (rebuild) Rebuild();
    }

    private IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.PointerTools(Host.Config);
        var s = local;

        // Cursor Wrap
        var wrap = new List<UIElement> { Ui.ToggleRow("Cursor Wrap", "Wrap the pointer around the edges of the screens.", s.WrapEnabled, v => T(x => x.WrapEnabled = v, rebuild: true)).Anchor("wrap.toggle") };
        if (s.WrapEnabled)
        {
            wrap.Add(Ui.ToggleRow("Left and right", null, s.WrapHorizontal, v => T(x => x.WrapHorizontal = v)));
            wrap.Add(Ui.ToggleRow("Top and bottom", null, s.WrapVertical, v => T(x => x.WrapVertical = v)));
            wrap.Add(Ui.ToggleRow("Also with a single display", null, s.WrapOnSingleDisplay, v => T(x => x.WrapOnSingleDisplay = v)));
            wrap.Add(Ui.ToggleRow("Also while a button is held (dragging)", null, s.WrapWhileDragging, v => T(x => x.WrapWhileDragging = v)));
        }
        wrap.Add(Ui.Caption("Push the pointer against the outer edge of all your displays and it comes out on the opposite side, level with where it left. Handy with a trackball and several screens. It never wraps between two displays that sit side by side."));
        yield return Ui.Section("Cursor Wrap", null, wrap.ToArray());

        // Auto Hide Cursor
        var hide = new List<UIElement> { Ui.ToggleRow("Auto Hide Cursor", "Hide the pointer when it is not moving.", s.HideEnabled, v => T(x => x.HideEnabled = v, rebuild: true)).Anchor("autohide.toggle") };
        if (s.HideEnabled)
        {
            hide.Add(PageRows.Slider("Auto Hide delay", "Hide the pointer after it has rested this long.", 1, 30, Math.Clamp(s.HideAfterSeconds, 1, 30), v => T(x => x.HideAfterSeconds = Math.Round(v * 2) / 2), v => $"{v:0.0} s", 0.5).Anchor("autohide.delay"));
            hide.Add(Ui.ToggleRow("Hide it as soon as I type", null, s.HideWhileTyping, v => T(x => x.HideWhileTyping = v)));
        }
        hide.Add(Ui.Caption("Moving the pointer or pressing a button brings it back. The pointer always comes back if Perch quits, and the next time Perch starts if it was closed unexpectedly. Programs that draw their own pointer (some games and drawing tools) still show it."));
        yield return Ui.Section("Auto Hide Cursor", null, hide.ToArray());

        // Find my pointer (the double-tap spotlight; its settings and command ids keep the name "spotlight")
        var spot = new List<UIElement> { Ui.ToggleRow("Find my pointer", "Tap a key twice and the screen dims except a circle round the pointer.", s.SpotlightEnabled, v => T(x => x.SpotlightEnabled = v, rebuild: true)).Anchor("find.toggle") };
        if (s.SpotlightEnabled)
        {
            spot.Add(Ui.ComboRow("Key", "Alt is Option on a Mac, and the Windows key is Command.", Keys, Math.Max(Array.IndexOf(Keys, s.SpotlightKey), 0), k => k.WindowsTitle(), k => T(x => x.SpotlightKey = k), 200));
            spot.Add(PageRows.Slider("Circle size", null, 60, 400, Math.Clamp(s.SpotlightRadius, 60, 400), v => T(x => x.SpotlightRadius = Math.Round(v / 10) * 10), v => $"{v:0} px", 10).Anchor("find.size"));
            spot.Add(PageRows.Slider("How dark", null, 10, 95, Math.Round(Math.Clamp(s.SpotlightDim, 0.1, 0.95) * 100), v => T(x => x.SpotlightDim = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5).Anchor("find.dark"));
            spot.Add(PageRows.Slider("Fade away after", null, 0, 20, Math.Clamp(s.SpotlightFadeSeconds, 0, 20), v => T(x => x.SpotlightFadeSeconds = Math.Round(v)), v => v < 0.5 ? "Click or Esc" : $"{v:0} s", 1));
        }
        spot.Add(Ui.Row("Try it", "The screen dims except a circle around the pointer, which follows it until you click, press Esc or tap again.",
            Ui.ButtonFor("Try it", () => PointerFeature.ShowSpotlight())));
        yield return Ui.Section("Find my pointer", null, spot.ToArray());

        // Mouse Jump
        var jumpRows = new List<UIElement> { Ui.ToggleRow("Mouse Jump", "Jump the pointer from a map of your displays.", s.JumpEnabled, v => T(x => x.JumpEnabled = v, rebuild: true)).Anchor("jump.toggle") };
        if (s.JumpEnabled)
        {
            problemHost = new StackPanel();
            jumpRows.Add(Ui.Row("Shortcut", "Click the box, then press the keys. Use Ctrl, Alt, Shift or the Windows key with another key.", new ShortcutRecorder(s.JumpKeyCode, s.JumpModifiers, (code, mods) =>
            {
                T(x => { x.JumpKeyCode = code; x.JumpModifiers = mods.ToList(); });
                CommitNow();
                ShowProblemSoon();
            })));
            jumpRows.Add(problemHost);
            RefreshProblem();
            jumpRows.Add(PageRows.Slider("Map size", null, 30, 90, Math.Round(Math.Clamp(s.JumpMapWidth, 0.3, 0.9) * 100), v => T(x => x.JumpMapWidth = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5));
            jumpRows.Add(Ui.ToggleRow("Show a picture of each display", "Without the pictures the map shows each display's number and name.", s.JumpPreviews, v => T(x => x.JumpPreviews = v)));
        }
        jumpRows.Add(Ui.Row("Show the map", "A small map of your displays opens. Click where you want the pointer, or press the number of a display. Esc closes it.",
            Ui.ButtonFor("Show the map", () => PointerFeature.ShowMouseJump())));
        yield return Ui.Section("Mouse Jump", null, jumpRows.ToArray());
    }

    /// <summary>Tell the person when the shortcut did not take (another program has it). Windows says so a moment after the setting is saved.</summary>
    private void RefreshProblem()
    {
        if (problemHost == null) return;
        problemHost.Children.Clear();
        if (PointerFeature.Current?.Tools.JumpShortcutProblem is { } problem) problemHost.Children.Add(Ui.Notice(problem, StatusTone.Warning));
    }

    private void ShowProblemSoon()
    {
        problemTimer?.Stop();
        problemTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        problemTimer.Tick += (_, _) => { problemTimer?.Stop(); RefreshProblem(); };
        problemTimer.Start();
    }
}
