using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;
using Button = Wpf.Ui.Controls.Button;
using CheckBox = System.Windows.Controls.CheckBox;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Keyboards;

/// <summary>What the Vial pages share: the lock notice (with an Unlock button) shown above anything that would change the keyboard.</summary>
internal static class VialPageParts
{
    public static UIElement LockNotice(KeyboardBoard board)
    {
        var parts = new List<UIElement> { Ui.Notice(Vial.LockedMessage, StatusTone.Warning) };
        if (board.UnlockPhase is VialUnlockPhase.Started or VialUnlockPhase.Polling)
            parts.Add(Ui.Caption("Hold the unlock keys on the keyboard: " + string.Join(" and ", board.UnlockKeys.Select(k => k.ToString())) + ".").WithMargin(0, 4, 0, 0));
        else parts.Add(Ui.ButtonFor("Unlock", () => board.StartUnlock(), SymbolRegular.LockOpen24, accent: true).WithMargin(0, 6, 0, 0));
        return Ui.Stack(parts.ToArray()).WithMargin(0, 0, 0, 12);
    }

    public static IReadOnlyList<KeycodeGroup> Groups(KeyboardBoard board) =>
        QmkKeycode.Groups(board.State?.LayerCount ?? 4, board.State?.MacroCount ?? 0, board.Definition.CustomKeycodes.Select(c => (c.Name, c.ShortName, c.Title)).ToList(), board.Naming, tapDances: board.EntryCount(VialDynamicKind.TapDance));

    public static IReadOnlyList<string> CustomNames(KeyboardBoard board) => board.Definition.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList();
}

/// <summary>
/// A page of QMK settings drawn from groups: the keyboard's own (from its definition) or Vial's standard ones the keyboard says it has (Advanced). Switches, choices and numbers,
/// each read and written over Vial. Every row has the label on the left and its control in one fixed-width column on the right, so rows line up.
/// </summary>
internal sealed class VialSettingsPage : BoardPage
{
    private const double ControlWidth = 300;
    private readonly bool advanced;
    private bool? shownUnlocked;
    private readonly Dictionary<int, DispatcherTimer> debounce = new();

    public VialSettingsPage(KeyboardBoard board, bool advanced = false) : base(board) { this.advanced = advanced; }

    public override string Id => advanced ? "keyboards.vial-advanced" : "keyboards.vial-settings";
    public override string Title => advanced ? "Advanced" : "Settings";
    public override SymbolRegular Icon => advanced ? SymbolRegular.WrenchScrewdriver24 : SymbolRegular.Settings24;
    public override int Order => advanced ? 29 : 24;
    public override string? Subtitle => advanced ? "Vial's standard settings: timings, auto shift, mouse keys and more." : "The keyboard's own settings.";

    private bool Loaded => advanced ? Board.AdvancedLoaded : Board.SettingsLoaded;
    private bool Loading => advanced ? Board.AdvancedLoading : Board.SettingsLoading;
    private IReadOnlyList<VialSettingGroup> Groups => advanced ? Board.AdvancedGroups : Board.VialExtras!.Settings;

    private void Load() { if (advanced) Board.LoadAdvanced(); else Board.LoadSettings(); }

    protected override void OnShown()
    {
        Board.EnsureLoaded();
        if (!Loaded && !Loading && Board.State != null) Load();
    }

    protected override void OnClosed() { foreach (var t in debounce.Values) t.Stop(); debounce.Clear(); }

    protected override bool NeedsRedraw(BoardChange change) => change switch
    {
        BoardChange.Loaded => true,
        BoardChange.Problem or BoardChange.Note => true,
        BoardChange.Settings => true,
        BoardChange.Vial => shownUnlocked != Board.Unlocked,
        _ => false,
    };

    protected override FrameworkElement Render()
    {
        var header = Ui.PageHeader(Board.Title, Title);
        if (NotReady(header) is { } waiting) return waiting;
        if (!Loaded && !Loading) Load();
        shownUnlocked = Board.Unlocked;
        var locked = Board.LockRefusal != null;
        var parts = new List<UIElement>();
        if (Board.SettingsNote != null) parts.Add(Ui.Notice(Board.SettingsNote, StatusTone.Warning));
        if (locked) parts.Add(VialPageParts.LockNotice(Board));
        if (Loading && !Loaded) parts.Add(Working(advanced ? "Asking the keyboard which settings it has..." : "Reading the keyboard's settings...", 0, true).Element);
        var anyRows = false;
        foreach (var group in Groups)
        {
            var rows = new List<UIElement>();
            foreach (var field in VialSettings.Drawable(group))
            {
                if (!Board.SettingStored.TryGetValue(field.Qsid, out var stored)) continue;
                var row = RowFor(field, VialSettings.ValueOf(field, stored));
                row.IsEnabled = !locked;
                if (locked) row.ToolTip = "Unlock the keyboard first";
                rows.Add(row);
            }
            if (rows.Count > 0) { anyRows = true; parts.Add(Ui.Section(group.Name, null, rows.ToArray())); }
        }
        if (Loaded && !anyRows)
            parts.Add(Ui.Text(advanced ? "This keyboard reports none of Vial's standard settings." : "This keyboard lists no settings of its own.", 13, secondary: true));
        if (advanced && Board.UnknownSettingIds.Count > 0)
            parts.Add(Ui.Caption("The keyboard also has settings Perch has no description for (ids " + string.Join(", ", Board.UnknownSettingIds) + "), so it leaves them alone."));
        return Ui.ScrollPage(header, parts.ToArray());
    }

    private static FrameworkElement Pin(FrameworkElement control, HorizontalAlignment align)
    {
        control.HorizontalAlignment = align;
        return new Border { Width = ControlWidth, Child = control };
    }

    private FrameworkElement RowFor(VialSettingField field, long value)
    {
        switch (field.Type)
        {
            case VialSettingType.Boolean:
            {
                var t = new Wpf.Ui.Controls.ToggleSwitch { IsChecked = value != 0 };
                t.Checked += (_, _) => Board.SetSetting(field, 1);
                t.Unchecked += (_, _) => Board.SetSetting(field, 0);
                return Ui.Row(field.Title, null, Pin(t, HorizontalAlignment.Right));
            }
            case VialSettingType.Select:
            {
                var box = new ComboBox();
                foreach (var v in field.Variants) box.Items.Add(v);
                box.SelectedIndex = (int)Math.Clamp(value, 0, Math.Max(0, field.Variants.Count - 1));
                box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0 && box.SelectedIndex != value) Board.SetSetting(field, box.SelectedIndex); };
                return Ui.Row(field.Title, null, Pin(box, HorizontalAlignment.Stretch));
            }
            default:
            {
                var min = field.Min ?? 0;
                var max = field.Max ?? 255;
                var slider = new Slider { Minimum = min, Maximum = max, Value = Math.Clamp(value, min, max), IsSnapToTickEnabled = true, TickFrequency = 1, VerticalAlignment = VerticalAlignment.Center };
                // The number is a click-to-type field; a typed value goes through the slider, so it is sent once, after the same short wait as a drag.
                var label = TypableSlider.Field(slider, field.Title, v => ((long)Math.Round(v)).ToString(), 1, 64);
                var grid = new Grid { Width = ControlWidth };
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                Grid.SetColumn(slider, 0); Grid.SetColumn(label, 1);
                grid.Children.Add(slider); grid.Children.Add(label);
                var current = value;
                // Sent a moment after the slider stops, so dragging does not write on every step.
                slider.ValueChanged += (_, e) =>
                {
                    var n = (long)Math.Round(e.NewValue);
                    if (n == current) return;
                    if (!debounce.TryGetValue(field.Qsid, out var timer))
                    {
                        timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(450) };
                        debounce[field.Qsid] = timer;
                    }
                    timer.Stop();
                    var target = n;
                    EventHandler? fire = null;
                    fire = (_, _) => { timer.Stop(); timer.Tick -= fire; current = target; Board.SetSetting(field, target); };
                    timer.Tick += fire;
                    timer.Start();
                };
                return Ui.Row(field.Title, null, grid);
            }
        }
    }
}

/// <summary>One kind of dynamic entry (tap dance, combos, key overrides, alt repeat): the list of slots with a summary, and an editor for the chosen one.</summary>
internal sealed class VialEntriesPage : BoardPage
{
    private readonly VialDynamicKind kind;
    private int? selected;
    private int tab;
    private object? draft;
    private bool? shownUnlocked;

    public VialEntriesPage(KeyboardBoard board, VialDynamicKind kind) : base(board) { this.kind = kind; }

    public override string Id => "keyboards.vial-" + kind.ToString().ToLowerInvariant();
    public override string Title => VialDynamic.Title(kind);
    public override SymbolRegular Icon => kind switch
    {
        VialDynamicKind.TapDance => SymbolRegular.CursorHover24, VialDynamicKind.Combo => SymbolRegular.Merge24,
        VialDynamicKind.KeyOverride => SymbolRegular.ArrowSwap24, _ => SymbolRegular.ArrowRepeatAll24,
    };
    public override int Order => kind switch { VialDynamicKind.TapDance => 25, VialDynamicKind.Combo => 26, VialDynamicKind.KeyOverride => 27, _ => 28 };
    public override string? Subtitle => kind switch
    {
        VialDynamicKind.TapDance => "A key that does different things when tapped, held or double tapped.",
        VialDynamicKind.Combo => "Press several keys together to send another key.",
        VialDynamicKind.KeyOverride => "Send a different key when a key is pressed with chosen modifiers.",
        _ => "Choose what the repeat key sends after each key.",
    };

    protected override void OnShown()
    {
        Board.EnsureLoaded();
        if (Board.State != null) LoadIfNeeded();
    }

    private void LoadIfNeeded()
    {
        // Only the slots on the tab being looked at are read, as they are asked for.
        if (Board.EntryCount(kind) > 0) Board.LoadEntries(kind, tab * KeyboardBoard.EntryTabSize);
        // A combo or tap dance may hold RMK native actions (a read); a combo may be limited to a layer (also a read).
        if (kind is VialDynamicKind.Combo or VialDynamicKind.TapDance) Board.LoadDynamicNative();
        if (kind == VialDynamicKind.Combo) Board.LoadComboLayers(Enumerable.Range(tab * KeyboardBoard.EntryTabSize, KeyboardBoard.EntryTabSize).Where(i => i < Board.EntryCount(kind)));
    }

    private bool HoldsNative(int index) => kind switch
    {
        VialDynamicKind.Combo => Board.DynamicNativeAt(true, index, 0) != null,
        VialDynamicKind.TapDance => Enumerable.Range(0, 4).Any(f => Board.DynamicNativeAt(false, index, f) != null),
        _ => false,
    };

    private string? NativeWords(int index, int field)
    {
        var bytes = Board.DynamicNativeAt(kind == VialDynamicKind.Combo, index, field);
        return bytes == null ? null : RmkLabels.NameFor(bytes, Board.Naming);
    }

    protected override bool NeedsRedraw(BoardChange change) => change switch
    {
        BoardChange.Loaded => true,
        BoardChange.Problem or BoardChange.Note => true,
        BoardChange.Entries => true,
        BoardChange.Vial => shownUnlocked != Board.Unlocked,
        _ => false,
    };

    protected override FrameworkElement Render()
    {
        var header = Ui.PageHeader(Board.Title, Title);
        if (NotReady(header) is { } waiting) return waiting;
        LoadIfNeeded();
        shownUnlocked = Board.Unlocked;
        var locked = Board.LockRefusal != null;
        var parts = new List<UIElement>();
        if (Board.EntriesNote != null) parts.Add(Ui.Notice(Board.EntriesNote, StatusTone.Warning));
        if (locked) parts.Add(VialPageParts.LockNotice(Board));
        var count = Board.EntryCount(kind);
        var tabs = (count + KeyboardBoard.EntryTabSize - 1) / KeyboardBoard.EntryTabSize;
        if (tab >= tabs) tab = 0;
        if (tabs > 1)
            parts.Add(Segmented(Enumerable.Range(0, tabs).Select(t => $"{t * KeyboardBoard.EntryTabSize + 1} to {Math.Min(count, (t + 1) * KeyboardBoard.EntryTabSize)}").ToList(), tab, t => { tab = t; LoadIfNeeded(); Redraw(); }));
        var custom = VialPageParts.CustomNames(Board);
        var rows = new List<UIElement>();
        for (var i = tab * KeyboardBoard.EntryTabSize; i < Math.Min(count, (tab + 1) * KeyboardBoard.EntryTabSize); i++)
        {
            var index = i;
            Board.Entries.TryGetValue((kind, i), out var entry);
            var empty = (entry == null || VialDynamic.IsEmpty(entry)) && !HoldsNative(index);
            var label = entry == null ? "..." : VialDynamic.Summary(entry, custom, f => NativeWords(index, f));
            var button = new Button { Content = label, HorizontalContentAlignment = HorizontalAlignment.Left, MinWidth = 280, Appearance = selected == i ? ControlAppearance.Primary : ControlAppearance.Secondary, Opacity = empty && selected != i ? 0.55 : 1 };
            button.Click += (_, _) => { selected = index; draft = Board.Entries.GetValueOrDefault((kind, index)) ?? VialDynamic.Empty(kind); Redraw(); };
            rows.Add(Ui.Row($"{Title} {i + 1}", null, button));
        }
        parts.Add(Ui.Section(null, count == 0 ? "This keyboard has no slots of this kind." : $"{count} slots, shown {KeyboardBoard.EntryTabSize} at a time. Empty ones are dimmed.", rows.ToArray()));
        if (selected is int s && draft != null && s < count) parts.Add(Editor(s, locked));
        if (kind is VialDynamicKind.Combo or VialDynamicKind.TapDance && Board.CanEditNative && !(kind == VialDynamicKind.Combo ? Board.HasComboOutputNative : Board.HasMorseNative))
            parts.Add(Ui.Caption("This keyboard's firmware does not take native actions in these slots.").WithMargin(2, 4, 0, 0));
        return Ui.ScrollPage(header, parts.ToArray());
    }

    private UIElement Editor(int index, bool locked)
    {
        var rows = new List<UIElement>();
        var custom = VialPageParts.CustomNames(Board);
        string Cap(ushort code) { var l = QmkKeycode.Label(code, custom, Board.Naming); return l.Main.Length == 0 ? "None" : l.Sub is { Length: > 0 } ? $"{l.Main} ({l.Sub})" : l.Main; }
        var isCombo = kind == VialDynamicKind.Combo;
        var nativeHere = isCombo ? Board.HasComboOutputNative : kind == VialDynamicKind.TapDance && Board.HasMorseNative;
        UIElement Key(string title, ushort code, Action<ushort> set, int? nativeField = null)
        {
            var held = nativeField is int hf ? NativeWords(index, hf) : null;
            var pick = new KeyPickButton(held ?? Cap(code), () => VialPageParts.Groups(Board), c => { set(c); Redraw(); }, builders: true);
            if (nativeField is not int field || !nativeHere) return Ui.Row(title, null, pick);
            var native = new NativePickButton("Native...", () => new NativePickerOptions(Board.Capabilities ?? ErgohavenCapabilities.None, Board.State?.LayerCount ?? 4, 0, Board.Naming,
                a => Board.NativeRefusal(a, isCombo), _ => { }, AllowMorse: false), a => Board.SetDynamicNative(isCombo, index, field, a));
            native.IsEnabled = !locked;
            return Ui.Row(title, held != null ? "Held by the keyboard as a native action. Choose a plain key and press Save to replace it." : null, Ui.Horizontal(pick, native));
        }
        UIElement Mods(string title, byte bits, Action<byte> set)
        {
            var panel = new WrapPanel();
            foreach (var (name, bit) in new[] { ("Ctrl", 1), ("Shift", 2), ("Alt", 4), ("Win", 8) })
            {
                var c = new CheckBox { Content = name, IsChecked = (bits & bit) != 0, Margin = new Thickness(0, 0, 12, 0) };
                c.Click += (_, _) => { set((byte)(c.IsChecked == true ? bits | bit : bits & ~bit)); };
                panel.Children.Add(c);
            }
            return Ui.Row(title, "Left-hand keys", panel);
        }
        UIElement Option(string title, byte options, int bit, Action<byte> set) =>
            Ui.ToggleRow(title, null, (options & bit) != 0, on => { set((byte)(on ? options | bit : options & ~bit)); Redraw(); });

        switch (draft)
        {
            case VialTapDance t:
                rows.Add(Key("Tap", t.OnTap, c => draft = t with { OnTap = c }, VialErgohaven.MorseTap));
                rows.Add(Key("Hold", t.OnHold, c => draft = t with { OnHold = c }, VialErgohaven.MorseHold));
                rows.Add(Key("Double tap", t.OnDoubleTap, c => draft = t with { OnDoubleTap = c }, VialErgohaven.MorseDoubleTap));
                rows.Add(Key("Tap, then hold", t.OnTapHold, c => draft = t with { OnTapHold = c }, VialErgohaven.MorseTapHold));
                rows.Add(Ui.TextRow("Tapping term (ms)", "How long a tap may take. 0 uses the keyboard's usual time.", t.TappingTerm.ToString(),
                    text => { if (ushort.TryParse(text.Trim(), out var v)) draft = t with { TappingTerm = v }; Redraw(); }, 100));
                break;
            case VialCombo c:
                rows.Add(Key("Key 1", c.Input0, k => draft = c with { Input0 = k }));
                rows.Add(Key("Key 2", c.Input1, k => draft = c with { Input1 = k }));
                rows.Add(Key("Key 3", c.Input2, k => draft = c with { Input2 = k }));
                rows.Add(Key("Key 4", c.Input3, k => draft = c with { Input3 = k }));
                rows.Add(Key("Sends", c.Output, k => draft = c with { Output = k }, 0));
                if (Board.HasComboLayers)
                {
                    var layers = Board.State?.LayerCount ?? 1;
                    var choices = new List<int?> { null };
                    for (var l = 0; l < layers; l++) choices.Add(l);
                    var known = Board.ComboLayers.ContainsKey(index);
                    var layerBox = new ComboBox { Width = 200, IsEnabled = !locked && known };
                    foreach (var choice in choices) layerBox.Items.Add(choice is int li ? $"Layer {li} only" : "Every layer");
                    layerBox.SelectedIndex = known ? Math.Max(0, choices.IndexOf(Board.ComboLayers[index])) : 0;
                    layerBox.SelectionChanged += (_, _) => { if (known && layerBox.SelectedIndex >= 0 && choices[layerBox.SelectedIndex] != Board.ComboLayers[index]) Board.SetComboLayer(index, choices[layerBox.SelectedIndex]); };
                    rows.Add(Ui.Row("Works on", known ? "Limit this combo to one layer. Changing it is written to the keyboard at once and read back." : "Reading the layer from the keyboard...", layerBox));
                }
                break;
            case VialKeyOverride o:
                rows.Add(Key("When this key is pressed", o.Trigger, k => draft = o with { Trigger = k }));
                rows.Add(Key("Send this instead", o.Replacement, k => draft = o with { Replacement = k }));
                rows.Add(Mods("With these modifiers held", o.TriggerMods, m => draft = o with { TriggerMods = m }));
                rows.Add(Mods("Not with these held", o.NegativeMods, m => draft = o with { NegativeMods = m }));
                rows.Add(Mods("Keep these from being sent", o.SuppressedMods, m => draft = o with { SuppressedMods = m }));
                rows.Add(Ui.Row("On layers", "All layers, or tick the ones it works on.", LayerBoxes(o.Layers, m => draft = o with { Layers = m })));
                rows.Add(Option("On", o.Options, 1 << 7, v => draft = o with { Options = v }));
                rows.Add(Option("Also when the key is pressed", o.Options, 1 << 0, v => draft = o with { Options = v }));
                rows.Add(Option("Only when a chosen modifier is down", o.Options, 1 << 1, v => draft = o with { Options = v }));
                rows.Add(Option("Also when a \"not with\" modifier is let go", o.Options, 1 << 2, v => draft = o with { Options = v }));
                rows.Add(Option("Any one of the chosen modifiers is enough", o.Options, 1 << 3, v => draft = o with { Options = v }));
                rows.Add(Option("Do not press the key again after the override ends", o.Options, 1 << 4, v => draft = o with { Options = v }));
                rows.Add(Option("Keep the override on when another key is pressed", o.Options, 1 << 5, v => draft = o with { Options = v }));
                break;
            case VialAltRepeat a:
                rows.Add(Key("After this key", a.Keycode, k => draft = a with { Keycode = k }));
                rows.Add(Key("Repeat sends", a.AltKeycode, k => draft = a with { AltKeycode = k }));
                rows.Add(Mods("Modifiers allowed", a.AllowedMods, m => draft = a with { AllowedMods = m }));
                rows.Add(Option("On", a.Options, 1 << 3, v => draft = a with { Options = v }));
                rows.Add(Option("Use this for any other key too", a.Options, 1 << 0, v => draft = a with { Options = v }));
                rows.Add(Option("Also for the opposite direction", a.Options, 1 << 1, v => draft = a with { Options = v }));
                rows.Add(Option("Ignore which hand a modifier is on", a.Options, 1 << 2, v => draft = a with { Options = v }));
                break;
        }
        var buttons = Ui.Horizontal(
            Ui.ButtonFor("Save", () => { Board.SaveEntry(kind, index, draft!); }, SymbolRegular.Save24, accent: true),
            Ui.ButtonFor("Clear", () => { draft = VialDynamic.Empty(kind); Board.SaveEntry(kind, index, draft); }, SymbolRegular.Delete24),
            Ui.ButtonFor("Close", () => { selected = null; draft = null; Redraw(); }));
        buttons.IsEnabled = !locked;
        if (locked) buttons.ToolTip = "Unlock the keyboard first";
        rows.Add(buttons.WithMargin(0, 8, 0, 4));
        return Ui.Section($"{Title} {index + 1}", "Changes are written to the keyboard when you press Save, and read back to check.", rows.ToArray());
    }

    private static UIElement LayerBoxes(ushort mask, Action<ushort> set)
    {
        var panel = new WrapPanel { MaxWidth = 420 };
        var current = mask;
        var all = new CheckBox { Content = "All", IsChecked = mask == 0xFFFF, Margin = new Thickness(0, 0, 12, 0) };
        var boxes = new List<CheckBox>();
        all.Click += (_, _) => { current = all.IsChecked == true ? (ushort)0xFFFF : (ushort)0; foreach (var (b, i) in boxes.Select((b, i) => (b, i))) b.IsChecked = (current & (1 << i)) != 0; set(current); };
        panel.Children.Add(all);
        for (var i = 0; i < 16; i++)
        {
            var bit = 1 << i;
            var c = new CheckBox { Content = i.ToString(), IsChecked = (mask & bit) != 0, Margin = new Thickness(0, 0, 8, 0) };
            c.Click += (_, _) => { current = (ushort)(c.IsChecked == true ? current | bit : current & ~bit); all.IsChecked = current == 0xFFFF; set(current); };
            boxes.Add(c);
            panel.Children.Add(c);
        }
        return panel;
    }
}
