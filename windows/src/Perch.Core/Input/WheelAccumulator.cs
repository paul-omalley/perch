namespace Perch.Core.Input;

/// <summary>Turns the small steps of a high-resolution wheel into whole notches (120 units each).</summary>
public static class WheelAccumulator
{
    /// <summary>
    /// Adds <paramref name="delta"/> to the running remainder and returns the whole notches it now holds (signed),
    /// keeping what is left over. A change of direction starts the count again, so a flick back never fires early.
    /// </summary>
    public static int TakeNotches(ref int remainder, int delta)
    {
        if (remainder != 0 && Math.Sign(remainder) != Math.Sign(delta)) remainder = 0;
        remainder += delta;
        var notches = remainder / 120;
        remainder -= notches * 120;
        return notches;
    }
}
