namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// Teleprompter run state: mode (Manual, Pace or Voice), running/paused, and fractional spoken-word position.
/// </summary>
public struct TeleprompterRun : IEquatable<TeleprompterRun>
{
    public const double Top = 0.0;

    public TeleprompterMode Mode { get; private set; }
    public bool IsRunning { get; private set; }
    public TeleprompterMode ModeBeforeVoice { get; private set; }
    public double Position { get; private set; }

    public TeleprompterRun(TeleprompterMode mode = TeleprompterMode.Manual)
    {
        Mode = mode;
        IsRunning = false;
        ModeBeforeVoice = mode == TeleprompterMode.Voice ? TeleprompterMode.Manual : mode;
        Position = 0;
    }

    public static double End(int wordCount) => Math.Max(wordCount, 0);

    public void LoadScript(double position)
    {
        IsRunning = false;
        Position = double.IsFinite(position) ? Math.Max(0, position) : 0;
    }

    public void Play() => IsRunning = true;
    public void Pause() => IsRunning = false;
    public void TogglePlay() => IsRunning = !IsRunning;

    public void SetMode(TeleprompterMode newMode)
    {
        if (newMode == TeleprompterMode.Voice && Mode != TeleprompterMode.Voice)
            ModeBeforeVoice = Mode;
        Mode = newMode;
    }

    public void ToggleVoice() => SetMode(Mode == TeleprompterMode.Voice ? ModeBeforeVoice : TeleprompterMode.Voice);

    public void Advance(double dt, int wpm, int wordCount)
    {
        if (!IsRunning || Mode != TeleprompterMode.Pace) return;
        if (wordCount <= 0)
        {
            Position = 0;
            IsRunning = false;
            return;
        }
        var seconds = double.IsFinite(dt) && dt > 0 ? dt : 0;
        var rate = Math.Clamp(wpm, TeleprompterSettings.MinWpm, TeleprompterSettings.MaxWpm);
        var end = (double)wordCount;
        Position = Clamp(Position + seconds * rate / 60.0, end);
        if (Position >= end) IsRunning = false;
    }

    public void Nudge(double words, int wordCount)
    {
        if (!double.IsFinite(words)) { Position = Clamp(Position, Math.Max(wordCount, 0)); return; }
        Position = Clamp(Position + words, Math.Max(wordCount, 0));
    }

    public void Seek(double target, int wordCount)
    {
        if (!double.IsFinite(target)) { Position = Clamp(Position, Math.Max(wordCount, 0)); return; }
        Position = Clamp(target, Math.Max(wordCount, 0));
    }

    private static double Clamp(double x, double end) => double.IsNaN(x) ? 0 : Math.Clamp(x, 0, end);

    public static int WpmForFinishingIn(double minutes, int words)
    {
        if (double.IsNaN(minutes)) return 150;
        var raw = Math.Max(words, 0) / minutes;
        if (double.IsNaN(raw)) return TeleprompterSettings.MinWpm;
        var rounded = Math.Round(raw);
        if (rounded >= TeleprompterSettings.MaxWpm) return TeleprompterSettings.MaxWpm;
        if (rounded <= TeleprompterSettings.MinWpm) return TeleprompterSettings.MinWpm;
        return (int)rounded;
    }

    public static int Stepped(int wpm, int bySteps)
    {
        var delta = (long)Math.Clamp(bySteps, -1000, 1000) * 5L;
        var stepped = (long)wpm + delta;
        return (int)Math.Clamp(stepped, TeleprompterSettings.MinWpm, TeleprompterSettings.MaxWpm);
    }

    public readonly bool Equals(TeleprompterRun other) =>
        Mode == other.Mode && IsRunning == other.IsRunning && ModeBeforeVoice == other.ModeBeforeVoice && Position == other.Position;

    public override readonly bool Equals(object? obj) => obj is TeleprompterRun r && Equals(r);
    public override readonly int GetHashCode() => HashCode.Combine(Mode, IsRunning, ModeBeforeVoice, Position);
}
