using Perch.Core.Config;

namespace Perch.Touchpad.Core;

/// <summary>A swipe direction on the pad, as the fingers move: up is away from you.</summary>
public enum TouchpadSwipeDirection { Up = 0, Down = 1, Left = 2, Right = 3 }

/// <summary>A corner of the pad. The pad's origin is its bottom left, as on the Mac.</summary>
public enum TouchpadCorner { BottomLeft = 0, BottomRight = 1, TopLeft = 2, TopRight = 3 }

public enum TouchpadGestureGroup { Taps, Swipes, Corners }

/// <summary>
/// What the recogniser can tell apart. A gesture is a control like a mouse button: in the config it is a
/// <c>Trigger("gesture", value)</c> in the profile for the "trackpad" device, so it has the same per-app scoping and the same actions.
///
/// The numbers are part of the file format, which the Mac app writes too, so they never change or get reused:
/// 2 to 5 a tap with that many fingers; 30 to 33 a three finger swipe (up, down, left, right); 40 to 43 a four finger swipe;
/// 100 to 103 a one finger tap in a corner (bottom left, bottom right, top left, top right).
/// </summary>
public enum TouchpadGesture
{
    TwoFingerTap = 2, ThreeFingerTap = 3, FourFingerTap = 4, FiveFingerTap = 5,
    ThreeFingerSwipeUp = 30, ThreeFingerSwipeDown = 31, ThreeFingerSwipeLeft = 32, ThreeFingerSwipeRight = 33,
    FourFingerSwipeUp = 40, FourFingerSwipeDown = 41, FourFingerSwipeLeft = 42, FourFingerSwipeRight = 43,
    CornerTapBottomLeft = 100, CornerTapBottomRight = 101, CornerTapTopLeft = 102, CornerTapTopRight = 103,
}

public static class TouchpadGestures
{
    /// <summary>The device kind in the config (the Mac's string, so one profile serves both).</summary>
    public const string DeviceKind = "trackpad";
    /// <summary>The trigger kind in the config.</summary>
    public const string TriggerKind = "gesture";

    private static readonly string[] CountWords = { "", "One", "Two", "Three", "Four", "Five" };
    private static readonly string[] DirectionTitles = { "up", "down", "left", "right" };
    private static readonly string[] CornerTitles = { "bottom left", "bottom right", "top left", "top right" };

    /// <summary>Every gesture, in the order the Buttons page lists them.</summary>
    public static IReadOnlyList<TouchpadGesture> All { get; } =
        Enum.GetValues<TouchpadGesture>().OrderBy(g => (int)g).ToArray();

    public static TouchpadGesture? Tap(int fingers) => fingers is >= 2 and <= 5 ? (TouchpadGesture)fingers : null;

    public static TouchpadGesture? Swipe(int fingers, TouchpadSwipeDirection direction) =>
        fingers switch { 3 => (TouchpadGesture)(30 + (int)direction), 4 => (TouchpadGesture)(40 + (int)direction), _ => null };

    public static TouchpadGesture CornerTap(TouchpadCorner corner) => (TouchpadGesture)(100 + (int)corner);

    public static TouchpadGestureGroup Group(this TouchpadGesture g) => (int)g switch
    {
        >= 2 and <= 5 => TouchpadGestureGroup.Taps,
        >= 30 and <= 43 => TouchpadGestureGroup.Swipes,
        _ => TouchpadGestureGroup.Corners,
    };

    public static string GroupTitle(this TouchpadGestureGroup g) => g switch
    {
        TouchpadGestureGroup.Taps => "Taps",
        TouchpadGestureGroup.Swipes => "Swipes",
        _ => "Corner Taps",
    };

    /// <summary>How many fingers it takes.</summary>
    public static int FingerCount(this TouchpadGesture g) => g.Group() switch
    {
        TouchpadGestureGroup.Taps => (int)g,
        TouchpadGestureGroup.Swipes => (int)g / 10,
        _ => 1,
    };

    public static TouchpadSwipeDirection? SwipeDirection(this TouchpadGesture g) =>
        g.Group() == TouchpadGestureGroup.Swipes ? (TouchpadSwipeDirection)((int)g % 10) : null;

    public static TouchpadCorner? Corner(this TouchpadGesture g) =>
        g.Group() == TouchpadGestureGroup.Corners ? (TouchpadCorner)((int)g - 100) : null;

    public static string Title(this TouchpadGesture g)
    {
        var count = CountWords[g.FingerCount()];
        return g.Group() switch
        {
            TouchpadGestureGroup.Taps => $"{count}-finger tap",
            TouchpadGestureGroup.Swipes => $"{count}-finger swipe {DirectionTitles[(int)g.SwipeDirection()!.Value]}",
            _ => $"Tap the {CornerTitles[(int)g.Corner()!.Value]} corner",
        };
    }

    public static string Title(this TouchpadSwipeDirection d) => DirectionTitles[(int)d];
    public static string Title(this TouchpadCorner c) => CornerTitles[(int)c];

    /// <summary>The config trigger for this gesture.</summary>
    public static Trigger Trigger(this TouchpadGesture g) => new(TriggerKind, (int)g);

    /// <summary>The gesture a config trigger names, or false for any other trigger or an unknown number.</summary>
    public static bool TryFromTrigger(Trigger? t, out TouchpadGesture gesture)
    {
        gesture = default;
        if (t == null || t.Kind != TriggerKind) return false;
        if (!Enum.IsDefined(typeof(TouchpadGesture), t.Value)) return false;
        gesture = (TouchpadGesture)t.Value;
        return true;
    }

    /// <summary>What the Buttons page lists for the touchpad: every gesture as a control, in the Mac's wording.</summary>
    public static IEnumerable<ControlInfo> Controls() => All.Select(g => new ControlInfo(g.Trigger(), g.Title()));
}
