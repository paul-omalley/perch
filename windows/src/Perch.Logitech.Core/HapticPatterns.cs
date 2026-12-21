namespace Perch.Logitech.Core;

public enum HapticCategory { Taps, Alerts, Effects, Breathing, Timer }

/// <summary>How a burst of vibration builds and fades.</summary>
public enum HapticEnvelope
{
    /// <summary>Full strength straight away, then dying away: a tap or a knock.</summary>
    Fall,
    /// <summary>Builds up to full strength and stops.</summary>
    Rise,
    /// <summary>Builds up and fades away again: breathing in and out.</summary>
    Swell,
    /// <summary>Steady for the whole burst: a buzz.</summary>
    Flat,
}

/// <summary>One burst of vibration, with its start and length as fractions of the whole pattern.</summary>
public sealed record HapticBurst(double Start, double Length, double Strength, HapticEnvelope Envelope);

/// <summary>
/// The vibration patterns a Logitech haptic device (Spotlight 2, MX Master 4) can play. The numbers and Logitech's own names come
/// from the capability list Logi Options+ keeps for the Spotlight 2. The titles, suggestions and the shape of each pattern are
/// ours: the shapes are a schematic drawn from the names and from how the patterns feel, not measured off the motor.
/// </summary>
public sealed record HapticPattern(int Id, string LogiName, string Title, string Suits, HapticCategory Category, IReadOnlyList<HapticBurst> Bursts)
{
    public double Intensity => Bursts.Count == 0 ? 0 : Bursts.Max(b => b.Strength);

    /// <summary>The pattern used when none has been chosen.</summary>
    public const int DefaultId = 17;

    /// <summary>The lowest and highest waveform number the device is known to play.</summary>
    public const int MinId = 0, MaxId = 27;

    private static HapticBurst B(double start, double length, double strength, HapticEnvelope e) => new(start, length, strength, e);

    public static string CategoryTitle(HapticCategory c) => c switch
    {
        HapticCategory.Taps => "Taps and clicks",
        HapticCategory.Alerts => "Alerts",
        HapticCategory.Effects => "Effects",
        HapticCategory.Breathing => "Breathing",
        _ => "Timer",
    };

    public static readonly IReadOnlyList<HapticPattern> All = new[]
    {
        new HapticPattern(0, "sharp_state_change", "Sharp click", "A crisp confirmation, like a switch flipping.", HapticCategory.Taps,
            new[] { B(0.10, 0.07, 1.0, HapticEnvelope.Fall) }),
        new HapticPattern(1, "damp_state_change", "Soft click", "A gentle confirmation that won't startle.", HapticCategory.Taps,
            new[] { B(0.10, 0.16, 0.55, HapticEnvelope.Fall) }),
        new HapticPattern(2, "sharp_collision", "Sharp bump", "Hitting a hard edge or limit.", HapticCategory.Taps,
            new[] { B(0.10, 0.07, 1.0, HapticEnvelope.Fall), B(0.28, 0.05, 0.4, HapticEnvelope.Fall) }),
        new HapticPattern(3, "damp_collision", "Soft thud", "Landing on something, a soft bump.", HapticCategory.Taps,
            new[] { B(0.10, 0.22, 0.7, HapticEnvelope.Fall) }),
        new HapticPattern(4, "subtle_collision", "Light tap", "The faintest nudge, for hovering or a small cue.", HapticCategory.Taps,
            new[] { B(0.10, 0.05, 0.35, HapticEnvelope.Fall) }),

        new HapticPattern(5, "happy_alert", "Happy alert", "Good news: three taps that climb.", HapticCategory.Alerts,
            new[] { B(0.08, 0.10, 0.40, HapticEnvelope.Flat), B(0.30, 0.10, 0.65, HapticEnvelope.Flat), B(0.52, 0.22, 0.95, HapticEnvelope.Fall) }),
        new HapticPattern(6, "angry_alert", "Angry alert", "Something is wrong: three hard, heavy pulses.", HapticCategory.Alerts,
            new[] { B(0.05, 0.22, 1.0, HapticEnvelope.Flat), B(0.38, 0.22, 1.0, HapticEnvelope.Flat), B(0.70, 0.25, 1.0, HapticEnvelope.Fall) }),
        new HapticPattern(7, "completed", "Completed", "A job is done: two taps and a longer finish.", HapticCategory.Alerts,
            new[] { B(0.08, 0.08, 0.6, HapticEnvelope.Fall), B(0.28, 0.08, 0.6, HapticEnvelope.Fall), B(0.50, 0.32, 0.9, HapticEnvelope.Fall) }),

        new HapticPattern(8, "square", "Steady buzz", "One firm, even vibration to get your attention.", HapticCategory.Effects,
            new[] { B(0.10, 0.80, 0.8, HapticEnvelope.Flat) }),
        new HapticPattern(9, "wave", "Wave", "Two soft swells rolling through.", HapticCategory.Effects,
            new[] { B(0.05, 0.45, 0.8, HapticEnvelope.Swell), B(0.50, 0.45, 0.8, HapticEnvelope.Swell) }),
        new HapticPattern(10, "firework", "Firework", "A celebration: it builds, bursts, then crackles.", HapticCategory.Effects,
            new[] { B(0.05, 0.35, 0.9, HapticEnvelope.Rise), B(0.45, 0.09, 1.0, HapticEnvelope.Fall), B(0.60, 0.04, 0.5, HapticEnvelope.Fall),
                    B(0.71, 0.04, 0.4, HapticEnvelope.Fall), B(0.82, 0.04, 0.3, HapticEnvelope.Fall) }),
        new HapticPattern(11, "mad", "Rattle", "Urgent, insistent: rapid hard bursts. Good for time's up.", HapticCategory.Effects,
            Enumerable.Range(0, 6).Select(i => B(0.04 + i * 0.16, 0.10, 1.0, HapticEnvelope.Flat)).ToArray()),
        new HapticPattern(12, "knock", "Knock knock", "Two solid knocks, like someone at the door.", HapticCategory.Effects,
            new[] { B(0.12, 0.08, 0.9, HapticEnvelope.Fall), B(0.38, 0.08, 0.9, HapticEnvelope.Fall) }),
        new HapticPattern(13, "jingle", "Jingle", "A playful run of little taps.", HapticCategory.Effects,
            new[] { 0.05, 0.20, 0.35, 0.50, 0.63, 0.80 }.Zip(new[] { 0.5, 0.7, 0.5, 0.7, 0.9, 0.6 }, (s, g) => B(s, 0.06, g, HapticEnvelope.Fall)).ToArray()),
        new HapticPattern(14, "ringing", "Ringing", "Like a phone ringing: pulses that die away.", HapticCategory.Effects,
            new[] { 0.05, 0.25, 0.45, 0.65, 0.85 }.Zip(new[] { 0.9, 0.8, 0.7, 0.5, 0.3 }, (s, g) => B(s, 0.12, g, HapticEnvelope.Fall)).ToArray()),

        new HapticPattern(15, "simple_breathing", "Simple breath", "One slow swell and release. Calm.", HapticCategory.Breathing,
            new[] { B(0.05, 0.90, 0.7, HapticEnvelope.Swell) }),
        new HapticPattern(16, "box_breathing", "Box breathing", "In, hold, out: a breathing guide you can feel.", HapticCategory.Breathing,
            new[] { B(0.02, 0.22, 0.8, HapticEnvelope.Rise), B(0.26, 0.22, 0.8, HapticEnvelope.Flat), B(0.50, 0.22, 0.8, HapticEnvelope.Fall) }),
        new HapticPattern(17, "belly_breathing", "Deep breath", "Long, slow swells. The one Logitech uses for its breathing exercise.", HapticCategory.Breathing,
            new[] { B(0.05, 0.42, 0.9, HapticEnvelope.Swell), B(0.52, 0.42, 0.9, HapticEnvelope.Swell) }),

        new HapticPattern(18, "timer", "Timer beeps", "Three even beeps. Logitech's own presentation timer alert.", HapticCategory.Timer,
            new[] { B(0.08, 0.14, 0.85, HapticEnvelope.Flat), B(0.38, 0.14, 0.85, HapticEnvelope.Flat), B(0.68, 0.14, 0.85, HapticEnvelope.Flat) }),

        new HapticPattern(27, "whisper_collision", "Whisper tap", "Barely there: a tap you notice only if you are listening for it.", HapticCategory.Taps,
            new[] { B(0.10, 0.04, 0.2, HapticEnvelope.Fall) }),
    };

    /// <summary>The pattern with that number, if it is one the device is known to have.</summary>
    public static HapticPattern? Named(int id) => All.FirstOrDefault(p => p.Id == id);

    /// <summary>A short description for lists: "Deep breath (17)".</summary>
    public static string Label(int id) => Named(id) is { } p ? $"{p.Title} ({p.Id})" : $"Pattern {id}";

    public static IEnumerable<HapticPattern> In(HapticCategory c) => All.Where(p => p.Category == c);

    public static IReadOnlyList<HapticPattern> Offered(IReadOnlyList<HidppHapticCapabilities> capabilities)
    {
        if (capabilities.Count == 0 || capabilities.Any(c => c.WaveformMask == null)) return All;
        return All.Where(p => capabilities.Any(c => c.Supports(p.Id))).ToArray();
    }

    /// <summary>How strong the pattern is at time <paramref name="t"/> (0 to 1), for drawing its schematic.</summary>
    public double AmplitudeAt(double t)
    {
        var best = 0.0;
        foreach (var burst in Bursts)
        {
            if (t < burst.Start || t > burst.Start + burst.Length) continue;
            var u = (t - burst.Start) / burst.Length;
            var shape = burst.Envelope switch
            {
                HapticEnvelope.Fall => u < 0.08 ? u / 0.08 : Math.Pow(1 - (u - 0.08) / 0.92, 1.4),
                HapticEnvelope.Rise => Math.Pow(u, 1.3),
                HapticEnvelope.Swell => Math.Sin(Math.PI * u),
                _ => Math.Min(1, Math.Min(u, 1 - u) * 12),
            };
            best = Math.Max(best, shape * burst.Strength);
        }
        return best;
    }
}
