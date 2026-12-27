using System.Text.Json;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>
/// The five pointer choices of the action picker (Highlighter / magnifier, Slow pointer, Scroll mode, Gesture button, Short press and long press): how
/// each one is stored in a binding (the Mac's own shapes, so a binding made on either computer loads on the other), how a stored one reads back
/// into the picker, and the words that describe it. A port of the Mac's ButtonRow conversion. Pure, so it is tested anywhere.
/// </summary>
public static class PointerActions
{
    public const string Highlighter = "highlighter", SlowPointer = "slowPointer", ScrollMode = "scrollMode", Gesture = "gesture", Press = "press", Ring = "ring";

    /// <summary>The pointer choices, in the order the Mac lists them.</summary>
    public static readonly string[] Choices = { Highlighter, SlowPointer, ScrollMode, Gesture, Press, Ring };

    /// <summary>Slow pointer's range for its own speed, as a percentage of the normal speed (the Mac's 5 to 100).</summary>
    public const double MinSpeedPercent = 5, MaxSpeedPercent = 100;

    /// <summary>Gesture swipe distance range, in raw counts (the Mac's 30 to 400), and the long press range, in seconds (0.2 to 1.5).</summary>
    public const double MinThreshold = 30, MaxThreshold = 400, MinLongPress = 0.2, MaxLongPress = 1.5;

    public static bool IsChoice(string? id) => id != null && Array.IndexOf(Choices, id) >= 0;

    /// <summary>These three can be held or toggled. A gesture, a press and a ring are always the one thing.</summary>
    public static bool SupportsMode(string? id) => id is Highlighter or SlowPointer or ScrollMode;

    /// <summary>
    /// Whether a catalogue choice may be picked for an action that sits inside a gesture or a short and long press. Those cannot hold another gesture,
    /// press or ring, and a macro must not nest.
    /// </summary>
    public static bool AllowedInside(string id) => id is not (Gesture or Press or Ring or "macro" or "pushToTalk" or "pushToMute");

    /// <summary>Whether a catalogue choice may be picked for an Actions Ring slot (macros are allowed in ring slots).</summary>
    public static bool AllowedInRingSlot(string id) => id is not (Gesture or Press or Ring or "pushToTalk" or "pushToMute");

    /// <summary>The picker's choice for a stored action, or null if the action is not one of the pointer choices.</summary>
    public static string? ChoiceOf(ActionSpec? a) => a?.Kind switch
    {
        ActionKinds.Effects => Highlighter,
        ActionKinds.PointerSpeed => SlowPointer,
        ActionKinds.ScrollMode => ScrollMode,
        ActionKinds.Gesture => Gesture,
        ActionKinds.Press => Press,
        ActionKinds.Ring => Ring,
        _ => null,
    };

    /// <summary>The stored kind for a choice.</summary>
    public static string KindOf(string id) => id switch
    {
        Highlighter => ActionKinds.Effects,
        SlowPointer => ActionKinds.PointerSpeed,
        ScrollMode => ActionKinds.ScrollMode,
        Gesture => ActionKinds.Gesture,
        Press => ActionKinds.Press,
        Ring => ActionKinds.Ring,
        _ => throw new ArgumentException("Not a pointer choice: " + id),
    };

    // ---- mode choices

    /// <summary>A highlighter, slow pointer or scroll mode action. <paramref name="speedPercent"/> is Slow pointer's own speed, or null for the shared one.</summary>
    public static ActionSpec ForMode(string id, ActivationMode mode, double? speedPercent = null)
    {
        if (!SupportsMode(id)) throw new ArgumentException("Not a mode choice: " + id);
        var spec = new ActionSpec(KindOf(id)) { Mode = mode == ActivationMode.Toggle ? "toggle" : "hold" };
        if (id == SlowPointer && speedPercent is { } p) spec.SpeedFactor = Math.Round(Math.Clamp(p, MinSpeedPercent, MaxSpeedPercent)) / 100;
        return spec;
    }

    /// <summary>Hold or toggle for a stored action (hold when it does not say, as the Mac reads it).</summary>
    public static ActivationMode ModeOf(ActionSpec a) => ActivationModes.Of(a.Mode);

    /// <summary>Slow pointer's own speed as a percentage, or null when it follows the shared one.</summary>
    public static double? SpeedPercentOf(ActionSpec a) => a.Kind == ActionKinds.PointerSpeed && a.SpeedFactor is { } f ? Math.Round(f * 100) : null;

    // ---- gesture

    /// <summary>A gesture action. Directions with no action are not stored (the Mac leaves them out too). Style is omitted when Ball.</summary>
    public static ActionSpec ForGesture(GestureSpec gesture)
    {
        var copy = new GestureSpec
        {
            Style = gesture.StyleValue == GestureStyle.Mouse ? "mouse" : null,
            Threshold = Math.Clamp(gesture.Threshold, MinThreshold, MaxThreshold),
            FreezePointer = gesture.FreezePointer,
            ShowFeedback = gesture.ShowFeedback,
            Extra = gesture.Extra,
        };
        foreach (var (key, action) in gesture.Actions)
            if (IsKeptInside(action)) copy.Actions[key] = action;
        return new ActionSpec(ActionKinds.Gesture) { Gesture = JsonSerializer.SerializeToElement(copy, ConfigJson.Options) };
    }

    /// <summary>The gesture of a stored action, with the Mac's defaults for anything missing.</summary>
    public static GestureSpec GestureOf(ActionSpec a) => GestureSpec.From(a);

    // ---- actions ring

    /// <summary>An Actions Ring action keeping up to 8 slots (empty "none" slots stay in place).</summary>
    public static ActionSpec ForRing(ActionsRingSpec ring) => new(ActionKinds.Ring) { Ring = ring.ToJsonElement() };

    /// <summary>The Actions Ring spec of a stored action (defaults to Options+ layout if missing).</summary>
    public static ActionsRingSpec RingOf(ActionSpec a) => ActionsRingSpec.From(a);

    // ---- short press and long press

    /// <summary>A short press and long press action.</summary>
    public static ActionSpec ForPress(ActionSpec? shortAction, ActionSpec? longAction, double longPressSeconds)
    {
        var press = new PressSpec { LongPressSeconds = Math.Clamp(longPressSeconds, MinLongPress, MaxLongPress) };
        if (shortAction != null && IsKeptInside(shortAction)) press.Actions[PressSpec.ShortKey] = shortAction;
        if (longAction != null && IsKeptInside(longAction)) press.Actions[PressSpec.LongKey] = longAction;
        return new ActionSpec(ActionKinds.Press) { Press = press };
    }

    /// <summary>The short and long press of a stored action (the default hold time when it has none).</summary>
    public static PressSpec PressOf(ActionSpec a) => a.Press ?? new PressSpec();

    /// <summary>An action inside a gesture or press that does nothing is left out, as on the Mac ("Nothing" stores nothing).</summary>
    private static bool IsKeptInside(ActionSpec a) => a.Kind != ActionKinds.None && a.Kind != ActionKinds.Passthrough;

    // ---- words

    /// <summary>How many of a gesture's, press's or ring's actions are set.</summary>
    public static int ActionCount(ActionSpec a) => a.Kind switch
    {
        ActionKinds.Gesture => GestureSpec.From(a).Actions.Values.Count(IsKeptInside),
        ActionKinds.Press => (a.Press?.Actions.Values ?? Enumerable.Empty<ActionSpec>()).Count(IsKeptInside),
        ActionKinds.Ring => ActionsRingSpec.From(a).Slots.Count(IsKeptInside),
        _ => 0,
    };

    /// <summary>The short line for the Buttons list: "Highlighter / magnifier · Hold", "Gesture · 3 actions".</summary>
    public static string Summary(ActionSpec a)
    {
        var id = ChoiceOf(a);
        if (id == null) return "";
        switch (id)
        {
            case Gesture:
            {
                var n = ActionCount(a);
                return n == 0 ? "Gesture (nothing set yet)" : $"Gesture · {n} action{(n == 1 ? "" : "s")}";
            }
            case Press:
            {
                var n = ActionCount(a);
                return n == 0 ? "Short / long press (nothing set yet)" : $"Short / long press · {n} action{(n == 1 ? "" : "s")}";
            }
            case Ring:
                return ActionsRingSpec.From(a).Summary;
            default:
            {
                var mode = ModeOf(a) == ActivationMode.Hold ? "Hold" : "Toggle";
                var title = id switch { Highlighter => "Highlighter / magnifier", SlowPointer => "Slow pointer", _ => "Scroll mode" };
                var speed = id == SlowPointer && SpeedPercentOf(a) is { } p ? $" · {p:0}%" : "";
                return $"{title} · {mode}{speed}";
            }
        }
    }

    /// <summary>The sentence the Buttons page shows under the action, as the Mac words it.</summary>
    public static string Hint(string id, ActivationMode mode) => id switch
    {
        Highlighter => mode == ActivationMode.Hold
            ? "Hold the button and move the ball. It starts after the activation gate (Effects page). A quick double press switches effect."
            : "Click to turn on or off. Double click switches between spotlight and magnifier. The effect follows the pointer.",
        SlowPointer => mode == ActivationMode.Hold ? "Slow while the button is held." : "Press to slow the pointer, press again to restore.",
        ScrollMode => mode == ActivationMode.Hold ? "The ball scrolls while the button is held." : "Click to turn the ball into a scroll wheel, click again to go back.",
        Gesture => "Hold the button and move the ball or mouse up, down, left or right. A quick press without moving runs the tap action.",
        Press => "A quick press does one thing. Holding the button for the time below does another, as soon as that time is up.",
        Ring => "Hold the button to open a radial ring of up to 8 actions around the pointer. Move toward a slice and let go to run it.",
        _ => "",
    };

    /// <summary>The gesture swipe directions in the order the Mac lists them, with the "tap" key first.</summary>
    public static readonly string[] GestureKeys = { GestureSpec.TapKey, "up", "down", "left", "right" };

    public static string GestureKeyTitle(string key) => key switch
    {
        GestureSpec.TapKey => "Press without swiping",
        "up" => "Swipe ↑ Up", "down" => "Swipe ↓ Down", "left" => "Swipe ← Left", "right" => "Swipe → Right",
        _ => key,
    };

    /// <summary>The words under the gesture's two toggles, as the Mac has them.</summary>
    public static string GestureFeedbackNote(bool showFeedback) => showFeedback
        ? "The swipe is previewed and runs when you let go. Rolling out and straight back cancels it."
        : "The action runs the moment the swipe is long enough, without waiting for you to let go.";
}
