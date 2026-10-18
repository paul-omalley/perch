namespace Perch.Platform.Features;

/// <summary>
/// A plug-in point for features that need to see, change or swallow raw pointer input (scroll mode, slow pointer,
/// gestures, smooth scrolling, effects). Every method runs on the hook thread inside the Windows hook callback, so it must
/// return in well under a millisecond: decide, queue the work, return. Return true to swallow the event.
/// </summary>
public interface IPointerFilter
{
    /// <summary>Checked on every pointer move; return false when nothing needs moves, so the hook does no work for them.</summary>
    bool WantsMoves { get; }
    /// <summary>The pointer moved to (x, y) in screen pixels.</summary>
    bool OnMove(int x, int y, string? device);
    /// <summary>A wheel (delta in 120ths of a notch, vertical) or tilt (horizontal) event, before Perch's own bindings see it.</summary>
    bool OnWheel(int delta, bool horizontal, string? device);
    /// <summary>The middle (2), back (3) or forward (4) button went down or up, before Perch's own bindings see it.</summary>
    bool OnButton(int hidBit, bool down, string? device);
}
