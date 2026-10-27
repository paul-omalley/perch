using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// The pure half of the macros API (contract section 9): step checking, edits, naming, redaction and import planning. The Mac tests (MacroApiTests.swift) hold the same cases, so the two builds do
/// the same sums on the same shapes.
/// </summary>
public class MacroApiTests
{
    private static JsonNode Json(string text) => JsonNode.Parse(text)!;
    private static bool Same(JsonNode? a, string b) => JsonNode.DeepEquals(a, Json(b));

    private static (JsonObject? Step, string[] Problems) Normalise(string step)
    {
        var problems = new List<JsonObject>();
        var o = MacroApi.NormaliseStep(Json(step), "steps[0]", problems);
        return (o, problems.Select(p => p["path"]!.GetValue<string>() + " " + p["code"]!.GetValue<string>()).ToArray());
    }

    // ---- steps

    [Fact]
    public void AKeyStepGetsItsNormalForm()
    {
        Assert.True(Same(Normalise("""{"type":"key","usage":4}""").Step, """{"type":"key","usage":4,"action":"tap"}"""));
        Assert.True(Same(Normalise("""{"type":"key","usage":231,"action":"down"}""").Step, """{"type":"key","usage":231,"action":"down"}"""));
    }

    [Fact]
    public void AKeyOutsideTheKeyboardUsagesIsRefusedNotClamped()
    {
        Assert.Equal(new[] { "steps[0].usage out-of-range" }, Normalise("""{"type":"key","usage":3}""").Problems);
        Assert.Equal(new[] { "steps[0].usage out-of-range" }, Normalise("""{"type":"key","usage":232}""").Problems);
        Assert.Equal(new[] { "steps[0].usage wrong-type" }, Normalise("""{"type":"key","usage":4.5}""").Problems);
        Assert.Equal(new[] { "steps[0].usage missing-member" }, Normalise("""{"type":"key"}""").Problems);
        Assert.Equal(new[] { "steps[0].action not-allowed" }, Normalise("""{"type":"key","usage":4,"action":"hold"}""").Problems);
    }

    [Fact]
    public void WaitsTakeTenToSixtyThousandMilliseconds()
    {
        Assert.NotNull(Normalise("""{"type":"wait","ms":10}""").Step);
        Assert.NotNull(Normalise("""{"type":"wait","ms":60000}""").Step);
        Assert.Equal(new[] { "steps[0].ms out-of-range" }, Normalise("""{"type":"wait","ms":9}""").Problems);
        Assert.Equal(new[] { "steps[0].ms out-of-range" }, Normalise("""{"type":"wait","ms":60001}""").Problems);
        Assert.Equal(new[] { "steps[0].ms missing-member" }, Normalise("""{"type":"wait"}""").Problems);
    }

    [Fact]
    public void AMouseStepCountsOnlyForAClick()
    {
        Assert.True(Same(Normalise("""{"type":"mouse","button":"left"}""").Step, """{"type":"mouse","button":"left","action":"click","count":1}"""));
        Assert.True(Same(Normalise("""{"type":"mouse","button":"back","action":"down"}""").Step, """{"type":"mouse","button":"back","action":"down"}"""));
        Assert.Equal(new[] { "steps[0].count not-allowed" }, Normalise("""{"type":"mouse","button":"left","action":"down","count":2}""").Problems);
        Assert.Equal(new[] { "steps[0].count out-of-range" }, Normalise("""{"type":"mouse","button":"left","count":4}""").Problems);
        Assert.Equal(new[] { "steps[0].button not-allowed" }, Normalise("""{"type":"mouse","button":"thumb"}""").Problems);
    }

    [Fact]
    public void AScrollStepNeedsSomewhereToScrollWithinOneHundredLines()
    {
        Assert.True(Same(Normalise("""{"type":"scroll","y":-3}""").Step, """{"type":"scroll","x":0,"y":-3}"""));
        Assert.Equal(new[] { "steps[0] empty" }, Normalise("""{"type":"scroll"}""").Problems);
        Assert.Equal(new[] { "steps[0].y out-of-range" }, Normalise("""{"type":"scroll","y":101}""").Problems);
    }

    [Fact]
    public void ATextStepNeedsText()
    {
        Assert.NotNull(Normalise("""{"type":"text","text":"hi"}""").Step);
        Assert.Equal(new[] { "steps[0].text empty" }, Normalise("""{"type":"text","text":""}""").Problems);
        Assert.Equal(new[] { "steps[0].text wrong-type" }, Normalise("""{"type":"text","text":5}""").Problems);
    }

    [Fact]
    public void AnActionStepNeverRunsAShellCommandOrAnotherMacro()
    {
        Assert.NotNull(Normalise("""{"type":"action","action":{"kind":"shortcut","keyCode":8,"modifiers":256}}""").Step);
        Assert.Equal(new[] { "steps[0].action.kind not-allowed" }, Normalise("""{"type":"action","action":{"kind":"shell","target":"ls"}}""").Problems);
        Assert.Equal(new[] { "steps[0].action.kind not-allowed" }, Normalise("""{"type":"action","action":{"kind":"macro","target":"x"}}""").Problems);
        Assert.Equal(new[] { "steps[0].action.kind missing-member" }, Normalise("""{"type":"action","action":{}}""").Problems);
        Assert.Equal(new[] { "steps[0].action missing-member" }, Normalise("""{"type":"action"}""").Problems);
    }

    [Fact]
    public void UnknownTypesAndMembersAreRefusedOnAWrite()
    {
        Assert.Equal(new[] { "steps[0].type not-allowed" }, Normalise("""{"type":"hologram"}""").Problems);
        Assert.Equal(new[] { "steps[0].bogus unknown-member" }, Normalise("""{"type":"wait","ms":20,"bogus":true}""").Problems);
        Assert.Equal(new[] { "steps[0].type missing-member" }, Normalise("""{"ms":20}""").Problems);
        Assert.Equal(new[] { "steps[0] wrong-type" }, Normalise("\"wait\"").Problems);
    }

    [Fact]
    public void FiveHundredStepsAreTheMost()
    {
        var problems = new List<JsonObject>();
        JsonArray Many(int n) => new(Enumerable.Range(0, n).Select(_ => (JsonNode?)Json("""{"type":"wait","ms":10}""")).ToArray());
        Assert.Equal(500, MacroApi.NormaliseSteps(Many(500), "steps", problems)!.Count);
        Assert.Null(MacroApi.NormaliseSteps(Many(501), "steps", problems));
        Assert.Equal("too-many", problems[0]["code"]!.GetValue<string>());
    }

    // ---- editing steps

    private static readonly string Base = """[{"type":"key","usage":4,"action":"tap"},{"type":"wait","ms":100},{"type":"text","text":"x"}]""";

    private static (JsonArray? Steps, string[] Problems) Apply(string ops, string? steps = null)
    {
        var problems = new List<JsonObject>();
        var o = MacroApi.ApplyOps((JsonArray)Json(ops), (JsonArray)Json(steps ?? Base), problems);
        return (o, problems.Select(p => p["path"]!.GetValue<string>() + " " + p["code"]!.GetValue<string>()).ToArray());
    }

    [Fact]
    public void AddPutsAStepAtAPlaceOrAtTheEnd()
    {
        Assert.True(Same(Apply("""[{"op":"add","step":{"type":"wait","ms":20},"at":0}]""").Steps![0], """{"type":"wait","ms":20}"""));
        Assert.True(Same(Apply("""[{"op":"add","step":{"type":"wait","ms":20}}]""").Steps![3], """{"type":"wait","ms":20}"""));
        Assert.Equal(new[] { "ops[0].at out-of-range" }, Apply("""[{"op":"add","step":{"type":"wait","ms":20},"at":4}]""").Problems);
    }

    [Fact]
    public void RemoveAndMoveUseStepNumbersFromZero()
    {
        Assert.Equal(2, Apply("""[{"op":"remove","at":1}]""").Steps!.Count);
        Assert.True(Same(Apply("""[{"op":"move","from":2,"to":0}]""").Steps![0], """{"type":"text","text":"x"}"""));
        Assert.Equal(new[] { "ops[0].at out-of-range" }, Apply("""[{"op":"remove","at":3}]""").Problems);
        Assert.Equal(new[] { "ops[0].to missing-member" }, Apply("""[{"op":"move","from":0}]""").Problems);
    }

    [Fact]
    public void EditChangesMembersAndKeepsTheType()
    {
        Assert.True(Same(Apply("""[{"op":"edit","at":1,"set":{"ms":250}}]""").Steps![1], """{"type":"wait","ms":250}"""));
        Assert.Equal(new[] { "ops[0].set.type not-allowed" }, Apply("""[{"op":"edit","at":1,"set":{"type":"text"}}]""").Problems);
        Assert.Equal(new[] { "ops[0].set.ms out-of-range" }, Apply("""[{"op":"edit","at":1,"set":{"ms":1}}]""").Problems);
    }

    [Fact]
    public void EditingAStepKeepsMembersItAlreadyHadThatThisVersionDoesNotDefine()
    {
        var r = Apply("""[{"op":"edit","at":0,"set":{"ms":120}}]""", """[{"type":"wait","ms":100,"note":"keep me"}]""");
        Assert.True(Same(r.Steps![0], """{"type":"wait","ms":120,"note":"keep me"}"""));
    }

    [Fact]
    public void ABadEditNamesItsPlaceAndNothingIsApplied()
    {
        var r = Apply("""[{"op":"remove","at":0},{"op":"jump"},{"op":"remove","at":7,"extra":1}]""");
        Assert.Null(r.Steps);
        Assert.Contains("ops[1].op not-allowed", r.Problems);
        Assert.Contains("ops[2].extra unknown-member", r.Problems);
    }

    // ---- macros

    [Fact]
    public void UniqueNamesAddANumberIgnoringCaseAndSpaces()
    {
        Assert.Equal("New macro", MacroApi.UniqueName("New macro", new string[0]));
        Assert.Equal("New macro 2", MacroApi.UniqueName("New macro", new[] { " new MACRO " }));
        Assert.Equal("New macro 4", MacroApi.UniqueName("New macro", new[] { "New macro", "New macro 2", "New macro 3" }));
    }

    [Fact]
    public void ABodyBuildsAMacroWithDefaults()
    {
        var problems = new List<JsonObject>();
        var built = MacroApi.Build(new JsonObject(), null, new[] { "New macro" }, "i", "New macro", problems)!;
        Assert.Equal("New macro 2", built["name"]!.GetValue<string>());
        Assert.Equal("once", built["mode"]!.GetValue<string>());
        Assert.Equal(0, built["gapMs"]!.GetValue<int>());
        Assert.Equal("ignore", built["ifRunning"]!.GetValue<string>());
        Assert.Empty(built["steps"]!.AsArray());
    }

    [Fact]
    public void RepeatCountModeGetsThreeIfNoneIsGiven()
    {
        var built = MacroApi.Build((JsonObject)Json("""{"mode":"repeatCount"}"""), null, new string[0], "i", "M", new List<JsonObject>())!;
        Assert.Equal(3, built["repeatCount"]!.GetValue<int>());
    }

    [Fact]
    public void ATakenNameIsRefusedButTheMacrosOwnNameIsNot()
    {
        var problems = new List<JsonObject>();
        MacroApi.Build((JsonObject)Json("""{"name":"SIGN OFF"}"""), null, new[] { "Sign off" }, "i", "M", problems);
        Assert.Equal("duplicate-name", problems[0]["code"]!.GetValue<string>());
        problems.Clear();
        var ok = MacroApi.Build((JsonObject)Json("""{"name":"Sign off"}"""), (JsonObject)Json("""{"name":"Sign off","mode":"once","gapMs":0,"ifRunning":"ignore","steps":[]}"""), new string[0], "i", "", problems);
        Assert.NotNull(ok);
    }

    [Fact]
    public void EveryFieldIsRangeChecked()
    {
        var problems = new List<JsonObject>();
        MacroApi.Build((JsonObject)Json("{\"repeatCount\":0,\"gapMs\":-1,\"ifRunning\":\"queue\",\"name\":\"" + new string('x', 201) + "\"}"), null, new string[0], "i", "M", problems);
        Assert.Equal(new[] { "gapMs", "ifRunning", "name", "repeatCount" }, problems.Select(p => p["path"]!.GetValue<string>()).OrderBy(x => x, StringComparer.Ordinal).ToArray());
    }

    [Fact]
    public void TheViewShowsOnlyTheRepeatCountThatMatters()
    {
        Assert.Null(MacroApi.Canonical(Json("""{"id":"a","name":"A","mode":"once","repeatCount":9,"steps":[]}"""))["repeatCount"]);
        Assert.Equal(1000, MacroApi.Canonical(Json("""{"id":"a","name":"A","mode":"repeatCount","repeatCount":5000,"steps":[]}"""))["repeatCount"]!.GetValue<int>());
    }

    [Fact]
    public void TheViewKeepsMembersThisVersionDoesNotKnow()
    {
        Assert.True(Same(MacroApi.Canonical(Json("""{"id":"a","name":"A","future":{"x":1},"steps":[]}"""))["future"], """{"x":1}"""));
    }

    [Fact]
    public void ProblemsUseTheMacrosPageWords()
    {
        Assert.Equal(new[] { "This macro has no steps yet." }, MacroApi.Problems(Json("""{"name":"A","steps":[]}""")));
        var odd = MacroApi.Problems(Json("""{"name":"A","steps":[{"type":"hologram"},{"type":"action","action":{"kind":"shell","target":"x"}}]}"""));
        Assert.Equal("1 step is not understood by this version of Perch. It is kept, and skipped when the macro plays.", odd[0]);
        Assert.StartsWith("1 action step uses an action a macro may not run", odd[1]);
        Assert.Equal("None of the steps can play, so this macro does nothing.", odd[^1]);
    }

    [Fact]
    public void AStepIsUnderstoodTheWayTheAppsReaderUnderstandsIt()
    {
        Assert.Equal("key", MacroApi.KnownType(Json("""{"type":"key","usage":4}""")));
        Assert.Null(MacroApi.KnownType(Json("""{"type":"key","usage":4.5}""")));
        Assert.Null(MacroApi.KnownType(Json("""{"type":"mouse","button":"left","count":"two"}""")));
        Assert.Equal("action", MacroApi.KnownType(Json("""{"type":"action","action":{"kind":"shell"}}""")));
        Assert.Null(MacroApi.KnownType(Json("""{"type":"nope"}""")));
    }

    // ---- export and import

    private static readonly string Sign = """{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","mode":"once","gapMs":0,"ifRunning":"ignore","steps":[{"type":"text","text":"Cheers"},{"type":"key","usage":40,"action":"tap"},{"type":"action","action":{"kind":"launch","target":"/Applications/Safari.app"}},{"type":"action","action":{"kind":"shortcut","keyCode":8}}]}""";

    [Fact]
    public void ExportRedactsTextAndLaunchTargetsAndNamesThem()
    {
        var steps = (JsonArray)MacroApi.ExportItem(Json(Sign), false)["steps"]!;
        Assert.True(Same(steps[0], """{"type":"text","text":null,"_redacted":["text"]}"""));
        Assert.True(Same(steps[1], """{"type":"key","usage":40,"action":"tap"}"""));
        Assert.True(Same(steps[2], """{"type":"action","action":{"kind":"launch","target":null},"_redacted":["action.target"]}"""));
        Assert.Null(steps[3]!["_redacted"]);
    }

    [Fact]
    public void ExportWithSensitiveContentKeepsItAndSaysSo()
    {
        var file = MacroApi.ExportFile(new[] { Json(Sign) }, true, "Perch", "1", "windows", "t");
        Assert.False(file["redacted"]!.GetValue<bool>());
        Assert.True(file["containsSensitive"]!.GetValue<bool>());
        Assert.Equal("Cheers", file["items"]![0]!["steps"]![0]!["text"]!.GetValue<string>());
        var plain = MacroApi.ExportFile(new[] { Json(Sign) }, false, "Perch", "1", "windows", "t");
        Assert.True(plain["redacted"]!.GetValue<bool>());
        Assert.False(plain["containsSensitive"]!.GetValue<bool>());
    }

    private static MacroApi.ImportOutcome Plan(string items, string policy = "skip", bool allowRedacted = false, params JsonObject[] existing)
    {
        var n = 0;
        var list = existing.Length > 0 ? existing.ToList() : new List<JsonObject> { (JsonObject)Json(Sign) };
        return MacroApi.PlanImport(Json("""{"format":"perch.export","version":1,"kind":"macros","items":""" + items + "}"), policy, allowRedacted, list, () => $"00000000-0000-4000-8000-{++n:x12}");
    }

    private static string[] Actions(MacroApi.ImportOutcome r) => r.Plan.Select(p => p["action"]!.GetValue<string>()).ToArray();

    [Fact]
    public void AMatchingIdIsSkippedByDefaultAndANewOneIsCreated()
    {
        var r = Plan("""[{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","steps":[]},{"id":"11111111-2222-4333-8444-555555555555","name":"New","steps":[]}]""");
        Assert.Equal(new[] { "skip", "create" }, Actions(r));
        Assert.Equal(2, r.NewList.Count);
        Assert.Empty(r.Replaced);
        Assert.True(r.WouldChange);
    }

    [Fact]
    public void ReplaceKeepsThePlaceAndListsWhatItOverwrites()
    {
        var r = Plan("""[{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off v2","steps":[{"type":"wait","ms":10}]}]""", "replace");
        Assert.Equal("Sign off", r.Replaced.Single().Name);
        Assert.Single(r.NewList);
        Assert.Equal("Sign off v2", r.NewList[0]["name"]!.GetValue<string>());
    }

    [Fact]
    public void RenameGivesANewIdAndAUniqueName()
    {
        var r = Plan("""[{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","steps":[]}]""", "rename");
        Assert.Equal("rename", r.Plan[0]["action"]!.GetValue<string>());
        Assert.Equal("Sign off 2", r.Plan[0]["newName"]!.GetValue<string>());
        Assert.Equal("00000000-0000-4000-8000-000000000001", r.Plan[0]["newId"]!.GetValue<string>());
        Assert.Equal(2, r.NewList.Count);
        Assert.Equal("00000000-0000-4000-8000-000000000001", r.NewList[1]["id"]!.GetValue<string>());
    }

    [Fact]
    public void AMalformedItemIsReportedAndTheRestStillImport()
    {
        var r = Plan("""["x",{"name":"","steps":[]},{"name":"No steps"},{"name":"Fine","steps":[]}]""");
        Assert.Equal(new[] { "invalid", "invalid", "invalid", "create" }, Actions(r));
        Assert.Equal(3, r.Summary["invalid"]!.GetValue<int>());
        Assert.Equal(1, r.Summary["create"]!.GetValue<int>());
    }

    [Fact]
    public void NumbersAreRepairedAndSaid()
    {
        var r = Plan("""[{"name":"A","gapMs":99999,"repeatCount":0,"mode":"sideways","steps":[{"type":"wait","ms":1},{"type":"mouse","button":"left","count":9}]}]""", "skip", false, new JsonObject());
        var repaired = r.Plan[0]["repaired"]!.AsArray().Select(x => x!.GetValue<string>()).ToList();
        Assert.Contains("a new id was made", repaired);
        Assert.Contains("gapMs was clamped to 0 to 60000", repaired);
        Assert.Contains("repeatCount was clamped to 1 to 1000", repaired);
        Assert.Contains("the mode was not understood, so it is once", repaired);
        Assert.Contains("step 1: the wait was clamped to 10 to 60000 ms", repaired);
        Assert.Equal("once", r.NewList.Last()["mode"]!.GetValue<string>());
    }

    [Fact]
    public void ARedactedFileIsRefusedUnlessAllowed()
    {
        const string item = """[{"name":"S","steps":[{"type":"text","text":null,"_redacted":["text"]}]}]""";
        var f = Assert.Throws<ApiFailure>(() => Plan(item)).Failure;
        Assert.Equal(ErrorCode.ValidationFailed, f.Code);
        Assert.Equal("file.items[0].steps[0].text", f.Details!["problems"]![0]!["path"]!.GetValue<string>());
        Assert.NotNull(Plan(item, "skip", true));
    }

    [Fact]
    public void AReplaceNeverOverwritesAFieldWithARedactedOne()
    {
        var r = Plan("""[{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","steps":[{"type":"text","text":null,"_redacted":["text"]},{"type":"action","action":{"kind":"launch","target":null},"_redacted":["action.target"]}]}]""", "replace", true);
        var steps = (JsonArray)r.NewList[0]["steps"]!;
        Assert.True(Same(steps[0], """{"type":"text","text":"Cheers"}"""));
        Assert.Null(steps[1]!["_redacted"]);           // a different type from the original's second step, so it comes in empty
    }

    [Fact]
    public void AFileThatIsNotAMacroExportIsRefused()
    {
        var f = Assert.Throws<ApiFailure>(() => MacroApi.PlanImport(Json("""{"format":"x","version":2,"kind":"workspaces","items":[]}"""), "skip", false, new List<JsonObject>(), () => "i")).Failure;
        Assert.Equal(new[] { "file.format", "file.version", "file.kind" }, f.Details!["problems"]!.AsArray().Select(p => p!["path"]!.GetValue<string>()).ToArray());
    }

    // ---- keyboard macros

    private static readonly KeyboardBoardInfo Board = new("kbd-1-2", "Test", 1, 2, true, 2, 512, new IReadOnlyList<KeyboardMacroAction>[]
    {
        new[] { new KeyboardMacroAction("text", Text: "pw"), new KeyboardMacroAction("tap", Keycode: 40, Key: "Enter") }, Array.Empty<KeyboardMacroAction>(),
    });

    [Fact]
    public void SlotsSayWhichAreEmptyAndWhichHoldText()
    {
        var list = KeyboardMacroApi.SlotList(Board);
        Assert.False(list["writable"]!.GetValue<bool>());
        Assert.True(list["items"]![0]!["containsSensitive"]!.GetValue<bool>());
        Assert.True(list["items"]![1]!["empty"]!.GetValue<bool>());
    }

    [Fact]
    public void KeyboardExportRedactsTypedTextNotKeys()
    {
        var f = KeyboardMacroApi.ExportFile(Board, null, false, "1", "windows", "t");
        var actions = (JsonArray)f["items"]![0]!["actions"]!;
        Assert.True(Same(actions[0], """{"type":"text","text":null,"_redacted":["text"]}"""));
        Assert.True(Same(actions[1], """{"type":"tap","keycode":40,"key":"Enter"}"""));
        Assert.Single(f["items"]!.AsArray());           // the empty slot is left out when no slots are asked for
    }
}
