using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Keyboards;

/// <summary>
/// The keyboard drawn from its definition, with a layer selector. Click a key, then choose what it does from a searchable list; the change is written to
/// the keyboard at once, as VIA does it, and read back. Also: knobs, the layout option, backups, and VIA's saved-layout files.
/// </summary>
internal sealed class KeysPage : BoardPage
{
    private int layer;
    private (int Row, int Col)? selected;
    private bool picking;
    private bool includeMacros;
    private string? message;
    private StatusTone messageTone = StatusTone.Info;

    public KeysPage(KeyboardBoard board) : base(board) { }

    public override string Id => "keyboards.keys";
    public override string Title => "Keys";
    public override SymbolRegular Icon => SymbolRegular.Keyboard24;
    public override int Order => 20;
    public override string? Subtitle => "Click a key to see what it does and change it.";

    private System.Windows.Threading.DispatcherTimer? lockTimer, batteryTimer;
    private ProgressBar? unlockBar;
    private (VialUnlockPhase Phase, bool? Unlocked, string? Failure) shownVial;

    protected override void OnShown()
    {
        Board.EnsureLoaded();
        // A Vial keyboard's lock state is read when the page opens (with the keys) and every 5 seconds while it stays open. Reading changes nothing.
        lockTimer?.Stop();
        if (!Board.IsVial) return;
        lockTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        lockTimer.Tick += (_, _) => Board.RefreshLockState();
        lockTimer.Start();
        // An Ergohaven board's battery is read when the page opens and then every minute while it stays open.
        batteryTimer?.Stop();
        if (!Board.HasBattery) return;
        batteryTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(60) };
        batteryTimer.Tick += (_, _) => Board.RefreshBattery();
        batteryTimer.Start();
        Board.RefreshBattery();
    }

    protected override void OnClosed() { lockTimer?.Stop(); lockTimer = null; batteryTimer?.Stop(); batteryTimer = null; unlockBar = null; }

    protected override void OnResumed() { picking = false; message = null; }

    protected override bool NeedsRedraw(BoardChange change)
    {
        if (change == BoardChange.Vial)
        {
            // Each unlock poll only moves the bar; the page is drawn again when something it shows has changed.
            var now = (Board.UnlockPhase, Board.Unlocked, Board.UnlockFailure);
            if (now == shownVial && unlockBar != null) { unlockBar.Value = Board.UnlockProgress; return false; }
            return true;
        }
        if (change is BoardChange.Settings or BoardChange.Entries) return false;
        return change != BoardChange.Menus && change != BoardChange.Keychron && change != BoardChange.Firmware;
    }

    private KeyLabel? LabelFor(ViaKey key)
    {
        var code = Board.Code(layer, key.Row, key.Col);
        if (Board.NativeAt(layer, key.Row, key.Col) == null && hiddenOnDrawing.Contains((key.Row, key.Col)) && code != null)
        {
            // The trackball's own key: drawn where the option hides it, and said plainly to be the ball's tap.
            var own = QmkKeycode.Label(Board.Shown(code.Value), CustomNames(), Board.NamingForLayer(layer));
            return new KeyLabel(own.Main.Length == 0 ? "None" : own.Main, "Trackball tap", own.Kind);
        }
        if (Board.NativeAt(layer, key.Row, key.Col) is { } native) return RmkLabels.CapFor(native, Board.NamingForLayer(layer));
        return code == null ? null : QmkKeycode.Label(Board.Shown(code.Value), CustomNames(), Board.NamingForLayer(layer));
    }

    private HashSet<(int Row, int Col)> hiddenOnDrawing = new();

    /// <summary>The keys the layout option in force hides: the trackball's tap key is drawn in place, the rest go in a strip under the drawing. All stay editable.</summary>
    private List<HiddenKey> HiddenKeys() =>
        Board.LayoutOptions.Count == Board.Definition.Labels.Count ? ViaHiddenKeys.Find(Board.Definition, Board.LayoutOptions, Board.VialExtras) : new List<HiddenKey>();

    private IReadOnlyList<string> CustomNames() => Board.Definition.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList();

    protected override FrameworkElement Render()
    {
        var header = Ui.PageHeader(Board.Title, "Keys");
        if (NotReady(header) is { } waiting) return waiting;
        var state = Board.State!;
        if (layer >= state.LayerCount) layer = 0;
        var parts = new List<UIElement>();

        if (Board.Problem != null) parts.Add(Ui.Notice(Board.Problem, StatusTone.Bad));
        if (Board.Loading)
        {
            var (element, bar) = Working("Reading the keyboard again...", Board.Progress, Board.Progress <= 0);
            TrackProgress(bar);
            parts.Add(element);
        }
        if (state.WriteBlockedReason != null) parts.Add(Ui.Notice(state.WriteBlockedReason + " The keys are shown, but nothing can be changed.", StatusTone.Warning));
        if (Board.IsVial) parts.Add(VialStatus());
        if (KeyboardNotes.KeysNote(Board.VendorId, Board.ProductId) is { } about) parts.Add(Ui.Notice(about, StatusTone.Info));
        if (Board.HasOlderProtocol)
            parts.Add(Ui.Notice($"This keyboard uses an older version of VIA's protocol ({state.ProtocolVersion}). Some keys may be numbered differently from what Perch shows, so check each change on the keyboard.", StatusTone.Warning));
        if (Board.Note != null) parts.Add(Ui.Notice(Board.Note, StatusTone.Warning));
        if (Board.HasMacSwitch) parts.Add(MacSwitch());
        if (message != null) parts.Add(Ui.Notice(message, messageTone));

        if (Board.HasOsLayers) parts.Add(OsLayers());
        parts.Add(Segmented(Enumerable.Range(0, state.LayerCount).Select(l => Board.LayerTitle(l)).ToList(), layer, l => { layer = l; Redraw(); }));

        var keys = Board.Definition.VisibleKeys(Board.LayoutOptions);
        var hidden = HiddenKeys();
        hiddenOnDrawing = hidden.Where(h => h.IsTrackball).Select(h => (h.Row, h.Col)).ToHashSet();
        keys.AddRange(hidden.Where(h => h.IsTrackball).Select(h => h.Key));
        var holding = Board.IsVial && Board.UnlockPhase is VialUnlockPhase.Started or VialUnlockPhase.Polling
            ? Board.UnlockKeys.Select(k => (k.Row, k.Col)).ToHashSet() : null;
        var canvas = new KeyboardCanvas(keys, LabelFor, key => { selected = (key.Row, key.Col); picking = true; Redraw(); })
        {
            Selection = selected, Highlight = holding,
            Tip = key => Board.NativeAt(layer, key.Row, key.Col) is { } native ? RmkLabels.NameFor(native, Board.NamingForLayer(layer)) + "\nRMK native action" : null,
        };
        canvas.Refresh();
        parts.Add(Ui.Card(canvas, 14).WithMargin(0, 0, 0, 18));

        if (hidden.Any(h => !h.IsTrackball)) parts.Add(HiddenStrip(hidden.Where(h => !h.IsTrackball).ToList()));
        if (Board.Definition.EncoderCount > 0) parts.Add(Knobs());
        parts.Add(Inspector());
        if (picking && selected != null) parts.Add(Picker());
        if ((Board.Definition.Labels).Count > 0 && Board.LayoutOptions.Count == Board.Definition.Labels.Count) parts.Add(LayoutOptionsSection());
        parts.Add(BackupSection());
        parts.Add(SavedLayoutsSection());
        parts.Add(CardPictureSection());

        return Ui.ScrollPage(header, parts.ToArray());
    }

    // ---- keys the layout option hides

    private UIElement HiddenStrip(List<HiddenKey> keys)
    {
        var wrap = new WrapPanel();
        foreach (var h in keys)
        {
            var row = h.Row; var col = h.Col;
            var l = Board.NativeAt(layer, row, col) is { } n ? RmkLabels.CapFor(n, Board.NamingForLayer(layer)).Main
                : Board.Code(layer, row, col) is { } c ? QmkKeycode.Label(Board.Shown(c), CustomNames(), Board.NamingForLayer(layer)).Main : "?";
            var b = new Wpf.Ui.Controls.Button
            {
                Content = $"{h.Title}: {(l.Length == 0 ? "None" : l)}", Margin = new Thickness(0, 0, 6, 6),
                Appearance = selected is { } s && s.Row == row && s.Col == col ? ControlAppearance.Primary : ControlAppearance.Secondary,
            };
            b.Click += (_, _) => { selected = (row, col); picking = true; Redraw(); };
            wrap.Children.Add(b);
        }
        return Ui.Section("Not drawn with this layout", "These keys exist on the keyboard but this layout option does not draw them. They can still be changed.", wrap).WithMargin(0, 0, 0, 4);
    }

    // ---- Vial: the lock

    private UIElement VialStatus()
    {
        shownVial = (Board.UnlockPhase, Board.Unlocked, Board.UnlockFailure);
        unlockBar = null;
        var extras = Board.VialExtras;
        var firmware = extras?.FirmwareText ?? "firmware not named";
        var lockText = Board.Unlocked switch { true => "Unlocked", false => "Locked", _ => "Lock state not known yet" };
        var rows = new List<UIElement>
        {
            Ui.Text($"Vial {Board.VialProtocol}, {firmware}", 14),
            Ui.Text(lockText, 20, FontWeights.SemiBold).WithMargin(0, 4, 0, 0),
        };
        if (Board.HasBattery) rows.Add(BatteryRow());
        if (Board.Capabilities is { } caps && caps != ErgohavenCapabilities.None)
            rows.Add(Ui.Caption("Firmware features: " + VialErgohaven.CapabilityText(caps) + ".").WithMargin(0, 4, 0, 0));
        var phase = Board.UnlockPhase;
        if (phase is VialUnlockPhase.Started or VialUnlockPhase.Polling)
        {
            var keys = Board.UnlockKeys;
            rows.Add(Ui.Text(keys.Count > 0
                ? "Hold these keys on the keyboard until the bar fills: " + string.Join(" and ", keys.Select(k => k.ToString())) + ". They are marked in orange below."
                : "Hold the keyboard's unlock keys until the bar fills.", 13).WithMargin(0, 8, 0, 0));
            var bar = new ProgressBar { Minimum = 0, Maximum = 1, Value = Board.UnlockProgress, Height = 6, Margin = new Thickness(0, 8, 0, 0) };
            unlockBar = bar;
            rows.Add(bar);
            rows.Add(Ui.ButtonFor("Cancel", () => Board.CancelUnlock()).WithMargin(0, 10, 0, 0));
        }
        else
        {
            if (phase == VialUnlockPhase.Failed && Board.UnlockFailure is { } why) rows.Add(Ui.Notice(why, StatusTone.Warning).WithMargin(0, 8, 0, 0));
            if (Board.Unlocked == true)
            {
                rows.Add(Ui.Caption("Changes to the keys are allowed while it is unlocked. Lock it again when you are done.").WithMargin(0, 6, 0, 0));
                rows.Add(Ui.ButtonFor("Lock", () => Board.LockKeyboard(), SymbolRegular.LockClosed24).WithMargin(0, 10, 0, 0));
            }
            else
            {
                var keys = Board.UnlockKeys;
                rows.Add(Ui.Caption("The keyboard is locked, so Perch can show its keys but not change them. Press Unlock, then hold the keys it shows on the keyboard."
                    + (keys.Count > 0 ? " (For this keyboard: " + string.Join(" and ", keys.Select(k => k.ToString())) + ".)" : "")).WithMargin(0, 6, 0, 0));
                rows.Add(Ui.ButtonFor("Unlock", () => Board.StartUnlock(), SymbolRegular.LockOpen24, accent: true).WithMargin(0, 10, 0, 0));
            }
        }
        return Ui.Section("Vial", null, rows.ToArray());
    }

    /// <summary>One small indicator per half: a bar and the percent. A half that is not reporting says so.</summary>
    private UIElement BatteryRow()
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
        void Half(string name, int? percent)
        {
            var cell = new StackPanel { Margin = new Thickness(0, 0, 22, 0) };
            cell.Children.Add(Ui.Caption(name + ": " + (percent is int p ? p + "%" : Board.Battery == null ? "reading..." : "not reporting")));
            var bar = new ProgressBar { Minimum = 0, Maximum = 100, Value = percent ?? 0, Width = 90, Height = 6, Margin = new Thickness(0, 3, 0, 0), HorizontalAlignment = HorizontalAlignment.Left };
            System.Windows.Automation.AutomationProperties.SetName(bar, $"{name} battery");
            cell.Children.Add(bar);
            row.Children.Add(cell);
        }
        var b = Board.Battery;
        Half("Left half", b?.LeftPercent);
        Half("Right half", b?.RightPercent);
        return row;
    }

    // ---- the Windows / macOS switch

    private UIElement MacSwitch()
    {
        var rows = new List<UIElement>();
        rows.Add(Ui.ToggleRow("Use the same layout at both switch positions",
            "The switch only turns on \"swap Alt and GUI\". With this on, Perch turns that setting off again each time you flip it, so the keys are as you set them at either position (the Windows key is Command on a Mac). Perch has to be running to do it.",
            Board.KeepsLayoutOnMac, on => Board.KeepsLayoutOnMac = on));
        if (!Board.KeepsLayoutOnMac)
            rows.Add(Ui.Notice(Board.SwapsAltGui
                ? "The switch is at macOS, so the keyboard is swapping Option and Command. The keys below show what each one sends now."
                : "The switch is at Windows. The keys below are as stored: Alt and the Windows key.", StatusTone.Info));
        return Ui.Section("Windows / macOS switch", null, rows.ToArray());
    }

    // ---- a Keychron's Mac and Windows layers

    private bool openedOnLive;

    private UIElement OsLayers()
    {
        // Open on the live layer; when the board cannot say, on the layers for this computer (Windows layers here).
        if (!openedOnLive) { layer = Board.LiveDefaultLayer ?? 2; openedOnLive = true; }
        var rows = new List<UIElement>();
        if (Board.LiveDefaultLayer is int l)
            rows.Add(Ui.Notice($"The keyboard's switch is at {(l >= 2 ? "Windows" : "Mac")}: layer {l} is the base layer now (Fn is layer {l + 1}). The ● marks it.", StatusTone.Info));
        else
            rows.Add(Ui.Notice("This keyboard's firmware does not say which way its switch is, so Perch cannot mark the live layer. Layers 0 and 1 are the ones used at the Mac position of the switch, 2 and 3 at the Windows position.", StatusTone.Info));
        rows.Add(Ui.ToggleRow("Edit the Mac and Windows layers together",
            "A change to a key on one system's layer is made on the other's too (layer 0 with 2, 1 with 3), so you get one layout whichever way the switch is. Layer keys follow their own system's layers, Keychron's Option and Command keys become the normal Alt and Windows keys, and keys that only exist on one system (Mission Control, Task View and the like) are left alone. One Undo takes back both.",
            Board.MirrorsOsLayers, on => Board.MirrorsOsLayers = on));
        rows.Add(Ui.Horizontal(
            Ui.ButtonFor("Make Windows match Mac...", () => ConfirmMirror(0)).WithMargin(0, 6, 8, 0),
            Ui.ButtonFor("Make Mac match Windows...", () => ConfirmMirror(2)).WithMargin(0, 6, 0, 0)));
        return Ui.Section("Mac and Windows layers", null, rows.ToArray());
    }

    private void ConfirmMirror(int source)
    {
        var changes = Board.MirrorPlan(source);
        var from = source == 0 ? "Mac" : "Windows";
        var to = source == 0 ? "Windows" : "Mac";
        if (changes.Count == 0) { message = $"The {to} layers already match."; messageTone = StatusTone.Info; Redraw(); return; }
        string Cap(ushort code, int l) { var m = QmkKeycode.Label(Board.Shown(code), CustomNames(), Board.NamingForLayer(l)).Main; return m.Length == 0 ? "none" : m; }
        var lines = changes.Take(14).Select(c => $"Layer {c.Layer}, row {c.Row} column {c.Col}: {(Board.Code(c.Layer, c.Row, c.Col) is ushort was ? Cap(was, c.Layer) : "?")} to {Cap(c.Code, c.Layer)}").ToList();
        var more = changes.Count > lines.Count ? $"\n...and {changes.Count - lines.Count} more." : "";
        var warning = changes.Count > 20 ? "\n\nThe two sets differ in more than the modifier keys (macros, the function row and so on), and this copy replaces all of it. Editing keys together, one at a time, changes only what you pick." : "";
        if (!Confirm($"Make the {to} layers match the {from} ones?",
                $"{changes.Count} key{(changes.Count == 1 ? "" : "s")} on the {to} layers will change. A backup is saved first and one Undo takes the whole copy back. Keys that only exist on one system are left alone.\n\n" + string.Join("\n", lines) + more + warning,
                $"Change {changes.Count}")) return;
        Board.ApplyMirror(source);
    }

    // ---- knobs

    private UIElement Knobs()
    {
        var count = Board.Definition.EncoderCount;
        var rows = new List<UIElement>();
        for (var index = 0; index < count; index++)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            if (count > 1) row.Children.Add(Ui.Text($"Knob {index + 1}", 13, secondary: true).WithMargin(0, 0, 14, 0));
            foreach (var clockwise in new[] { false, true })
            {
                var r = KeyboardBoard.EncoderRow(index);
                var c = clockwise ? 1 : 0;
                var cap = new KeyCap(78, 46, 44);
                var code = Board.Code(layer, r, c);
                cap.Apply(code == null ? null : QmkKeycode.Label(Board.Shown(code.Value), CustomNames(), Board.NamingForLayer(layer)), selected is { } s && s.Row == r && s.Col == c);
                cap.Activated += () => { selected = (r, c); picking = true; Redraw(); };
                System.Windows.Automation.AutomationProperties.SetName(cap, (count > 1 ? $"Knob {index + 1}, " : "Knob, ") + (clockwise ? "turn right" : "turn left"));
                var cell = new StackPanel { Margin = new Thickness(0, 0, 14, 0) };
                cell.Children.Add(cap);
                cell.Children.Add(Ui.Caption(clockwise ? "Turn right" : "Turn left").WithMargin(0, 4, 0, 0));
                row.Children.Add(cell);
            }
            rows.Add(row);
        }
        return Ui.Section(count == 1 ? "Knob" : "Knobs", "What turning each knob does on this layer. A knob's push is one of the keys above.", rows.ToArray());
    }

    // ---- the selected key

    private UIElement Inspector()
    {
        if (selected is not { } s || Board.Code(layer, s.Row, s.Col) is not { } code)
            return Ui.Text("Click a key to see what it does and change it.", 13, secondary: true).WithMargin(2, 0, 0, 18);
        var naming = Board.NamingForLayer(layer);
        var nativeBytes = Board.NativeAt(layer, s.Row, s.Col);
        var label = nativeBytes != null ? RmkLabels.CapFor(nativeBytes, naming) : QmkKeycode.Label(Board.Shown(code), CustomNames(), naming);
        var custom = Board.Definition.CustomKeycodes.Select(c => (c.Name, c.Title)).ToList();
        var left = new StackPanel();
        left.Children.Add(Ui.Caption($"Layer {layer}, {PlaceText(s.Row, s.Col)}"));
        if (nativeBytes != null)
        {
            // A native action: the keyboard's own kind of key, so the plain keycode it also reads as means nothing here.
            left.Children.Add(Ui.Text(RmkLabels.NameFor(nativeBytes, naming), 14, FontWeights.SemiBold).WithMargin(0, 3, 0, 0));
            left.Children.Add(Ui.Text(RmkLabels.DescribeFor(nativeBytes, naming), 13, secondary: true).WithMargin(0, 3, 0, 0));
            left.Children.Add(Ui.Caption($"An RMK native action of the keyboard's firmware ({nativeBytes.Length} byte{(nativeBytes.Length == 1 ? "" : "s")}: {Convert.ToHexString(nativeBytes)}).").WithMargin(0, 3, 0, 0));
        }
        else
        {
            left.Children.Add(Ui.Text(QmkKeycode.Detail(Board.Shown(code), custom, naming), 14).WithMargin(0, 3, 0, 0));
            left.Children.Add(Ui.Caption($"Stored as keycode 0x{code:X4}" + (Board.Shown(code) != code ? $", sent as 0x{Board.Shown(code):X4} while the switch is at macOS" : "")).WithMargin(0, 3, 0, 0));
        }
        var name = Ui.Text(label.Sub is { Length: > 0 } ? $"{label.Main} ({label.Sub})" : label.Main.Length == 0 ? "None" : label.Main, 20, FontWeights.SemiBold, wrap: false);
        name.VerticalAlignment = VerticalAlignment.Center;
        name.Margin = new Thickness(0, 0, 14, 0);
        var change = Ui.ButtonFor(picking ? "Close" : "Change...", () => { picking = !picking; Redraw(); }, SymbolRegular.Edit24, accent: !picking);
        var right = Ui.Horizontal(name, change);
        right.VerticalAlignment = VerticalAlignment.Center;
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(left, 0);
        Grid.SetColumn(right, 1);
        grid.Children.Add(left);
        grid.Children.Add(right);
        // The key and its picker stay together, across the page: never set beside another section.
        var inspector = Ui.Section(null, null, grid);
        SectionColumns.SetIsSection(inspector, false);
        return inspector;
    }

    private int pickerTab;      // 0 the keys, 1 the native actions (only on a keyboard that takes them)

    private UIElement Picker()
    {
        var s = selected!.Value;
        var naming = Board.NamingForLayer(layer);
        // A knob turn is a VIA keycode only; native actions belong to the matrix keys.
        var native = Board.CanEditNative && s.Row >= 0;
        if (!native) pickerTab = 0;
        var parts = new List<UIElement>();
        if (native) parts.Add(Segmented(new List<string> { "Keys", "Native" }, pickerTab, t => { pickerTab = t; Redraw(); }));
        if (pickerTab == 1 && native)
        {
            parts.Add(new NativeActionPicker(new NativePickerOptions(Board.Capabilities ?? ErgohavenCapabilities.None, Board.State!.LayerCount, Board.EntryCount(VialDynamicKind.TapDance), naming,
                action => Board.NativeRefusal(action),
                action => ChooseNative(s.Row, s.Col, action))));
        }
        else
        {
            var groups = QmkKeycode.Groups(Board.State!.LayerCount, Board.State.MacroCount,
                Board.Definition.CustomKeycodes.Select(c => (c.Name, (string?)c.ShortName, (string?)c.Title)).ToList(),
                customTitle: KeyboardNotes.CustomGroupTitle(Board.VendorId, Board.ProductId), naming: naming, tapDances: Board.EntryCount(VialDynamicKind.TapDance));
            parts.Add(new KeycodePicker(groups, code => Choose(s.Row, s.Col, code), naming: naming, layerCount: Board.State.LayerCount));
        }
        var picker = Ui.Section("Choose what this key does",
            pickerTab == 1 ? "A native action is written to the keyboard as soon as you choose it, and read back to check. Unlock the keyboard first." : "Pick one from the list, or build a combination. It is written to the keyboard as soon as you choose.",
            parts.ToArray());
        SectionColumns.SetIsSection(picker, false);
        return picker;
    }

    private void ChooseNative(int row, int col, RmkKeyAction action)
    {
        picking = false;
        Board.SetNative(layer, row, col, action);
        Redraw();
    }

    private void Choose(int row, int col, ushort code)
    {
        if (KeyGuards.ConfirmationFor(code) is { } warning && !Confirm("Put this on a key?", warning, "Use it")) return;
        if (row >= 0 && Board.NativeAt(layer, row, col) != null
            && !Confirm("Replace the native action?", $"This key holds an RMK native action ({RmkLabels.NameFor(Board.NativeAt(layer, row, col)!, Board.NamingForLayer(layer))}). A plain key replaces it. Undo puts it back.", "Replace"))
            return;
        picking = false;
        Board.SetKeyEverywhere(layer, row, col, Board.Stored(code));
        Redraw();
    }

    // ---- layout option

    private UIElement LayoutOptionsSection()
    {
        var rows = new List<UIElement>();
        var labels = Board.Definition.Labels;
        for (var i = 0; i < labels.Count; i++)
        {
            var index = i;
            var label = labels[i];
            if (label.Choices.Count == 0)
                rows.Add(Ui.ToggleRow(label.Name, null, Board.LayoutOptions[index] != 0, on =>
                {
                    var o = Board.LayoutOptions.ToList(); o[index] = on ? 1 : 0; Board.SetLayoutOptions(o);
                }));
            else
                rows.Add(Ui.ComboRow(label.Name, null, label.Choices, Math.Clamp(Board.LayoutOptions[index], 0, label.Choices.Count - 1), c => c, choice =>
                {
                    var o = Board.LayoutOptions.ToList(); o[index] = label.Choices.ToList().IndexOf(choice); Board.SetLayoutOptions(o);
                }));
        }
        return Ui.Section("Layout", "Which of the board's key shapes your keymap is drawn with. This is stored on the keyboard and only changes the picture.", rows.ToArray());
    }

    // ---- backups

    private UIElement BackupSection()
    {
        var note = Board.BackupPath != null
            ? $"A copy of every key was saved before your first change: {Path.GetFileName(Board.BackupPath)}"
            : "Perch saves a copy of every key before your first change, so nothing is ever lost. These copies hold keys and knobs only, never macros. For a backup of everything (all your devices and settings), use Backup and Sync.";
        var undo = Ui.ButtonFor("Undo last change", () => Board.Undo(), SymbolRegular.ArrowReset24);
        undo.IsEnabled = Board.CanUndo;
        var session = Ui.ButtonFor("Restore the copy saved this session", RestoreSessionBackup, SymbolRegular.ArrowReset24);
        session.IsEnabled = Board.BackupPath != null;
        return Ui.Section("Keys safety copy", note, Stacked("Keys and knobs", "Writes only the keys that differ.",
            undo, Ui.ButtonFor("Save keys to a file...", SaveBackup, SymbolRegular.Folder24), Ui.ButtonFor("Restore keys from a file...", RestoreBackup, SymbolRegular.ArrowSync24), session));
    }

    private void SetMessage(string text, StatusTone tone) { message = text; messageTone = tone; Redraw(); }

    private void SaveBackup()
    {
        var dialog = new SaveFileDialog { Filter = "Keymap backup (*.json)|*.json", FileName = $"{Board.Definition.Name} keymap.json", Title = "Save a backup of the keys" };
        if (dialog.ShowDialog() != true) return;
        try
        {
            var backup = Board.CurrentBackup() ?? throw new InvalidOperationException("The keyboard has not been read yet.");
            File.WriteAllText(dialog.FileName, backup.ToJson());
            SetMessage("Saved the keys to " + Path.GetFileName(dialog.FileName) + ". Macros are not in a backup."
                + (Board.NativeCount > 0 ? $" The {Board.NativeCount} native key action{(Board.NativeCount == 1 ? "" : "s")} on this keyboard {(Board.NativeCount == 1 ? "is" : "are")} in it." : ""), StatusTone.Good);
        }
        catch (Exception e) { SetMessage("Could not save the backup: " + e.Message, StatusTone.Bad); }
    }

    private void RestoreBackup()
    {
        var dialog = new OpenFileDialog { Filter = "Keymap backup (*.json)|*.json|All files (*.*)|*.*", Title = "Restore keys from a backup" };
        if (dialog.ShowDialog() != true) return;
        try
        {
            RestoreFrom(dialog.FileName);
        }
        catch (ViaLayoutException e) { SetMessage(e.Message, StatusTone.Bad); }
        catch (Exception e) { SetMessage("Could not read that file: " + e.Message, StatusTone.Bad); }
    }

    /// <summary>One click: the copy of the keys Perch saved before its first change this session.</summary>
    private void RestoreSessionBackup()
    {
        if (Board.BackupPath == null) return;
        try { RestoreFrom(Board.BackupPath); }
        catch (ViaLayoutException e) { SetMessage(e.Message, StatusTone.Bad); }
        catch (Exception e) { SetMessage("Could not read the copy: " + e.Message, StatusTone.Bad); }
    }

    private void RestoreFrom(string path)
    {
        var backup = KeyboardBackup.FromJson(File.ReadAllText(path));
        if (backup == null) { SetMessage("That file is not a keymap backup.", StatusTone.Bad); return; }
        var preview = Board.PreviewBackup(backup);
        if (preview.Change.IsEmpty) { SetMessage("Nothing to change: the keyboard already matches that backup.", StatusTone.Info); return; }
        var text = preview.Change.Describe() + (preview.Change.TouchesLayerZero ? "\n\nThis changes keys on layer 0, the layer you type on." : "") + "\n\nPerch saves a copy of how the keys are now first. Macros are not touched.";
        if (!Confirm($"Restore {Path.GetFileName(path)}?", text, "Restore")) return;
        Apply(preview);
    }

    /// <summary>Load or restore, asking for a typed confirmation first if a protected key would change.</summary>
    private void Apply(LayoutPreview preview)
    {
        var confirmed = false;
        if (preview.ProtectedChanges.Count > 0)
        {
            var places = string.Join("; ", preview.ProtectedChanges.Select(c => $"layer {c.Layer}, {PlaceText(c.Row, c.Col)}"));
            if (!TypedConfirm("This changes a key you set on purpose",
                    $"This would change a key on layer 0 that Perch protects ({places}). On this keyboard the top-right key of layer 0 is a Grave (backtick) key on purpose.",
                    "change layer 0"))
                return;
            confirmed = true;
        }
        Board.ApplyLayout(preview, confirmed, (result, ok) => SetMessage(result, ok ? StatusTone.Good : StatusTone.Bad));
    }

    // ---- the picture on this keyboard's card

    private UIElement CardPictureSection()
    {
        var dataDir = Board.DataDir;
        var has = KeyboardPhotos.Has(dataDir, Board.VendorId, Board.ProductId);
        var choose = Ui.ButtonFor("Choose photo...", ChoosePhoto, SymbolRegular.Image24);
        var drawing = Ui.ButtonFor("Use the drawing instead", () => { KeyboardPhotos.Remove(dataDir, Board.VendorId, Board.ProductId); SetMessage("The card shows Perch's drawing of the keys again.", StatusTone.Info); }, SymbolRegular.Keyboard24);
        drawing.IsEnabled = has;
        return Ui.Section("Card picture", "A photo of your keyboard for its card on Home (ideally from above, on a plain background). Perch keeps it on this PC only and uses it as it is; the Mac app also cuts the board out of its background. Without a photo the card shows a drawing of the keys.",
            Stacked("Picture on Home", has ? "A photo is in use." : "Perch's drawing of the keys is in use.", choose, drawing)).Anchor("device.card-picture");
    }

    private void ChoosePhoto()
    {
        var dialog = new OpenFileDialog { Filter = "Pictures (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff)|*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff|All files (*.*)|*.*", Title = "Choose a photo of your keyboard" };
        if (dialog.ShowDialog() != true) return;
        var problem = KeyboardPhotos.Choose(Board.DataDir, Board.VendorId, Board.ProductId, dialog.FileName);
        SetMessage(problem ?? "That photo is on the keyboard's card now.", problem == null ? StatusTone.Good : StatusTone.Bad);
    }

    // ---- saved layouts

    private UIElement SavedLayoutsSection()
    {
        var knob = Board.Definition.EncoderCount > 0 ? ", the knob" : "";
        var macroNote = includeMacros
            ? "Macros are written out as text, so a file with them holds anything typed in them, passwords included. Keep it somewhere private."
            : "Macros are left out when saving, and left as they are when loading.";
        var toggle = Ui.ToggleRow("Include this keyboard's macros in layout files", macroNote + " This only covers the layout files you save or load here, and resets each time. Backup and Sync has its own, separate macro setting.", includeMacros, on => { includeMacros = on; Redraw(); });
        var buttons = Stacked("Layout file", null,
            Ui.ButtonFor("Save layout...", SaveLayout, SymbolRegular.Folder24),
            Ui.ButtonFor("Load layout...", LoadLayout, SymbolRegular.ArrowSync24));
        return Ui.Section("Layout files (VIA format)",
            $"A layout file is every layer's keys{knob} and, if you choose, this keyboard's macros, in the file format VIA's own app uses, so it loads there too and a layout from VIA loads here.",
            toggle, buttons);
    }

    private void SaveLayout()
    {
        var dialog = new SaveFileDialog { Filter = "VIA layout (*.json)|*.json", FileName = Board.LayoutFileName, Title = "Save the layout" };
        if (dialog.ShowDialog() != true) return;
        try
        {
            File.WriteAllText(dialog.FileName, Board.LayoutText(includeMacros));
            // A VIA layout file is a list of 16-bit keycodes; an RMK native action does not fit in one, so it is left out and the file stays valid.
            SetMessage("Saved the layout to " + Path.GetFileName(dialog.FileName) + "."
                + (Board.NativeCount > 0 ? $" {Board.NativeCount} key{(Board.NativeCount == 1 ? " holds" : "s hold")} a native action, which a VIA layout file cannot keep, so {(Board.NativeCount == 1 ? "it is" : "they are")} not in it. \"Save keys to a file\" keeps them." : ""),
                Board.NativeCount > 0 ? StatusTone.Warning : StatusTone.Good);
        }
        catch (ViaLayoutException e) { SetMessage(e.Message, StatusTone.Bad); }
        catch (Exception e) { SetMessage("Could not save the layout: " + e.Message, StatusTone.Bad); }
    }

    private void LoadLayout()
    {
        var dialog = new OpenFileDialog { Filter = "VIA layout (*.json)|*.json|All files (*.*)|*.*", Title = "Load a layout" };
        if (dialog.ShowDialog() != true) return;
        try
        {
            var preview = Board.PreviewLayout(File.ReadAllText(dialog.FileName), includeMacros);
            if (preview.Change.IsEmpty && !preview.MacrosChange) { SetMessage("The keyboard already matches that layout.", StatusTone.Good); return; }
            var text = preview.Change.Describe();
            if (preview.Change.TouchesLayerZero) text += "\n\nThis changes keys on layer 0, the layer you type on.";
            text += preview.IncludeMacros ? (preview.MacrosChange ? "\n\nThe keyboard's macros will be replaced too." : "\n\nThe macros already match.") : "\n\nThe keyboard's macros are left alone.";
            text += "\n\nPerch saves a copy of how the keys are now first.";
            if (preview.Change.NativeChanges > 0) text += $"\n\n{preview.Change.NativeChanges} key{(preview.Change.NativeChanges == 1 ? " that holds" : "s that hold")} a native action will be replaced by the plain key in the file. Undo or the copy saved first puts {(preview.Change.NativeChanges == 1 ? "it" : "them")} back.";
            if (!Confirm($"Load {Path.GetFileName(dialog.FileName)} onto {Board.Title}?", text, "Load")) return;
            Apply(preview);
        }
        catch (ViaLayoutException e) { SetMessage(e.Message, StatusTone.Bad); }
        catch (Exception e) { SetMessage("Could not read that file: " + e.Message, StatusTone.Bad); }
    }
}
