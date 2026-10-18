namespace Perch.Core.Input;

/// <summary>
/// Decides short press versus long press for one button. Time is passed in (seconds), so it is easy to test.
/// The long press fires as soon as the button has been held long enough, without waiting for the release; a
/// release before that is a short press.
/// </summary>
public sealed class PressTracker
{
    public enum Result { None, Short, Long }

    private readonly double longSeconds;
    private double downAt;
    private bool down, longFired;

    public PressTracker(double longSeconds) { this.longSeconds = longSeconds; }

    public bool IsDown => down;

    public void Down(double now) { down = true; longFired = false; downAt = now; }

    /// <summary>Call on a timer while the button is down. Returns Long once, when the hold passes the threshold.</summary>
    public Result Tick(double now)
    {
        if (!down || longFired) return Result.None;
        if (now - downAt < longSeconds) return Result.None;
        longFired = true;
        return Result.Long;
    }

    /// <summary>Call on release. Returns Short if the long press never fired.</summary>
    public Result Up(double now)
    {
        if (!down) return Result.None;
        down = false;
        var r = longFired ? Result.None : (now - downAt >= longSeconds ? Result.Long : Result.Short);
        longFired = false;
        return r;
    }
}
