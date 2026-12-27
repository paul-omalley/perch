namespace Perch.Pointer.Core.Audio;

public enum MicHoldKind { Talk, Mute }

/// <summary>
/// Push-to-talk and push-to-mute as rules only: each call says whether the microphone should now be muted (true), live (false)
/// or left alone (null). A held push-to-mute wins over talk. Anything uncertain ends muted.
/// </summary>
public sealed class MicHold
{
    public const double MaxHoldSeconds = 300;

    private readonly Dictionary<string, (MicHoldKind Kind, double Since)> holds = new(StringComparer.Ordinal);
    private bool mutedBefore;

    /// <summary>Push-to-talk has been used, so the microphone rests muted.</summary>
    public bool TalkUsed { get; private set; }
    public bool Holding => holds.Count > 0;

    public bool? Down(MicHoldKind kind, string holder, bool currentlyMuted, double now)
    {
        if (holds.Count == 0) mutedBefore = currentlyMuted;
        holds[holder] = (kind, now);
        if (kind == MicHoldKind.Talk) TalkUsed = true;
        return Wanted();
    }

    /// <summary>The default microphone changed between holds: talk use belonged to the old one.</summary>
    public void Forget() { if (!Holding) TalkUsed = false; }

    public bool? Up(string holder) => holds.Remove(holder) ? Wanted() : null;

    /// <summary>A release may never come (lock, sleep, pause, quit, a lost device): mute if anything is held or talk has been used.</summary>
    public bool? Abort()
    {
        var mute = holds.Count > 0 || TalkUsed;
        holds.Clear();
        return mute ? true : null;
    }

    public bool? Tick(double now) => holds.Values.Any(h => now - h.Since > MaxHoldSeconds) ? Abort() : null;

    private bool Wanted()
    {
        if (holds.Values.Any(h => h.Kind == MicHoldKind.Mute)) return true;
        if (holds.Count > 0) return false;
        return TalkUsed || mutedBefore;
    }
}
