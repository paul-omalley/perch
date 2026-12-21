using System.Windows;
using System.Windows.Controls;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

// The editors for the five pointer choices in the action picker: hold or toggle (and Slow pointer's own speed), the gesture button's four swipes and
// tap, and the short press and long press. Each edits a working copy held in the fields below; Save turns it into the stored action with
// PointerActions, which writes the Mac's own shapes.
internal sealed partial class ActionPickerWindow
{
    // The Mac's fresh row is a toggle ("click to turn on, click to turn off"); a stored action with no mode reads as hold.
    private ActivationMode mode = ActivationMode.Toggle;
    /// <summary>Slow pointer's own speed, or null to follow the shared one.</summary>
    private double? slowPercent;
    private GestureSpec gesture = new();
    private ActionsRingSpec ring = ActionsRingSpec.OptionsPlusDefaults();
    private ActionSpec? pressShort, pressLong;
    private double pressSeconds = PressSpec.DefaultLongPress;

    /// <summary>Start the editors from the action being edited (a new binding keeps the defaults).</summary>
    private void LoadState(ActionSpec? current)
    {
        if (current == null || PointerActions.ChoiceOf(current) == null)
        {
            if (!isTrackball)
            {
                gesture.Style = "mouse";
                gesture.Threshold = GestureSpeed.Standard;
                gesture.FreezePointer = true;
                gesture.ShowFeedback = false;
            }
            return;
        }
        mode = PointerActions.ModeOf(current);
        slowPercent = PointerActions.SpeedPercentOf(current);
        if (current.Kind == ActionKinds.Gesture) gesture = PointerActions.GestureOf(current);
        if (current.Kind == ActionKinds.Ring) ring = PointerActions.RingOf(current);
        if (current.Kind == ActionKinds.Press)
        {
            var p = PointerActions.PressOf(current);
            pressShort = p.ShortAction?.Clone(); pressLong = p.LongAction?.Clone();
            pressSeconds = p.LongPressSeconds;
        }
    }

    /// <summary>The stored action for a pointer choice, from the editors' working copy.</summary>
    private ActionSpec BuildPointerAction(string id) => id switch
    {
        PointerActions.Gesture => PointerActions.ForGesture(gesture),
        PointerActions.Ring => PointerActions.ForRing(ring),
        PointerActions.Press => PointerActions.ForPress(pressShort, pressLong, pressSeconds),
        _ => PointerActions.ForMode(id, nested ? ActivationMode.Toggle : mode, id == PointerActions.SlowPointer ? slowPercent : null),
    };

    private void ShowPointerEditor(string id)
    {
        switch (id)
        {
            case PointerActions.Gesture: ShowGestureEditor(); break;
            case PointerActions.Ring: ShowRingEditor(); break;
            case PointerActions.Press: ShowPressEditor(); break;
            default: ShowModeEditor(id); break;
        }
    }

    // ---- hold or toggle, and Slow pointer's speed

    private void ShowModeEditor(string id)
    {
        var note = Ui.Caption(PointerActions.Hint(id, nested ? ActivationMode.Toggle : mode));
        note.Margin = new Thickness(0, 6, 0, 0);
        if (!nested)
        {
            var modes = new[] { ActivationMode.Hold, ActivationMode.Toggle };
            extra.Children.Add(Ui.ComboRow("When", "Hold works while the button is down. Toggle switches it on with one press and off with the next.", modes, Array.IndexOf(modes, mode),
                m => m == ActivationMode.Hold ? "Hold" : "Toggle", m => { mode = m; note.Text = PointerActions.Hint(id, m); }, 140));
        }
        if (id == PointerActions.SlowPointer)
        {
            var own = new StackPanel();
            void ShowOwn()
            {
                own.Children.Clear();
                if (slowPercent is not { } p) return;
                own.Children.Add(Ui.SliderRow("Speed for this control", null, PointerActions.MinSpeedPercent, PointerActions.MaxSpeedPercent, p,
                    v => slowPercent = Math.Round(v), v => $"{v:0}%", 1));
            }
            extra.Children.Add(Ui.ToggleRow($"Use the shared slow speed ({globalSlowPercent:0}%)", "The shared speed is set on the Pointer page.", slowPercent == null,
                on => { slowPercent = on ? null : Math.Round(globalSlowPercent); ShowOwn(); }));
            ShowOwn();
            extra.Children.Add(own);
        }
        extra.Children.Add(note);
    }

    // ---- actions ring

    private static readonly string[] RingSlotNames = { "Top", "Top right", "Right", "Bottom right", "Bottom", "Bottom left", "Left", "Top left" };

    private void ShowRingEditor()
    {
        var panel = new StackPanel();
        void Render()
        {
            panel.Children.Clear();
            panel.Children.Add(Ui.Caption(PointerActions.Hint(PointerActions.Ring, ActivationMode.Hold)).WithMargin(0, 0, 0, 8));
            while (ring.Slots.Count < ActionsRingSpec.MaxSlots) ring.Slots.Add(new ActionSpec(ActionKinds.None));
            for (var i = 0; i < ActionsRingSpec.MaxSlots; i++)
            {
                var idx = i;
                var label = $"{idx + 1}. {RingSlotNames[idx]}";
                panel.Children.Add(Slot(label,
                    () => idx < ring.Slots.Count && ring.Slots[idx].Kind != ActionKinds.None ? ring.Slots[idx] : null,
                    a => { if (idx < ring.Slots.Count) ring.Slots[idx] = a ?? new ActionSpec(ActionKinds.None); },
                    allowMacros: true));
            }
            var reset = Ui.ButtonFor("Reset to defaults", () => { ring = ActionsRingSpec.OptionsPlusDefaults(); Render(); });
            panel.Children.Add(reset.WithMargin(0, 10, 0, 0));
        }
        Render();
        extra.Children.Add(panel.Anchor("device.actions-ring"));
    }

    // ---- gesture button

    private void ShowGestureEditor()
    {
        var body = new StackPanel();
        void Render()
        {
            body.Children.Clear();
            var styles = new[] { GestureStyle.Ball, GestureStyle.Mouse };
            var currentStyle = gesture.StyleValue;
            body.Children.Add(Ui.ComboRow("Behaves like",
                "Ball waits for a deliberate swipe (and optionally previews a trail). Mouse steps immediately each time you move past the distance.",
                styles, Array.IndexOf(styles, currentStyle),
                s => s == GestureStyle.Mouse ? "Mouse" : "Ball",
                s => { gesture.StyleValue = s; Render(); }, 140));

            if (gesture.StyleValue == GestureStyle.Mouse)
            {
                var preset = GesturePresets.Matching(gesture.Actions);
                var presets = GesturePresets.All.ToArray();
                body.Children.Add(Ui.ComboRow("Preset", "Fill the four swipes and tap with a ready-made set.",
                    presets, Array.IndexOf(presets, preset),
                    GesturePresets.Title,
                    p =>
                    {
                        if (p == GesturePreset.Custom) return;
                        gesture.Actions = GesturePresets.Actions(p);
                        Render();
                    }, 200));
                foreach (var key in PointerActions.GestureKeys)
                {
                    var k = key;
                    body.Children.Add(Slot(PointerActions.GestureKeyTitle(k), () => gesture.Actions.GetValueOrDefault(k),
                        a => { if (a == null) gesture.Actions.Remove(k); else gesture.Actions[k] = a; Render(); }));
                }
                body.Children.Add(Ui.Text("Gesture settings", 14, System.Windows.FontWeights.SemiBold).WithMargin(0, 12, 0, 2));
                var clamped = (int)Math.Clamp(Math.Round(gesture.Threshold / GestureSpeed.Step) * GestureSpeed.Step, GestureSpeed.Fastest, GestureSpeed.Slowest);
                body.Children.Add(Ui.SliderRow("Speed", "How far the mouse moves for each step. Smaller distance feels faster.",
                    GestureSpeed.Fastest, GestureSpeed.Slowest, clamped,
                    v => gesture.Threshold = Math.Round(v / GestureSpeed.Step) * GestureSpeed.Step,
                    v => GestureSpeed.Label((int)Math.Round(v)), GestureSpeed.Step));
                body.Children.Add(Ui.ToggleRow("Hold the pointer still while swiping", null, gesture.FreezePointer, on => gesture.FreezePointer = on));
                body.Children.Add(Ui.Caption("Mouse gestures fire each step as soon as you move far enough, with a gentle tick on haptic mice.").WithMargin(0, 6, 0, 0));
            }
            else
            {
                body.Children.Add(Ui.Caption(PointerActions.Hint(PointerActions.Gesture, ActivationMode.Hold)).WithMargin(0, 6, 0, 6));
                foreach (var key in PointerActions.GestureKeys)
                {
                    var k = key;
                    body.Children.Add(Slot(PointerActions.GestureKeyTitle(k), () => gesture.Actions.GetValueOrDefault(k),
                        a => { if (a == null) gesture.Actions.Remove(k); else gesture.Actions[k] = a; }));
                }
                body.Children.Add(Ui.Text("Gesture settings", 14, System.Windows.FontWeights.SemiBold).WithMargin(0, 12, 0, 2));
                body.Children.Add(Ui.SliderRow("Distance for a swipe", "How far the ball must roll. Lower is easier to trigger.", PointerActions.MinThreshold, PointerActions.MaxThreshold,
                    gesture.Threshold, v => gesture.Threshold = Math.Round(v / 5) * 5, v => $"{v:0} counts", 5));
                var feedbackNote = Ui.Caption(PointerActions.GestureFeedbackNote(gesture.ShowFeedback)).WithMargin(0, 6, 0, 0);
                body.Children.Add(Ui.ToggleRow("Hold the pointer still while swiping", null, gesture.FreezePointer, on => gesture.FreezePointer = on));
                body.Children.Add(Ui.ToggleRow("Show the trail and what will happen", null, gesture.ShowFeedback,
                    on => { gesture.ShowFeedback = on; feedbackNote.Text = PointerActions.GestureFeedbackNote(on); }));
                body.Children.Add(feedbackNote);
            }
        }
        Render();
        extra.Children.Add(body);
    }

    // ---- short press and long press

    private void ShowPressEditor()
    {
        extra.Children.Add(Ui.Caption(PointerActions.Hint(PointerActions.Press, ActivationMode.Hold)).WithMargin(0, 0, 0, 8));
        extra.Children.Add(Slot("Short press", () => pressShort, a => pressShort = a));
        extra.Children.Add(Slot("Long press", () => pressLong, a => pressLong = a));
        extra.Children.Add(Ui.SliderRow("Hold for", "How long the button must be held to count as a long press.", PointerActions.MinLongPress, PointerActions.MaxLongPress,
            pressSeconds, v => pressSeconds = Math.Round(v / 0.05) * 0.05, v => $"{v:0.00} s", 0.05));
    }

    /// <summary>One action inside a gesture, press or ring slot: its title, what it does now, and buttons to choose or clear it.</summary>
    private FrameworkElement Slot(string title, Func<ActionSpec?> get, Action<ActionSpec?> set, bool allowMacros = false)
    {
        var host = new StackPanel();
        void Render()
        {
            host.Children.Clear();
            var buttons = new StackPanel { Orientation = Orientation.Horizontal };
            buttons.Children.Add(Ui.ButtonFor("Choose…", () =>
            {
                var dialog = new ActionPickerWindow(title, get(), allowMacros ? macros : null, nested: true, globalSlowPercent, allowRing: false, allowMacrosWhenNested: allowMacros, isTrackball: isTrackball) { Owner = this };
                if (dialog.ShowDialog() != true) return;
                var result = dialog.Result;
                set(result == null || result.Kind == ActionKinds.None ? null : result);
                Render();
            }));
            if (get() != null) buttons.Children.Add(Ui.ButtonFor("Clear", () => { set(null); Render(); }));
            var what = get() is { } a ? Describe(a) : "Nothing";
            host.Children.Add(Ui.Row(title, what, buttons));
        }
        Render();
        return host;
    }
}
