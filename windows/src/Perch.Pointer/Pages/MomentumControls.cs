using System.Windows;
using System.Windows.Controls;
using Perch.Core.Config;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Momentum;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>Reusable Inertia scrolling controls for PointerPage (shared wheel and per-mouse).</summary>
internal static class MomentumControls
{
    public static UIElement BuildScrollSection(AppConfig config, string? device, bool shared, Action<Action<AppConfig>> edit)
    {
        var panel = new StackPanel();
        void Render(AppConfig current)
        {
            panel.Children.Clear();
            var m = PointerConfig.Momentum(current, device);
            var s = m.Scroll;
            panel.Children.Add(Ui.ToggleRow("Inertia scrolling",
                "Scrolling keeps gliding after a fast spin of the wheel or a roll of the trackball in scroll mode.",
                s.Enabled, on =>
                {
                    edit(c => PointerConfig.EditMomentum(c, device, x => x.Scroll.Enabled = on));
                    var copy = PointerConfig.Copy(current);
                    PointerConfig.EditMomentum(copy, device, x => x.Scroll.Enabled = on);
                    Render(copy);
                }).Anchor("momentum.scroll"));
            if (!s.Enabled) return;

            panel.Children.Add(Ui.Divider());
            var presets = MomentumEditing.PresetChoices.ToArray();
            var shown = s.Tuning.DisplayedPreset();
            var buttons = new WrapPanel();
            foreach (var preset in presets)
            {
                var p = preset;
                var b = Ui.ButtonFor(PresetTitle(p), () =>
                {
                    edit(c => PointerConfig.EditMomentum(c, device, x => x.Scroll.Tuning.Choose(p)));
                    var copy = PointerConfig.Copy(current);
                    PointerConfig.EditMomentum(copy, device, x => x.Scroll.Tuning.Choose(p));
                    Render(copy);
                });
                if (p == shown) b.Appearance = ControlAppearance.Primary;
                b.Margin = new Thickness(0, 2, 8, 2);
                buttons.Children.Add(b);
            }
            panel.Children.Add(Ui.Row("Preset", shown == MomentumPreset.Custom ? "Custom mix of glide, firmness and sensitivity." : "Sets the three sliders together.", buttons));

            panel.Children.Add(Ui.Divider());
            panel.Children.Add(PageRows.Slider("Glide", "How long scrolling keeps gliding after a spin.", 0, 1, s.Tuning.Glide,
                v => edit(c => PointerConfig.EditMomentum(c, device, x => x.Scroll.Tuning.MoveGlide(v))), v => $"{v:0.00}", 0.05));
            panel.Children.Add(Ui.Divider());
            panel.Children.Add(PageRows.Slider("Firmness", "0 fades slowly; 1 stops more firmly.", 0, 1, s.Tuning.Firmness,
                v => edit(c => PointerConfig.EditMomentum(c, device, x => x.Scroll.Tuning.MoveFirmness(v))), v => $"{v:0.00}", 0.05));
            panel.Children.Add(Ui.Divider());
            panel.Children.Add(PageRows.Slider("Sensitivity", "How readily a spin starts a glide.", 0, 1, s.Tuning.Sensitivity,
                v => edit(c => PointerConfig.EditMomentum(c, device, x => x.Scroll.Tuning.MoveSensitivity(v))), v => $"{v:0.00}", 0.05));
            panel.Children.Add(Ui.Divider());
            panel.Children.Add(Ui.ToggleRow("Keep gliding when the ball stops",
                "In scroll mode, a fast roll that you stop (or release) keeps the page gliding.",
                s.KeepGlidingAfterBallRelease, on => edit(c => PointerConfig.EditMomentum(c, device, x => x.Scroll.KeepGlidingAfterBallRelease = on))));
            panel.Children.Add(Ui.Divider());
            panel.Children.Add(Ui.ToggleRow("Stop gliding on a click",
                "A click ends the scroll glide. Wheel ticks and ball movement always do.",
                s.StopOnClick, on => edit(c => PointerConfig.EditMomentum(c, device, x => x.Scroll.StopOnClick = on))));

            if (shared)
            {
                panel.Children.Add(Ui.Divider());
                panel.Children.Add(Ui.ToggleRow("Also use the shared Inertia scrolling on the trackpad",
                    "The trackpad keeps its own Cursor coast settings.",
                    PointerConfig.SharedWheel(current).MomentumOnTrackpad == true,
                    on => edit(c => PointerConfig.SetMomentumOnTrackpad(c, on))));
            }
        }
        Render(config);
        return Ui.Section("Inertia scrolling", "Free-spinning momentum for the wheel and trackball scroll mode.", panel);
    }

    internal static string PresetTitle(MomentumPreset p) => p switch
    {
        MomentumPreset.LightBall => "Light ball",
        MomentumPreset.HeavyBall => "Heavy ball",
        MomentumPreset.Silky => "Silky",
        _ => "Custom",
    };
}
