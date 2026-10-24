using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Automation.Provider;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using Perch.Core.Design;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;
using MenuItem = System.Windows.Controls.MenuItem;

namespace Perch.Platform.Ui;

/// <summary>
/// A list whose rows can be picked up and put somewhere else (the Mac's <c>ReorderableColumn</c>), driven by the tested arithmetic in
/// <see cref="ReorderMath"/>. Each row has a handle at its left (three dots, a hand cursor). The picked-up row follows the pointer with the offset it
/// was grabbed at, lifted a little and kept inside the list; the rows it passes slide out of its way so a gap opens where it would land; on release the
/// list is rearranged at once, the row is drawn where the hand left it and it settles with the momentum easing. One model change per drop, so one write.
///
/// Without a mouse: the handle takes focus; Alt+Up and Alt+Down move the row, and a screen reader (or Enter on the handle, or the menu key) gets
/// "Move to the top, Move up, Move down, Move to the bottom". These are WPF's counterpart of the Mac's named accessibility actions "Move up" and "Move down"
/// (WPF cannot offer named custom actions, so the handle's Invoke opens that menu). There are no visible arrow buttons. After a move the position is
/// announced ("Moved Coding to position 2 of 5").
/// </summary>
public sealed class ReorderableColumn<T> : StackPanel, IReorderOwner
{
    private readonly Func<T, FrameworkElement> makeRow;
    private readonly Func<T, string> nameOf;
    private readonly Action<int, int> moved;
    private readonly bool dividers;
    private readonly List<T> items;
    private readonly List<FrameworkElement> wrappers = new();
    private readonly TextBlock announcement = new() { Opacity = 0, Height = 0, FontSize = 1 };

    // ---- drag state
    private int dragFrom = -1, dragTarget = -1;
    private double grabY, translation, lastY, speed;
    private long lastTick;
    private bool dragging;
    private ReorderGrip? holding;
    private double[] heights = Array.Empty<double>();

    /// <param name="items">The rows, in order.</param>
    /// <param name="makeRow">The content of one row (the handle is added to its left).</param>
    /// <param name="nameOf">What a row is called, for the handle's spoken name and the announcement.</param>
    /// <param name="moved">Called once per drop or keyboard move with the row's old and new place. Do not rebuild the list in it (the column has already rearranged itself and is settling); change the model.</param>
    public ReorderableColumn(IEnumerable<T> items, Func<T, FrameworkElement> makeRow, Func<T, string> nameOf, Action<int, int> moved, bool dividers = true)
    {
        this.items = items.ToList(); this.makeRow = makeRow; this.nameOf = nameOf; this.moved = moved; this.dividers = dividers;
        for (var i = 0; i < this.items.Count; i++) AddRow(this.items[i]);
        Children.Add(announcement);
        AutomationProperties.SetLiveSetting(announcement, AutomationLiveSetting.Polite);
        AutomationProperties.SetName(this, "Reorderable list");
        UpdateRows();
    }

    public IReadOnlyList<T> Items => items;

    private void AddRow(T item)
    {
        var grip = new ReorderGrip(this);
        var content = makeRow(item);
        var wrapper = new Grid { Tag = item };
        wrapper.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        wrapper.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(grip, 0); Grid.SetColumn(content, 1);
        wrapper.Children.Add(grip); wrapper.Children.Add(content);
        var edge = new Border { Child = wrapper, BorderThickness = new Thickness(0, 0, 0, dividers ? 1 : 0), RenderTransform = new TranslateTransform() };
        edge.SetResourceReference(Border.BorderBrushProperty, PerchTheme.Hairline);
        wrappers.Add(edge);
        Children.Insert(Children.Count - (Children.Contains(announcement) ? 1 : 0), edge);
        grip.Row = edge;
    }

    private int IndexOf(FrameworkElement row) => wrappers.IndexOf(row);

    /// <summary>Names, position and the last row's missing divider, after the order changed.</summary>
    private void UpdateRows()
    {
        for (var i = 0; i < wrappers.Count; i++)
        {
            var edge = (Border)wrappers[i];
            edge.BorderThickness = new Thickness(0, 0, 0, dividers && i < wrappers.Count - 1 ? 1 : 0);
            if (((Grid)edge.Child).Children[0] is ReorderGrip grip)
            {
                var name = nameOf(items[i]);
                AutomationProperties.SetName(grip, $"Reorder {name}, position {i + 1} of {wrappers.Count}");
                AutomationProperties.SetHelpText(grip, "Drag to move. With the keyboard, press Alt and Up or Down.");
            }
        }
    }

    // ---- dragging (the grip calls these)

    public void BeginGrab(ReorderGrip grip, MouseButtonEventArgs e)
    {
        dragFrom = IndexOf(grip.Row!);
        if (dragFrom < 0) return;
        holding = grip;
        grabY = e.GetPosition(this).Y; lastY = grabY; lastTick = Environment.TickCount64; speed = 0;
        heights = wrappers.Select(w => w.ActualHeight).ToArray();
        translation = 0; dragTarget = dragFrom; dragging = false;
        grip.CaptureMouse();
        e.Handled = true;
    }

    public void Drag(MouseEventArgs e)
    {
        if (holding == null || dragFrom < 0) return;
        var y = e.GetPosition(this).Y;
        var now = Environment.TickCount64;
        if (now > lastTick) speed = (y - lastY) / Math.Max(now - lastTick, 1) * 1000;
        lastY = y; lastTick = now;
        translation = y - grabY;
        if (!dragging)
        {
            if (Math.Abs(translation) < 4) return;
            dragging = true;
            Lift(wrappers[dragFrom], true);
        }
        var clamped = ReorderMath.Clamped(translation, dragFrom, heights, 0);
        var move = (TranslateTransform)wrappers[dragFrom].RenderTransform;
        move.BeginAnimation(TranslateTransform.YProperty, null);
        move.Y = clamped;
        var target = ReorderMath.TargetIndex(dragFrom, clamped, heights, 0);
        if (target != dragTarget)
        {
            dragTarget = target;
            for (var i = 0; i < wrappers.Count; i++)
            {
                if (i == dragFrom) continue;
                var shift = ReorderMath.Shift(i, dragFrom, target, heights, 0);
                PerchMotion.To((TranslateTransform)wrappers[i].RenderTransform, TranslateTransform.YProperty, shift, PerchMotion.State);
            }
        }
    }

    public void Release(bool cancelled)
    {
        var grip = holding; holding = null;
        if (grip == null) return;
        if (grip.IsMouseCaptured) grip.ReleaseMouseCapture();
        var from = dragFrom; dragFrom = -1;
        if (!dragging || from < 0) { Reset(); return; }
        dragging = false;
        var clamped = ReorderMath.Clamped(translation, from, heights, 0);
        var target = cancelled ? from : dragTarget;
        var carry = ReorderMath.CarryOver(clamped, ReorderMath.SettleOffset(from, target, heights, 0));
        var row = wrappers[from];
        Lift(row, false);
        ReorderRows(from, target);
        // The rearranged list puts every row in its resting place at once; the dropped row is drawn where the hand left it and eases home.
        foreach (var w in wrappers) { var t = (TranslateTransform)w.RenderTransform; t.BeginAnimation(TranslateTransform.YProperty, null); t.Y = 0; }
        var drop = (TranslateTransform)row.RenderTransform;
        drop.Y = carry;
        var thrown = Math.Abs(speed) > 250;
        PerchMotion.To(drop, TranslateTransform.YProperty, 0, thrown ? PerchMotion.Momentum : PerchMotion.State, thrown ? PerchMotion.OvershootEasing : null);
        if (target != from) Finish(from, target);
        Reset();
    }

    private void Reset() { dragFrom = -1; dragTarget = -1; dragging = false; translation = 0; }

    private static void Lift(FrameworkElement row, bool up)
    {
        Panel.SetZIndex(row, up ? 10 : 0);
        row.Effect = up ? new DropShadowEffect { BlurRadius = 14, ShadowDepth = 3, Direction = 270, Opacity = 0.22, Color = Colors.Black } : null;
    }

    private void ReorderRows(int from, int to)
    {
        var row = wrappers[from];
        wrappers.RemoveAt(from); wrappers.Insert(to, row);
        var item = items[from];
        items.RemoveAt(from); items.Insert(to, item);
        Children.Remove(row);
        Children.Insert(to, row);
        UpdateRows();
    }

    private void Finish(int from, int to)
    {
        try { moved(from, to); }
        catch (Exception e) { Log.Error("Reordering failed", e); }
        Announce(ReorderMath.Announcement(nameOf(items[to]), to, items.Count));
    }

    // ---- keyboard and menu

    /// <summary>Moves a row one place (or to an end) without a drag. Returns false at the end of the list.</summary>
    public bool Step(FrameworkElement row, int by, bool toEnd = false)
    {
        var from = IndexOf(row);
        if (from < 0) return false;
        int? to = toEnd ? (by < 0 ? 0 : items.Count - 1) : ReorderMath.Step(from, by, items.Count);
        if (to == null || to == from) return false;
        MoveTo(from, to.Value);
        return true;
    }

    private void MoveTo(int from, int to)
    {
        var row = wrappers[from];
        var heightsNow = wrappers.Select(w => w.ActualHeight).ToArray();
        var settle = ReorderMath.SettleOffset(from, to, heightsNow, 0);
        ReorderRows(from, to);
        var move = (TranslateTransform)row.RenderTransform;
        move.BeginAnimation(TranslateTransform.YProperty, null);
        move.Y = -settle;                          // it starts where it was and eases into its new place
        PerchMotion.To(move, TranslateTransform.YProperty, 0, PerchMotion.State);
        Finish(from, to);
        if (row is Border { Child: Grid g } && g.Children[0] is ReorderGrip grip) grip.Focus();
    }

    private void Announce(string text)
    {
        announcement.Text = text;
        try { (UIElementAutomationPeer.FromElement(announcement) ?? UIElementAutomationPeer.CreatePeerForElement(announcement))?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged); }
        catch (Exception e) { Log.Warn("Reorder announcement: " + e.Message); }
    }

    public ContextMenu BuildMenu(FrameworkElement row)
    {
        var menu = new ContextMenu();
        void Add(string title, Action act, bool enabled)
        {
            var item = new MenuItem { Header = title, IsEnabled = enabled };
            item.Click += (_, _) => act();
            menu.Items.Add(item);
        }
        var i = IndexOf(row); var last = items.Count - 1;
        Add("Move to the top", () => Step(row, -1, true), i > 0);
        Add("Move up", () => Step(row, -1), i > 0);
        Add("Move down", () => Step(row, 1), i < last);
        Add("Move to the bottom", () => Step(row, 1, true), i < last);
        return menu;
    }
}

/// <summary>What a reorderable column offers its handles.</summary>
public interface IReorderOwner
{
    void BeginGrab(ReorderGrip grip, MouseButtonEventArgs e);
    void Drag(MouseEventArgs e);
    void Release(bool cancelled);
    bool Step(FrameworkElement row, int by, bool toEnd = false);
    ContextMenu BuildMenu(FrameworkElement row);
}

/// <summary>The handle at the left of a reorderable row: three dots, a hand cursor, tertiary until held, then the accent.</summary>
public sealed class ReorderGrip : Border
{
    private readonly IReorderOwner column;
    private readonly SymbolIcon icon = new(SymbolRegular.ReOrderDotsVertical24) { FontSize = 16 };
    public FrameworkElement? Row { get; set; }

    public ReorderGrip(IReorderOwner column)
    {
        this.column = column;
        Width = 26; MinHeight = 30; Background = Brushes.Transparent; Cursor = Cursors.Hand; Focusable = true;
        Child = icon;
        icon.HorizontalAlignment = HorizontalAlignment.Center; icon.VerticalAlignment = VerticalAlignment.Center;
        icon.SetResourceReference(Control.ForegroundProperty, PerchTheme.Tertiary);
        FocusVisualStyle = null;
        ToolTip = "Drag to reorder";
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new GripPeer(this);

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        icon.SetResourceReference(Control.ForegroundProperty, PerchTheme.Accent);
        Focus();
        column.BeginGrab(this, e);
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (IsMouseCaptured && e.LeftButton == MouseButtonState.Pressed) column.Drag(e);
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        icon.SetResourceReference(Control.ForegroundProperty, PerchTheme.Tertiary);
        column.Release(false);
        e.Handled = true;
    }

    protected override void OnLostMouseCapture(MouseEventArgs e)
    {
        icon.SetResourceReference(Control.ForegroundProperty, PerchTheme.Tertiary);
        column.Release(true);
    }

    protected override void OnGotKeyboardFocus(KeyboardFocusChangedEventArgs e)
    {
        BorderThickness = new Thickness(2); CornerRadius = new CornerRadius(6);
        SetResourceReference(BorderBrushProperty, PerchTheme.Accent);
    }

    protected override void OnLostKeyboardFocus(KeyboardFocusChangedEventArgs e) => BorderThickness = new Thickness(0);

    protected override void OnKeyDown(KeyEventArgs e)
    {
        var alt = (Keyboard.Modifiers & ModifierKeys.Alt) != 0;
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        if (alt && key == Key.Up) { column.Step(Row!, -1, false); e.Handled = true; }
        else if (alt && key == Key.Down) { column.Step(Row!, 1, false); e.Handled = true; }
        else if (key is Key.Enter or Key.Space or Key.Apps) { OpenMenu(); e.Handled = true; }
        else base.OnKeyDown(e);
    }

    protected override void OnMouseRightButtonUp(MouseButtonEventArgs e) { OpenMenu(); e.Handled = true; }

    internal void OpenMenu()
    {
        var menu = column.BuildMenu(Row!);
        menu.PlacementTarget = this;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    private sealed class GripPeer : FrameworkElementAutomationPeer, IInvokeProvider
    {
        private readonly ReorderGrip grip;
        public GripPeer(ReorderGrip owner) : base(owner) { grip = owner; }
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Button;
        protected override string GetClassNameCore() => "ReorderHandle";
        public override object? GetPattern(PatternInterface pattern) => pattern == PatternInterface.Invoke ? this : base.GetPattern(pattern);
        public void Invoke() => grip.Dispatcher.BeginInvoke(new Action(grip.OpenMenu));
    }
}
