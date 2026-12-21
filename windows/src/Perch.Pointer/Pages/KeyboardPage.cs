using System.Windows;
using System.Windows.Controls;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Core.HyperKey;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>Keyboard settings page: configure the Hyper key (Ctrl, Alt, Win and Shift held together) and its tap action.</summary>
internal sealed class KeyboardPage : PresentingPageBase
{
    private HyperKeySettings local = new();
    private bool choosing;
    private string? chooseNotice;

    public override string Id => "pointer.shared.keyboard";
    public override string Title => "Keyboard";
    public override SymbolRegular Icon => SymbolRegular.Keyboard24;
    public override int Order => 45;
    protected override string Detail => "Make a key into Hyper: Ctrl, Alt, Win and Shift held together.";

    protected override void Watch(Action changed, out Action stop)
    {
        var ctrl = PointerFeature.Current?.HyperKey;
        if (ctrl == null) { stop = () => { }; return; }
        ctrl.StatusChanged += changed;
        stop = () => ctrl.StatusChanged -= changed;
    }

    public override void Closed()
    {
        CancelChoosing();
        base.Closed();
    }

    private void W(Action<HyperKeySettings> change, bool rebuild = false)
    {
        change(local);
        Edit(c => PointerConfig.UpdateHyperKey(c, change));
        if (rebuild) Rebuild();
    }

    protected override IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.HyperKey(Host.Config);
        var s = local;

        yield return Ui.Section(null,
            "Hyper holds Ctrl, Alt, Win and Shift together. Caps Lock stops toggling capitals while this is on.",
            Ui.ToggleRow("Use a Hyper key", null, s.Enabled, v => W(h => h.Enabled = v, rebuild: true)).Anchor("hyper.enabled"));

        var keyItems = new List<UIElement>();
        var keyCombo = new ComboBox { MinWidth = 220 };
        var keyChoices = new List<(string Tag, HyperSource? Source, string Title)>();
        foreach (var p in HyperSource.Presets) keyChoices.Add((p.Encoded, p, p.Title));
        if (!HyperSource.Presets.Contains(s.Source)) keyChoices.Add((s.Source.Encoded, s.Source, s.Source.Title));
        keyChoices.Add(("__another__", null, "Another key…"));
        foreach (var c in keyChoices) keyCombo.Items.Add(c.Title);
        keyCombo.SelectedIndex = Math.Max(0, keyChoices.FindIndex(c => c.Source?.Equals(s.Source) == true));
        keyCombo.SelectionChanged += (_, _) =>
        {
            var idx = keyCombo.SelectedIndex;
            if (idx < 0 || idx >= keyChoices.Count) return;
            var picked = keyChoices[idx];
            chooseNotice = null;
            if (picked.Source == null)
            {
                StartChoosing();
            }
            else
            {
                CancelChoosing();
                W(h => h.Source = picked.Source, rebuild: true);
            }
        };
        keyItems.Add(Ui.Row("Hyper key", null, keyCombo).Anchor("hyper.key"));

        if (choosing)
        {
            keyItems.Add(Ui.Row("Press the key you want to use. Esc cancels.", null,
                Ui.ButtonFor("Cancel", () => { CancelChoosing(); Rebuild(); })));
        }
        if (chooseNotice != null)
            keyItems.Add(Ui.Notice(chooseNotice, StatusTone.Warning));

        var boundCodes = Host.Config.Bindings
            .Where(b => b.Trigger.Kind == Perch.Core.Config.Trigger.Key)
            .Select(b => b.Trigger.Value)
            .ToHashSet();
        foreach (var p in Host.Config.Profiles)
            foreach (var b in p.Bindings)
                if (b.Trigger.Kind == Perch.Core.Config.Trigger.Key) boundCodes.Add(b.Trigger.Value);
        if (HyperKeyMapping.Warning(s.Source, boundCodes) is { } warning)
            keyItems.Add(Ui.Notice(warning, StatusTone.Warning));

        var tapOptions = HyperTapActionExtensions.Offered(s.Source, s.TapAction);
        var tapCombo = new ComboBox { MinWidth = 220 };
        foreach (var opt in tapOptions) tapCombo.Items.Add(opt.Title());
        tapCombo.SelectedIndex = Math.Max(0, tapOptions.ToList().IndexOf(s.TapAction));
        tapCombo.SelectionChanged += (_, _) =>
        {
            var idx = tapCombo.SelectedIndex;
            if (idx < 0 || idx >= tapOptions.Count) return;
            W(h => h.TapAction = tapOptions[idx], rebuild: true);
        };
        keyItems.Add(Ui.Row("When tapped on its own", "Pressed and let go with no other key between.", tapCombo).Anchor("hyper.tap"));

        if (s.TapAction == HyperTapAction.CapsLock)
        {
            if (s.Source.Equals(HyperSource.CapsLock))
                keyItems.Add(Ui.Caption("A quick tap toggles capitals and the keyboard light. Holding it, or pressing another key or mouse button while it is down, is Hyper and leaves Caps Lock alone."));
            else
                keyItems.Add(Ui.Notice("Caps Lock is chosen here, but Caps Lock is not the Hyper key now, so a tap does nothing. Choose another action, or make Caps Lock the Hyper key.", StatusTone.Warning));
        }

        if (s.TapAction == HyperTapAction.Shortcut)
        {
            var recorder = new ShortcutRecorder(s.TapKeyCode, s.TapModifiers, (code, mods) =>
            {
                W(h => { h.TapKeyCode = code; h.TapModifiers = mods.ToList(); }, rebuild: true);
            });
            keyItems.Add(Ui.Row("Shortcut to press",
                s.HasTapShortcut
                    ? $"A quick tap presses {MacKeyMap.Describe(s.TapKeyCode, s.TapModifiers)}. Any of the four modifiers can be used."
                    : "No shortcut is set, so a tap does nothing. Click the box to record one.",
                recorder));
        }

        yield return Ui.Section("The key", null, keyItems.ToArray());

        var status = PointerFeature.Current?.HyperKey.StatusText ?? "Off";
        yield return Ui.Section("Status", null,
            Ui.Row("Right now", null, Ui.Text(status, 14, FontWeights.SemiBold, wrap: false)).Anchor("hyper.status"));
    }

    private void StartChoosing()
    {
        var ctrl = PointerFeature.Current?.HyperKey;
        if (ctrl == null) { chooseNotice = "Perch hooks are not ready yet."; Rebuild(); return; }
        choosing = true;
        ctrl.BeginKeyCapture(vk =>
        {
            choosing = false;
            if (vk == null) { Rebuild(); return; }
            var usage = HyperKeyMapping.UsageForVk(vk.Value);
            var source = usage is { } u ? HyperSource.TryParse($"usage:{u}") : null;
            if (source == null || usage == HyperKeyMapping.TriggerUsage)
            {
                chooseNotice = usage == HyperKeyMapping.TriggerUsage
                    ? "F19 is reserved by Perch. Choose a different key."
                    : "That key cannot be used as Hyper. Choose another, or pick Caps Lock or a right-hand modifier.";
                Rebuild();
                return;
            }
            chooseNotice = null;
            W(h => h.Source = source, rebuild: true);
        });
        Rebuild();
    }

    private void CancelChoosing()
    {
        choosing = false;
        PointerFeature.Current?.HyperKey.CancelKeyCapture();
    }
}
