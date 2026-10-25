using System.Windows;
using System.Windows.Controls;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;
using Button = Wpf.Ui.Controls.Button;
using CheckBox = System.Windows.Controls.CheckBox;
using ComboBox = System.Windows.Controls.ComboBox;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Keyboards;

/// <summary>What the Native tab of the key picker needs to know about the keyboard.</summary>
internal sealed record NativePickerOptions(
    ErgohavenCapabilities Capabilities, int LayerCount, int MorseCount, KeyNaming Naming,
    Func<RmkKeyAction, string?> Refusal, Action<RmkKeyAction> Chosen, bool AllowMorse = true);

/// <summary>
/// The Native tab: what only the keyboard's own firmware (RMK) can do with a key. A grid of Universal Symbols (the same character on any layout), the Russian letters, the repeat
/// key, and a builder for the rest (a key with modifiers, tap-hold with its timing, a one-shot key, a layer with modifiers, a tap dance reference). What the keyboard does not
/// support is not shown, and nothing is written until the person presses the button: the page decides what to do with the chosen action.
/// </summary>
internal sealed class NativeActionPicker : StackPanel
{
    private readonly NativePickerOptions o;
    private readonly StackPanel formHost = new();
    private readonly TextBlock preview = Ui.Caption("");
    private Button? use;
    private int builder;
    private Func<RmkKeyAction?> current = () => null;

    public NativeActionPicker(NativePickerOptions options)
    {
        o = options;
        var caps = o.Capabilities;
        var sections = RmkPicker.Sections(caps, o.AllowMorse, o.MorseCount);
        Children.Add(Ui.Caption("These need the keyboard's own firmware, so they are written to the keyboard as RMK native actions, not as VIA keycodes. A key that holds one is shown with its name on the Keys page.").WithMargin(0, 0, 0, 6));

        if (sections.HasFlag(RmkPickerSection.UniversalSymbols))
        {
            Children.Add(Ui.Text("Universal symbols: the same character whichever layout the computer is in", 12, FontWeights.SemiBold, secondary: true).WithMargin(0, 8, 0, 6));
            var wrap = new WrapPanel();
            foreach (var s in RmkUniversalSymbols.Symbols) wrap.Children.Add(Pick(s.Glyph, s.Name, RmkUniversalSymbols.ActionFor(s), 40));
            Children.Add(wrap);
            Children.Add(Ui.Text("Layout switches", 12, FontWeights.SemiBold, secondary: true).WithMargin(0, 8, 0, 6));
            var controls = new WrapPanel();
            foreach (var c in RmkUniversalSymbols.Controls) controls.Children.Add(Pick(c.Glyph, c.Name + ". " + c.Detail, RmkUniversalSymbols.ActionFor(c), 56));
            Children.Add(controls);
        }
        if (sections.HasFlag(RmkPickerSection.RussianLetters))
        {
            Children.Add(Ui.Text("Russian letters (they type in the Russian layout; hold Shift for the capital)", 12, FontWeights.SemiBold, secondary: true).WithMargin(0, 8, 0, 6));
            var wrap = new WrapPanel();
            foreach (var l in RmkUniversalSymbols.RussianLetters) wrap.Children.Add(Pick(l.Glyph, l.Name, RmkUniversalSymbols.ActionFor(l), 40));
            Children.Add(wrap);
        }
        var specials = new WrapPanel();
        if (sections.HasFlag(RmkPickerSection.RepeatKey)) specials.Children.Add(Pick("Repeat key", "Repeats the last key pressed", RmkKeyAction.Single(RmkAction.Special(RmkAction.SpecialRepeat)), 90));
        if (sections.HasFlag(RmkPickerSection.GraveEscape)) specials.Children.Add(Pick("Grave / Escape", "Escape, or the grave accent with Shift or Gui held", RmkKeyAction.Single(RmkAction.Special(RmkAction.SpecialGraveEscape)), 110));
        if (sections.HasFlag(RmkPickerSection.TriLayer))
        {
            specials.Children.Add(Pick("Tri-layer lower", "Tri-layer: the lower layer", RmkKeyAction.Single(new RmkAction(RmkActionKind.TriLayerLower)), 110));
            specials.Children.Add(Pick("Tri-layer upper", "Tri-layer: the upper layer", RmkKeyAction.Single(new RmkAction(RmkActionKind.TriLayerUpper)), 110));
        }
        Children.Add(Ui.Text("Other", 12, FontWeights.SemiBold, secondary: true).WithMargin(0, 8, 0, 6));
        Children.Add(specials);

        Children.Add(Ui.Text("Build an action", 12, FontWeights.SemiBold, secondary: true).WithMargin(0, 14, 0, 6));
        var kinds = RmkPicker.BuilderKinds(sections).ToList();
        var kind = new ComboBox { Width = 240, Margin = new Thickness(0, 0, 0, 8), HorizontalAlignment = HorizontalAlignment.Left };
        foreach (var k in kinds) kind.Items.Add(k);
        kind.SelectedIndex = 0;
        kind.SelectionChanged += (_, _) => { builder = kind.SelectedIndex; BuildForm(kinds[Math.Max(0, kind.SelectedIndex)]); };
        Children.Add(kind);
        Children.Add(formHost);
        Children.Add(preview.WithMargin(0, 8, 0, 4));
        use = Ui.ButtonFor("Use this on the key", UseBuilt, accent: true);
        use.HorizontalAlignment = HorizontalAlignment.Left;
        Children.Add(use);
        BuildForm(kinds[0]);
    }

    private Button Pick(string text, string tip, RmkKeyAction action, double width)
    {
        var b = new Button { Content = text, MinWidth = width, Height = 34, Padding = new Thickness(8, 3, 8, 3), Margin = new Thickness(0, 0, 6, 6), ToolTip = tip };
        System.Windows.Automation.AutomationProperties.SetName(b, tip);
        b.Click += (_, _) =>
        {
            if (o.Refusal(action) is { } why) { preview.Text = why; return; }
            if (RmkLabels.IsHazard(action) && !Confirm("Put this on a key?", RmkLabels.Describe(action, o.Naming) + "\n\nThis restarts the keyboard or erases what it holds.", "Use it")) return;
            o.Chosen(action);
        };
        return b;
    }

    private void UseBuilt()
    {
        if (current() is not { } action) { preview.Text = builderIsRaw ? "Type the bytes first." : "Choose the key first."; return; }
        if (o.Refusal(action) is { } why) { preview.Text = why; return; }
        if (action.Kind == RmkKeyActionKind.Raw
            && !Confirm("Send these bytes as they are?", "Perch cannot read these bytes, so it cannot tell what they do. The keyboard is sent exactly what you typed (" + (action.RawBytes?.Length ?? 0) + " bytes), and reads it back. If it turns out to restart the keyboard or erase its settings, that is what the key will do.", "Use these bytes")) return;
        if (RmkLabels.IsHazard(action) && !Confirm("Put this on a key?", RmkLabels.Describe(action, o.Naming) + "\n\nThis restarts the keyboard or erases what it holds.", "Use it")) return;
        o.Chosen(action);
    }

    private void Update(RmkKeyAction? action)
    {
        preview.Text = action == null ? "" : o.Refusal(action) ?? ("This key will be: " + RmkLabels.Name(action, o.Naming));
    }

    // ---- the builder

    /// <summary>The keys offered inside a builder: the basic keys that exist in RMK's own list.</summary>
    private static IReadOnlyList<KeycodeGroup> HidGroups(KeyNaming naming) =>
        QmkKeycode.Groups(1, 0, null, naming).Select(g => new KeycodeGroup(g.Title, g.Items.Where(i => i.Code <= 0xFF && (i.Code == 0 || i.Code >= 4) && RmkCodec.IsHid(i.Code)).ToList()))
            .Where(g => g.Items.Count > 0).ToList();

    private UIElement HidButton(string title, byte initial, Action<byte> set)
    {
        var text = initial == 0 ? "Choose a key" : RmkLabels.HidText(initial, o.Naming).Label.Main;
        return Ui.Row(title, null, new KeyPickButton(text, () => HidGroups(o.Naming), code => { set((byte)code); BuildForm(Kinds()[builder]); }));
    }

    private bool builderIsRaw => Kinds().Count > builder && Kinds()[builder] == RmkPicker.RawKind;

    private IReadOnlyList<string> Kinds() => RmkPicker.BuilderKinds(RmkPicker.Sections(o.Capabilities, o.AllowMorse, o.MorseCount));

    private static UIElement ModsBoxes(string title, byte bits, Action<byte> set, bool naming = false)
    {
        var panel = new WrapPanel();
        var names = new[] { "Ctrl", "Shift", "Alt", "Win" };
        var left = new WrapPanel { Margin = new Thickness(0, 0, 0, 2) };
        var right = new WrapPanel();
        var current = bits;
        for (var hand = 0; hand < 2; hand++)
            for (var i = 0; i < 4; i++)
            {
                var bit = (byte)(1 << (hand * 4 + i));
                var c = new CheckBox { Content = (hand == 0 ? "" : "R ") + names[i], IsChecked = (bits & bit) != 0, Margin = new Thickness(0, 0, 10, 0) };
                c.Click += (_, _) => { current = (byte)(c.IsChecked == true ? current | bit : current & ~bit); set(current); };
                (hand == 0 ? left : right).Children.Add(c);
            }
        var stack = new StackPanel();
        stack.Children.Add(left);
        stack.Children.Add(right);
        return Ui.Row(title, "Left-hand keys on the first line, right-hand on the second", stack);
    }

    private UIElement LayerBox(string title, int initial, Action<int> set)
    {
        var box = new ComboBox { Width = 120 };
        for (var l = 0; l < Math.Max(1, o.LayerCount); l++) box.Items.Add($"Layer {l}");
        box.SelectedIndex = Math.Clamp(initial, 0, Math.Max(0, box.Items.Count - 1));
        box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0) set(box.SelectedIndex); };
        return Ui.Row(title, null, box);
    }

    // The state each builder keeps while its form is open
    private byte kwKey, kwMods, osKey, lmMods;
    private int lmLayer, morseIndex;
    private string rawText = "";
    private RmkKeyAction? rawAction;
    private RmkSubAction tap = new(), hold = new();
    private RmkProfile profile;

    private void BuildForm(string kind)
    {
        formHost.Children.Clear();
        switch (kind)
        {
            case "Key with modifiers":
                formHost.Children.Add(HidButton("Key", kwKey, k => kwKey = k));
                formHost.Children.Add(ModsBoxes("Modifiers held with it", kwMods, m => { kwMods = m; Update(Current()); }));
                current = () => kwKey == 0 || kwMods == 0 ? null : RmkKeyAction.Single(RmkAction.KeyWithMods(kwKey, kwMods));
                break;
            case "One-shot key":
                formHost.Children.Add(HidButton("Key", osKey, k => osKey = k));
                current = () => osKey == 0 ? null : RmkKeyAction.Single(RmkAction.OneShotHid(osKey));
                break;
            case "Layer with modifiers":
                formHost.Children.Add(LayerBox("Layer while held", lmLayer, l => { lmLayer = l; Update(Current()); }));
                formHost.Children.Add(ModsBoxes("Modifiers held with it", lmMods, m => { lmMods = m; Update(Current()); }));
                current = () => lmMods == 0 ? null : RmkKeyAction.Single(RmkAction.LayerWithMods(lmLayer, lmMods));
                break;
            case "Tap dance slot":
            {
                var box = new ComboBox { Width = 120 };
                for (var i = 0; i < Math.Min(o.MorseCount, 255); i++) box.Items.Add($"Slot {i}");
                box.SelectedIndex = Math.Clamp(morseIndex, 0, Math.Max(0, box.Items.Count - 1));
                box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0) { morseIndex = box.SelectedIndex; Update(Current()); } };
                formHost.Children.Add(Ui.Row("Tap dance slot", "What a tap, hold, double tap and tap then hold of this slot do is set on the Tap dance page.", box));
                current = () => RmkKeyAction.Morse(morseIndex);
                break;
            }
            case RmkPicker.RawKind:
            {
                formHost.Children.Add(Ui.Caption("The firmware's bytes for a key action, in hex (for example 02 04 01). They are shown decoded below. Only use bytes you know the keyboard accepts.").WithMargin(0, 0, 0, 6));
                var box = new TextBox { Width = 320, Text = rawText, PlaceholderText = "Bytes in hex", FontFamily = new System.Windows.Media.FontFamily("Consolas"), HorizontalAlignment = HorizontalAlignment.Left };
                box.Anchor("device.native-bytes");
                var note = Ui.Caption("");
                void Parse()
                {
                    rawText = box.Text;
                    var (action, known, problem) = RmkPicker.ParseRaw(rawText);
                    rawAction = action;
                    note.Text = problem ?? (action == null ? "" : known ? "This is: " + RmkLabels.Name(action, o.Naming) : "Perch cannot read these bytes; they would be sent as they are.");
                    Update(Current());
                    if (problem != null) preview.Text = problem;
                }
                box.TextChanged += (_, _) => Parse();
                formHost.Children.Add(box);
                formHost.Children.Add(note.WithMargin(0, 4, 0, 0));
                current = () => rawAction;
                Parse();
                break;
            }
            default:
                formHost.Children.Add(tap.Form("Tap", o, () => { BuildForm("Tap and hold"); }, () => Update(Current())));
                formHost.Children.Add(hold.Form("Hold", o, () => { BuildForm("Tap and hold"); }, () => Update(Current())));
                formHost.Children.Add(ProfileForm());
                current = () => tap.Action is { } t && hold.Action is { } h ? RmkKeyAction.TapHold(t, h, profile.Bits) : null;
                break;
        }
        Update(Current());
    }

    private RmkKeyAction? Current() => current();

    private UIElement ProfileForm()
    {
        var rows = new StackPanel();
        var mode = new ComboBox { Width = 260 };
        var modes = new RmkMorseMode?[] { null, RmkMorseMode.PermissiveHold, RmkMorseMode.HoldOnOtherPress, RmkMorseMode.Normal };
        foreach (var m in modes) mode.Items.Add(RmkProfile.ModeText(m));
        mode.SelectedIndex = Array.IndexOf(modes, profile.Mode);
        string Ms(int? v) => v?.ToString() ?? "";
        var holdBox = new TextBox { Width = 90, Text = Ms(profile.HoldMs), PlaceholderText = "default" };
        var gapBox = new TextBox { Width = 90, Text = Ms(profile.GapMs), PlaceholderText = "default" };
        var tri = new[] { "Keyboard default", "On", "Off" };
        var uni = new ComboBox { Width = 160 };
        var flow = new ComboBox { Width = 160 };
        foreach (var t in tri) { uni.Items.Add(t); flow.Items.Add(t); }
        int TriIndex(bool? v) => v == null ? 0 : v == true ? 1 : 2;
        bool? TriValue(int i) => i == 1 ? true : i == 2 ? false : null;
        uni.SelectedIndex = TriIndex(profile.UnilateralTap);
        flow.SelectedIndex = TriIndex(profile.FlowTap);
        void Apply()
        {
            int? ParseMs(string t) => int.TryParse((t ?? "").Trim(), out var n) && n > 0 ? Math.Min(n, RmkProfile.MaxMs) : null;
            profile = RmkProfile.Make(mode.SelectedIndex >= 0 ? modes[mode.SelectedIndex] : null, ParseMs(holdBox.Text), ParseMs(gapBox.Text), TriValue(uni.SelectedIndex), TriValue(flow.SelectedIndex));
            Update(Current());
        }
        mode.SelectionChanged += (_, _) => Apply();
        uni.SelectionChanged += (_, _) => Apply();
        flow.SelectionChanged += (_, _) => Apply();
        holdBox.LostFocus += (_, _) => Apply();
        gapBox.LostFocus += (_, _) => Apply();
        rows.Children.Add(Ui.Text("Timing (leave on the defaults unless this key needs its own)", 12, FontWeights.SemiBold, secondary: true).WithMargin(0, 8, 0, 4));
        rows.Children.Add(Ui.Row("Decide tap or hold", null, mode));
        rows.Children.Add(Ui.Row("Hold after (ms)", "0 or empty uses the keyboard's usual time.", holdBox));
        rows.Children.Add(Ui.Row("Gap between taps (ms)", "0 or empty uses the keyboard's usual time.", gapBox));
        rows.Children.Add(Ui.Row("Same-hand keys count as taps", null, uni));
        rows.Children.Add(Ui.Row("Flow tap", null, flow));
        return rows;
    }
}

/// <summary>One half of a tap-hold, or any single action the builders take: a kind and the fields that kind needs. Its <see cref="Action"/> is null until it is complete.</summary>
internal sealed class RmkSubAction
{
    public string Kind = "Key";
    public byte Key, Mods;
    public int Layer;
    public int UniversalIndex;

    public RmkAction? Action => Kind switch
    {
        "Key" => Key == 0 ? null : RmkAction.PressHid(Key),
        "Modifier" => Mods == 0 ? null : RmkAction.Modifier(Mods),
        "Key with modifiers" => Key == 0 || Mods == 0 ? null : RmkAction.KeyWithMods(Key, Mods),
        "Layer (hold)" => RmkAction.Layer(RmkActionKind.LayerOn, Layer),
        "Layer (toggle)" => RmkAction.Layer(RmkActionKind.LayerToggle, Layer),
        "One-shot modifier" => Mods == 0 ? null : RmkAction.OneShotMods(Mods),
        "Universal symbol" => RmkAction.User(RmkUniversalSymbols.Symbols[Math.Clamp(UniversalIndex, 0, RmkUniversalSymbols.Symbols.Count - 1)].Id),
        "Russian letter" => RmkAction.User(RmkUniversalSymbols.RussianLetters[Math.Clamp(UniversalIndex, 0, RmkUniversalSymbols.RussianLetters.Count - 1)].Id),
        "Repeat key" => RmkAction.Special(RmkAction.SpecialRepeat),
        "Nothing" => RmkAction.None,
        _ => null,
    };

    public UIElement Form(string title, NativePickerOptions o, Action rebuild, Action changed)
    {
        var kinds = RmkPicker.SubActionKinds(o.Capabilities).ToList();
        var panel = new StackPanel { Margin = new Thickness(0, 0, 0, 6) };
        var kind = new ComboBox { Width = 200 };
        foreach (var k in kinds) kind.Items.Add(k);
        kind.SelectedIndex = Math.Max(0, kinds.IndexOf(Kind));
        kind.SelectionChanged += (_, _) => { if (kind.SelectedIndex >= 0 && kinds[kind.SelectedIndex] != Kind) { Kind = kinds[kind.SelectedIndex]; rebuild(); } };
        panel.Children.Add(Ui.Row(title, null, kind));
        var groups = QmkKeycode.Groups(1, 0, null, o.Naming).Select(g => new KeycodeGroup(g.Title, g.Items.Where(i => i.Code <= 0xFF && (i.Code >= 4) && RmkCodec.IsHid(i.Code)).ToList())).Where(g => g.Items.Count > 0).ToList();
        if (Kind is "Key" or "Key with modifiers")
            panel.Children.Add(Ui.Row("  Key", null, new KeyPickButton(Key == 0 ? "Choose a key" : RmkLabels.HidText(Key, o.Naming).Label.Main, () => groups, code => { Key = (byte)code; rebuild(); })));
        if (Kind is "Modifier" or "Key with modifiers" or "One-shot modifier")
        {
            var wrap = new WrapPanel();
            var names = new[] { "Ctrl", "Shift", "Alt", "Win", "R Ctrl", "R Shift", "R Alt", "R Win" };
            for (var i = 0; i < 8; i++)
            {
                var bit = (byte)(1 << i);
                var c = new CheckBox { Content = names[i], IsChecked = (Mods & bit) != 0, Margin = new Thickness(0, 0, 10, 0) };
                c.Click += (_, _) => { Mods = (byte)(c.IsChecked == true ? Mods | bit : Mods & ~bit); changed(); };
                wrap.Children.Add(c);
            }
            panel.Children.Add(Ui.Row("  Modifiers", null, wrap));
        }
        if (Kind is "Layer (hold)" or "Layer (toggle)")
        {
            var box = new ComboBox { Width = 120 };
            for (var l = 0; l < Math.Max(1, o.LayerCount); l++) box.Items.Add($"Layer {l}");
            box.SelectedIndex = Math.Clamp(Layer, 0, Math.Max(0, box.Items.Count - 1));
            box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0) { Layer = box.SelectedIndex; changed(); } };
            panel.Children.Add(Ui.Row("  Layer", null, box));
        }
        if (Kind is "Universal symbol" or "Russian letter")
        {
            var list = Kind == "Universal symbol" ? RmkUniversalSymbols.Symbols : RmkUniversalSymbols.RussianLetters;
            var box = new ComboBox { Width = 200 };
            foreach (var u in list) box.Items.Add($"{u.Glyph}   {u.Name}");
            box.SelectedIndex = Math.Clamp(UniversalIndex, 0, list.Count - 1);
            box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0) { UniversalIndex = box.SelectedIndex; changed(); } };
            panel.Children.Add(Ui.Row("  Character", null, box));
        }
        return panel;
    }
}

/// <summary>A button that opens the Native tab's picker in a popup, for the places that take one action (a combo's output, a tap dance's tap or hold).</summary>
internal sealed class NativePickButton : Grid
{
    private readonly Button button;
    private readonly System.Windows.Controls.Primitives.Popup popup = new()
    {
        StaysOpen = false, AllowsTransparency = true, Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom,
        PopupAnimation = System.Windows.Controls.Primitives.PopupAnimation.Fade,
    };

    public NativePickButton(string text, Func<NativePickerOptions> options, Action<RmkKeyAction> chosen)
    {
        button = new Button { Content = text, MinWidth = 90, Margin = new Thickness(6, 0, 0, 0) };
        popup.PlacementTarget = button;
        button.Click += (_, _) =>
        {
            var o = options();
            var picker = new NativeActionPicker(o with { Chosen = a => { popup.IsOpen = false; chosen(a); } });
            var scroll = new ScrollViewer { Content = picker, MaxHeight = 460, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            var frame = new Border { Width = 520, Padding = new Thickness(14), CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), Child = scroll, Margin = new Thickness(6) };
            frame.SetResourceReference(Border.BackgroundProperty, Application.Current?.TryFindResource("SolidBackgroundFillColorBaseBrush") != null ? "SolidBackgroundFillColorBaseBrush" : "ControlFillColorDefaultBrush");
            frame.SetResourceReference(Border.BorderBrushProperty, "CardStrokeColorDefaultBrush");
            popup.Child = frame;
            popup.IsOpen = true;
        };
        Children.Add(button);
        Children.Add(popup);
    }
}
