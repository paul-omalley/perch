using System.Text.Json;
using Perch.Core.Config;
using Perch.Core.Search;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class ScenesTests
{
    private static readonly SceneAudioEndpoint[] Outputs =
    {
        new("out-spk", "Studio Speakers"),
        new("out-hp", "Sony Headphones"),
    };

    private static readonly SceneAudioEndpoint[] Inputs =
    {
        new("in-built", "Built-in Mic"),
        new("in-xlr", "Wave XLR"),
    };

    private static SceneLiveState Baseline(
        bool keepAwake = false,
        bool hideDesktop = false,
        bool focusDim = false,
        bool mirror = false,
        bool ring = false,
        bool keystrokes = false,
        bool wrap = false,
        bool autoHide = false,
        bool spotlight = false,
        bool teleprompter = false,
        string? outUid = "out-spk",
        string? inUid = "in-built",
        bool muted = false) =>
        new(keepAwake, hideDesktop, focusDim, mirror, ring, keystrokes, wrap, autoHide, spotlight, teleprompter, outUid, inUid, muted, Outputs, Inputs);

    [Fact]
    public void TolerantJsonPreservesUnknownFieldsAndFiltersBadTypes()
    {
        const string json = """
            {
              "id": "SCENE-1",
              "name": "Stage",
              "icon": "video",
              "keepAwake": true,
              "keepAwakeMinutes": 9999,
              "hideDesktop": "not-a-bool",
              "audioOutput": "  Studio Speakers  ",
              "triggerApps": ["Zoom", "zoom", "  ", "OBS"],
              "autoActivate": true,
              "futureFlag": {"nested": 42}
            }
            """;
        using var doc = JsonDocument.Parse(json);
        var scene = PerchScene.FromJson(doc.RootElement)!;
        Assert.Equal("scene-1", scene.Id);
        Assert.Equal("Stage", scene.Name);
        Assert.Equal("video", scene.SafeIcon);
        Assert.True(scene.KeepAwake);
        Assert.Equal(1440, scene.KeepAwakeMinutes);
        Assert.Null(scene.HideDesktop);
        Assert.Equal("Studio Speakers", scene.AudioOutput);
        Assert.Equal(new[] { "Zoom", "OBS" }, scene.TriggerApps);
        Assert.True(scene.AutoActivate);
        Assert.NotNull(scene.Extra);
        Assert.Equal(42, scene.Extra!["futureFlag"].GetProperty("nested").GetInt32());

        var roundTrip = PerchScene.FromJson(scene.ToElement())!;
        Assert.Equal(scene, roundTrip);
        Assert.Equal(42, roundTrip.Extra!["futureFlag"].GetProperty("nested").GetInt32());
    }

    [Fact]
    public void UnknownIconFallsBackToDefault()
    {
        var s = new PerchScene { Icon = "does.not.exist" };
        Assert.Equal(PerchScene.DefaultIcon, s.SafeIcon);
    }

    [Fact]
    public void EngineActivatesOnlyChangedFieldsAndRestoresOnDeactivate()
    {
        var engine = new SceneEngine();
        var scene = new PerchScene
        {
            Id = "demo",
            Name = "Live Demo",
            KeepAwake = true,
            KeepAwakeMinutes = 60,
            HideDesktop = true,
            CursorRing = false, // already false in baseline
            AudioOutput = "headphones",
            AudioInput = "xlr",
            AudioInputMute = true,
        };

        var start = engine.Activate(scene, Baseline());
        Assert.False(start.AlreadyActive);
        Assert.True(engine.Status.Active);
        Assert.Equal("demo", engine.Status.Id);
        Assert.Equal("Live Demo", engine.Status.Name);
        Assert.Contains(start.Actions, a => a is SceneAction.SetKeepAwake { On: true, Minutes: 60 });
        Assert.Contains(start.Actions, a => a is SceneAction.SetHideDesktop { On: true });
        Assert.DoesNotContain(start.Actions, a => a is SceneAction.SetCursorRing);
        Assert.Contains(start.Actions, a => a is SceneAction.SetAudioOutput { Uid: "out-hp" });
        Assert.Contains(start.Actions, a => a is SceneAction.SetAudioInput { Uid: "in-xlr" });
        Assert.Contains(start.Actions, a => a is SceneAction.SetAudioInputMute { Uid: "in-xlr", Muted: true });

        // Re-activating the same scene is idempotent.
        var repeat = engine.Activate(scene, Baseline(keepAwake: true, hideDesktop: true, outUid: "out-hp", inUid: "in-xlr", muted: true));
        Assert.True(repeat.AlreadyActive);
        Assert.Empty(repeat.Actions);

        // Exiting restores everything that differs from baseline.
        var exit = engine.Deactivate(Baseline(keepAwake: true, hideDesktop: true, outUid: "out-hp", inUid: "in-xlr", muted: true));
        Assert.False(engine.Status.Active);
        Assert.Contains(exit.Actions, a => a is SceneAction.SetKeepAwake { On: false });
        Assert.Contains(exit.Actions, a => a is SceneAction.SetHideDesktop { On: false });
        Assert.Contains(exit.Actions, a => a is SceneAction.SetAudioOutput { Uid: "out-spk" });
        Assert.Contains(exit.Actions, a => a is SceneAction.SetAudioInput { Uid: "in-built" });
        Assert.Contains(exit.Actions, a => a is SceneAction.SetAudioInputMute { Uid: "in-built", Muted: false });
    }

    [Fact]
    public void SwitchingSceneAToSceneBKeepsOriginalBaseline()
    {
        var engine = new SceneEngine();
        var a = new PerchScene { Id = "a", Name = "A", HideDesktop = true, CursorRing = true };
        var b = new PerchScene { Id = "b", Name = "B", FocusDim = true, HideDesktop = true };

        _ = engine.Activate(a, Baseline(hideDesktop: false, focusDim: false, ring: false));
        var switchToB = engine.Activate(b, Baseline(hideDesktop: true, focusDim: false, ring: true));

        // B leaves CursorRing alone, so it is restored to baseline (false); HideDesktop stays true; FocusDim turns on.
        Assert.Contains(switchToB.Actions, x => x is SceneAction.SetCursorRing { On: false });
        Assert.Contains(switchToB.Actions, x => x is SceneAction.SetFocusDim { On: true });
        Assert.DoesNotContain(switchToB.Actions, x => x is SceneAction.SetHideDesktop);

        var exitB = engine.Deactivate(Baseline(hideDesktop: true, focusDim: true, ring: false));
        Assert.Contains(exitB.Actions, x => x is SceneAction.SetHideDesktop { On: false });
        Assert.Contains(exitB.Actions, x => x is SceneAction.SetFocusDim { On: false });
        Assert.DoesNotContain(exitB.Actions, x => x is SceneAction.SetCursorRing);
    }

    [Fact]
    public void AudioResolutionSupportsUidExactAndUniqueSubstringAndWarnsWhenMissing()
    {
        Assert.Equal("out-hp", SceneEngine.ResolveAudio("out-hp", Outputs));
        Assert.Equal("out-spk", SceneEngine.ResolveAudio("studio speakers", Outputs));
        Assert.Equal("in-xlr", SceneEngine.ResolveAudio("xlr", Inputs));
        Assert.Null(SceneEngine.ResolveAudio("missing", Outputs));

        var engine = new SceneEngine();
        var missing = new PerchScene { Id = "m", Name = "Missing Audio", AudioOutput = "Ghost Speakers", Mirror = true };
        var t = engine.Activate(missing, Baseline());
        Assert.Single(t.WarningList);
        Assert.Contains("Ghost Speakers", t.WarningList[0]);
        Assert.Contains(t.Actions, a => a is SceneAction.SetMirror { On: true });
    }

    [Fact]
    public void TriggerMachineRespectsManualOverrideAndExitSuppression()
    {
        var machine = new SceneTriggerMachine();
        var scenes = new[]
        {
            new PerchScene { Id = "call", Name = "Call", AutoActivate = true, TriggerApps = new() { "Zoom.exe" } },
        };

        Assert.Equal("call", machine.Evaluate(scenes, new[] { "zoom" }, new SceneStatus(false)).ActivateSceneId);
        // Never overrides a manually started scene.
        var manual = machine.Evaluate(scenes, new[] { "Zoom" }, new SceneStatus(true, "other", "Other", "manual"));
        Assert.Null(manual.ActivateSceneId);
        Assert.False(manual.Deactivate);

        // Exiting an auto-started scene suppresses re-activation until the app closes.
        machine.SuppressManualExit("call", "auto");
        Assert.Null(machine.Evaluate(scenes, new[] { "Zoom" }, new SceneStatus(false)).ActivateSceneId);
        // App closes -> clears suppression.
        Assert.Null(machine.Evaluate(scenes, Array.Empty<string>(), new SceneStatus(false)).ActivateSceneId);
        Assert.Equal("call", machine.Evaluate(scenes, new[] { "Zoom.app" }, new SceneStatus(false)).ActivateSceneId);

        // Active auto scene deactivates once trigger app closes.
        Assert.True(machine.Evaluate(scenes, Array.Empty<string>(), new SceneStatus(true, "call", "Call", "auto")).Deactivate);
    }

    [Fact]
    public void NamesPresetsHomeSearchUndoAndAutomationAllWork()
    {
        var existing = new List<PerchScene>();
        var live = ScenePresets.LiveDemo(existing);
        existing.Add(live);
        existing.Add(ScenePresets.Recording(existing));
        existing.Add(ScenePresets.Focus(existing));
        Assert.Equal("Live Demo 2", SceneNames.Unique("Live Demo", existing));
        Assert.Equal(live.Id, SceneNames.Find("live demo", existing).Scene?.Id);
        Assert.Equal("not-found", SceneNames.Find("unknown", existing).Code);

        // Home quick action tile and state
        var tile = HomeCatalog.SceneAction(live);
        Assert.Equal("scene:" + live.Id, tile.Id);
        var stateOn = new AutomationState { Version = "2.16.0", Platform = "windows", Scene = new SceneStatus(true, live.Id, live.Name, "manual") };
        var (on, line) = HomeCatalog.State(tile, stateOn);
        Assert.True(on);
        Assert.Equal("Active", line);

        // Search entries
        var search = SearchCatalog.SceneEntries(new[] { live });
        Assert.Equal(2, search.Count);
        Assert.Equal(SearchDestinationKind.Command, search[0].Destination.Kind);
        Assert.Equal("scene.toggle", search[0].Destination.Name);
        Assert.Equal("scene:" + live.Id, search[1].Anchor);

        // Undo delete
        var config = new AppConfig();
        SceneStore.Write(config, existing);
        var undo = ConfigEdits.DeleteScene(live.Id, config);
        Assert.NotNull(undo);
        Assert.Equal(2, SceneStore.Read(config).Count);
        undo!.Restore(config);
        Assert.Equal(3, SceneStore.Read(config).Count);

        // Automation parsing & validation
        var parsed = Automation.FromArguments(new[] { "scene", "toggle", "Live", "Demo" });
        Assert.NotNull(parsed);
        Assert.Equal("scene.toggle", parsed!.Command);
        Assert.Equal("Live Demo", parsed.String("name"));
        Assert.Null(Automation.Problem(parsed));
        Assert.NotNull(Automation.Problem(new AutomationInvocation("scene.on")));
        Assert.Null(Automation.Problem(new AutomationInvocation("scene.off")));
    }

    private static readonly SceneAudioEndpoint[] Mics = { new("in-built", "Built-in Mic"), new("in-xlr", "Wave XLR", Muted: true) };
    private static readonly SceneAudioEndpoint[] XlrLive = { new("in-built", "Built-in Mic"), new("in-xlr", "Wave XLR") };

    [Fact]
    public void ExitPutsBackTheMicrophoneTheSceneSwitchedTo()
    {
        var engine = new SceneEngine();
        var scene = new PerchScene { Id = "talk", Name = "Talk", AudioInput = "xlr", AudioInputMute = false };
        var start = engine.Activate(scene, new SceneLiveState(AudioInputUid: "in-built", Inputs: Mics));
        Assert.Contains(new SceneAction.SetAudioInputMute("in-xlr", false), start.Actions);

        var exit = engine.Deactivate(new SceneLiveState(AudioInputUid: "in-xlr", Inputs: XlrLive));
        Assert.Contains(new SceneAction.SetAudioInput("in-built"), exit.Actions);
        Assert.Contains(new SceneAction.SetAudioInputMute("in-xlr", true), exit.Actions);
    }

    [Fact]
    public void SwitchingToASceneWithAnotherMicrophonePutsTheFirstOneBack()
    {
        var engine = new SceneEngine();
        engine.Activate(new PerchScene { Id = "a", Name = "A", AudioInput = "xlr", AudioInputMute = false }, new SceneLiveState(AudioInputUid: "in-built", Inputs: Mics));
        var toB = engine.Activate(new PerchScene { Id = "b", Name = "B", AudioInput = "built-in", AudioInputMute = true }, new SceneLiveState(AudioInputUid: "in-xlr", Inputs: XlrLive));
        Assert.Contains(new SceneAction.SetAudioInputMute("in-xlr", true), toB.Actions);
        Assert.Contains(new SceneAction.SetAudioInputMute("in-built", true), toB.Actions);
    }

    [Fact]
    public void ExitRestoresTheKeepAwakeSessionNotJustOn()
    {
        var engine = new SceneEngine();
        var untilOff = new SceneKeepAwakeSession(SceneKeepAwakeKind.UntilOff);
        engine.Activate(new PerchScene { Id = "demo", Name = "Demo", KeepAwake = true, KeepAwakeMinutes = 120 },
            new SceneLiveState(KeepAwake: true, KeepAwakeSession: untilOff));
        var timed = new SceneKeepAwakeSession(SceneKeepAwakeKind.Until, new DateTime(2030, 1, 1, 12, 0, 0));
        var exit = engine.Deactivate(new SceneLiveState(KeepAwake: true, KeepAwakeSession: timed));
        Assert.Equal(new SceneAction[] { new SceneAction.RestoreKeepAwake(untilOff) }, exit.Actions);

        // A session the scene never replaced is left alone.
        engine.Activate(new PerchScene { Id = "on", Name = "On", KeepAwake = true }, new SceneLiveState(KeepAwake: true, KeepAwakeSession: untilOff));
        Assert.Empty(engine.Deactivate(new SceneLiveState(KeepAwake: true, KeepAwakeSession: untilOff)).Actions);
    }

    [Fact]
    public void ExitingASceneTurnedOnByHandStaysExitedWhileItsAppRuns()
    {
        var machine = new SceneTriggerMachine();
        var scenes = new[] { new PerchScene { Id = "call", Name = "Call", TriggerApps = new[] { "Zoom" }.ToList(), AutoActivate = true } };
        machine.SuppressManualExit("call", "manual");
        Assert.Null(machine.Evaluate(scenes, new[] { "Zoom" }, new SceneStatus(false)).ActivateSceneId);
        machine.Evaluate(scenes, Array.Empty<string>(), new SceneStatus(false));
        Assert.Equal("call", machine.Evaluate(scenes, new[] { "Zoom" }, new SceneStatus(false)).ActivateSceneId);
    }

    [Fact]
    public void ExitLeavesAMicMutedByHandMutedWhenTheDefaultWasChangedBetweenScenes()
    {
        var engine = new SceneEngine();
        SceneLiveState Live(string def, bool muted, bool builtMuted, bool xlrMuted) => new(AudioInputUid: def, AudioInputMuted: muted,
            Inputs: new[] { new SceneAudioEndpoint("in-built", "Built-in Mic", builtMuted), new SceneAudioEndpoint("in-xlr", "Wave XLR", xlrMuted) });
        engine.Activate(new PerchScene { Id = "a", Name = "A", AudioInputMute = true }, Live("in-built", false, false, false));
        // The default is changed by hand, to a mic already muted by hand.
        engine.Activate(new PerchScene { Id = "b", Name = "B", AudioInputMute = true }, Live("in-xlr", true, true, true));
        var exit = engine.Deactivate(Live("in-xlr", true, false, true));
        Assert.DoesNotContain(new SceneAction.SetAudioInputMute("in-xlr", false), exit.Actions);
    }

    [Fact]
    public void ExitDoesNotUnmuteAMicrophoneTheSceneNeverChanged()
    {
        var engine = new SceneEngine();
        engine.Activate(new PerchScene { Id = "talk", Name = "Talk", AudioInput = "xlr", AudioInputMute = true },
            new SceneLiveState(AudioInputUid: "in-built", Inputs: XlrLive));
        // The built-in mic was muted by hand while the scene was on.
        var mics = new SceneAudioEndpoint[] { new("in-built", "Built-in Mic", Muted: true), new("in-xlr", "Wave XLR", Muted: true) };
        var exit = engine.Deactivate(new SceneLiveState(AudioInputUid: "in-xlr", AudioInputMuted: true, Inputs: mics));
        Assert.DoesNotContain(new SceneAction.SetAudioInputMute("in-built", false), exit.Actions);
    }
}
