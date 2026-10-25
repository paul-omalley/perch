using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;
using Button = Wpf.Ui.Controls.Button;
using KeychronProtocol = Perch.Keyboards.Core.Keychron;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Keyboards;

/// <summary>
/// The keyboard's own menus (lighting, debounce, SOCD and so on), built from its definition: toggles, sliders, lists, colours and key choices, with each
/// control's condition honoured. What each control is, and where its value lives in the keyboard, is the definition's business; Perch only draws the controls and
/// talks VIA. On a Keychron it also offers what that board says it has (debounce, snap click, wireless power saving).
/// </summary>
internal sealed class LightingPage : BoardPage
{
    private int tab;
    private HashSet<string>? dependencies;

    public LightingPage(KeyboardBoard board) : base(board) { }

    public override string Id => "keyboards.lighting";
    public override string Title => "Lighting";
    public override SymbolRegular Icon => SymbolRegular.Lightbulb24;
    public override int Order => 22;
    public override string? Subtitle => "The keyboard's own lighting and settings.";

    protected override void OnShown()
    {
        Board.EnsureLoaded();
        if (Board.State != null) LoadAll();
    }

    private bool askedAll;

    private void LoadAll()
    {
        if (askedAll) return;
        askedAll = true;
        Board.EnsureMenusLoaded();
        Board.LoadFirmware();
        if (Board.IsKeychron) Board.LoadKeychron();
    }

    protected override void OnClosed() => Board.FlushMenuSaves();

    protected override bool NeedsRedraw(BoardChange change) => change switch
    {
        BoardChange.Loaded => true,
        BoardChange.Problem or BoardChange.Note => true,
        BoardChange.Menus => !Board.MenusLoading || Board.MenuValues.Count == 0,
        BoardChange.Keychron or BoardChange.Firmware => true,
        _ => false,
    };

    private IReadOnlyList<string> Tabs()
    {
        var tabs = Board.Definition.Menus.Select(m => m.Label).ToList();
        if (Board.Keychron?.HasSettings == true) tabs.Add("Keychron");
        return tabs;
    }

    protected override FrameworkElement Render()
    {
        var header = Ui.PageHeader(Board.Title, "Lighting and settings");
        if (NotReady(header) is { } waiting) return waiting;
        LoadAll();
        dependencies ??= ViaMenuModel.Dependencies(Board.Definition);
        var parts = new List<UIElement>();
        if (Board.Problem != null) parts.Add(Ui.Notice(Board.Problem, StatusTone.Bad));
        if (Board.Note != null) parts.Add(Ui.Notice(Board.Note, StatusTone.Info));
        if (Board.MenusLoading)
        {
            var (element, _) = Working("Reading the keyboard's settings...", indeterminate: true);
            parts.Add(element);
        }

        var tabs = Tabs();
        if (tabs.Count == 0)
        {
            parts.Add(Ui.Text("This keyboard's definition has no lighting or settings menus.", 14, secondary: true));
            parts.Add(FirmwareSection());
            return Ui.ScrollPage(header, parts.ToArray());
        }
        if (tab >= tabs.Count) tab = 0;
        if (tabs.Count > 1) parts.Add(Segmented(tabs, tab, i => { tab = i; Redraw(); }));

        if (tab < Board.Definition.Menus.Count)
        {
            foreach (var group in ViaMenuModel.Sections(Board.Definition.Menus[tab]))
            {
                if (ViaMenuCondition.IsShown(group.ShowIf, Board.MenuValues)) parts.Add(GroupSection(group));
            }
        }
        else if (Board.Keychron != null) parts.AddRange(KeychronSections(Board.Keychron));

        parts.Add(FirmwareSection());
        return Ui.ScrollPage(header, parts.ToArray());
    }

    // ---- one group

    private UIElement GroupSection(ViaMenu group)
    {
        var controls = ViaMenuModel.ControlsToShow(group, Board.MenuValues);
        var rows = new List<UIElement>();
        foreach (var control in controls)
        {
            if (ViaMenuModel.ActionOf(control) is { } action) rows.Add(ActionRow(control, action));
            else rows.Add(ControlRow(control));
        }
        if (rows.Count == 0) return new Border();
        return Ui.Section(group.Label, null, rows.ToArray());
    }

    private UIElement ActionRow(ViaMenu control, FirmwareAction action)
    {
        // Update mode is how a keyboard is prepared for a firmware update, which Perch for Windows does not do: it is explained, not offered.
        if (action == FirmwareAction.Bootloader)
            return Ui.Row(control.Label, "Perch for Windows does not flash firmware. Use the maker's own updater, which puts the keyboard into update mode itself.", Ui.Text("Not offered", 13, secondary: true));
        var (title, message, button) = ViaMenuModel.Confirmation(action);
        var run = Ui.ButtonFor(action == FirmwareAction.Reboot ? "Restart..." : "Erase settings...", () =>
        {
            if (!Confirm(title, message, button)) return;
            Board.RunFirmwareAction(control, action);
        });
        return Ui.Row(control.Label, action == FirmwareAction.Reboot ? "It disconnects for a few seconds and comes back by itself." : "Resets the keys, macros and lighting stored in the keyboard.", run);
    }

    private UIElement ControlRow(ViaMenu control)
    {
        // A firmware action is never drawn as a plain setting, whatever the definition calls it.
        if (ViaMenuModel.ActionOf(control) is { } action) return ActionRow(control, action);
        var name = control.Address!.Name;
        var known = Board.MenuValues.TryGetValue(name, out var v) ? v : (int?)null;
        var changesOthers = dependencies!.Contains(name);
        void Set(int value)
        {
            Board.SetMenuValue(control, value);
            if (changesOthers) RedrawSoon();
        }
        switch (control.Kind)
        {
            case ViaMenuKind.Range:
                return Ui.SliderRow(control.Label, null, control.RangeLow, control.RangeHigh, known ?? control.RangeLow, x => Set((int)Math.Round(x)), x => ((int)Math.Round(x)).ToString(), step: 1);
            case ViaMenuKind.Toggle:
                return Ui.ToggleRow(control.Label, null, (known ?? 0) != 0, on => Set(on ? 1 : 0));
            case ViaMenuKind.Dropdown:
            {
                // A value the definition's list does not name is still shown, so it is not silently changed.
                var current = known ?? control.Choices.FirstOrDefault()?.Value ?? 0;
                var choices = control.Choices.ToList();
                if (choices.All(c => c.Value != current)) choices.Add(new ViaMenuChoice($"Current setting ({current})", current));
                return Ui.ComboRow(control.Label, null, choices, choices.FindIndex(c => c.Value == current), c => c.Label, c => Set(c.Value), width: 220);
            }
            case ViaMenuKind.Color:
                return ColourRow(control, known ?? 0, Set);
            case ViaMenuKind.Keycode:
            {
                var groups = QmkKeycode.Groups(Board.State!.LayerCount, Board.State.MacroCount,
                    Board.Definition.CustomKeycodes.Select(c => (c.Name, (string?)c.ShortName, (string?)c.Title)).ToList(), customTitle: KeyboardNotes.CustomGroupTitle(Board.VendorId, Board.ProductId));
                var label = QmkKeycode.Label((ushort)(known ?? 0), Board.Definition.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList()).Main;
                return Ui.Row(control.Label, null, new KeyPickButton(label, () => groups, code => { Set(code); RedrawSoon(); }));
            }
            default:
                return new Border();
        }
    }

    /// <summary>The keyboard stores a colour as hue and saturation (0 to 255 each); its brightness is a control of its own. So the colour is chosen with those two sliders, or a preset.</summary>
    private UIElement ColourRow(ViaMenu control, int value, Action<int> set)
    {
        var swatch = new Border { Width = 36, Height = 24, CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(1), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 12, 0) };
        swatch.SetResourceReference(Border.BorderBrushProperty, "ControlStrokeColorDefaultBrush");
        void Paint(int word)
        {
            var (r, g, b) = ViaColor.ToRgb(word);
            swatch.Background = new SolidColorBrush(Color.FromRgb(r, g, b));
        }
        Paint(value);

        var hue = value >> 8 & 0xFF;
        var sat = value & 0xFF;
        var hueSlider = new Slider { Minimum = 0, Maximum = 255, Value = hue, Width = 160, IsSnapToTickEnabled = true, TickFrequency = 1, VerticalAlignment = VerticalAlignment.Center };
        var satSlider = new Slider { Minimum = 0, Maximum = 255, Value = sat, Width = 160, IsSnapToTickEnabled = true, TickFrequency = 1, VerticalAlignment = VerticalAlignment.Center };
        void Changed()
        {
            var word = (int)hueSlider.Value << 8 | (int)satSlider.Value;
            Paint(word);
            set(word);
        }
        hueSlider.ValueChanged += (_, _) => Changed();
        satSlider.ValueChanged += (_, _) => Changed();
        // Each has its number beside it to type over (0 to 255, as the keyboard stores it); a typed number moves the slider and so is sent once.
        var hueField = TypableSlider.Field(hueSlider, "Hue", v => ((int)Math.Round(v)).ToString(), 1, 56);
        var satField = TypableSlider.Field(satSlider, "Saturation", v => ((int)Math.Round(v)).ToString(), 1, 56);
        hueField.Margin = satField.Margin = new Thickness(10, 0, 0, 0);

        var sliders = new StackPanel();
        sliders.Children.Add(Ui.Horizontal(Ui.Caption("Hue").Also(t => t.Width = 70), hueSlider, hueField));
        sliders.Children.Add(Ui.Horizontal(Ui.Caption("Saturation").Also(t => t.Width = 70), satSlider, satField));
        var presets = new WrapPanel { Margin = new Thickness(0, 6, 0, 0), MaxWidth = 340 };
        foreach (var (name, word) in ViaMenuModel.ColourPresets)
        {
            var (r, g, b) = ViaColor.ToRgb(word);
            var chip = new Button { ToolTip = name, Width = 28, Height = 24, Padding = new Thickness(0), Margin = new Thickness(0, 0, 4, 4), Background = new SolidColorBrush(Color.FromRgb(r, g, b)) };
            System.Windows.Automation.AutomationProperties.SetName(chip, name + " colour");
            var captured = word;
            chip.Click += (_, _) => { hueSlider.Value = captured >> 8; satSlider.Value = captured & 0xFF; };
            presets.Children.Add(chip);
        }
        var control2 = new StackPanel();
        control2.Children.Add(Ui.Horizontal(swatch, sliders));
        control2.Children.Add(presets);
        return Ui.Row(control.Label, null, control2);
    }

    // ---- Keychron

    private IEnumerable<UIElement> KeychronSections(ViaSession.KeychronState k)
    {
        var connections = new List<string> { "USB" };
        if (k.Features.HasFlag(KeychronProtocol.Features.Bluetooth)) connections.Add("Bluetooth");
        if (k.Features.HasFlag(KeychronProtocol.Features.Receiver24G)) connections.Add("2.4 GHz receiver");
        yield return Ui.Section("Keychron", "These settings are stored in the keyboard. The defaults named below are Keychron's, from their published firmware.",
            Ui.Row("Firmware", null, Ui.Text(k.Firmware ?? "unknown", 13, secondary: true)),
            Ui.Row("Connections", null, Ui.Text(string.Join(", ", connections), 13, secondary: true)));

        if (k.Debounce is { } debounce)
        {
            var types = Enum.GetValues<KeychronProtocol.DebounceType>().ToList();
            yield return Ui.Section("Debounce",
                "How long the keyboard waits for a switch to settle before it counts a press. Shorter is quicker, but a noisy switch can type twice. Keychron's default is Eager, per key, 20 ms. 0 turns debounce off.",
                Ui.ComboRow("Method", null, types, types.IndexOf(debounce.Type), t => KeychronProtocol.Label(t), t => Board.UpdateDebounce(d => d with { Type = t }), width: 240),
                Ui.SliderRow("Time", null, 0, 50, debounce.Milliseconds, x => Board.UpdateDebounce(d => d with { Milliseconds = (int)Math.Round(x) }), x => $"{(int)Math.Round(x)} ms", step: 1));
        }
        if (k.SnapClicks.Count > 0)
        {
            var rows = new List<UIElement>();
            var types = Enum.GetValues<KeychronProtocol.SnapClickType>().ToList();
            for (var i = 0; i < k.SnapClicks.Count; i++)
            {
                var index = i;
                var pair = k.SnapClicks[i];
                var basic = BasicKeyGroups;
                var line = new WrapPanel();
                var kind = new ComboBox { Width = 190, Margin = new Thickness(0, 0, 8, 0) };
                foreach (var t in types) kind.Items.Add(KeychronProtocol.Label(t));
                kind.SelectedIndex = types.IndexOf(pair.Type);
                kind.SelectionChanged += (_, _) => { if (kind.SelectedIndex >= 0) { var chosen = types[kind.SelectedIndex]; Board.UpdateSnapClick(index, p => p with { Type = chosen }); } };
                line.Children.Add(kind);
                line.Children.Add(new KeyPickButton(pair.First == 0 ? "" : QmkKeycode.Label(pair.First).Main, () => basic, code => { Board.UpdateSnapClick(index, p => p with { First = (byte)code }); RedrawSoon(); }));
                line.Children.Add(Ui.Text("and", 13, secondary: true).WithMargin(8, 0, 8, 0));
                line.Children.Add(new KeyPickButton(pair.Second == 0 ? "" : QmkKeycode.Label(pair.Second).Main, () => basic, code => { Board.UpdateSnapClick(index, p => p with { Second = (byte)code }); RedrawSoon(); }));
                rows.Add(Stacked($"Pair {i + 1}", null, line));
            }
            yield return Ui.Section("Snap click",
                "Two keys that should never be held together, such as left and right in a game. When both are held, the keyboard sends only one. Regular: the key pressed last, and letting it go does not bring the other back. "
                + "Last input: the key pressed last, and letting it go brings the other back. First or Second key: always that key. Neutral: neither, until one is let go. All pairs start off.", rows.ToArray());
        }
        if (k.LowPower is { } power)
        {
            var backlight = new[] { 10, 30, 60, 120, 300, 600, 1800, 3600 };
            var sleep = new[] { 300, 600, 1800, 3600, 7200, 14400, 28800 };
            yield return Ui.Section("Wireless power saving",
                "How long the keyboard sits idle over Bluetooth or the 2.4 GHz receiver before it dims and then sleeps. Keychron's defaults are 10 minutes for the backlight and 2 hours for sleep.",
                TimeRow("Turn the backlight off after", power.BacklightSeconds, backlight, s => Board.UpdateLowPower(p => p with { BacklightSeconds = s })),
                TimeRow("Go to sleep after", power.SleepSeconds, sleep, s => Board.UpdateLowPower(p => p with { SleepSeconds = s })));
        }
        if (Board.KeychronNote != null) yield return Ui.Notice(Board.KeychronNote, StatusTone.Info);
    }

    private static IReadOnlyList<KeycodeGroup> BasicKeyGroups { get; } =
        QmkKeycode.Groups(1, 0).Where(g => g.Title is "Letters" or "Numbers and symbols" or "Editing" or "Navigation" or "Function keys" or "Modifiers" or "Keypad")
            .Select(g => new KeycodeGroup(g.Title, g.Items.Where(i => i.Code > 1 && i.Code <= 0xFF).ToList())).Where(g => g.Items.Count > 0).ToList();

    private static string Duration(int seconds)
    {
        if (seconds % 3600 == 0) return $"{seconds / 3600} hour{(seconds == 3600 ? "" : "s")}";
        if (seconds % 60 == 0) return $"{seconds / 60} minute{(seconds == 60 ? "" : "s")}";
        return $"{seconds} seconds";
    }

    private static UIElement TimeRow(string title, int current, int[] choices, Action<int> set)
    {
        // A value the list does not name is still shown, so it is not silently changed.
        var all = (choices.Contains(current) ? choices : choices.Append(current).OrderBy(x => x).ToArray()).ToList();
        return Ui.ComboRow(title, null, all, all.IndexOf(current), Duration, set, width: 160);
    }

    // ---- firmware

    private UIElement FirmwareSection()
    {
        var state = Board.State;
        var rows = new List<UIElement> { Ui.Row("Keyboard protocol", null, Ui.Text(state == null ? "unknown" : $"VIA {state.ProtocolVersion}", 13, secondary: true)) };
        if (Board.Firmware?.Chips is { Count: > 0 } chips) rows.Add(Ui.Row("Firmware", null, Ui.Text(QmkFirmwareVersions.Describe(chips), 13, secondary: true)));
        else if (Board.Firmware?.Standard is { } standard) rows.Add(Ui.Row("Firmware", null, Ui.Text("v" + standard, 13, secondary: true)));
        if (Board.Keychron?.Chip is { } chip) rows.Add(Ui.Row("Chip", null, Ui.Text(chip, 13, secondary: true)));
        rows.Add(Ui.Row("Definition", "Where Perch got this keyboard's key layout and menus.", Ui.Text(Board.DefinitionSource, 13, secondary: true)));
        var note = "The Firmware page has the rest: what the keyboard runs and whether a firmware file is newer. Perch for Windows does not write firmware: use the maker's own updater for that.";
        var section = new StackPanel();
        section.Children.Add(Ui.Section("About this keyboard", note, rows.ToArray()));
        if (Board.VendorId == 0x4F57)
            section.Children.Add(Ui.ButtonFor("QwertyKeys' firmware guide for the QK Alice Duo", () => OpenLink("https://qwertykeys.notion.site/QK-Alice-Duo-Firmware-Upgrade-Guide-1ce3d0900942803fbdafd654f5b3aca0"), SymbolRegular.Info24).WithMargin(0, -6, 0, 0));
        return section;
    }
}
