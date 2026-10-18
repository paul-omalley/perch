namespace Perch.Touchpad.Core;

/// <summary>
/// One contact on the pad in one frame. Positions run 0 to 1 across the pad with the origin at the bottom left, as on the Mac.
/// <c>Touching</c> is the tip switch: a finger just lifted is reported once with it off. <c>Size</c> is how big the contact is
/// (10 mm is 1.0); a palm is far bigger than a fingertip, and a pad that does not report size gives 0.
/// </summary>
public readonly record struct TouchpadFinger(int Id, double X, double Y, bool Touching, double Size = 0.5);

/// <summary>Everything the pad reported at one moment. <c>Time</c> is in seconds on any steady clock.</summary>
public sealed record TouchpadFrame(double Time, IReadOnlyList<TouchpadFinger> Fingers);

public readonly record struct TouchpadGestureEvent(TouchpadGesture Gesture, double Time);

/// <summary>
/// Turns frames from the pad into gestures: taps with two to five fingers, three and four finger swipes, and one finger tapped in a
/// corner. A faithful port of the Mac's <c>TrackpadGestureRecognizer</c>. It has no clock and no randomness of its own, so the same
/// frames always give the same events.
///
/// A touch sequence runs from the first finger down to the last finger up. Within it:
///   - a swipe fires once, when three or four fingers have travelled together far enough along one axis (fingers moving apart or
///     round each other, as in a pinch, do not count);
///   - a tap fires when the last finger lifts, if every finger landed together, none moved far, and it was quick;
///   - a corner tap is a tap of one finger that landed in a corner zone.
/// Whatever fires, nothing else fires for <c>Debounce</c> seconds.
/// </summary>
public sealed class TouchpadRecogniser
{
    private sealed class Track
    {
        public double StartX, StartY, X, Y, Travel;
    }

    private sealed class Run
    {
        public double Start, FirstX, FirstY;
        public int Peak;
        public bool TapPossible = true, SwipeFired;
        public HashSet<int> AnchorIds = new();
        public Dictionary<int, (double X, double Y)> Anchor = new();
    }

    private static readonly IReadOnlyList<TouchpadGestureEvent> NoEvents = Array.Empty<TouchpadGestureEvent>();

    private readonly Dictionary<int, Track> tracks = new();
    private Run? sequence;
    private double lastEmit = double.NegativeInfinity;
    private double? lastTime;

    public TouchpadSettings Settings { get; set; }

    /// <summary>The fingers on the pad now, palms left out.</summary>
    public int FingerCount { get; private set; }

    /// <summary>The biggest contact in the latest frame, palms included. For tuning the palm limit.</summary>
    public double LargestSize { get; private set; }

    public TouchpadRecogniser(TouchpadSettings? settings = null) { Settings = settings ?? new TouchpadSettings(); }

    /// <summary>Forget everything in progress (the pad was restarted, or the computer woke up).</summary>
    public void Reset()
    {
        tracks.Clear(); sequence = null; FingerCount = 0; LargestSize = 0; lastTime = null;
    }

    public IReadOnlyList<TouchpadGestureEvent> Process(TouchpadFrame frame)
    {
        var s = Settings;
        var t = frame.Time;
        // A clock that jumps back means the device was restarted: start clean rather than judge across the gap.
        if (lastTime is { } last && t < last - 0.5) Reset();
        lastTime = t;

        var largest = 0.0;
        foreach (var f in frame.Fingers) if (f.Touching && f.Size > largest) largest = f.Size;
        LargestSize = largest;

        var seen = new HashSet<int>();
        var touching = new List<TouchpadFinger>(frame.Fingers.Count);
        foreach (var f in frame.Fingers)
            if (f.Touching && f.Size <= s.PalmSize && seen.Add(f.Id)) touching.Add(f);
        var ids = seen;                       // exactly the ids of the fingers that count (Add only runs once a finger passed the other tests)
        FingerCount = touching.Count;
        List<TouchpadGestureEvent>? events = null;

        foreach (var id in tracks.Keys.Where(k => !ids.Contains(k)).ToList()) tracks.Remove(id);

        foreach (var f in touching)
        {
            if (tracks.TryGetValue(f.Id, out var track))
            {
                track.X = f.X; track.Y = f.Y;
                track.Travel = Math.Max(track.Travel, Hypot(f.X - track.StartX, f.Y - track.StartY));
                if (track.Travel > s.TapTravel && sequence != null) sequence.TapPossible = false;
            }
            else
            {
                if (sequence == null) sequence = new Run { Start = t, FirstX = f.X, FirstY = f.Y };
                else if (t - sequence.Start > s.TapGroupWindow) sequence.TapPossible = false;      // a late finger: not fingers tapping together
                tracks[f.Id] = new Track { StartX = f.X, StartY = f.Y, X = f.X, Y = f.Y };
            }
        }
        var run = sequence;
        if (run == null) return NoEvents;
        run.Peak = Math.Max(run.Peak, tracks.Count);
        if (tracks.Count > 5) run.TapPossible = false;

        if (tracks.Count > 0)
        {
            if (SwipeIfDone(touching) is { } swipe) Emit(swipe, t, ref events);
        }
        else
        {
            if (TapIfDone(t) is { } tap) Emit(tap, t, ref events);
            sequence = null;
        }
        return events ?? NoEvents;
    }

    private void Emit(TouchpadGesture gesture, double t, ref List<TouchpadGestureEvent>? events)
    {
        if (t - lastEmit < Settings.Debounce) return;
        lastEmit = t;
        (events ??= new List<TouchpadGestureEvent>()).Add(new TouchpadGestureEvent(gesture, t));
    }

    private static double Hypot(double x, double y) => Math.Sqrt(x * x + y * y);

    // ---- Swipes

    private TouchpadGesture? SwipeIfDone(List<TouchpadFinger> touching)
    {
        var s = sequence;
        if (s == null) return null;
        var ids = new HashSet<int>(touching.Select(f => f.Id));
        // Measure from where the fingers were once this many of them were down, so fingers landing a moment apart
        // do not count their approach as a swipe.
        if (!ids.SetEquals(s.AnchorIds))
        {
            s.AnchorIds = ids;
            s.Anchor = touching.ToDictionary(f => f.Id, f => (f.X, f.Y));
            return null;
        }
        if (s.SwipeFired || !(touching.Count == 3 || touching.Count == 4)) return null;

        double dx = 0, dy = 0;
        var moves = new List<(double X, double Y)>(touching.Count);
        foreach (var f in touching)
        {
            if (!s.Anchor.TryGetValue(f.Id, out var a)) return null;
            moves.Add((f.X - a.X, f.Y - a.Y));
            dx += f.X - a.X; dy += f.Y - a.Y;
        }
        dx /= touching.Count; dy /= touching.Count;
        var major = Math.Max(Math.Abs(dx), Math.Abs(dy));
        var minor = Math.Min(Math.Abs(dx), Math.Abs(dy));
        if (!(major >= Settings.SwipeDistance && major >= Settings.SwipeAxisRatio * minor)) return null;

        // Every finger has to be going the same way as the group, or it is a pinch, a spread or a twist.
        var length = Hypot(dx, dy);
        foreach (var m in moves)
        {
            var along = (m.X * dx + m.Y * dy) / length;
            if (!(along >= 0.5 * length)) return null;       // written so that NaN (no movement at all) also fails
        }

        var direction = Math.Abs(dx) > Math.Abs(dy)
            ? (dx > 0 ? TouchpadSwipeDirection.Right : TouchpadSwipeDirection.Left)
            : (dy > 0 ? TouchpadSwipeDirection.Up : TouchpadSwipeDirection.Down);
        s.SwipeFired = true;
        s.TapPossible = false;
        return TouchpadGestures.Swipe(touching.Count, direction);
    }

    // ---- Taps

    private TouchpadGesture? TapIfDone(double t)
    {
        var s = sequence;
        if (s == null || !s.TapPossible || s.SwipeFired || t - s.Start > Settings.TapTime) return null;
        if (s.Peak >= 2) return TouchpadGestures.Tap(s.Peak);
        if (s.Peak != 1) return null;
        var c = Settings.CornerSize;
        bool left = s.FirstX <= c, right = s.FirstX >= 1 - c, bottom = s.FirstY <= c, top = s.FirstY >= 1 - c;
        if (left && bottom) return TouchpadGesture.CornerTapBottomLeft;
        if (right && bottom) return TouchpadGesture.CornerTapBottomRight;
        if (left && top) return TouchpadGesture.CornerTapTopLeft;
        if (right && top) return TouchpadGesture.CornerTapTopRight;
        return null;
    }
}
