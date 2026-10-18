using System.Text.Json;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Macros.Core;
using Xunit;

namespace Perch.Macros.Tests;

public class FormatTests
{
    private const string SampleMacro = """
    {
      "id": "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11",
      "name": "Sign off",
      "mode": "repeatCount",
      "repeatCount": 3,
      "gapMs": 250,
      "ifRunning": "restart",
      "futureMacroField": { "a": [1, 2] },
      "steps": [
        { "type": "key", "usage": 224, "action": "down" },
        { "type": "key", "usage": 6, "action": "tap", "futureStepField": "kept" },
        { "type": "key", "usage": 224, "action": "up" },
        { "type": "wait", "ms": 120 },
        { "type": "text", "text": "Kind regards" },
        { "type": "mouse", "button": "back", "action": "click", "count": 2 },
        { "type": "scroll", "x": 0, "y": -3.5 },
        { "type": "action", "action": { "kind": "shortcut", "target": "ctrl+shift+t", "preset": "shortcut" } },
        { "type": "hologram", "colour": "blue" }
      ]
    }
    """;

    private static Macro Sample() => ConfigJson.Deserialize<Macro>(SampleMacro)!;

    private static string ConfigWith(string macros) => """
    {
      "version": 2,
      "bindings": [
        { "trigger": { "kind": "hidBit", "value": 6 }, "action": { "kind": "macro", "target": "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11" }, "note": "Sign off" }
      ],
      "profiles": [
        { "device": "istPro", "app": "chrome.exe", "appName": "Chrome", "bindings": [
          { "trigger": { "kind": "wheel", "value": 0 }, "action": { "kind": "macro", "target": "9c1f6f0a-27a1-4a52-8f33-0d2f3b1a7e22" } },
          { "trigger": { "kind": "hidBit", "value": 7 }, "action": { "kind": "press", "press": { "longPressSeconds": 0.4, "actions": {
              "short": { "kind": "system", "systemAction": "copy" },
              "long": { "kind": "macro", "target": "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11" } } } } }
        ] }
      ],
      "effects": { "a": 1 },
      "someFutureSection": [1, 2, 3],
      "macros": MACROS
    }
    """.Replace("MACROS", macros);

    [Fact]
    public void ReadsTheSharedFormat()
    {
        var m = Sample();
        Assert.Equal("5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11", m.Id);
        Assert.Equal("Sign off", m.Name);
        Assert.Equal(MacroModes.RepeatCount, m.Mode);
        Assert.Equal(3, m.RepeatCount);
        Assert.Equal(250, m.GapMs);
        Assert.Equal(MacroIfRunning.Restart, m.IfRunning);
        Assert.Equal(9, m.Steps.Count);
        Assert.Equal(224, m.Steps[0].Usage);
        Assert.Equal("down", m.Steps[0].GetActionName());
        Assert.Equal(120, m.Steps[3].Ms);
        Assert.Equal("Kind regards", m.Steps[4].Text);
        Assert.Equal("back", m.Steps[5].Button);
        Assert.Equal(2, m.Steps[5].Count);
        Assert.Equal(-3.5, m.Steps[6].Y);
    }

    [Fact]
    public void AnActionStepKeepsAnOrdinaryActionSpec()
    {
        var spec = Sample().Steps[7].GetActionSpec();
        Assert.NotNull(spec);
        Assert.Equal(ActionKinds.Shortcut, spec!.Kind);
        Assert.Equal("ctrl+shift+t", spec.Target);
        Assert.Null(Sample().Steps[7].GetActionName());
    }

    [Fact]
    public void AKeyStepsActionIsAWordNotAnObject()
    {
        var s = Sample().Steps[1];
        Assert.Equal("tap", s.GetActionName());
        Assert.Null(s.GetActionSpec());
    }

    [Fact]
    public void UnknownMembersSurviveARoundTrip()
    {
        var back = ConfigJson.Deserialize<Macro>(ConfigJson.Serialize(Sample()))!;
        Assert.True(back.Extra!.ContainsKey("futureMacroField"));
        Assert.Equal(2, back.Extra["futureMacroField"].GetProperty("a")[1].GetInt32());
        Assert.Equal("kept", back.Steps[1].Extra!["futureStepField"].GetString());
    }

    [Fact]
    public void UnknownStepTypesSurviveARoundTrip()
    {
        var back = ConfigJson.Deserialize<Macro>(ConfigJson.Serialize(Sample()))!;
        Assert.Equal("hologram", back.Steps[8].Type);
        Assert.Equal("blue", back.Steps[8].Extra!["colour"].GetString());
    }

    [Fact]
    public void UnknownStepTypesAreSkippedWhenPlaying()
    {
        Assert.Empty(MacroPlanner.StepOps(Sample().Steps[8]));
        Assert.NotNull(MacroValidator.StepProblem(Sample().Steps[8]));
    }

    [Fact]
    public void WritesCamelCaseKeysAndOmitsWhatIsNotSet()
    {
        var json = ConfigJson.Serialize(T.Once(T.Tap(T.A)));
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        Assert.True(root.TryGetProperty("id", out _));
        Assert.True(root.TryGetProperty("steps", out _));
        Assert.False(root.TryGetProperty("repeatCount", out _));
        Assert.False(root.TryGetProperty("gapMs", out _));
        Assert.False(root.TryGetProperty("Extra", out _));
        Assert.False(root.TryGetProperty("unreadableOriginal", out _));
        var step = root.GetProperty("steps")[0];
        Assert.Equal("key", step.GetProperty("type").GetString());
        Assert.Equal("tap", step.GetProperty("action").GetString());
        Assert.False(step.TryGetProperty("text", out _));
    }

    [Fact]
    public void ScrollNumbersKeepTheirValue()
    {
        var m = T.Once(MacroStep.Scroll(1, -2.5));
        var back = ConfigJson.Deserialize<Macro>(ConfigJson.Serialize(m))!;
        Assert.Equal(1, back.Steps[0].X);
        Assert.Equal(-2.5, back.Steps[0].Y);
    }

    [Fact]
    public void AConfigWithMacrosAndMacroBindingsSurvivesASave()
    {
        var cfg = T.Config(ConfigWith("[" + SampleMacro + "]"));
        var macros = MacroStore.Read(cfg);
        Assert.Single(macros);

        // Add a macro the way the page does: edit a copy.
        var edited = MacroStore.Edit(cfg, list => list.Add(T.Once(T.Tap(T.A)).with0()));
        var reloaded = ConfigStore.Decode(ConfigStore.Encode(edited));

        Assert.Equal(2, MacroStore.Read(reloaded).Count);
        Assert.Equal("macro", reloaded.Bindings[0].Action.Kind);
        Assert.Equal(T.Id1, reloaded.Bindings[0].Action.Target);
        Assert.Equal("macro", reloaded.Profiles[0].Bindings[0].Action.Kind);
        Assert.Equal(T.Id2, reloaded.Profiles[0].Bindings[0].Action.Target);
        Assert.Equal("macro", reloaded.Profiles[0].Bindings[1].Action.Press!.LongAction!.Kind);
        Assert.True(reloaded.Extra!.ContainsKey("effects"));
        Assert.True(reloaded.Extra.ContainsKey("someFutureSection"));
        Assert.Equal(3, reloaded.Extra["someFutureSection"].GetArrayLength());
    }

    [Fact]
    public void EditingNeverTouchesTheLiveConfig()
    {
        var cfg = T.Config(ConfigWith("[]"));
        var before = ConfigStore.Encode(cfg);
        var copy = MacroStore.Edit(cfg, list => list.Add(T.Once(T.Tap(T.A))));
        Assert.Equal(before, ConfigStore.Encode(cfg));
        Assert.Single(MacroStore.Read(copy));
        Assert.Empty(MacroStore.Read(cfg));
    }

    [Fact]
    public void AMacroKeepsEveryUnknownMemberThroughTheConfig()
    {
        var cfg = T.Config(ConfigWith("[" + SampleMacro + "]"));
        var copy = MacroStore.Edit(cfg, list => list[0].Name = "Renamed");
        var m = MacroStore.Read(ConfigStore.Decode(ConfigStore.Encode(copy)))[0];
        Assert.Equal("Renamed", m.Name);
        Assert.True(m.Extra!.ContainsKey("futureMacroField"));
        Assert.Equal("hologram", m.Steps[8].Type);
        Assert.Equal("kept", m.Steps[1].Extra!["futureStepField"].GetString());
    }

    [Fact]
    public void ReadingAConfigWithNoMacrosGivesAnEmptyList()
    {
        Assert.Empty(MacroStore.Read(new AppConfig()));
        Assert.False(MacroStore.SectionIsUnreadable(new AppConfig()));
    }

    [Fact]
    public void AMacroThatCannotBeReadIsKeptExactlyAsItWas()
    {
        const string broken = """{ "id": "aaaaaaaa-0000-4000-8000-000000000001", "name": "Odd", "steps": [ { "type": "key", "usage": "not a number" } ] }""";
        var cfg = T.Config(ConfigWith("[" + broken + "," + SampleMacro + "]"));
        var read = MacroStore.Read(cfg);
        Assert.Equal(2, read.Count);
        Assert.True(read[0].IsUnreadable);
        Assert.Equal("Odd", read[0].Name);
        Assert.Equal("aaaaaaaa-0000-4000-8000-000000000001", read[0].Id);
        Assert.False(read[1].IsUnreadable);

        var copy = MacroStore.Edit(cfg, list => list[1].Name = "Changed");
        var again = MacroStore.Read(ConfigStore.Decode(ConfigStore.Encode(copy)));
        Assert.True(again[0].IsUnreadable);
        using var original = JsonDocument.Parse(broken);
        Assert.Equal(original.RootElement.GetRawText().Replace(" ", ""), again[0].UnreadableOriginal!.Value.GetRawText().Replace(" ", "").Replace("\r", "").Replace("\n", ""));
        Assert.Equal("Changed", again[1].Name);
    }

    [Fact]
    public void ASectionThatIsNotAnArrayIsReportedNotReplaced()
    {
        var cfg = T.Config("""{ "version": 2, "macros": { "oops": true } }""");
        Assert.True(MacroStore.SectionIsUnreadable(cfg));
        Assert.Empty(MacroStore.Read(cfg));
    }

    [Fact]
    public void MacroKindPlansAsAFeatureAction()
    {
        MacroKinds.Register();
        var plan = ActionPlanner.Plan(MacroKinds.SpecFor(T.Id1));
        var fp = Assert.IsType<FeaturePlan>(plan);
        Assert.Equal("macros", fp.Feature);
        Assert.Equal("macro", fp.Kind);
        Assert.Equal(T.Id1, fp.Spec.Target);
        Assert.True(ActionPlanner.IsRunnable(MacroKinds.SpecFor(T.Id1)));
    }

    [Fact]
    public void RegisteringTwiceIsHarmless()
    {
        MacroKinds.Register();
        MacroKinds.Register();
        Assert.IsType<FeaturePlan>(ActionPlanner.Plan(MacroKinds.SpecFor("x")));
    }

    [Fact]
    public void FindsReferencesInEveryScopeAndInPressHalves()
    {
        var cfg = T.Config(ConfigWith("[" + SampleMacro + "]"));
        var refs = MacroStore.References(cfg);
        Assert.Equal(3, refs.Count);
        Assert.Equal(2, refs.Count(r => r.Exists));
        var missing = MacroStore.MissingReferences(cfg);
        Assert.Single(missing);
        Assert.Equal(T.Id2, missing[0].MacroId);
        Assert.Equal("istPro", missing[0].Device);
        Assert.Equal("chrome.exe", missing[0].App);
        Assert.Equal(2, MacroStore.UseCount(cfg, T.Id1));
    }

    [Fact]
    public void NoMissingReferencesWhenEveryMacroExists()
    {
        var other = SampleMacro.Replace("5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11", T.Id2);
        var cfg = T.Config(ConfigWith("[" + SampleMacro + "," + other + "]"));
        Assert.Empty(MacroStore.MissingReferences(cfg));
    }

    [Fact]
    public void TitlesAMacroAction()
    {
        var cfg = T.Config(ConfigWith("[" + SampleMacro + "]"));
        Assert.Equal("Run macro: Sign off", MacroStore.Title(cfg, MacroKinds.SpecFor(T.Id1)));
        Assert.Equal("Macro not found", MacroStore.Title(cfg, MacroKinds.SpecFor(T.Id2)));
    }

    [Fact]
    public void FindsAMacroByIdIgnoringCase()
    {
        var list = new List<Macro> { new() { Id = T.Id1, Name = "x" } };
        Assert.NotNull(MacroStore.Find(list, T.Id1.ToUpperInvariant()));
        Assert.Null(MacroStore.Find(list, T.Id2));
        Assert.Null(MacroStore.Find(list, null));
        Assert.Null(MacroStore.Find(list, ""));
    }

    [Fact]
    public void NewIdsAreLowerCaseUuidsAndDifferent()
    {
        var a = MacroStore.NewId();
        var b = MacroStore.NewId();
        Assert.NotEqual(a, b);
        Assert.True(MacroValidator.IsValidId(a));
        Assert.Equal(a.ToLowerInvariant(), a);
    }

    [Fact]
    public void DuplicateGetsANewIdAndAFreshName()
    {
        var m = Sample();
        var copy = MacroStore.Duplicate(m, new[] { "Sign off", "Sign off copy" });
        Assert.NotEqual(m.Id, copy.Id);
        Assert.Equal("Sign off copy 2", copy.Name);
        Assert.Equal(m.Steps.Count, copy.Steps.Count);
        Assert.NotSame(m.Steps[0], copy.Steps[0]);
        Assert.True(copy.Extra!.ContainsKey("futureMacroField"));
    }

    [Fact]
    public void NewMacrosHaveUniqueNames()
    {
        var a = MacroStore.NewMacro(new string[0]);
        var b = MacroStore.NewMacro(new[] { a.Name });
        Assert.NotEqual(a.Name, b.Name);
        Assert.True(MacroValidator.IsValidId(a.Id));
    }

    [Fact]
    public void StepBuildersWriteTheDocumentedShape()
    {
        Assert.Equal("{\"type\":\"wait\",\"ms\":50}", System.Text.Json.JsonSerializer.Serialize(MacroStep.Wait(50), ConfigJson.Options).Replace("\r", "").Replace("\n", "").Replace(" ", ""));
        var click = MacroStep.Mouse(MouseButtons.Right, MouseActions.Click, 2);
        Assert.Equal("click", click.GetActionName());
        Assert.Equal(2, click.Count);
        Assert.Null(MacroStep.Mouse(MouseButtons.Right, MouseActions.Down, 2).Count);
        var act = MacroStep.RunAction(new ActionSpec(ActionKinds.Media) { MediaKey = "mute" });
        Assert.Equal("media", act.GetActionSpec()!.Kind);
    }
}

internal static class MacroTestExtensions
{
    public static Macro with0(this Macro m) { m.Id = T.Id2; m.Name = "Second"; return m; }
}
