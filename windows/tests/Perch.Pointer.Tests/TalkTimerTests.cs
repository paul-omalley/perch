using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class TalkTimerTests
{
    [Fact]
    public void SettingsNormalizeClampDedupeAndSortWarnings()
    {
        var raw = new TalkTimerSettings
        {
            DurationMinutes = 999,
            HalfwayWaveform = -3,
            WarningMinutes = new List<int> { 1, 5, 2, 5, 0, -2, 240, 10 },
            WarningWaveform = 99,
            EndWaveform = 11,
            OvertimeRepeatMinutes = 60,
            PillOpacity = 0.1,
        };

        var n = raw.Normalized();
        Assert.Equal(240, n.DurationMinutes);
        Assert.Equal(0, n.HalfwayWaveform);
        Assert.Equal(new[] { 10, 5, 2, 1 }, n.WarningMinutes);
        Assert.Equal(27, n.WarningWaveform);
        Assert.Equal(11, n.EndWaveform);
        Assert.Equal(30, n.OvertimeRepeatMinutes);
        Assert.Equal(0.4, n.PillOpacity);
        Assert.False(n.SyncWithTeleprompter);
        Assert.True(n.ExcludeFromCapture);
    }

    [Fact]
    public void ParseAndFormatWarningMinutes()
    {
        Assert.Equal(new[] { 10, 5, 2, 1 }, TalkTimerSettings.ParseWarningMinutes("1, 5; 2 10 5 0 240 abc"));
        Assert.Equal("10, 5, 2, 1", TalkTimerSettings.FormatWarningMinutes(new[] { 2, 10, 1, 5, 5 }));
        Assert.Empty(TalkTimerSettings.ParseWarningMinutes("  "));
    }

    [Fact]
    public void TolerantJsonPreservesUnknownFieldsAndIgnoresBadTypes()
    {
        var json = """
        {
          "durationMinutes": "oops",
          "halfwayCue": false,
          "warningMinutes": [2, "bad", 15, 2, 0],
          "hapticTarget": "mxMaster4",
          "pillPosition": "bottomRight",
          "pillOpacity": 0.85,
          "syncWithTeleprompter": true,
          "futureField": { "nested": 42 }
        }
        """;

        var parsed = JsonSerializer.Deserialize<TalkTimerSettings>(json)!;
        Assert.Equal(30, parsed.DurationMinutes);
        Assert.False(parsed.HalfwayCue);
        Assert.Equal(new[] { 15, 2 }, parsed.WarningMinutes);
        Assert.Equal(TalkTimerHapticTarget.MxMaster4, parsed.HapticTarget);
        Assert.Equal(TalkTimerPosition.BottomRight, parsed.PillPosition);
        Assert.Equal(0.85, parsed.PillOpacity, 3);
        Assert.True(parsed.SyncWithTeleprompter);
        Assert.NotNull(parsed.Extra);
        Assert.True(parsed.Extra!.ContainsKey("futureField"));

        var roundTrip = JsonSerializer.Serialize(parsed);
        Assert.Contains("\"futureField\"", roundTrip);
        Assert.Contains("\"mxMaster4\"", roundTrip);
        Assert.Contains("\"bottomRight\"", roundTrip);
    }

    [Fact]
    public void EngineFiresHalfwayWarningsOvertimeAndRepeatOnceEach()
    {
        var settings = new TalkTimerSettings
        {
            DurationMinutes = 20,
            HalfwayCue = true,
            HalfwayWaveform = 12,
            WarningMinutes = new List<int> { 5, 2, 1 },
            WarningWaveform = 18,
            EndWaveform = 11,
            OvertimeRepeatMinutes = 2,
            HapticTarget = TalkTimerHapticTarget.Spotlight2,
        };
        var engine = new TalkTimerEngine();
        engine.Start(20, settings, now: 100);

        Assert.Equal(TalkTimerPhase.Running, engine.Phase);
        Assert.Equal("20:00", engine.StatusAt(settings, 100).ClockText);
        Assert.Equal(TalkTimerUrgency.Normal, engine.StatusAt(settings, 100).Urgency);
        Assert.Empty(engine.Tick(settings, 699));

        // Halfway (10 min left)
        var half = engine.Tick(settings, 700);
        var halfCue = Assert.Single(half);
        Assert.Equal(TalkTimerCueKind.Halfway, halfCue.Kind);
        Assert.Equal(12, halfCue.Waveform);
        Assert.Equal("spotlight2", halfCue.DeviceKind);
        Assert.Equal(TalkTimerUrgency.Halfway, engine.StatusAt(settings, 700).Urgency);
        Assert.Empty(engine.Tick(settings, 705));

        // 5 min warning
        var w5 = Assert.Single(engine.Tick(settings, 1000));
        Assert.Equal(TalkTimerCueKind.Warning, w5.Kind);
        Assert.Equal(5, w5.MinutesRemaining);
        Assert.Equal(18, w5.Waveform);
        Assert.Equal(TalkTimerUrgency.Warning, engine.StatusAt(settings, 1000).Urgency);

        // Jump straight past both 2 min and 1 min: only most urgent (1 min) fires.
        var w1 = Assert.Single(engine.Tick(settings, 1250));
        Assert.Equal(TalkTimerCueKind.Warning, w1.Kind);
        Assert.Equal(1, w1.MinutesRemaining);
        Assert.Equal(TalkTimerUrgency.Critical, engine.StatusAt(settings, 1250).Urgency);

        // Reach zero -> overtime
        var end = Assert.Single(engine.Tick(settings, 1300));
        Assert.Equal(TalkTimerCueKind.Overtime, end.Kind);
        Assert.Equal(11, end.Waveform);
        Assert.Equal(TalkTimerPhase.Overtime, engine.Phase);
        Assert.Equal("0:00 over", engine.StatusAt(settings, 1300).DisplayText);
        Assert.Empty(engine.Tick(settings, 1419));

        // 2 min overtime repeat
        var rep = Assert.Single(engine.Tick(settings, 1420));
        Assert.Equal(TalkTimerCueKind.OvertimeRepeat, rep.Kind);
        Assert.Equal(11, rep.Waveform);
        Assert.Equal("2:00 over", engine.StatusAt(settings, 1420).DisplayText);
        Assert.Empty(engine.Tick(settings, 1425));
    }

    [Fact]
    public void PauseResumeAndAdjustBehaveDeterministically()
    {
        var settings = new TalkTimerSettings { DurationMinutes = 10, WarningMinutes = new List<int> { 5, 2 } };
        var engine = new TalkTimerEngine();
        engine.Start(10, settings, now: 0);

        Assert.True(engine.Pause(120)); // 8:00 left
        Assert.Equal(TalkTimerPhase.Paused, engine.Phase);
        Assert.Equal("Paused 8:00", engine.StatusAt(settings, 500).DisplayText);
        Assert.Empty(engine.Tick(settings, 500));

        Assert.True(engine.Resume(500));
        Assert.Equal("8:00 left", engine.StatusAt(settings, 500).DisplayText);

        // Cross 5 min warning (elapsed 180s after resume -> now 680)
        Assert.Single(engine.Tick(settings, 680));

        // Add 3 minutes -> 8 min left, re-arms the 5 min warning.
        Assert.True(engine.Adjust(3, settings, 680));
        Assert.Equal("8:00 left", engine.StatusAt(settings, 680).DisplayText);
        var rearmed = Assert.Single(engine.Tick(settings, 860));
        Assert.Equal(5, rearmed.MinutesRemaining);

        // Subtracting clamps at 1 min left (never accidentally expires).
        Assert.True(engine.Adjust(-10, settings, 860));
        Assert.Equal("1:00 left", engine.StatusAt(settings, 860).DisplayText);

        // Reach overtime, then +2 min restarts countdown.
        Assert.Equal(TalkTimerCueKind.Overtime, Assert.Single(engine.Tick(settings, 920)).Kind);
        Assert.False(engine.Adjust(-1, settings, 930));
        Assert.True(engine.Adjust(2, settings, 930));
        Assert.Equal(TalkTimerPhase.Running, engine.Phase);
        Assert.Equal("2:00 left", engine.StatusAt(settings, 930).DisplayText);
    }

    [Fact]
    public void HomeTileAndAutomationValidationWork()
    {
        var action = HomeCatalog.Actions.Single(a => a.Id == "talk-timer");
        Assert.Equal(HomeActionKind.Toggle, action.Kind);
        Assert.Equal("talk-timer.toggle", action.Command);
        Assert.Equal("stopwatch", action.Symbol);

        var idleState = new AutomationState { Version = "2.17.0", Platform = "windows", TalkTimer = TalkTimerStatus.Idle };
        Assert.Equal((false, "Off"), HomeCatalog.State(action, idleState));

        var activeStatus = new TalkTimerStatus(TalkTimerPhase.Running, 750, 0, 1800, 0.58, TalkTimerUrgency.Normal, "12:30", "12:30 left");
        var activeState = new AutomationState { Version = "2.17.0", Platform = "windows", TalkTimer = activeStatus };
        Assert.Equal((true, "12:30 left"), HomeCatalog.State(action, activeState));

        Assert.Null(Automation.Problem(new AutomationInvocation("talk-timer.start", new Dictionary<string, JsonNode?> { ["minutes"] = JsonValue.Create(25) })));
        Assert.NotNull(Automation.Problem(new AutomationInvocation("talk-timer.start", new Dictionary<string, JsonNode?> { ["minutes"] = JsonValue.Create(999) })));
        Assert.NotNull(Automation.Problem(new AutomationInvocation("talk-timer.adjust")));
        Assert.NotNull(Automation.Problem(new AutomationInvocation("talk-timer.adjust", new Dictionary<string, JsonNode?> { ["minutes"] = JsonValue.Create(0) })));
        Assert.Null(Automation.Problem(new AutomationInvocation("talk-timer.adjust", new Dictionary<string, JsonNode?> { ["minutes"] = JsonValue.Create(-5) })));
    }

    [Fact]
    public void AddingTimeDoesNotAnnounceAWarningThatNeverApplied()
    {
        var settings = new TalkTimerSettings { DurationMinutes = 5, HalfwayCue = false, WarningMinutes = new[] { 5, 2, 1 }.ToList() };
        var engine = new TalkTimerEngine();
        engine.Start(5, settings, now: 0);
        engine.Tick(settings, 200);                        // 1:40 left: the 2 minute warning
        Assert.True(engine.Adjust(1, settings, 200));
        Assert.Empty(engine.Tick(settings, 201));          // not "5 min left" with 2:39 to go
        Assert.Equal(2, Assert.Single(engine.Tick(settings, 241)).MinutesRemaining);
    }
}
