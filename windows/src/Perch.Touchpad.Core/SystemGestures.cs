namespace Perch.Touchpad.Core;

/// <summary>
/// Windows has its own three and four finger taps and swipes (Settings, Bluetooth and devices, Touchpad), and they still happen when
/// Perch sees one too: Perch only watches, it never blocks them. This says which of Windows' own settings overlap the gestures bound in
/// Perch. The settings are read, never changed.
///
/// They live in HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\PrecisionTouchPad as DWORD values. A gesture set to
/// "Nothing" in Windows is stored as 0, and a value that is not there counts as off, so a warning is only given when Windows is clearly
/// using the same number of fingers for the same kind of gesture (a tap against a tap, a swipe against a swipe).
/// </summary>
public static class TouchpadSystemGestures
{
    public const string RegistryPath = @"Software\Microsoft\Windows\CurrentVersion\PrecisionTouchPad";
    public const string SettingsUri = "ms-settings:devices-touchpad";

    public const string TapsEnabled = "TapsEnabled",
        TwoFingerTapEnabled = "TwoFingerTapEnabled",
        ThreeFingerTapEnabled = "ThreeFingerTapEnabled", ThreeFingerSlideEnabled = "ThreeFingerSlideEnabled", ThreeFingerGestureEnabled = "ThreeFingerGestureEnabled",
        FourFingerTapEnabled = "FourFingerTapEnabled", FourFingerSlideEnabled = "FourFingerSlideEnabled", FourFingerGestureEnabled = "FourFingerGestureEnabled";

    /// <summary>The values worth reading.</summary>
    public static readonly IReadOnlyList<string> ValueNames = new[]
    {
        TapsEnabled, TwoFingerTapEnabled, ThreeFingerTapEnabled, ThreeFingerSlideEnabled, ThreeFingerGestureEnabled,
        FourFingerTapEnabled, FourFingerSlideEnabled, FourFingerGestureEnabled,
    };

    /// <summary>One line per overlap, in plain words. <paramref name="settings"/> holds each value that exists (a missing one counts as off).</summary>
    public static IReadOnlyList<string> Conflicts(IReadOnlySet<TouchpadGesture> bound, IReadOnlyDictionary<string, int> settings)
    {
        int Get(string key) => settings.TryGetValue(key, out var v) ? v : 0;
        bool On(string key) => Get(key) != 0;
        bool Swipes(int fingers) => bound.Any(g => g.Group() == TouchpadGestureGroup.Swipes && g.FingerCount() == fingers);
        // "...GestureEnabled", when it is there, is a master switch: if it is off, so are that finger count's swipes.
        bool GestureGate(string key) => !settings.ContainsKey(key) || On(key);

        var lines = new List<string>();
        if (bound.Contains(TouchpadGesture.TwoFingerTap) && On(TwoFingerTapEnabled))
            lines.Add("Windows also uses a two-finger tap as a right-click.");
        if (bound.Contains(TouchpadGesture.ThreeFingerTap) && On(ThreeFingerTapEnabled))
            lines.Add($"Windows also uses a three-finger tap ({TapAction(Get(ThreeFingerTapEnabled))}).");
        if (bound.Contains(TouchpadGesture.FourFingerTap) && On(FourFingerTapEnabled))
            lines.Add($"Windows also uses a four-finger tap ({TapAction(Get(FourFingerTapEnabled))}).");
        if (Swipes(3) && On(ThreeFingerSlideEnabled) && GestureGate(ThreeFingerGestureEnabled))
            lines.Add($"Windows also uses three-finger swipes ({SwipeAction(Get(ThreeFingerSlideEnabled))}).");
        if (Swipes(4) && On(FourFingerSlideEnabled) && GestureGate(FourFingerGestureEnabled))
            lines.Add($"Windows also uses four-finger swipes ({SwipeAction(Get(FourFingerSlideEnabled))}).");
        if (bound.Any(g => g.Group() == TouchpadGestureGroup.Corners) && On(TapsEnabled))
            lines.Add("Windows is set to click when you tap with one finger, so tapping a corner also clicks under the pointer.");
        return lines;
    }

    private static string TapAction(int value) => value switch
    {
        1 => "it opens Search",
        2 => "it opens the notification centre",
        3 => "it acts as a middle click",
        _ => "it does something in Windows",
    };

    private static string SwipeAction(int value) => value switch
    {
        1 => "they switch apps and show the desktop",
        2 => "they switch desktops and show the desktop",
        3 => "they change the audio and volume",
        _ => "they do something in Windows",
    };
}

/// <summary>What Perch's touchpad status is, and when it needs to read the pad. Pure, so every combination is tested.</summary>
public enum TouchpadStatus { NotFound, Off, Paused, Watching, Problem }

public static class TouchpadPolicy
{
    /// <summary>
    /// Whether Raw Input should be registered. Only while a Precision Touchpad exists and either a gesture is bound and Perch is running,
    /// or the Touchpad page is open to show a live test.
    /// </summary>
    public static bool ShouldListen(bool padPresent, bool anyBound, bool paused, bool pageOpen) =>
        padPresent && ((anyBound && !paused) || pageOpen);

    /// <summary>Whether a recognised gesture is sent on to run its action.</summary>
    public static bool ShouldFire(bool anyBound, bool paused) => anyBound && !paused;

    public static TouchpadStatus Status(bool padPresent, bool anyBound, bool paused, string? problem)
    {
        if (!padPresent) return TouchpadStatus.NotFound;
        if (!anyBound) return TouchpadStatus.Off;
        if (paused) return TouchpadStatus.Paused;
        return problem != null ? TouchpadStatus.Problem : TouchpadStatus.Watching;
    }

    public static string Label(TouchpadStatus s) => s switch
    {
        TouchpadStatus.NotFound => "Not found",
        TouchpadStatus.Off => "Off",
        TouchpadStatus.Paused => "Paused",
        TouchpadStatus.Watching => "Watching",
        _ => "Needs attention",
    };
}
