using System.Globalization;

namespace Perch.Pointer.Core;

public enum BreakPhase { Idle, Running, Expired }

/// <summary>What a call to <see cref="BreakTimer.Tick"/> found: nothing new, or that the countdown has just reached zero (play the sound once).</summary>
public enum BreakTick { Nothing, JustExpired }

/// <summary>
/// The break timer as a state machine, with no clock of its own: every call is given the time now in seconds from any steady clock, so it is tested
/// without waiting. Idle, then Running down to zero, then Expired ("Break over", counting up how long it has run over) until it is ended. Pure.
/// </summary>
public sealed class BreakTimer
{
    public const int MaxMinutes = ZoomToolsSettings.MaxBreakMinutes;
    private double endsAt;               // when the countdown reaches zero
    private bool soundDue;

    public BreakPhase Phase { get; private set; } = BreakPhase.Idle;
    public bool IsActive => Phase != BreakPhase.Idle;

    /// <summary>The minutes the break was started with, and any minutes added or removed since: what the digits showed to begin with plus the changes.</summary>
    public double TotalSeconds { get; private set; }

    /// <summary>Begin a countdown of this many minutes (held to 1 to 180).</summary>
    public void Start(int minutes, double now)
    {
        var m = Math.Clamp(minutes, ZoomToolsSettings.MinBreakMinutes, MaxMinutes);
        endsAt = now + m * 60.0;
        TotalSeconds = m * 60.0;
        Phase = BreakPhase.Running;
        soundDue = false;
    }

    /// <summary>
    /// Starting a break while one is on ends it, as the contract says. Returns true when a break was started, false when it ended one.
    /// </summary>
    public bool StartOrEnd(int minutes, double now)
    {
        if (IsActive) { End(); return false; }
        Start(minutes, now);
        return true;
    }

    public void End() { Phase = BreakPhase.Idle; endsAt = 0; soundDue = false; }

    /// <summary>Seconds left (0 once it has run out; 0 when idle).</summary>
    public double Remaining(double now) => Phase == BreakPhase.Running ? Math.Max(0, endsAt - now) : 0;

    /// <summary>Seconds since it reached zero (0 before that, and when idle).</summary>
    public double Elapsed(double now) => Phase == BreakPhase.Expired ? Math.Max(0, now - endsAt) : 0;

    /// <summary>Move the clock on: the countdown that reaches zero becomes Expired, and says so once.</summary>
    public BreakTick Tick(double now)
    {
        if (Phase == BreakPhase.Running && now >= endsAt)
        {
            Phase = BreakPhase.Expired;
            soundDue = true;
            return BreakTick.JustExpired;
        }
        return BreakTick.Nothing;
    }

    /// <summary>
    /// Add (positive) or remove (negative) minutes. Taking minutes off never runs a break out by accident: it stops at one minute left, or leaves the time
    /// alone when less than that is left. Adding is held to 180 minutes left. After "Break over", adding a minute starts a fresh countdown of that long;
    /// taking one off does nothing.
    /// </summary>
    public void Adjust(int minutes, double now)
    {
        if (Phase == BreakPhase.Idle || minutes == 0) return;
        if (Phase == BreakPhase.Expired)
        {
            if (minutes > 0) { endsAt = now + minutes * 60.0; TotalSeconds = minutes * 60.0; Phase = BreakPhase.Running; soundDue = false; }
            return;
        }
        var left = Remaining(now);
        var wanted = left + minutes * 60.0;
        var next = minutes > 0 ? Math.Min(wanted, MaxMinutes * 60.0) : Math.Max(wanted, Math.Min(left, 60.0));
        if (next < left && minutes > 0) next = left;       // already at the limit
        endsAt = now + next;
        TotalSeconds += next - left;
    }

    /// <summary>Whether the end-of-break sound is waiting to be played (and clears it).</summary>
    public bool TakeSound() { var due = soundDue; soundDue = false; return due; }

    // ---- what the screen says

    /// <summary>"9:58", or "1:05:00" from an hour up. Counts up to the next whole second, so "10:00" shows for the first second of a ten minute break.</summary>
    public static string Clock(double seconds)
    {
        var total = (long)Math.Ceiling(Math.Max(0, seconds) - 1e-9);
        var h = total / 3600; var m = total % 3600 / 60; var s = total % 60;
        return h > 0 ? string.Create(CultureInfo.InvariantCulture, $"{h}:{m:00}:{s:00}") : string.Create(CultureInfo.InvariantCulture, $"{m}:{s:00}");
    }

    /// <summary>The same for a count up (rounded down: "+0:00" for the first second over).</summary>
    public static string ClockUp(double seconds)
    {
        var total = (long)Math.Floor(Math.Max(0, seconds) + 1e-9);
        var h = total / 3600; var m = total % 3600 / 60; var s = total % 60;
        return h > 0 ? string.Create(CultureInfo.InvariantCulture, $"{h}:{m:00}:{s:00}") : string.Create(CultureInfo.InvariantCulture, $"{m}:{s:00}");
    }

    /// <summary>The big text for now: the countdown while it runs, "Break over" after.</summary>
    public string Headline(double now) => Phase == BreakPhase.Expired ? "Break over" : Clock(Remaining(now));

    /// <summary>The line under the headline: how long since zero (when the setting is on), else nothing.</summary>
    public string? Subline(double now, bool showElapsed) => Phase == BreakPhase.Expired && showElapsed ? "+" + ClockUp(Elapsed(now)) : null;

    /// <summary>Black or white text, whichever reads better on a colour (the break's background).</summary>
    public static bool UseLightText(RGBA background)
    {
        double Lin(double c) => c <= 0.03928 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4);
        var l = 0.2126 * Lin(Math.Clamp(background.R, 0, 1)) + 0.7152 * Lin(Math.Clamp(background.G, 0, 1)) + 0.0722 * Lin(Math.Clamp(background.B, 0, 1));
        return l < 0.4;
    }

    /// <summary>The key that adds a minute (Up, plus, numpad plus) is +1, the one that takes a minute off (Down, minus, numpad minus) is -1, any other 0. Names are WPF's.</summary>
    public static int MinutesForKey(string key) => key switch
    {
        "Up" or "Add" or "OemPlus" => 1,
        "Down" or "Subtract" or "OemMinus" => -1,
        _ => 0,
    };
}
