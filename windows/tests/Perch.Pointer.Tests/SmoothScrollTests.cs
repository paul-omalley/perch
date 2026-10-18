using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class SmoothScrollTests
{
    private static SmoothScrollSettings Settings(double smoothness = 0.4, double distance = 1, double acceleration = 0) =>
        new(enabled: true, smoothness: smoothness, distance: distance, acceleration: acceleration);

    /// <summary>Run a scroller to rest at a fixed frame length, returning every step it sent and how many frames it took.</summary>
    private static (List<SmoothScroller.Step> Steps, int Frames) Run(SmoothScroller scroller, SmoothScrollSettings s, double frame = 1.0 / 240, int limit = 20000)
    {
        var steps = new List<SmoothScroller.Step>();
        var frames = 0;
        while (scroller.IsActive && frames < limit)
        {
            if (scroller.Tick(frame, s) is { } step) steps.Add(step);
            frames++;
        }
        return (steps, frames);
    }

    private static double SumY(IEnumerable<SmoothScroller.Step> steps) => steps.Sum(s => s.Dy);
    private static double SumX(IEnumerable<SmoothScroller.Step> steps) => steps.Sum(s => s.Dx);

    [Fact]
    public void OneNotchTravelsExactlyAWindowsNotchThenStops()
    {
        var s = new SmoothScroller(); var cfg = Settings();
        s.AddWheel(1, 0, 0, cfg);
        var (steps, frames) = Run(s, cfg);
        Assert.Equal(SmoothScrollSettings.PixelsPerClick, SumY(steps), 6);
        Assert.All(steps, st => Assert.Equal(0, st.Dx));
        Assert.True(!s.IsActive && frames < 20000);
    }

    [Fact]
    public void ANotchStartsQuicklyAndEasesOutToALongSoftTail()
    {
        var s = new SmoothScroller(); var cfg = Settings(smoothness: 0.6, distance: 2);
        s.AddWheel(1, 0, 0, cfg);
        var moves = Run(s, cfg).Steps.Select(st => st.Dy).ToList();
        Assert.True(moves.Count > 100);                           // spread over many frames, not one jump
        Assert.True(moves[0] > moves[moves.Count / 4]);           // starts quickest...
        Assert.True(moves[moves.Count / 4] > moves[moves.Count / 2]);
        Assert.All(moves, m => Assert.True(m >= 0));              // never backwards
        // most of it arrives early, but a real tail is left: under 85 percent in the first quarter of the time, over 40 in the first tenth.
        var total = moves.Sum();
        Assert.True(moves.Take(moves.Count / 10).Sum() > total * 0.30);
        Assert.True(moves.Take(moves.Count / 4).Sum() < total * 0.95);
    }

    [Fact]
    public void AFloatierGlideTakesLongerButGoesTheSameDistance()
    {
        (double, int) Total(double smoothness)
        {
            var s = new SmoothScroller(); var cfg = Settings(smoothness: smoothness);
            s.AddWheel(1, 0, 0, cfg);
            var r = Run(s, cfg);
            return (SumY(r.Steps), r.Frames);
        }
        var snappy = Total(0); var floaty = Total(1);
        Assert.True(floaty.Item2 > snappy.Item2 * 3);
        Assert.Equal(snappy.Item1, floaty.Item1, 6);
        Assert.True(new SmoothScrollSettings { Smoothness = 0 }.GlideSeconds < new SmoothScrollSettings { Smoothness = 1 }.GlideSeconds);
    }

    [Fact]
    public void TheResultDoesNotDependOnTheFrameRate()
    {
        double Total(double frame)
        {
            var s = new SmoothScroller(); var cfg = Settings(distance: 2);
            s.AddWheel(-3, 0, 0, cfg);
            return SumY(Run(s, cfg, frame).Steps);
        }
        Assert.Equal(Total(1.0 / 60), Total(1.0 / 240), 6);
        Assert.Equal(-3 * 2 * SmoothScrollSettings.PixelsPerClick, Total(1.0 / 120), 6);
    }

    [Fact]
    public void DistanceScalesTheNotch()
    {
        var s = new SmoothScroller(); var cfg = Settings(distance: 2.5);
        s.AddWheel(1, 0, 0, cfg);
        Assert.Equal(2.5 * SmoothScrollSettings.PixelsPerClick, SumY(Run(s, cfg).Steps), 6);
    }

    [Fact]
    public void SlowNotchesAddUpAndKeepTheirDirection()
    {
        var s = new SmoothScroller(); var cfg = Settings();
        for (var i = 0; i < 4; i++) s.AddWheel(-1, 0, i * 1.0, cfg);      // a second apart: no boost
        Assert.Equal(-4 * SmoothScrollSettings.PixelsPerClick, SumY(Run(s, cfg).Steps), 6);
    }

    [Fact]
    public void TurningRoundBrakesAtOnce()
    {
        var s = new SmoothScroller(); var cfg = Settings(smoothness: 1);
        s.AddWheel(5, 0, 0, cfg);
        for (var i = 0; i < 10; i++) s.Tick(1.0 / 240, cfg);
        s.AddWheel(-1, 0, 0.05, cfg);                              // the other way
        var rest = Run(s, cfg).Steps;
        Assert.Equal(-SmoothScrollSettings.PixelsPerClick, SumY(rest), 6);   // what was left going up is gone: it only goes down now
        Assert.All(rest, st => Assert.True(st.Dy <= 0));
    }

    [Fact]
    public void QuickNotchesGoFurtherWhenAccelerationIsOn()
    {
        double Total(double acceleration, double gap)
        {
            var s = new SmoothScroller(); var cfg = Settings(acceleration: acceleration);
            for (var i = 0; i < 10; i++) s.AddWheel(1, 0, i * gap, cfg);
            return SumY(Run(s, cfg).Steps);
        }
        var plain = 10 * SmoothScrollSettings.PixelsPerClick;
        Assert.Equal(plain, Total(0, 0.03), 6);                    // acceleration off: just the sum
        Assert.True(Total(1, 0.03) > plain * 2);                   // ten fast notches go much further
        Assert.True(Total(0.5, 0.03) > plain * 1.5);
        Assert.True(Total(0.5, 0.03) < Total(1, 0.03));            // and the slider does something
        Assert.Equal(plain, Total(1, 0.5), 6);                     // slow, deliberate notches never accelerate
    }

    [Fact]
    public void AHighResolutionWheelGlidesLikeAWholeNotch()
    {
        // A mouse in high resolution mode sends many small steps for each notch, in bursts. Their travel adds up to the same glide.
        var whole = new SmoothScroller(); var cfg = Settings(acceleration: 0.5);
        whole.AddWheel(1, 0, 0, cfg);
        var wholeTotal = SumY(Run(whole, cfg).Steps);

        var fine = new SmoothScroller();
        for (var i = 0; i < 8; i++) fine.AddWheel(1.0 / 8, 0, i * 0.004, cfg);   // eight steps of 15 units in 28 ms
        Assert.Equal(wholeTotal, SumY(Run(fine, cfg).Steps), 6);
    }

    [Fact]
    public void AContinuousHighResolutionSpinAccelerates()
    {
        // Three notches' worth every tenth of a second, as tiny steps, is a fast spin; it travels further than the plain sum.
        var s = new SmoothScroller(); var cfg = Settings(acceleration: 1);
        var t = 0.0;
        for (var i = 0; i < 100; i++) { s.AddWheel(0.3, 0, t, cfg); t += 0.01; }       // 30 notches a second for a second
        Assert.True(SumY(Run(s, cfg).Steps) > 30 * SmoothScrollSettings.PixelsPerClick * 1.5);
    }

    [Fact]
    public void EachDirectionGlidesOnItsOwn()
    {
        var s = new SmoothScroller(); var cfg = Settings();
        s.AddWheel(2, -1, 0, cfg);
        var steps = Run(s, cfg).Steps;
        Assert.Equal(2 * SmoothScrollSettings.PixelsPerClick, SumY(steps), 6);
        Assert.Equal(-SmoothScrollSettings.PixelsPerClick, SumX(steps), 6);
    }

    [Fact]
    public void ABurstCannotQueueAnUnstoppableRun()
    {
        var s = new SmoothScroller(); var cfg = Settings(distance: 3, acceleration: 1);
        for (var i = 0; i < 500; i++) s.AddWheel(1, 0, i * 0.01, cfg);
        Assert.True(SumY(Run(s, cfg).Steps) <= SmoothScroller.QueueLimit + 0.001);
    }

    [Fact]
    public void CancelStopsEverything()
    {
        var s = new SmoothScroller(); var cfg = Settings();
        s.AddWheel(3, 0, 0, cfg);
        s.Tick(0.01, cfg);
        s.Cancel();
        Assert.True(!s.IsActive && s.Tick(0.01, cfg) == null);
    }

    [Fact]
    public void NothingHappensWithoutWheelTravelAndSettingsSurviveStorage()
    {
        var s = new SmoothScroller();
        Assert.True(s.Tick(0.01, Settings()) == null && !s.IsActive);
        var saved = new SmoothScrollSettings(true, 0.7, 1.5, 0.2, true) { Quantum = 24 };
        var again = ConfigJson.Deserialize<SmoothScrollSettings>(ConfigJson.Serialize(saved))!;
        Assert.Equal(saved, again);
    }

    [Fact]
    public void TheMacsJsonShapeIsReadAndTheNewFieldIsOptional()
    {
        var s = ConfigJson.Deserialize<SmoothScrollSettings>("""{"acceleration":0.3,"distance":1,"enabled":true,"smoothness":0.4,"usePhases":false}""")!;
        Assert.True(s.Enabled);
        Assert.Equal(0.4, s.Smoothness);
        Assert.Equal(SmoothScrollSettings.DefaultQuantum, s.Quantum);
        var json = JsonDocument.Parse(ConfigJson.Serialize(s)).RootElement;
        Assert.True(json.TryGetProperty("usePhases", out _) && json.TryGetProperty("enabled", out _));
        Assert.False(json.TryGetProperty("glideSeconds", out _));
    }
}

public class WheelEmitterTests
{
    [Fact]
    public void StepsAreMultiplesOfTheQuantumAndTheTotalIsExact()
    {
        var e = new WheelEmitter();
        var sent = 0;
        for (var i = 0; i < 1000; i++)
        {
            e.Add(0, 0.37);
            var (_, y) = e.Take(12, flush: false);
            Assert.Equal(0, y % 12);
            sent += y;
        }
        sent += e.Take(12, flush: true).Y;
        Assert.Equal(370, sent);          // 1000 x 0.37 units, nothing lost to the carry
    }

    [Fact]
    public void ASlowTailDoesNotStall()
    {
        var e = new WheelEmitter();
        var sent = 0;
        for (var i = 0; i < 400; i++) { e.Add(0, 0.1); sent += e.Take(4, false).Y; }
        Assert.Equal(40, sent);           // 400 x 0.1: sent in steps of 4 as it builds up
    }

    [Fact]
    public void WholeNotchesOnlyIsHonoured()
    {
        var e = new WheelEmitter();
        e.Add(0, 100);
        Assert.Equal(0, e.Take(120, false).Y);
        e.Add(0, 50);
        Assert.Equal(120, e.Take(120, false).Y);
        Assert.Equal(30, e.Take(120, true).Y);       // the glide ended: the rest is sent
    }

    [Fact]
    public void ADirectionChangeDropsTheLeftoverOfTheOldDirection()
    {
        var e = new WheelEmitter();
        e.Add(0, 10);
        e.Take(12, false);
        e.Add(0, -30);
        Assert.Equal(-24, e.Take(12, false).Y);
    }

    [Fact]
    public void BothAxesAreIndependent()
    {
        var e = new WheelEmitter();
        e.Add(30, -50);
        var (x, y) = e.Take(12, false);
        Assert.Equal(24, x);
        Assert.Equal(-48, y);
    }
}

public class SmoothPresetTests
{
    [Fact]
    public void PresetsGetStrongerAndKeepTheOrder()
    {
        Assert.True(SmoothPresets.Smooth.Smoothness > SmoothPresets.Subtle.Smoothness && SmoothPresets.Silky.Smoothness > SmoothPresets.Smooth.Smoothness);
        Assert.True(SmoothPresets.Smooth.Distance > SmoothPresets.Subtle.Distance && SmoothPresets.Silky.Distance > SmoothPresets.Smooth.Distance);
        Assert.True(SmoothPresets.Silky.Acceleration > SmoothPresets.Smooth.Acceleration && SmoothPresets.Smooth.Acceleration > SmoothPresets.Subtle.Acceleration);
    }

    [Fact]
    public void SubtleIsTheMacsDefault()
    {
        var mac = new SmoothScrollSettings();
        Assert.Equal(mac.Smoothness, SmoothPresets.Subtle.Smoothness);
        Assert.Equal(mac.Distance, SmoothPresets.Subtle.Distance);
        Assert.Equal(mac.Acceleration, SmoothPresets.Subtle.Acceleration);
    }

    [Fact]
    public void ApplyingAPresetSetsTheSlidersAndKeepsTheRest()
    {
        var s = new SmoothScrollSettings { Quantum = 60, UsePhases = true };
        SmoothPresets.Apply(s, SmoothPresets.Silky);
        Assert.True(s.Enabled);
        Assert.Equal(SmoothPresets.Silky.Smoothness, s.Smoothness);
        Assert.Equal(60, s.Quantum);
        Assert.True(s.UsePhases);
        Assert.Equal(SmoothPresets.Silky, SmoothPresets.Match(s));
    }

    [Fact]
    public void OffSwitchesOffButKeepsTheSliders()
    {
        var s = new SmoothScrollSettings(true, 0.8, 2, 0.7);
        SmoothPresets.Apply(s, SmoothPresets.Off);
        Assert.False(s.Enabled);
        Assert.Equal(0.8, s.Smoothness);
        Assert.Equal(SmoothPresets.Off, SmoothPresets.Match(s));
    }

    [Fact]
    public void ACustomMixMatchesNoPreset()
    {
        Assert.Null(SmoothPresets.Match(new SmoothScrollSettings(true, 0.33, 1.2, 0.5)));
    }
}

public class WheelTraceTests
{
    private static WheelTraceEntry E(int delta, WheelNote note = WheelNote.Smoothed, string? device = "proX2Superstrike") =>
        new(new DateTime(2026, 1, 1, 12, 3, 41, 250), device, delta, false, note == WheelNote.Smoothed, note);

    [Fact]
    public void KeepsTheLastTwelveNewestFirst()
    {
        var t = new WheelTrace();
        for (var i = 1; i <= 20; i++) t.Add(E(i));
        var latest = t.Latest();
        Assert.Equal(12, latest.Count);
        Assert.Equal(20, latest[0].Delta);
        Assert.Equal(9, latest[^1].Delta);
    }

    [Fact]
    public void RecordsNothingForLoggingUnlessAskedTo()
    {
        var t = new WheelTrace();
        Assert.False(t.Enabled);
        t.Add(E(1));
        Assert.Empty(t.TakePendingLog());
        t.SetLogging(true);
        Assert.True(t.Enabled);
        t.Add(E(2));
        Assert.Single(t.TakePendingLog());
        Assert.Empty(t.TakePendingLog());
        t.SetLogging(false);
        t.Add(E(3));
        Assert.Empty(t.TakePendingLog());
    }

    [Fact]
    public void ThePageAloneEnablesTheTraceWithoutLogging()
    {
        var t = new WheelTrace();
        t.SetPageOpen(true);
        Assert.True(t.Enabled);
        Assert.False(t.Logging);
        t.SetPageOpen(false);
        Assert.False(t.Enabled);
    }

    [Fact]
    public void ALineSaysWhenWhichMouseHowMuchAndWhy()
    {
        var line = WheelTrace.Describe(E(-15, WheelNote.SmoothingOff));
        Assert.Contains("12:03:41.250", line);
        Assert.Contains("G PRO X2 Superstrike", line);
        Assert.Contains("-15", line);
        Assert.Contains("smoothing is off for this mouse", line);
        Assert.Contains("unknown", WheelTrace.Describe(E(120, WheelNote.Unattributed, device: null)));
    }

    [Fact]
    public void EveryReasonHasAWordedExplanation()
    {
        foreach (var n in Enum.GetValues<WheelNote>()) Assert.DoesNotContain("_", WheelTrace.Explain(n));
        Assert.Contains("modifier", WheelTrace.Explain(WheelNote.Modifier));
        Assert.Contains("bound", WheelTrace.Explain(WheelNote.Bound));
        Assert.Contains("elevated", WheelTrace.Explain(WheelNote.Elevated));
        Assert.Contains("another program", WheelTrace.Explain(WheelNote.InjectedByOther));
    }

    [Fact]
    public void ClearEmptiesIt()
    {
        var t = new WheelTrace();
        t.Add(E(1));
        t.Clear();
        Assert.Empty(t.Latest());
    }
}
