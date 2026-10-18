namespace Perch.Devices.Core;

/// <summary>A HID channel that takes feature reports. The Windows part wraps an open HID interface; tests use a fake.</summary>
public interface IFeatureChannel
{
    string Name { get; }
    /// <summary>Send a feature report (report id first). False if Windows or the device refused it.</summary>
    bool SetFeature(byte[] report);
    /// <summary>Read a feature report (report id first in the result). Null on failure.</summary>
    byte[]? GetFeature(byte reportId);
}

/// <summary>What one send of the resolution stages to one route came to.</summary>
public sealed record CpiWriteOutcome(bool Confirmed, int Attempts, string? Failure, IReadOnlyList<int> Stages, string? Channel)
{
    public static CpiWriteOutcome Skipped(IReadOnlyList<int> stages, string reason) => new(false, 0, reason, stages, null);
}

/// <summary>
/// Sends the IST Pro's resolution stages the way Mouse Assistant does and checks the mouse's answer to every message.
/// Writes through the dongle were only about 40 percent reliable on the Mac (the cause is not known), so a failed send is
/// repeated once, and the result says honestly whether the mouse acknowledged everything.
/// </summary>
public static class IstProCpiWriter
{
    public sealed class Options
    {
        /// <summary>How many times to read for the answer to one message, and how long to wait before each read.</summary>
        public int Polls { get; init; } = 12;
        public int PollIntervalMs { get; init; } = 12;
        /// <summary>The whole sequence is tried this many times at most (the first send, plus one retry).</summary>
        public int MaxAttempts { get; init; } = 2;
        public int RetryDelayMs { get; init; } = 250;

        public static Options Direct { get; } = new() { Polls = 12, PollIntervalMs = 12 };
        /// <summary>The dongle first answers "still working" (05 80 ...), so it is given much longer than the cable.</summary>
        public static Options Bridged { get; } = new() { Polls = 50, PollIntervalMs = 12 };
    }

    /// <summary>
    /// <paramref name="channels"/> are the candidate interfaces in the order to try. The first message goes to each in turn until one
    /// accepts it (an interface without feature report 5 refuses it at once); every later message goes to that interface only.
    /// <paramref name="sleep"/> is injected so tests do not wait.
    /// </summary>
    public static CpiWriteOutcome Apply(IReadOnlyList<IFeatureChannel> channels, IReadOnlyList<int> stages, bool bridged,
                                        Action<int> sleep, Options? options = null)
    {
        options ??= bridged ? Options.Bridged : Options.Direct;
        var normal = ElecomIstPro.NormaliseStages(stages);
        var frames = ElecomIstPro.Sequence(normal, bridged);
        string? failure = null;
        var attempts = 0;
        for (var attempt = 1; attempt <= Math.Max(1, options.MaxAttempts); attempt++)
        {
            attempts = attempt;
            IFeatureChannel? chosen = null;          // chosen afresh each attempt: an interface that took a write but never answered is not trusted
            failure = TryOnce(channels, frames, bridged, sleep, options, ref chosen);
            if (failure == null) return new CpiWriteOutcome(true, attempts, null, normal, chosen?.Name);
            if (attempt < options.MaxAttempts) sleep(options.RetryDelayMs);
        }
        return new CpiWriteOutcome(false, attempts, failure, normal, null);
    }

    private static string? TryOnce(IReadOnlyList<IFeatureChannel> channels, IReadOnlyList<byte[]> frames, bool bridged, Action<int> sleep,
                                   Options options, ref IFeatureChannel? chosen)
    {
        if (channels.Count == 0) return "no channel is known to carry feature report 5";
        string? lastWhy = null;
        for (var i = 0; i < frames.Count; i++)
        {
            var frame = frames[i];
            if (chosen == null)
            {
                // The first message goes to each candidate in turn; the one that ACKNOWLEDGES it is the channel for the rest.
                foreach (var c in channels)
                {
                    var before = c.GetFeature(ElecomIstPro.ReportId);
                    if (!c.SetFeature(frame)) { lastWhy ??= "Windows refused the write on every channel it tried"; continue; }
                    if (WaitForAnswer(c, frame, before, bridged, sleep, options)) { chosen = c; break; }
                    lastWhy = $"the mouse did not answer message 1 of {frames.Count}";
                }
                if (chosen == null) return lastWhy ?? "no channel answered";
                continue;
            }
            // What the channel holds now may be an old latched answer: it must not count as the answer to this message.
            var stale = chosen.GetFeature(ElecomIstPro.ReportId);
            if (!chosen.SetFeature(frame)) return $"the write was refused (message {i + 1} of {frames.Count})";
            if (!WaitForAnswer(chosen, frame, stale, bridged, sleep, options)) return $"the mouse did not answer message {i + 1} of {frames.Count}";
        }
        return null;
    }

    /// <summary>Read until the mouse's answer to <paramref name="frame"/> shows up. An answer identical to <paramref name="stale"/> (read before the send) is not new.</summary>
    private static bool WaitForAnswer(IFeatureChannel c, byte[] frame, byte[]? stale, bool bridged, Action<int> sleep, Options options)
    {
        for (var p = 0; p < options.Polls; p++)
        {
            sleep(options.PollIntervalMs);
            var reply = c.GetFeature(ElecomIstPro.ReportId);
            if (!ElecomIstPro.Answers(reply, frame, bridged)) continue;
            if (stale != null && reply!.AsSpan().SequenceEqual(stale)) continue;
            return true;
        }
        return false;
    }
}
