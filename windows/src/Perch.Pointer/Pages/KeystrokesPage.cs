using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Keystrokes (the Mac's Keystrokes page): key caps on screen and keyboard sounds, one setting for the whole PC. A live preview shows sample keys in
/// the chosen look as the settings are changed.
/// </summary>
internal sealed class KeystrokesPage : PointerPageBase
{
    private StackPanel container = new();
    private Canvas previewCanvas = new();
    private KeyCapsLayer? preview;
    private DispatcherTimer? previewTimer;
    private KeystrokeSettings local = new();
    private int step, generation;

    protected override string DockCaption => "Key caps";

    public override string Id => "pointer.shared.keystrokes";
    public override string Title => "Keystrokes";
    public override SymbolRegular Icon => SymbolRegular.Keyboard24;
    public override int Order => 33;
    protected override bool IsShared => true;

    private static readonly KeyCap[][] Samples =
    {
        new[] { KeyCaps.ModifierCap(0x11)!, KeyCaps.ModifierCap(0x5B)!, KeyCaps.Cap(0x4B, "k") },
        new[] { KeyCaps.Cap(0x08, null) },
        new[] { KeyCaps.ModifierCap(0x11)!, KeyCaps.Cap(0x55, "u") },
        new[] { KeyCaps.ModifierCap(0x10)!, KeyCaps.ModifierCap(0x12)!, KeyCaps.Cap(0x34, "4") },
        new[] { KeyCaps.Cap(0x1B, null) },
        new[] { KeyCaps.Cap(0x20, " ") },
    };

    protected override IEnumerable<UIElement> Body()
    {
        local = PointerConfig.Keystrokes(Host.Config);
        container = new StackPanel();
        previewCanvas = new Canvas { Width = 520, Height = 130, ClipToBounds = true, IsHitTestVisible = false };
        previewCanvas.SetResourceReference(Panel.BackgroundProperty, "ControlFillColorSecondaryBrush");
        preview = new KeyCapsLayer(previewCanvas);
        previewCanvas.SizeChanged += (_, _) => ShowSample();
        previewTimer?.Stop();
        previewTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.7) };
        previewTimer.Tick += (_, _) => { step++; ShowSample(); };
        previewTimer.Start();
        Rebuild();
        // The key caps are drawn by the same code as the real ones, in the dock under the page.
        Dock = new Border { Child = previewCanvas, CornerRadius = new CornerRadius(8), ClipToBounds = true };
        yield return container;
    }

    public override void Closed()
    {
        previewTimer?.Stop(); previewTimer = null;
        base.Closed();
    }

    /// <summary>Change a setting: the preview follows at once, and the change is saved a moment later.</summary>
    private void K(Action<KeystrokeSettings> change, bool rebuild = false)
    {
        change(local);
        Edit(c => PointerConfig.UpdateKeystrokes(c, change));
        ShowSample();
        if (rebuild) Rebuild();
    }

    private void ShowSample()
    {
        if (preview == null || previewCanvas.ActualWidth < 10) return;
        var s = local.Clone();
        s.Position = ScreenPosition.Center;
        s.Opacity = Math.Max(s.Opacity, 0.3);
        var w = previewCanvas.ActualWidth; var h = previewCanvas.ActualHeight;
        preview.Clear();
        preview.Configure(s, SystemParameters.WindowGlassColor, () => new Rect(10, 8, Math.Max(w - 20, 10), Math.Max(h - 16, 10)));
        generation++;
        preview.Show(new KeystrokeDisplay(Samples[step % Samples.Length], generation));
    }

    private static readonly KeystrokeDisplayMode[] Modes = { KeystrokeDisplayMode.All, KeystrokeDisplayMode.Shortcuts };
    private static readonly KeystrokeScreens[] Screens = { KeystrokeScreens.Pointer, KeystrokeScreens.Main, KeystrokeScreens.All };
    private static readonly KeyCapStyle[] Styles = { KeyCapStyle.Retro, KeyCapStyle.Flat, KeyCapStyle.Glass };

    private void Rebuild()
    {
        CommitNow();
        container.Children.Clear();
        UIElement[] parts;
        try { parts = Sections().ToArray(); }
        catch (Exception e) { Log.Error("The Keystrokes page failed to build", e); parts = new[] { Ui.Notice("This part could not be shown: " + e.Message, StatusTone.Bad) }; }
        foreach (var p in parts) container.Children.Add(p);
    }

    private UIElement Presets(string title, Action<RGBA> apply)
    {
        var wrap = new WrapPanel();
        foreach (var (name, value) in KeystrokeSettings.ColorPresets)
        {
            var v = value.Clone();
            var b = Ui.ButtonFor(name, () => { apply(v.Clone()); Rebuild(); });
            b.Margin = new Thickness(0, 2, 6, 2);
            wrap.Children.Add(b);
        }
        return Ui.Row(title, null, wrap);
    }

    private IEnumerable<UIElement> Sections()
    {
        var s = local;

        yield return Ui.Section("Keystrokes", "Show the keys you press as key caps on screen, and hear a mechanical keyboard as you type. Nothing you type is saved, and nothing is shown or heard while a password field has the keyboard. The tray menu and any button can also turn it on and off.",
            Ui.ToggleRow("Keystrokes", null, s.Enabled, on => K(x =>
            {
                // Turning it on brings key caps and sounds back if both had been switched off on their own.
                if (on) { var back = x.SwitchedOn(); x.Enabled = back.Enabled; x.ShowKeys = back.ShowKeys; x.SoundEnabled = back.SoundEnabled; }
                else x.Enabled = false;
            }, rebuild: true)).Anchor("keys.enabled"),
            ToolShortcutRow.Make(PresentingTool.Keystrokes, "Shortcut", "Turns Keystrokes on or off from anywhere.", s.ToggleKeyCode, s.ToggleModifiers, (c, m) => K(x => { x.ToggleKeyCode = c; x.ToggleModifiers = m; }), CommitNow));

        var sheet = PointerConfig.CheatSheet(Host.Config);
        yield return Ui.Section("Cheat sheet", "Hold the shortcut to see what your mouse buttons and Actions Ring do in the app in front, and your keyboard's layers. Perch asks for it to be left out of screen shares; check that in your meeting app before relying on it. A button can do the same: Pointer & Effects > Cheat sheet.",
            Ui.Row("Shortcut to hold", "Click the box, then press the keys.", new ShortcutRecorder(sheet.KeyCode, sheet.Modifiers, (c, m) =>
            {
                Edit(config => PointerConfig.SetCheatSheet(config, new CheatSheetSettings { KeyCode = c, Modifiers = m.ToList() }));
                CommitNow();
            })));

        var caps = new List<UIElement> { Ui.ToggleRow("Show the keys on screen", null, s.ShowKeys, on => K(x => x.ShowKeys = on, rebuild: true)).Anchor("keys.show") };
        if (s.ShowKeys)
        {
            caps.Add(Ui.ComboRow("Show", null, Modes, Array.IndexOf(Modes, s.DisplayMode),
                m => m == KeystrokeDisplayMode.All ? "All keystrokes" : "Only shortcuts (Ctrl, Alt or Win with a key)", m => K(x => x.DisplayMode = m), 300));
            caps.Add(Ui.ComboRow("On", null, Screens, Array.IndexOf(Screens, s.Screens),
                m => m switch { KeystrokeScreens.Pointer => "The screen the pointer is on", KeystrokeScreens.Main => "The main screen", _ => "Every screen" }, m => K(x => x.Screens = m), 260));
            var positions = Enum.GetValues<ScreenPosition>();
            caps.Add(Ui.ComboRow("Position", null, positions, Array.IndexOf(positions, s.Position), p => p.Title(), p => K(x => x.Position = p), 200));
        }
        yield return Ui.Section("Key caps", null, caps.ToArray());

        if (s.ShowKeys)
        {
            var sizes = Enum.GetValues<KeyCapSize>(); var transitions = Enum.GetValues<KeyTransition>();
            yield return Ui.Section("Look", null,
                Ui.ComboRow("Style", null, Styles, Array.IndexOf(Styles, s.Style), t => t.ToString(), t => K(x => x.Style = t)),
                Ui.ComboRow("Size", null, sizes, Array.IndexOf(sizes, s.Size), t => t.Title(), t => K(x => x.Size = t)),
                Ui.ComboRow("Transition", null, transitions, Array.IndexOf(transitions, s.Transition), t => t.Title(), t => K(x => x.Transition = t)),
                PageRows.Slider("Stay on screen for", null, 0.3, 5, s.Duration, v => K(x => x.Duration = Math.Round(v * 10) / 10), v => $"{v:0.0} s", 0.1),
                PageRows.Slider("Space between keys", null, 0, 30, s.Spacing, v => K(x => x.Spacing = Math.Round(v)), v => $"{v:0} px", 1),
                PageRows.Slider("Opacity", null, 30, 100, Math.Round(s.Opacity * 100), v => K(x => x.Opacity = Math.Round(v) / 100), v => $"{v:0}%", 1));

            var colours = new List<UIElement>
            {
                EffectsPage.ColourRow("Key colour", "A hex colour such as #3D66EB.", s.KeyColor, hex => K(x => x.KeyColor.TrySetHex(hex))),
                Presets("Key colour presets", c => K(x => x.KeyColor = c)),
                Ui.ToggleRow("Modifier keys use the Windows accent colour", null, s.ModifierUsesAccent, on => K(x => x.ModifierUsesAccent = on, rebuild: true)),
            };
            if (!s.ModifierUsesAccent) colours.Add(EffectsPage.ColourRow("Modifier colour", null, s.ModifierColor, hex => K(x => x.ModifierColor.TrySetHex(hex))));
            colours.Add(Ui.ToggleRow("Esc uses the Windows accent colour", null, s.EscapeUsesAccent, on => K(x => x.EscapeUsesAccent = on, rebuild: true)));
            if (!s.EscapeUsesAccent) colours.Add(EffectsPage.ColourRow("Esc colour", null, s.EscapeColor, hex => K(x => x.EscapeColor.TrySetHex(hex))));
            if (s.Style == KeyCapStyle.Retro) colours.Add(EffectsPage.ColourRow("Tray colour", null, s.BorderColor, hex => K(x => x.BorderColor.TrySetHex(hex))));
            yield return Ui.Section("Colours", null, colours.ToArray());
        }

        var sound = new List<UIElement> { Ui.ToggleRow("Play keyboard sounds", null, s.SoundEnabled, on => K(x => x.SoundEnabled = on, rebuild: true)).Anchor("keys.sound") };
        if (s.SoundEnabled)
        {
            var packs = KeySoundPlayer.Available();
            if (packs.Count == 0) sound.Add(Ui.Notice("No keyboard sound packs were found next to Perch.", StatusTone.Warning));
            else
            {
                var current = Math.Max(packs.ToList().IndexOf(s.SoundPack), 0);
                sound.Add(Ui.ComboRow("Keyboard", null, packs, current, p => p, p => K(x => x.SoundPack = p), 220));
            }
            sound.Add(PageRows.Slider("Volume", null, 0, 100, Math.Round(s.SoundVolume * 100), v => K(x => x.SoundVolume = Math.Round(v) / 100), v => $"{v:0}%", 1));
            sound.Add(PageRows.Slider("Stereo spread", "How far a key's sound moves toward its side of the keyboard.", 0, 100, Math.Round(s.SoundSpread * 100), v => K(x => x.SoundSpread = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5));
            sound.Add(Ui.ToggleRow("Play the sound of a key coming back up", null, s.KeyUpSounds, on => K(x => x.KeyUpSounds = on)));
            sound.Add(Ui.ToggleRow("Typewriter bell on Return", "Return and Enter ring a typewriter bell instead of the usual key sound.", s.ReturnBell, on => K(x => x.ReturnBell = on)));
            // The ways to hear it, together on a line of their own so the sliders and switches above line up.
            var hear = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 6, 0, 2) };
            var keys = Ui.ButtonFor("Try the keys", () => { CommitNow(); PointerFeature.Current?.TryKeySound(local.Clone()); });
            keys.Margin = new Thickness(0, 0, 8, 0);
            var bell = Ui.ButtonFor("Ring the bell", () => { CommitNow(); PointerFeature.Current?.TryBell(local.Clone()); });
            bell.IsEnabled = KeySoundPlayer.BellAvailable();
            hear.Children.Add(keys); hear.Children.Add(bell);
            sound.Add(hear);
        }
        yield return Ui.Section("Sound", s.SoundEnabled ? "Each key always sounds the same, and the big keys (space, enter, backspace, tab) use the deeper recordings. Sounds only play while Keystrokes is on." : null, sound.ToArray());
    }
}
