using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;
using Button = Wpf.Ui.Controls.Button;
using ContextMenu = System.Windows.Controls.ContextMenu;
using MenuItem = System.Windows.Controls.MenuItem;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Keyboards;

/// <summary>
/// The keyboard's macros: a list of slots, each a short script the keyboard runs when you press a key that holds it. Edit steps, record by typing, and write them
/// to the keyboard. Typed text can be a password, so it is hidden on this page until you ask to see it, and what a macro holds is shown nowhere else: not in the
/// slot list, not in the log, not in any file Perch writes.
/// </summary>
internal sealed class MacrosPage : BoardPage
{
    private List<List<MacroAction>> drafts = new();
    private int selected;
    private bool showText;
    private bool keepTiming;
    private bool recording;
    private MacroRecorder recorder = new();
    private DateTime recordStart;
    private string? message;
    private StatusTone messageTone = StatusTone.Info;
    private FrameworkElement? root;
    private bool drafted;
    private Button? recordButton;
    private Button? saveButton;
    private Button? revertButton;
    private ProgressBar? memoryBar;
    private TextBlock? memoryText;

    public MacrosPage(KeyboardBoard board) : base(board) { }

    public override string Id => "keyboards.macros";
    public override string Title => "Macros";
    public override SymbolRegular Icon => SymbolRegular.TextBulletListSquare24;
    public override int Order => 21;
    public override string? Subtitle => "Short scripts the keyboard runs when you press a key.";

    protected override void OnShown()
    {
        showText = false;          // typed text is hidden every time the page is opened
        Board.EnsureLoaded();
    }

    protected override void OnResumed()
    {
        StopRecording(commit: false, redraw: false);
        message = null;
    }

    protected override void OnClosed()
    {
        StopRecording(commit: true, redraw: false);
        if (root != null) { root.PreviewKeyDown -= OnKeyDown; root.PreviewKeyUp -= OnKeyUp; root.IsKeyboardFocusWithinChanged -= OnFocusChanged; root = null; }
    }

    private bool lockShown;

    protected override bool NeedsRedraw(BoardChange change)
    {
        // A Vial keyboard's lock state is read every few seconds: only a change in it is worth drawing the page again for (never while a step is being typed).
        if (change == BoardChange.Vial) { RefreshStatus(); return (Board.LockRefusal != null) != lockShown && !recording; }
        return change is BoardChange.Loaded or BoardChange.Problem or BoardChange.Macros or BoardChange.Keys or BoardChange.Note;
    }

    private bool Dirty => !MacroAction.ListsEqual(drafts.Select(m => (IReadOnlyList<MacroAction>)m).ToList(), Board.Macros.Select(m => (IReadOnlyList<MacroAction>)m).ToList());

    /// <summary>Take the drafts from the keyboard, unless the person has unsaved edits.</summary>
    private void SyncDrafts(bool force = false)
    {
        if (!force && drafted && Dirty && drafts.Count == Board.Macros.Count) return;
        drafts = Board.Macros.Select(m => m.ToList()).ToList();
        drafted = true;
        selected = Math.Clamp(selected, 0, Math.Max(0, drafts.Count - 1));
    }

    protected override FrameworkElement Render()
    {
        var header = Ui.PageHeader(Board.Title, "Macros");
        if (NotReady(header) is { } waiting) return waiting;
        var state = Board.State!;
        var parts = new List<UIElement>();
        if (Board.Problem != null) parts.Add(Ui.Notice(Board.Problem, StatusTone.Bad));
        if (Board.Note != null) parts.Add(Ui.Notice(Board.Note, StatusTone.Warning));
        if (message != null) parts.Add(Ui.Notice(message, messageTone));

        if (KeyboardNotes.NoMacrosNote(state.MacroCount, state.MacroBufferSize, Board.VendorId, Board.ProductId) is { } none)
        {
            parts.Add(Ui.Notice(none, StatusTone.Info));
            return Ui.ScrollPage(header, parts.ToArray());
        }
        if (state.MacroBytes == null)
        {
            parts.Add(Ui.Notice(state.MacroProblem ?? "The keyboard's macros could not be read, so Perch will not offer to change them.", StatusTone.Warning));
            parts.Add(Ui.ButtonFor("Read the keyboard again", () => Board.Load(), SymbolRegular.ArrowSync24));
            return Ui.ScrollPage(header, parts.ToArray());
        }
        if (state.WriteBlockedReason != null) parts.Add(Ui.Notice(state.WriteBlockedReason + " The macros are shown, but nothing can be changed.", StatusTone.Warning));
        else if (Board.MacroEditingBlock is { } blocked) parts.Add(Ui.Notice(blocked, StatusTone.Warning));
        lockShown = Board.LockRefusal != null;
        if (lockShown && state.WriteBlockedReason == null && Board.MacroEditingBlock == null)
            parts.Add(Ui.Notice(Board.LockRefusal + " The macros are shown, but nothing can be saved until then.", StatusTone.Info));
        SyncDrafts();
        selected = Math.Clamp(selected, 0, drafts.Count - 1);

        parts.Add(Ui.Text("A macro is a short script the keyboard runs when you press a key that holds it. Put one on a key from the Keys page, under Macros.", 12, secondary: true).WithMargin(2, 0, 0, 10));
        parts.Add(Ui.ToggleRow("Show typed text", "Typed text can be a password, so it is hidden until you ask. It is never written to Perch's log.", showText, on => { showText = on; Redraw(); }).Card());

        // The slots sit in a row of their own above the editor, so the editor has the whole width (a narrow window would squeeze a column beside it).
        parts.Add(SlotList().WithMargin(0, 12, 0, 12));
        parts.Add(Editor());
        parts.Add(MemoryBar());

        var page = Ui.ScrollPage(header, parts.ToArray());
        HookKeys(page);
        // A page drawn while recording must hold the keyboard focus, or the keys would not reach it.
        if (recording) page.Loaded += (_, _) => recordButton?.Focus();
        return page;
    }

    // ---- the slots

    private FrameworkElement SlotList()
    {
        var wrap = new WrapPanel();
        for (var i = 0; i < drafts.Count; i++)
        {
            var index = i;
            var uses = KeysUsing(i);
            // Plain text blocks, so the text takes its colour from the button (readable on the accent colour when this slot is chosen).
            var content = new StackPanel { MinWidth = 92 };
            content.Children.Add(new TextBlock { Text = $"M{i}", FontSize = 14, FontWeight = FontWeights.SemiBold });
            content.Children.Add(new TextBlock { Text = Summary(i) + (uses > 0 ? $" · {uses} key{(uses == 1 ? "" : "s")}" : ""), FontSize = 12, Opacity = 0.8, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 150 });
            var b = new Button
            {
                Content = content, HorizontalContentAlignment = HorizontalAlignment.Left,
                Appearance = i == selected ? ControlAppearance.Primary : ControlAppearance.Secondary, Margin = new Thickness(0, 0, 6, 6), Padding = new Thickness(12, 6, 12, 6),
            };
            System.Windows.Automation.AutomationProperties.SetName(b, $"Macro M{i}, {Summary(i)}");
            b.Click += (_, _) => { StopRecording(commit: true, redraw: false); selected = index; Redraw(); };
            wrap.Children.Add(b);
        }
        return wrap;
    }

    /// <summary>What a macro does in a few words. Typed text is not shown here: it may be a password.</summary>
    private string Summary(int i)
    {
        var steps = drafts[i];
        if (steps.Count == 0) return "Empty";
        if (steps.Count == 1 && steps[0].Kind == MacroKind.Text) return $"Types {steps[0].Text.Length} characters";
        return $"{steps.Count} steps";
    }

    private int KeysUsing(int macro)
    {
        var state = Board.State;
        if (state == null) return 0;
        var code = (ushort)(QmkKeycode.MacroBase + macro);
        return state.Keymap.Codes.Count(c => c == code);
    }

    // ---- the editor

    private FrameworkElement Editor()
    {
        var stack = new StackPanel();
        var title = new Grid();
        title.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        title.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var name = Ui.Text($"Macro M{selected}", 16, FontWeights.SemiBold);
        name.VerticalAlignment = VerticalAlignment.Center;
        var add = AddMenu();
        Grid.SetColumn(add, 1);
        title.Children.Add(name);
        title.Children.Add(add);
        stack.Children.Add(title);
        stack.Children.Add(RecordBar().WithMargin(0, 12, 0, 8));

        var steps = drafts[selected];
        if (steps.Count == 0)
            stack.Children.Add(Ui.Text("Nothing here yet. Add a step, or press Record and type what you want it to do.", 13, secondary: true).WithMargin(0, 18, 0, 18));
        else
        {
            // Drag the handle on a step to put the steps in order. The drafts change once, when the step is let go; the page is drawn again after it has settled.
            var column = new ReorderableColumn<MacroAction>(steps.ToList(), a => StepRow(a), StepName, (from, to) => MoveStep(from, to), dividers: false);
            stack.Children.Add(column);
        }

        var actions = new WrapPanel { Margin = new Thickness(0, 14, 0, 0) };
        var save = Ui.ButtonFor("Save to keyboard", Save, SymbolRegular.Send24, accent: true);
        var revert = Ui.ButtonFor("Revert", () => { SyncDrafts(force: true); message = null; Redraw(); });
        saveButton = save; revertButton = revert;
        RefreshStatus();
        var clear = Ui.ButtonFor("Clear this macro", () => { drafts[selected] = new List<MacroAction>(); Redraw(); }, SymbolRegular.Delete24);
        clear.IsEnabled = steps.Count > 0;
        actions.Children.Add(save);
        actions.Children.Add(revert);
        actions.Children.Add(clear);
        if (Board.CanRestoreMacros)
            actions.Children.Add(Ui.ButtonFor("Undo the last save", UndoSave, SymbolRegular.ArrowReset24));
        stack.Children.Add(actions);
        if (!Fits()) stack.Children.Add(Ui.Notice("Too big for the keyboard's macro memory, or it holds text the keyboard cannot type.", StatusTone.Warning).WithMargin(0, 8, 0, 0));
        if (Board.MacrosSaving) stack.Children.Add(Ui.Caption("Writing to the keyboard and reading it back...").WithMargin(0, 6, 0, 0));
        return Ui.Card(stack, 18);
    }

    private FrameworkElement AddMenu()
    {
        var button = new Button { Content = "Add step", Icon = new SymbolIcon(SymbolRegular.Add24) };
        var menu = new ContextMenu();
        void Item(string text, Func<MacroAction> make)
        {
            var item = new MenuItem { Header = text };
            item.Click += (_, _) => { drafts[selected].Add(make()); Redraw(); };
            menu.Items.Add(item);
        }
        Item("Type text", () => MacroAction.TextOf(""));
        Item("Press a key", () => MacroAction.Tap(0x04));
        Item("Hold a key down", () => MacroAction.Down(0xE1));
        Item("Let a key go", () => MacroAction.Up(0xE1));
        Item("Wait", () => MacroAction.Delay(100));
        button.Click += (_, _) => { menu.PlacementTarget = button; menu.IsOpen = true; };
        return button;
    }

    private static string StepName(MacroAction a) => a.Kind switch
    {
        MacroKind.Text => "Type text step", MacroKind.Tap => "Press a key step", MacroKind.Down => "Hold a key step", MacroKind.Up => "Let a key go step", MacroKind.Delay => "Wait step", _ => "step",
    };

    private DispatcherTimer? settleTimer;

    /// <summary>A step was dropped somewhere else: one change to the draft, then the page is drawn again once the row has settled so every row knows its new place.</summary>
    private void MoveStep(int from, int to)
    {
        var steps = drafts[selected];
        if (from < 0 || from >= steps.Count || to < 0 || to >= steps.Count || from == to) return;
        var moved = steps[from];
        steps.RemoveAt(from); steps.Insert(to, moved);
        settleTimer?.Stop();
        settleTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(420) };
        settleTimer.Tick += (_, _) => { settleTimer?.Stop(); Redraw(); };
        settleTimer.Start();
    }

    private FrameworkElement StepRow(MacroAction action)
    {
        var steps = drafts[selected];
        var index = steps.IndexOf(action);
        var grid = new Grid { Margin = new Thickness(0, 4, 0, 4) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var number = Ui.Caption($"{index + 1}");
        number.Width = 26; number.VerticalAlignment = VerticalAlignment.Center;
        grid.Children.Add(number);

        var content = StepContent(index, action);
        Grid.SetColumn(content, 1);
        grid.Children.Add(content);

        // Moving a step is by its handle (drag, Alt+Up and Alt+Down, or its menu); there are no arrow buttons.
        var tools = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(8, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        tools.Children.Add(Tool("Remove", true, () =>
        {
            // A step edited in place has been replaced by a new object, so the old one may not be found: its place when the page was drawn is the fallback.
            var at = steps.IndexOf(action);
            if (at < 0) at = index;
            if (at >= 0 && at < steps.Count) steps.RemoveAt(at);
            Redraw();
        }));
        Grid.SetColumn(tools, 2);
        grid.Children.Add(tools);
        return grid;
    }

    private static Button Tool(string text, bool enabled, Action click)
    {
        var name = text == "Up" ? "Move this step up" : text == "Down" ? "Move this step down" : "Remove this step";
        var b = new Button { Content = text == "Up" ? "↑" : text == "Down" ? "↓" : "✕", ToolTip = name, Width = 34, Height = 30, Padding = new Thickness(0), Margin = new Thickness(0, 0, 4, 0), IsEnabled = enabled };
        System.Windows.Automation.AutomationProperties.SetName(b, name);
        b.Click += (_, _) => click();
        return b;
    }

    private FrameworkElement StepContent(int index, MacroAction action)
    {
        var steps = drafts[selected];
        switch (action.Kind)
        {
            case MacroKind.Text:
            {
                if (!showText)
                {
                    var hidden = Ui.Text($"Types {action.Text.Length} characters (hidden)", 13, secondary: true);
                    hidden.VerticalAlignment = VerticalAlignment.Center;
                    return Ui.Horizontal(Ui.Text("Type", 13, secondary: true).WithMargin(0, 0, 14, 0), hidden);
                }
                var box = new TextBox { Text = action.Text, PlaceholderText = "Text to type" };
                var updating = false;
                box.TextChanged += (_, _) =>
                {
                    if (updating) return;
                    var typable = new string((box.Text ?? "").Where(ViaMacros.IsTypable).ToArray());
                    if (typable != box.Text) { updating = true; var caret = box.CaretIndex; box.Text = typable; box.CaretIndex = Math.Min(caret, typable.Length); updating = false; }
                    steps[index] = MacroAction.TextOf(typable);
                    RefreshStatus();
                };
                var row = new Grid();
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(64) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                var label = Ui.Text("Type", 13, secondary: true);
                label.VerticalAlignment = VerticalAlignment.Center;
                Grid.SetColumn(box, 1);
                row.Children.Add(label);
                row.Children.Add(box);
                return row;
            }
            case MacroKind.Tap or MacroKind.Down or MacroKind.Up:
            {
                var verbs = new[] { "Press", "Hold", "Release" };
                var combo = new ComboBox { Width = 100, Margin = new Thickness(0, 0, 10, 0) };
                foreach (var v in verbs) combo.Items.Add(v);
                combo.SelectedIndex = action.Kind == MacroKind.Tap ? 0 : action.Kind == MacroKind.Down ? 1 : 2;
                combo.SelectionChanged += (_, _) =>
                {
                    var key = steps[index].Key;
                    steps[index] = combo.SelectedIndex switch { 0 => MacroAction.Tap(key), 1 => MacroAction.Down(key), _ => MacroAction.Up(key) };
                };
                var pick = new KeyPickButton(QmkKeycode.Label(action.Key).Main, MacroKeyGroups, code =>
                {
                    var kind = steps[index].Kind;
                    steps[index] = kind == MacroKind.Tap ? MacroAction.Tap(code) : kind == MacroKind.Down ? MacroAction.Down(code) : MacroAction.Up(code);
                    Redraw();
                });
                return Ui.Horizontal(combo, pick);
            }
            case MacroKind.Delay:
            {
                var box = new TextBox { Text = action.Milliseconds.ToString(), Width = 90 };
                box.LostFocus += (_, _) =>
                {
                    // No redraw here: replacing the page between a mouse press and its release would lose the click on the button that took the focus.
                    var ms = Perch.Core.Devices.NumberEntry.Resolve(box.Text, 0, ViaMacros.MaxDelay, 1) is { } r ? (int)r.Value : steps[index].Milliseconds;
                    if (steps[index].Milliseconds != ms) steps[index] = MacroAction.Delay(ms);
                    box.Text = ms.ToString();
                    RefreshStatus();
                };
                var label = Ui.Text("Wait", 13, secondary: true);
                label.Width = 64; label.VerticalAlignment = VerticalAlignment.Center;
                var unit = Ui.Text("ms", 13, secondary: true);
                unit.Margin = new Thickness(8, 0, 0, 0); unit.VerticalAlignment = VerticalAlignment.Center;
                return Ui.Horizontal(label, box, unit);
            }
            default:
                return Ui.Text($"Something Perch does not understand ({action.Bytes.Length} bytes). It is kept exactly as it is.", 13, secondary: true);
        }
    }

    /// <summary>The keys a macro step can use: ordinary keys and modifiers (not layers, macros or lighting).</summary>
    private static IReadOnlyList<KeycodeGroup> MacroKeyGroups() =>
        QmkKeycode.Groups(1, 0).Where(g => g.Title is "Letters" or "Numbers and symbols" or "Editing" or "Navigation" or "Function keys" or "Modifiers" or "Keypad")
            .Select(g => new KeycodeGroup(g.Title, g.Items.Where(i => i.Code > 1 && i.Code <= 0xFF).ToList())).Where(g => g.Items.Count > 0).ToList();

    private FrameworkElement MemoryBar()
    {
        var used = ViaMacros.BytesUsed(drafts.Select(m => (IEnumerable<MacroAction>)m));
        var size = Math.Max(1, Board.State?.MacroBufferSize ?? 1);
        var bar = new ProgressBar { Minimum = 0, Maximum = size, Value = Math.Min(used, size), Height = 6, Margin = new Thickness(0, 0, 0, 6) };
        var text = Ui.Caption($"{used} of {size} bytes of macro memory used, shared by all {drafts.Count} macros.");
        memoryBar = bar; memoryText = text;
        var stack = new StackPanel { Margin = new Thickness(0, 14, 0, 0) };
        stack.Children.Add(bar);
        stack.Children.Add(text);
        return stack;
    }

    /// <summary>After an edit that does not redraw the page (typing in a text step): bring the buttons and the memory bar up to date.</summary>
    private void RefreshStatus()
    {
        if (saveButton != null) saveButton.IsEnabled = Dirty && Fits() && !Board.MacrosSaving && Board.MacroEditingBlock == null && Board.LockRefusal == null && Board.State?.WriteBlockedReason == null;
        if (revertButton != null) revertButton.IsEnabled = Dirty;
        if (memoryBar != null && memoryText != null)
        {
            var used = ViaMacros.BytesUsed(drafts.Select(m => (IEnumerable<MacroAction>)m));
            var size = Math.Max(1, Board.State?.MacroBufferSize ?? 1);
            memoryBar.Value = Math.Min(used, size);
            memoryText.Text = $"{used} of {size} bytes of macro memory used, shared by all {drafts.Count} macros.";
        }
    }

    private bool Fits() => ViaMacros.Buffer(drafts.Select(m => (IEnumerable<MacroAction>)m), Board.State?.MacroBufferSize ?? 0) != null;

    // ---- saving

    private void Save()
    {
        message = null;
        if (!Fits()) return;
        // An edit that changes a macro's length moves the ones after it, and they are written again. Say which, by number only, before anything is sent.
        var plan = Board.PlanMacros(drafts.Select(m => (IReadOnlyList<MacroAction>)m).ToList());
        if (plan == null || plan.Problem != null) { message = plan?.Problem ?? "The keyboard's macros have not been read."; messageTone = StatusTone.Bad; Redraw(); return; }
        if (plan.UneditedSlotsRewritten.Count > 0)
        {
            var names = string.Join(", ", plan.UneditedSlotsRewritten.Select(i => "M" + i));
            if (!Confirm("This save sends other macros again",
                    $"Changing this macro moves the ones after it in the keyboard's memory, so {names} (which you did not edit) will be written to the keyboard again. Their contents are not shown here. "
                    + "Perch reads everything back afterwards and puts the old macros back if anything is wrong, but if one of them holds a password it is being sent again.", "Save anyway")) return;
        }
        Board.SaveMacros(drafts, result =>
        {
            if (result.Ok) { message = "Saved to the keyboard and read back to check."; messageTone = StatusTone.Good; SyncDrafts(force: true); }
            else { message = result.Message; messageTone = StatusTone.Bad; }
            Redraw();
        });
    }

    private void UndoSave()
    {
        Board.RestoreMacros(result =>
        {
            message = result.Ok ? "Put the macros back as they were before the last save." : result.Message;
            messageTone = result.Ok ? StatusTone.Good : StatusTone.Bad;
            SyncDrafts(force: true);
            Redraw();
        });
    }

    // ---- recording

    private FrameworkElement RecordBar()
    {
        var row = new WrapPanel();
        var record = new Button
        {
            Content = recording ? "Stop recording" : "Record", Icon = new SymbolIcon(recording ? SymbolRegular.Stop24 : SymbolRegular.Record24),
            Appearance = recording ? ControlAppearance.Danger : ControlAppearance.Secondary, Margin = new Thickness(0, 0, 14, 0),
        };
        record.Click += (_, _) => { if (recording) StopRecording(commit: true); else StartRecording(); };
        recordButton = record;
        row.Children.Add(record);
        var timing = new CheckBox { Content = "Keep my timing", IsChecked = keepTiming, IsEnabled = !recording, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 14, 0) };
        timing.Checked += (_, _) => keepTiming = true;
        timing.Unchecked += (_, _) => keepTiming = false;
        row.Children.Add(timing);
        if (recording) row.Children.Add(Ui.Caption("Type now. Everything you press in this window is captured; nothing is sent to other programs. Press Esc to cancel (nothing is added), or Stop recording to keep it.").WithMargin(0, 6, 0, 0));
        return row;
    }

    private void HookKeys(FrameworkElement page)
    {
        if (root != null) { root.PreviewKeyDown -= OnKeyDown; root.PreviewKeyUp -= OnKeyUp; root.IsKeyboardFocusWithinChanged -= OnFocusChanged; }
        root = page;
        root.PreviewKeyDown += OnKeyDown;
        root.PreviewKeyUp += OnKeyUp;
        root.IsKeyboardFocusWithinChanged += OnFocusChanged;
    }

    private void StartRecording()
    {
        recorder = new MacroRecorder();
        recordStart = DateTime.UtcNow;
        recording = true;
        Redraw();
    }

    private void StopRecording(bool commit, bool redraw = true)
    {
        if (!recording) return;
        recording = false;
        if (commit && !recorder.IsEmpty && drafts.Count > selected)
            foreach (var a in recorder.Actions(keepTiming)) drafts[selected].Add(a);
        recorder = new MacroRecorder();
        if (redraw) Redraw();
    }

    private void OnFocusChanged(object sender, DependencyPropertyChangedEventArgs e)
    {
        if (recording && e.NewValue is false) StopRecording(commit: true);
    }

    private void Capture(KeyEventArgs e, bool down)
    {
        if (!recording) return;
        var key = e.Key == Key.System ? e.SystemKey : e.Key == Key.ImeProcessed ? e.ImeProcessedKey : e.Key == Key.DeadCharProcessed ? e.DeadCharProcessedKey : e.Key;
        e.Handled = true;          // so recording never presses buttons in Perch
        // Esc is the way out for someone using the keyboard alone: it cancels, and is never recorded.
        if (key == Key.Escape) { if (down) StopRecording(commit: false); return; }
        var vk = KeyInterop.VirtualKeyFromKey(key);
        if (WinKeys.UsageForVirtualKey(vk) is not ushort usage) return;
        recorder.Record(usage, down, (DateTime.UtcNow - recordStart).TotalSeconds);
    }

    private void OnKeyDown(object sender, KeyEventArgs e) => Capture(e, true);
    private void OnKeyUp(object sender, KeyEventArgs e) => Capture(e, false);
}

internal static class CardExtensions
{
    /// <summary>A single row in its own card, for a setting that stands alone.</summary>
    public static FrameworkElement Card(this FrameworkElement row) => Ui.Card(row, 12);
}
