using System.Windows;
using System.Windows.Input;
using Perch.Input;
using Perch.Pointer.Core;

namespace Perch.Pointer.ZoomTools;

// The mouse and keys of the zoom and draw window. Everything arrives as a local WPF event on this window; nothing is read from a global hook.

internal sealed partial class ZoomOverlayWindow
{
    private void WireInput()
    {
        PreviewKeyDown += OnKeyDown;
        PreviewKeyUp += OnKeyUp;
        PreviewTextInput += OnText;
        MouseMove += OnMove;
        MouseLeftButtonDown += OnLeftDown;
        MouseLeftButtonUp += OnLeftUp;
        MouseRightButtonDown += (_, e) => { e.Handled = true; OnRight(); };
        MouseWheel += OnWheel;
    }

    private PointD ToPixels(MouseEventArgs e)
    {
        var p = e.GetPosition(canvas);
        var k = 1.0 / Inv;
        return new PointD(Math.Clamp(p.X * k, 0, PixelWidth - 1), Math.Clamp(p.Y * k, 0, PixelHeight - 1));
    }

    private bool Typing => textTool && textAt != null;

    private StrokeKind CurrentKind() =>
        ShapeBuilder.KindFor((Keyboard.Modifiers & ModifierKeys.Shift) != 0, (Keyboard.Modifiers & ModifierKeys.Control) != 0, tabHeld);

    // ---- the mouse

    private void OnMove(object sender, MouseEventArgs e)
    {
        pointer = ToPixels(e);
        if (Current == Mode.Zoom)
        {
            view = ZoomView.ForPointer(PixelWidth, PixelHeight, anim.Value(Now), pointer);
            canvas.InvalidateVisual();
        }
        else if (dragging)
        {
            model.SetKind(CurrentKind());
            model.Move(view.ToPicture(pointer));
            canvas.InvalidateVisual();
        }
    }

    private void OnLeftDown(object sender, MouseButtonEventArgs e)
    {
        e.Handled = true;
        pointer = ToPixels(e);
        Focus();
        if (Current == Mode.Zoom) SwitchToDraw();
        if (textTool)
        {
            FinishText(commit: true, keepTool: true);
            textAt = view.ToPicture(pointer);
            canvas.InvalidateVisual();
            return;
        }
        model.Begin(view.ToPicture(pointer), pen, CurrentKind(), 1 / view.Level);
        dragging = true;
        CaptureMouse();
        canvas.InvalidateVisual();
    }

    private void OnLeftUp(object sender, MouseButtonEventArgs e)
    {
        if (!dragging) return;
        e.Handled = true;
        dragging = false;
        ReleaseMouseCapture();
        model.SetKind(CurrentKind());
        model.Move(view.ToPicture(ToPixels(e)));
        model.End();
        canvas.InvalidateVisual();
    }

    private void OnRight()
    {
        if (Current == Mode.Draw) LeaveDrawing(); else CloseQuietly();
    }

    private void OnWheel(object sender, MouseWheelEventArgs e)
    {
        e.Handled = true;
        var notches = ZoomView.NotchesFromWheel(e.Delta);
        if (Current == Mode.Zoom) { ZoomBy(notches); return; }
        if (textTool) { pen.StepTextSize(Math.Sign(notches)); canvas.InvalidateVisual(); return; }
        if ((Keyboard.Modifiers & ModifierKeys.Alt) != 0) { pen.StepWidth(Math.Sign(notches)); Say($"Pen {pen.Width:0} px"); }
    }

    // ---- the keys

    private void OnKeyUp(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Tab)
        {
            e.Handled = true;
            tabHeld = false;
            if (dragging) { model.SetKind(CurrentKind()); canvas.InvalidateVisual(); }
        }
    }

    private void OnKeyDown(object sender, KeyEventArgs e)
    {
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        var control = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
        var shift = (Keyboard.Modifiers & ModifierKeys.Shift) != 0;
        var alt = (Keyboard.Modifiers & ModifierKeys.Alt) != 0;
        if (key is Key.LeftAlt or Key.RightAlt or Key.F10) { e.Handled = true; return; }      // never let Alt open the window menu
        if (key == Key.Tab)
        {
            e.Handled = true;
            tabHeld = true;
            if (dragging) { model.SetKind(CurrentKind()); canvas.InvalidateVisual(); }
            return;
        }
        if (key is Key.LeftShift or Key.RightShift or Key.LeftCtrl or Key.RightCtrl or Key.LWin or Key.RWin) return;
        var name = key.ToString();

        if (Current == Mode.Zoom)
        {
            if (key is Key.Up or Key.Add or Key.OemPlus) { e.Handled = true; ZoomBy(1); return; }
            if (key is Key.Down or Key.Subtract or Key.OemMinus) { e.Handled = true; ZoomBy(-1); return; }
        }

        if (Typing && key == Key.Back)
        {
            e.Handled = true;
            if (typed.Length > 0) typed.Length--;
            canvas.InvalidateVisual();
            return;
        }

        var command = DrawKeyMap.Command(name, control, shift, alt, Typing);
        if (command.Kind == DrawCommandKind.None) return;
        e.Handled = true;

        // In the zoom, only the keys that make sense before any drawing act; the board and text switch into drawing first.
        if (Current == Mode.Zoom)
        {
            switch (command.Kind)
            {
                case DrawCommandKind.Leave: CloseQuietly(); return;
                case DrawCommandKind.Copy: CopyToClipboard(); return;
                case DrawCommandKind.Save: SaveToFile(); return;
                case DrawCommandKind.Colour: case DrawCommandKind.WidthDown: case DrawCommandKind.WidthUp: break;
                case DrawCommandKind.Whiteboard: case DrawCommandKind.Blackboard: case DrawCommandKind.TextTool: SwitchToDraw(); break;
                default: return;
            }
        }
        Run(command);
    }

    private void Run(DrawCommand command)
    {
        switch (command.Kind)
        {
            case DrawCommandKind.Colour:
                pen.Colour = new RGBA(command.Colour!.R, command.Colour.G, command.Colour.B, 1);
                pen.Highlighter = command.Highlighter;
                Say(command.Highlighter ? "Highlighter" : "Pen");
                break;
            case DrawCommandKind.WidthDown: pen.StepWidth(-1); Say($"Pen {pen.Width:0} px"); break;
            case DrawCommandKind.WidthUp: pen.StepWidth(1); Say($"Pen {pen.Width:0} px"); break;
            case DrawCommandKind.EraseAll: model.EraseAll(); break;
            case DrawCommandKind.Undo: model.Undo(); break;
            case DrawCommandKind.Whiteboard: model.ToggleWhiteboard(); break;
            case DrawCommandKind.Blackboard: model.ToggleBlackboard(); break;
            case DrawCommandKind.TextTool:
                if (textTool) FinishText(commit: true); else { textTool = true; Cursor = Cursors.IBeam; }
                break;
            case DrawCommandKind.CentrePointer:
                pointer = new PointD(PixelWidth / 2.0, PixelHeight / 2.0);
                PointerNative.SetCursorPos(Display.X + PixelWidth / 2, Display.Y + PixelHeight / 2);
                break;
            case DrawCommandKind.Leave: LeaveDrawing(); return;
            case DrawCommandKind.Finish: FinishText(commit: true); break;
            case DrawCommandKind.Copy: CopyToClipboard(); return;
            case DrawCommandKind.Save: SaveToFile(); return;
        }
        canvas.InvalidateVisual();
    }

    private void OnText(object sender, TextCompositionEventArgs e)
    {
        if (!Typing) return;
        e.Handled = true;
        foreach (var c in e.Text) if (!char.IsControl(c)) typed.Append(c);
        canvas.InvalidateVisual();
    }

    /// <summary>End the text being typed: it joins the drawing (or is dropped) and the tool goes back to the pen.</summary>
    private void FinishText(bool commit, bool keepTool = false)
    {
        if (textAt is { } at && commit && typed.Length > 0)
            model.AddText(new DrawText(at, typed.ToString(), new RGBA(pen.Colour.R, pen.Colour.G, pen.Colour.B, 1), pen.TextSize / view.Level));
        typed.Clear();
        textAt = null;
        if (!keepTool) { textTool = false; Cursor = Current == Mode.Zoom ? Cursors.Arrow : Cursors.Cross; }
    }
}
