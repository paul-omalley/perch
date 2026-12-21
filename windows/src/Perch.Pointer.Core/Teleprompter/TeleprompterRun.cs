namespace Perch.Pointer.Core.Teleprompter;

// Teleprompter run state: two independent settings, the mode (manual, pace or voice) and whether the script is running or paused.
// Position is a fractional index into ScriptStats.SpokenWords. No clocks or system calls: the window feeds in dt. A port of TeleprompterRun.swift.
//
// In manual mode Play and Pause only change the badge and what the clicker means; nothing moves by itself. In pace and voice, Pause freezes
// the automatic movement. A manual nudge or seek always works, whatever the state.

public sealed class TeleprompterRun : IEquatable<TeleprompterRun>
{
    public TeleprompterMode Mode { get; private set; }
    public bool IsRunning { get; private set; }
    /// <summary>The mode that toggling voice off returns to (manual until another mode has been used before voice).</summary>
    public TeleprompterMode ModeBeforeVoice { get; private set; }
    /// <summary>Fractional word index into the spoken words, from 0 to the word count.</summary>
    public double Position { get; private set; }

    public TeleprompterRun(TeleprompterMode mode = TeleprompterMode.Manual)
    {
        Mode = mode;
        ModeBeforeVoice = mode == TeleprompterMode.Voice ? TeleprompterMode.Manual : mode;
    }

    public TeleprompterRun Copy() => (TeleprompterRun)MemberwiseClone();

    /// <summary>A freshly loaded script starts paused at the given position (0 for a new script). A bad number lands at the top.</summary>
    public void LoadScript(double position)
    {
        IsRunning = false;
        Position = double.IsFinite(position) ? Math.Max(0, position) : 0;
    }

    public void Play() => IsRunning = true;
    public void Pause() => IsRunning = false;
    public void TogglePlay() => IsRunning = !IsRunning;

    /// <summary>Sets the mode. Entering voice from another mode remembers that mode; asking for voice while already in it changes nothing.</summary>
    public void SetMode(TeleprompterMode newMode)
    {
        if (newMode == TeleprompterMode.Voice && Mode != TeleprompterMode.Voice) ModeBeforeVoice = Mode;
        Mode = newMode;
    }

    /// <summary>Voice off returns to the mode used before voice (manual by default); any other mode goes to voice and is remembered.</summary>
    public void ToggleVoice() => SetMode(Mode == TeleprompterMode.Voice ? ModeBeforeVoice : TeleprompterMode.Voice);

    /// <summary>
    /// One tick of the steady pace. Moves only when running in pace mode. <paramref name="dt"/> is seconds (negative or non-finite counts as 0).
    /// <paramref name="wpm"/> is clamped to 60 to 300. Stops running at the end. A script with no words sits at 0 and stops.
    /// </summary>
    public void Advance(double dt, int wpm, int wordCount)
    {
        if (!IsRunning || Mode != TeleprompterMode.Pace) return;
        if (wordCount <= 0) { Position = 0; IsRunning = false; return; }
        var seconds = double.IsFinite(dt) && dt > 0 ? dt : 0;
        var rate = (double)Math.Clamp(wpm, TeleprompterSettings.MinWpm, TeleprompterSettings.MaxWpm);
        double end = wordCount;
        Position = Clamp(Position + seconds * rate / 60, end);
        if (Position >= end) IsRunning = false;
    }

    /// <summary>Moves by a number of words (negative goes back). Works in every state. A non-finite amount does nothing.</summary>
    public void Nudge(double words, int wordCount)
    {
        var end = (double)Math.Max(wordCount, 0);
        Position = double.IsFinite(words) ? Clamp(Position + words, end) : Clamp(Position, end);
    }

    /// <summary>Jumps to a position (the aligner and the jump list use this), clamped to the script. A non-finite target does nothing.</summary>
    public void Seek(double target, int wordCount)
    {
        var end = (double)Math.Max(wordCount, 0);
        Position = double.IsFinite(target) ? Clamp(target, end) : Clamp(Position, end);
    }

    private static double Clamp(double x, double end) => double.IsNaN(x) ? 0 : Math.Min(Math.Max(x, 0), end);

    /// <summary>The WPM that finishes <paramref name="words"/> in <paramref name="minutes"/>, rounded and clamped to 60 to 300. A NaN time gives 150.</summary>
    public static int WpmForFinishingIn(double minutes, int words)
    {
        if (double.IsNaN(minutes)) return 150;
        var raw = Math.Max(words, 0) / minutes;
        if (double.IsNaN(raw)) return TeleprompterSettings.MinWpm;
        var rounded = Math.Round(raw, MidpointRounding.AwayFromZero);
        if (rounded >= TeleprompterSettings.MaxWpm) return TeleprompterSettings.MaxWpm;
        if (rounded <= TeleprompterSettings.MinWpm) return TeleprompterSettings.MinWpm;
        return (int)rounded;
    }

    /// <summary>The top of a script ("Start from the top", the Home key).</summary>
    public const double Top = 0;
    /// <summary>The end of a script of <paramref name="wordCount"/> spoken words (the End key).</summary>
    public static double End(int wordCount) => Math.Max(wordCount, 0);

    /// <summary>Steps the WPM by 5 per step (negative steps go down), clamped to 60 to 300.</summary>
    public static int Stepped(int wpm, int steps)
    {
        var delta = (long)Math.Clamp(steps, -1000, 1000) * 5;
        return (int)Math.Clamp(wpm + delta, TeleprompterSettings.MinWpm, TeleprompterSettings.MaxWpm);
    }

    public bool Equals(TeleprompterRun? o) => o != null && Mode == o.Mode && IsRunning == o.IsRunning && ModeBeforeVoice == o.ModeBeforeVoice && Position.Equals(o.Position);
    public override bool Equals(object? obj) => Equals(obj as TeleprompterRun);
    public override int GetHashCode() => HashCode.Combine(Mode, IsRunning, ModeBeforeVoice, Position);
}
