using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Pointer.Pages;

/// <summary>
/// The highlighter and magnifier for one mouse (the Mac's Effects tab): which effects, their sizes and colours, how the pointer
/// behaves while a button is held, the fade, and how a held button starts an effect.
/// </summary>
internal sealed class EffectsPage : PointerPageBase
{
    public override string Id => "pointer.effects";
    public override string Title => "Effects";
    public override SymbolRegular Icon => SymbolRegular.Sparkle24;
    public override int Order => 20;

    protected override IEnumerable<UIElement> Body()
    {
        var host = Host;
        var fx = PointerConfig.Effects(host.Config, Device);
        var gate = PointerConfig.Gate(host.Config, Device);
        void Fx(Action<EffectSettings> change) => Edit(c => PointerConfig.UpdateEffects(c, Device, change));
        void Gate(Action<GateConfig> change) => Edit(c => PointerConfig.UpdateGate(c, Device, change));

        yield return OwnSettingsBanner();

        // ---- how the pointer behaves while a button is held
        var modes = new[] { PointerMode.HighlightFirst, PointerMode.CursorFirst };
        yield return Ui.Section("Highlighter in hold mode", "Toggle mode always follows the pointer, since nothing is being held.",
            Ui.ComboRow("While the button is held", null, modes, Array.IndexOf(modes, fx.PointerMode),
                m => m == PointerMode.HighlightFirst ? "Freeze the pointer, the effect moves" : "The pointer moves, the effect follows",
                m => Fx(e => e.PointerMode = m), 330));

        // ---- which effects, and previews. At least one effect always stays on; the switches show what the file now says.
        var selected = fx.Selected.ToList();
        var spotlightRow = Ui.ToggleRow("Spotlight", "Dims the screen around the pointer.", selected.Contains(EffectKind.Vignette), _ => { });
        var magnifierRow = Ui.ToggleRow("Magnifier", "A lens that magnifies the screen around the pointer.", selected.Contains(EffectKind.Magnifier), _ => { });
        var spotlightSwitch = SwitchOf(spotlightRow);
        var magnifierSwitch = SwitchOf(magnifierRow);
        var syncing = false;
        void Wire(ToggleSwitch sw, EffectKind kind)
        {
            sw.Checked += (_, _) => Changed(kind, true);
            sw.Unchecked += (_, _) => Changed(kind, false);
        }
        void Changed(EffectKind kind, bool on)
        {
            if (syncing) return;
            selected = EffectSelection.Toggle(selected, kind, on);
            var result = selected.ToList();
            Edit(c => PointerConfig.UpdateEffects(c, Device, e => e.Selected = result.ToList()));
            syncing = true;
            spotlightSwitch.IsChecked = selected.Contains(EffectKind.Vignette);
            magnifierSwitch.IsChecked = selected.Contains(EffectKind.Magnifier);
            syncing = false;
        }
        Wire(spotlightSwitch, EffectKind.Vignette);
        Wire(magnifierSwitch, EffectKind.Magnifier);
        yield return Ui.Section("Effects", "A double click or double press cycles through the ticked effects, in this order.",
            spotlightRow, magnifierRow,
            Ui.Row("Preview", "Three seconds, following your pointer.", Ui.Horizontal(
                Ui.ButtonFor("Preview spotlight", () => Preview(EffectKind.Vignette)),
                Ui.ButtonFor("Preview magnifier", () => Preview(EffectKind.Magnifier)))));

        // ---- spotlight
        yield return Ui.Section("Spotlight", null,
            PageRows.Slider("Size", "Hole diameter, as a share of the screen height.", 10, 100, fx.VignetteDiameterPercent, v => Fx(e => e.VignetteDiameterPercent = Math.Round(v)), v => $"{v:0}%", 1),
            PageRows.Slider("Dimming", null, 10, 100, Math.Round(fx.VignetteColor.A * 100), v => Fx(e => e.VignetteColor.A = Math.Round(v) / 100), v => $"{v:0}%", 1),
            ColourRow("Colour", "A hex colour such as #000000.", fx.VignetteColor, hex => Fx(e => e.VignetteColor.TrySetHex(hex))),
            Ui.ToggleRow("Dim only the screen the pointer is on", null, fx.OnlyCurrentScreen, on => Fx(e => e.OnlyCurrentScreen = on)));

        // ---- magnifier
        var liveRates = PageRows.Slider("Frame rate", "Higher is smoother and uses more power. The lens follows the pointer on every frame at any rate.",
            10, 60, fx.LiveFrameRate, v => Fx(e => e.LiveFrameRate = Math.Round(v / 5) * 5), v => $"{v:0} fps", 5);
        var liveHost = new StackPanel();
        void ShowLive(bool live)
        {
            liveHost.Children.Clear();
            if (live) liveHost.Children.Add(liveRates);
            else liveHost.Children.Add(Ui.Caption("Off gives a single frozen snapshot, taken when the lens appears.").WithMargin(0, 6, 0, 0));
        }
        ShowLive(fx.MagnifierLive);
        yield return Ui.Section("Magnifier", "Live needs Windows 10 (version 2004) or newer. It copies only the patch of screen under the lens.",
            PageRows.Slider("Size", "Lens diameter, as a share of the screen height.", 10, 100, fx.MagnifierDiameterPercent, v => Fx(e => e.MagnifierDiameterPercent = Math.Round(v)), v => $"{v:0}%", 1),
            PageRows.Slider("Magnification", null, 1.25, 6, fx.Magnification, v => Fx(e => e.Magnification = Math.Round(v / 0.25) * 0.25), v => $"{v:0.00}x", 0.25),
            ColourRow("Rim colour", "A hex colour such as #FFFFFF. A black band always sits outside it.", fx.MagnifierColor, hex => Fx(e => e.MagnifierColor.TrySetHex(hex))),
            Ui.ToggleRow("Live: update as the screen changes", null, fx.MagnifierLive, on => { Fx(e => e.MagnifierLive = on); ShowLive(on); }),
            liveHost);

        // ---- behaviour
        yield return Ui.Section("Behaviour", null,
            PageRows.Slider("Fade in and out", null, 0.05, 1.5, fx.FadeDuration, v => Fx(e => e.FadeDuration = Math.Round(v / 0.05) * 0.05), v => $"{v:0.00} s", 0.05),
            Ui.ToggleRow("Keep the effect after releasing the button (hold mode)", "A click, a key (Return, Space, Esc, Backspace, arrows) or moving the pointer takes it away.", fx.Freeze, on => Fx(e => e.Freeze = on)),
            Ui.ToggleRow("Centre the pointer when an effect starts", null, fx.CenterOnStart, on => Fx(e => e.CenterOnStart = on)),
            Ui.ToggleRow("Confine the effect to the screen it started on", null, fx.Boxing, on => Fx(e => e.Boxing = on)));

        // ---- timing
        yield return Ui.Section("Timing and sensitivity", "How a held button starts an effect. The counts are raw steps from the mouse, so they depend on the mouse.",
            PageRows.Slider("Movement before a held button starts the effect", "Logi uses 20.", 5, 100, gate.StartDistance, v => Gate(g => g.StartDistance = Math.Round(v)), v => $"{v:0} counts", 1),
            PageRows.Slider("Hold time before it starts on its own", null, 0.2, 1.5, gate.HoldThreshold, v => Gate(g => g.HoldThreshold = Math.Round(v / 0.05) * 0.05), v => $"{v:0.00} s", 0.05),
            PageRows.Slider("Double press window (hold mode)", null, 0.3, 2, gate.DoublePressWindow, v => Gate(g => g.DoublePressWindow = Math.Round(v / 0.05) * 0.05), v => $"{v:0.00} s", 0.05),
            PageRows.Slider("Double click window (toggle mode)", "Turning an effect off waits this long to see if a second click is coming.", 0.2, 1, gate.ToggleClickWindow,
                v => Gate(g => g.ToggleClickWindow = Math.Round(v / 0.05) * 0.05), v => $"{v:0.00} s", 0.05));
    }

    private static ToggleSwitch SwitchOf(Grid row) => row.Children.OfType<ToggleSwitch>().First();

    private void Preview(EffectKind kind)
    {
        CommitNow();
        PointerFeature.Current?.Preview(Device, kind);
    }

    /// <summary>A colour as a swatch and a hex box. Typing a colour that cannot be read puts the old one back.</summary>
    private static UIElement ColourRow(string title, string description, RGBA colour, Action<string> changed)
    {
        Brush BrushOf(string hex)
        {
            var c = RGBA.ParseHex(hex) ?? (0, 0, 0);
            return new SolidColorBrush(Color.FromRgb((byte)Math.Round(c.R * 255), (byte)Math.Round(c.G * 255), (byte)Math.Round(c.B * 255)));
        }
        var current = colour.ToHex();
        var swatch = new Border { Width = 24, Height = 24, CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(1), Background = BrushOf(current), Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
        swatch.SetResourceReference(Border.BorderBrushProperty, "ControlStrokeColorDefaultBrush");
        var box = new TextBox { Text = current, Width = 110 };
        void Apply()
        {
            if (RGBA.ParseHex(box.Text) == null) { box.Text = current; return; }
            var parsed = RGBA.ParseHex(box.Text)!.Value;
            current = new RGBA(parsed.R, parsed.G, parsed.B).ToHex();
            box.Text = current;
            swatch.Background = BrushOf(current);
            changed(current);
        }
        box.LostFocus += (_, _) => Apply();
        box.KeyDown += (_, e) => { if (e.Key == Key.Enter) Apply(); };
        return Ui.Row(title, description, Ui.Horizontal(swatch, box));
    }
}
