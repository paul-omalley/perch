using System.Text.Json;
using System.Text.Json.Serialization;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>A swipe direction on screen. Raw mouse counts have y growing downwards, so "up" is negative y.</summary>
[JsonConverter(typeof(CamelEnum<GestureDirection>))]
public enum GestureDirection { Up, Down, Left, Right }

public static class GestureDirections
{
    public static string Key(this GestureDirection d) => d switch { GestureDirection.Up => "up", GestureDirection.Down => "down", GestureDirection.Left => "left", _ => "right" };
    public static string Title(this GestureDirection d) => d switch { GestureDirection.Up => "Up", GestureDirection.Down => "Down", GestureDirection.Left => "Left", _ => "Right" };
    public static string Arrow(this GestureDirection d) => d switch { GestureDirection.Up => "↑", GestureDirection.Down => "↓", GestureDirection.Left => "←", _ => "→" };
}

public enum GestureStyle { Ball, Mouse }

/// <summary>
/// What a gesture button does: hold it, swipe the ball (or mouse) in one of four directions. With the trail off (or mouse style),
/// the action runs the moment the swipe is long enough. With the trail on (ball style), the swipe is previewed and runs on release.
/// </summary>
public sealed class GestureSpec
{
    public const string TapKey = "tap";

    /// <summary>Omitted in JSON when Ball; set to "mouse" for continuous mouse-style gestures.</summary>
    public string? Style { get; set; }

    [JsonIgnore]
    public GestureStyle StyleValue
    {
        get => string.Equals(Style, "mouse", StringComparison.OrdinalIgnoreCase) ? GestureStyle.Mouse : GestureStyle.Ball;
        set => Style = value == GestureStyle.Mouse ? "mouse" : null;
    }

    /// <summary>How far the ball or mouse has to travel, in raw counts, to count as a swipe.</summary>
    public double Threshold { get; set; } = 100;
    /// <summary>Hold the pointer still during the gesture.</summary>
    public bool FreezePointer { get; set; } = true;
    /// <summary>Show the trail and a floating label of what will happen, and run the action on release.</summary>
    public bool ShowFeedback { get; set; } = true;
    /// <summary>Actions by key: "tap" (released without a swipe) and "up", "down", "left", "right".</summary>
    public Dictionary<string, ActionSpec> Actions { get; set; } = new();

    /// <summary>Older files may carry a "sequences" list (multi-stroke patterns, since removed). It is kept untouched.</summary>
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public ActionSpec? ActionFor(GestureDirection d) => Actions.GetValueOrDefault(d.Key());
    [JsonIgnore] public ActionSpec? TapAction => Actions.GetValueOrDefault(TapKey);

    /// <summary>The gesture of an action, with the Mac's defaults for anything missing. A missing or unreadable one is the default gesture.</summary>
    public static GestureSpec From(ActionSpec action)
    {
        if (action.Gesture is not { ValueKind: JsonValueKind.Object } el) return new GestureSpec();
        try { return el.Deserialize<GestureSpec>(ConfigJson.Options) ?? new GestureSpec(); }
        catch (JsonException) { return new GestureSpec(); }
    }
}

/// <summary>What a finished gesture amounts to.</summary>
public readonly record struct GestureOutcome(GestureOutcome.Kind Result, GestureDirection? Direction, ActionSpec? Action)
{
    public enum Kind
    {
        /// <summary>Released without a swipe.</summary>
        Tap,
        /// <summary>One clear swipe in a direction.</summary>
        Swipe,
        /// <summary>Moved, but not decisively (a diagonal, or out and back): nothing happens.</summary>
        Cancelled,
    }

    public static GestureOutcome Tap(ActionSpec? a) => new(Kind.Tap, null, a);
    public static GestureOutcome Swipe(GestureDirection d, ActionSpec? a) => new(Kind.Swipe, d, a);
    public static readonly GestureOutcome Cancelled = new(Kind.Cancelled, null, null);

    public bool IsCancelled => Result == Kind.Cancelled;
}

/// <summary>
/// Turns the raw ball movement during a gesture into a direction. The direction is judged from the net movement so far, so
/// swiping out and rolling back ends up as no direction at all: a cancel rather than an accidental swipe.
/// </summary>
public sealed class GestureRecognizer
{
    /// <summary>How much larger the main axis has to be than the other for a direction to count.</summary>
    public const double Dominance = 1.5;
    /// <summary>A press moving less than this fraction of the threshold still counts as a tap.</summary>
    public const double TapMovement = 0.5;

    public double NetX { get; private set; }
    public double NetY { get; private set; }
    /// <summary>The furthest the ball has been from where it began. Out and back is not a tap.</summary>
    public double Peak { get; private set; }
    public double Threshold { get; set; }

    public GestureRecognizer(double threshold = 100) { Threshold = threshold; }

    public void Reset() { NetX = 0; NetY = 0; Peak = 0; }

    /// <summary>Feed raw movement. Returns true when the direction (or the lack of one) changed.</summary>
    public bool Move(double dx, double dy)
    {
        var before = Direction;
        NetX += dx; NetY += dy;
        Peak = Math.Max(Peak, Math.Sqrt(NetX * NetX + NetY * NetY));
        return Direction != before;
    }

    /// <summary>The direction of a displacement if it is long and clear enough.</summary>
    public static GestureDirection? DirectionOf(double x, double y, double threshold)
    {
        double ax = Math.Abs(x), ay = Math.Abs(y);
        double major = Math.Max(ax, ay), minor = Math.Min(ax, ay);
        if (!(major >= threshold && major >= minor * Dominance)) return null;
        if (ax >= ay) return x > 0 ? GestureDirection.Right : GestureDirection.Left;
        return y > 0 ? GestureDirection.Down : GestureDirection.Up;
    }

    /// <summary>The direction of the whole movement so far, if decisive.</summary>
    public GestureDirection? Direction => DirectionOf(NetX, NetY, Threshold);

    /// <summary>What this gesture means for the spec, now or on release.</summary>
    public GestureOutcome Outcome(GestureSpec spec)
    {
        if (Direction is { } d) return GestureOutcome.Swipe(d, spec.ActionFor(d));
        // A press that barely moved is a tap. A big roll with no clear direction (a diagonal) is not a tap, or it would fire the
        // tap action by accident.
        if (Peak < Threshold * TapMovement) return GestureOutcome.Tap(spec.TapAction);
        return GestureOutcome.Cancelled;
    }
}
