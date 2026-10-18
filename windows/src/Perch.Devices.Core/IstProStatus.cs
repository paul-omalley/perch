namespace Perch.Devices.Core;

public enum NoteTone { Neutral, Good, Warning, Info }

/// <summary>What the Settings page knows about the resolution stages, for one honest status line.</summary>
public sealed class CpiState
{
    /// <summary>The ways to reach the mouse right now ("dongle", "cable").</summary>
    public IReadOnlyList<string> Routes { get; init; } = Array.Empty<string>();
    public bool MouseAssistantRunning { get; init; }
    public bool Writing { get; init; }
    /// <summary>The stages the person has chosen.</summary>
    public IReadOnlyList<int> Chosen { get; init; } = ElecomIstPro.DefaultStages;
    /// <summary>The last send in this run, if any (one per route).</summary>
    public IReadOnlyList<(string Route, CpiWriteOutcome Outcome)> Last { get; init; } = Array.Empty<(string, CpiWriteOutcome)>();
    public DateTime? LastAt { get; init; }
    /// <summary>A change was made that has not reached the mouse (Mouse Assistant was running, or the mouse was not there).</summary>
    public bool NotSent { get; init; }
}

public static class IstProStatus
{
    /// <summary>One line, and how worried to look. The mouse cannot be asked what it holds, so "confirmed" only ever means it acknowledged every message.</summary>
    public static (string Text, NoteTone Tone) Describe(CpiState s, Func<DateTime, string>? time = null)
    {
        time ??= t => t.ToString("HH:mm");
        if (s.Writing) return ("Sending to the mouse...", NoteTone.Info);
        if (s.MouseAssistantRunning)
            return (s.NotSent
                ? "Saved, but not sent: ELECOM Mouse Assistant is running and Perch will not write to the mouse while it is. Close it, then press Send to the mouse."
                : "ELECOM Mouse Assistant is running, so Perch will not write to the mouse. Close it before changing the stages.", NoteTone.Warning);
        if (s.Routes.Count == 0)
            return (s.NotSent
                ? "Saved, but not sent: the mouse is not reachable right now. Plug it in or wake it, then press Send to the mouse."
                : "The mouse is not reachable right now. Plug it in or wake it. Nothing is written until you change a stage.", NoteTone.Warning);

        var via = string.Join(" and ", s.Routes);
        if (s.Last.Count == 0)
            return (s.NotSent
                ? $"Saved, but not sent yet (reachable by {via}). Press Send to the mouse."
                : $"Reachable by {via}. Nothing is written until you change a stage.", s.NotSent ? NoteTone.Warning : NoteTone.Neutral);

        var good = s.Last.Where(l => l.Outcome.Confirmed).ToList();
        var bad = s.Last.Where(l => !l.Outcome.Confirmed).ToList();
        var when = s.LastAt is { } at ? $" at {time(at)}" : "";
        if (good.Count > 0)
        {
            var stages = string.Join(" / ", good[0].Outcome.Stages);
            var tries = good.Max(g => g.Outcome.Attempts);
            var text = $"Sent {stages} CPI{when}. The mouse acknowledged every message ({string.Join(" and ", good.Select(g => g.Route))}{(tries > 1 ? ", on the second try" : "")}).";
            if (bad.Count > 0) text += $" Not confirmed by the {string.Join(" and ", bad.Select(b => b.Route))}: {bad[0].Outcome.Failure}.";
            var differs = !good[0].Outcome.Stages.SequenceEqual(ElecomIstPro.NormaliseStages(s.Chosen));
            if (differs) text += " The stages shown are newer than this: press Send to the mouse.";
            return (text, bad.Count > 0 || differs ? NoteTone.Warning : NoteTone.Good);
        }
        var why = bad[0].Outcome.Failure ?? "no answer";
        return ($"Not confirmed{when}: {why}. The mouse may still have its old stages. Press Send to the mouse to try again.", NoteTone.Warning);
    }
}
