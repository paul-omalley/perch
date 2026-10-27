using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>Unit tests for the pure parts of the workspaces area of the automation API (the Swift tests in WorkspacesApiTests.swift cover the same things).</summary>
public class WorkspacesApiTests
{
    private static JsonObject Section()
    {
        var dir = AppContext.BaseDirectory;
        while (dir != null && !File.Exists(Path.Combine(dir, "docs", "cli-api-v2.md"))) dir = Path.GetDirectoryName(dir);
        var fixture = (JsonObject)JsonNode.Parse(File.ReadAllText(Path.Combine(dir!, "docs", "conformance", "hosts", "workspaces.json")))!;
        return (JsonObject)fixture["workspaces"]!;
    }

    private static FakeWorkspacesHost Fake() => new(Section());
    private static Workspace Morning(FakeWorkspacesHost h) => h.List.First(w => w.Name == "Morning setup");
    private static int idCounter;
    private static string NewId() => "ID-" + Interlocked.Increment(ref idCounter);

    // ---- layouts, frames, display refs

    [Theory]
    [InlineData("left-half", "left-half")]
    [InlineData("leftHalf", "left-half")]
    [InlineData("Left half", "left-half")]
    [InlineData("middle third", "centre-third")]
    [InlineData("centerHalf", "centre-half")]
    [InlineData("JUST-OPEN", "just-open")]
    public void LayoutNamesAreForgiving(string text, string name) => Assert.Equal(name, WorkspaceLayouts.Named(text)?.Name);

    [Fact]
    public void ThirdsAreFourPlaces_AndCentreHalfIsFullHeight()
    {
        Assert.Equal(new FrameFraction(0.3333, 0, 0.3333, 1), WorkspaceLayouts.Named("centre-third")!.Frame);
        Assert.Equal(new FrameFraction(0.6667, 0, 0.3333, 1), WorkspaceLayouts.Named("last-third")!.Frame);
        Assert.Equal(new FrameFraction(0.25, 0, 0.5, 1), WorkspaceLayouts.Named("centre-half")!.Frame);
        Assert.Null(WorkspaceLayouts.Named("just-open")!.Frame);
        Assert.Null(WorkspaceLayouts.Named("nonsense"));
    }

    [Fact]
    public void FramesReadInWords_RoundingHalvesAwayFromZero()
    {
        Assert.Equal("Left half", WorkspaceLayouts.Words(new FrameFraction(0, 0, 0.5, 1)));
        Assert.Equal("Left half", WorkspaceLayouts.Words(new FrameFraction(0.005, 0, 0.505, 1)));
        Assert.Equal("40% wide, 100% tall, at 0%, 0%", WorkspaceLayouts.Words(new FrameFraction(0, 0, 0.4, 1)));
        Assert.Equal("63% wide, 25% tall, at 13%, 0%", WorkspaceLayouts.Words(new FrameFraction(0.125, 0, 0.625, 0.25)));
    }

    [Fact]
    public void FramesAreCheckedStrictly()
    {
        Assert.Equal(new FrameFraction(0.1, 0.2, 0.5, 0.5), WorkspaceFrames.Parse(JsonNode.Parse("{\"x\":0.1,\"y\":0.2,\"w\":0.5,\"h\":0.5}")!));
        Assert.Equal(new FrameFraction(0, 0, 0.5, 1), WorkspaceFrames.Parse(JsonValue.Create("0, 0 0.5,1")!));
        foreach (var bad in new[] { "\"1,2,3\"", "{\"x\":0,\"y\":0,\"w\":0.5}", "{\"x\":0,\"y\":0,\"w\":0.5,\"h\":1,\"z\":1}", "{\"x\":0.8,\"y\":0,\"w\":0.5,\"h\":1}", "{\"x\":0,\"y\":0,\"w\":0.01,\"h\":1}", "{\"x\":-1,\"y\":0,\"w\":0.5,\"h\":1}", "5" })
        {
            var f = Assert.Throws<ApiFailure>(() => WorkspaceFrames.Parse(JsonNode.Parse(bad)!)).Failure;
            Assert.Equal(ErrorCode.ValidationFailed, f.Code);
        }
    }

    [Fact]
    public void DisplaysAreNamedByMainNumberIdOrName()
    {
        var d = Fake().DisplayList;
        Assert.Equal("Built-in Retina Display", WorkspaceDisplayRefs.Resolve("main", d).Name);
        Assert.Equal("Built-in Retina Display", WorkspaceDisplayRefs.Resolve("Primary", d).Name);
        Assert.Equal("Studio Display", WorkspaceDisplayRefs.Resolve("2", d).Name);
        Assert.Equal("Studio Display", WorkspaceDisplayRefs.Resolve("B0D0E0F0-1111-4222-8333-444455556666", d).Name);
        Assert.Equal("Studio Display", WorkspaceDisplayRefs.Resolve("studio", d).Name);
        Assert.Equal(ErrorCode.NotFound, Assert.Throws<ApiFailure>(() => WorkspaceDisplayRefs.Resolve("3", d)).Failure.Code);
        Assert.Equal(ErrorCode.NotFound, Assert.Throws<ApiFailure>(() => WorkspaceDisplayRefs.Resolve("nope", d)).Failure.Code);
        Assert.Equal(ErrorCode.InvalidArgument, Assert.Throws<ApiFailure>(() => WorkspaceDisplayRefs.Resolve("  ", d)).Failure.Code);
    }

    // ---- the lookup rule over workspaces and items

    [Fact]
    public void WorkspacesAreFoundByIdNamePrefixAndOnlyFuzzilyByContains()
    {
        var all = Fake().List;
        Workspace Find(string t, bool fuzzy = false) => Ref.Resolve(all, t, "workspace", w => w.Id, w => w.Name, fuzzy).Item;
        Assert.Equal("Morning setup", Find("3f2a9c7e-5b1d-4c8a-9e02-7d6b1a4f8c33").Name);
        Assert.Equal("Evening", Find("evening").Name);
        Assert.Equal("Morning setup", Find("Morning s").Name);
        var ambiguous = Assert.Throws<ApiFailure>(() => Find("Morning")).Failure;
        Assert.Equal(ErrorCode.Ambiguous, ambiguous.Code);
        Assert.Equal(2, ((JsonArray)ambiguous.Details!["candidates"]!).Count);
        Assert.Equal(ErrorCode.NotFound, Assert.Throws<ApiFailure>(() => Find("setup")).Failure.Code);
        Assert.Equal("Morning setup", Find("setup", fuzzy: true).Name);
    }

    [Fact]
    public void ItemsAreFoundByIdOrName_AndTwoWithOneNameAreAmbiguous()
    {
        var w = Morning(Fake());
        Assert.Equal("Mail", Ref.Resolve(w.Items, "mail", "workspace item", i => i.Id ?? "", i => WorkspaceApi.Label(i)).Item.AppName);
        w.Items.Add(new WorkspaceItem { Id = "X", AppName = "Mail" });
        Assert.Equal(ErrorCode.Ambiguous, Assert.Throws<ApiFailure>(() => Ref.Resolve(w.Items, "mail", "workspace item", i => i.Id ?? "", i => WorkspaceApi.Label(i))).Failure.Code);
    }

    // ---- the normaliser

    [Fact]
    public void TheNormaliserFixesWhatItCan_AndSaysSo()
    {
        var raw = JsonNode.Parse("""
            {"name":"  ","createdAt":5,"colour":"red","items":[5,
              {"appName":"A","frame":{"x":0.9,"y":0,"w":0.5,"h":2},"launchTimeoutSeconds":999,"titleContains":"  ","display":{"index":"x"}},
              {"appName":"B","frame":null,"mac":"no","launchIfClosed":"yes","extra":1}]}
            """)!;
        var n = WorkspaceNormaliser.Normalise(raw, NewId)!;
        Assert.Equal(new[] { "name defaulted", "item 2: id assigned", "item 2: title rule cleared", "item 2: frame clamped", "item 2: launch timeout clamped" }.Concat(new[] { "item 3: id assigned", "item 3: frame ignored" }).OrderBy(x => x), n.Repaired.OrderBy(x => x));
        Assert.Equal(new[] { "item 1 is not an object" }, n.Problems);
        var json = n.Json;
        Assert.Equal("Workspace", json["name"]!.GetValue<string>());
        Assert.Null(json["createdAt"]);
        Assert.Equal("red", json["colour"]!.GetValue<string>());
        var a = (JsonObject)((JsonArray)json["items"]!)[0]!;
        Assert.Equal(120, a["launchTimeoutSeconds"]!.GetValue<double>());
        Assert.Null(a["titleContains"]);
        Assert.Equal(0, a["display"]!["index"]!.GetValue<int>());
        Assert.Equal(0.5, a["frame"]!["x"]!.GetValue<double>());
        Assert.Equal(1, a["frame"]!["h"]!.GetValue<double>());
        var b = (JsonObject)((JsonArray)json["items"]!)[1]!;
        Assert.Null(b["mac"]); Assert.Null(b["frame"]); Assert.True(b["launchIfClosed"]!.GetValue<bool>()); Assert.Equal(1, b["extra"]!.GetValue<int>());
        Assert.NotNull(WorkspaceNormaliser.Decode(json));
        Assert.Null(WorkspaceNormaliser.Normalise(JsonNode.Parse("[1]"), NewId));
    }

    // ---- the plan

    [Fact]
    public void ThePlanSaysWhatARunWouldDo_WithNoSideEffects()
    {
        var h = Fake();
        var plan = WorkspacePlanApi.Make(Morning(h), h.Displays(), h.OpenWindows(), h.ProgramExists, h.MissingPermissions());
        Assert.Equal(new[] { "move", "launch", "launch", "unchanged", "skip" }, plan.Entries.Select(e => e.Action));
        Assert.Equal(new[] { null, null, null, WorkspaceReason.NoPlaceSaved, WorkspaceReason.NotInstalled }, plan.Entries.Select(e => e.Reason));
        var safari = plan.Entries[0];
        Assert.Equal(new RectD(0, 25, 720, 800), safari.Rect);
        Assert.Equal("0,25 720x800 on Built-in Retina Display", safari.WhereText);
        Assert.False(safari.Fallback); Assert.False(safari.Clamped); Assert.True(safari.Running);
        Assert.Equal(new RectD(2720, 25, 1280, 1415), plan.Entries[1].Rect);
        Assert.Null(plan.Entries[4].Rect);                       // skipped: nothing to place
        var json = plan.ToJson();
        Assert.Equal(2, json["counts"]!["launch"]!.GetValue<int>());
        Assert.Equal(1, json["counts"]!["unchanged"]!.GetValue<int>());
        Assert.Equal(0, ((JsonArray)json["needs"]!).Count);
    }

    [Fact]
    public void AMissingDisplayFallsBack_AndIsListed()
    {
        var h = Fake();
        var w = Morning(h);
        w.Items[2].LaunchIfClosed = true;
        h.Apps[2] = h.Apps[2] with { Installed = true };
        var plan = WorkspacePlanApi.Make(w, h.Displays(), h.OpenWindows(), h.ProgramExists, h.MissingPermissions());
        var figma = plan.Entries[2];
        Assert.Equal("launch", figma.Action);
        Assert.True(figma.Fallback); Assert.True(figma.Missing);
        Assert.Equal("Old Monitor", figma.Requested);
        Assert.Equal("Built-in Retina Display", figma.Display!.Name);                 // the main one
        Assert.Equal(new[] { "Old Monitor" }, plan.MissingDisplays());
        Assert.Equal(new RectD(0, 25, 1440, 800), figma.Rect);
    }

    [Fact]
    public void AFrameThatHungOverTheEdgeIsClamped()
    {
        var h = Fake();
        var w = Morning(h);
        w.Items[0].Frame = new FrameFraction(0.8, 0, 0.5, 1);
        var plan = WorkspacePlanApi.Make(w, h.Displays(), h.OpenWindows(), h.ProgramExists, h.MissingPermissions());
        Assert.True(plan.Entries[0].Clamped);
        Assert.Equal(new RectD(720, 25, 720, 800), plan.Entries[0].Rect);
    }

    [Fact]
    public void NoDisplaysMeansSkippedAsAProblem_AndOtherPlatformItemsAreSkippedQuietly()
    {
        var h = Fake();
        var plan = WorkspacePlanApi.Make(Morning(h), new List<WorkspaceDisplay>(), h.OpenWindows(), h.ProgramExists, h.MissingPermissions());
        Assert.Equal(WorkspaceReason.NoDisplays, plan.Entries[0].Reason);
        var other = WorkspacePlanApi.Make(h.List.First(x => x.Name == "Other platform"), h.Displays(), h.OpenWindows(), h.ProgramExists, h.MissingPermissions());
        Assert.Equal(new[] { WorkspaceReason.NoTarget, null }, other.Entries.Select(e => e.Reason));
        Assert.Equal("Pages has no Windows app", other.Entries[0].Note);
        Assert.Equal("launch", other.Entries[1].Action);
    }

    [Fact]
    public void ShowAddsTheTargetPlaceAndResolvedDisplay()
    {
        var h = Fake();
        var j = WorkspaceApi.ShowJson(Morning(h), h.Displays());
        var safari = (JsonObject)((JsonArray)j["items"]!)[0]!;
        Assert.Equal(@"C:\Program Files\Edge\msedge.exe", safari["hereTarget"]!.GetValue<string>());
        Assert.Equal("Left half", safari["placeWords"]!.GetValue<string>());
        Assert.Equal("left-half", safari["layout"]!.GetValue<string>());
        Assert.Equal(1, safari["resolved"]!["display"]!["index"]!.GetValue<int>());
        Assert.Equal("pixels", safari["resolved"]!["unit"]!.GetValue<string>());
        Assert.Equal(new[] { "Old Monitor" }, ((JsonArray)j["missingDisplays"]!).Select(x => x!.GetValue<string>()));
        Assert.Equal(3, j["displayCount"]!.GetValue<int>());
    }

    // ---- export and import

    private static JsonObject ExportAll(FakeWorkspacesHost h, bool sensitive) => WorkspaceImportExport.ExportFile(h.List, sensitive, "9.9.9", "windows", "2026-10-27T09:00:00+11:00");

    [Fact]
    public void ExportRedactsTitleRulesUnlessAsked()
    {
        var h = Fake();
        var redacted = ExportAll(h, false);
        Assert.True(redacted["redacted"]!.GetValue<bool>()); Assert.False(redacted["containsSensitive"]!.GetValue<bool>());
        var mail = (JsonObject)((JsonArray)((JsonObject)((JsonArray)redacted["items"]!)[0]!)["items"]!)[1]!;
        Assert.True(mail.ContainsKey("titleContains")); Assert.Null(mail["titleContains"]);
        Assert.Equal("titleContains", mail["_redacted"]![0]!.GetValue<string>());
        var full = ExportAll(h, true);
        Assert.True(full["containsSensitive"]!.GetValue<bool>());
        var mail2 = (JsonObject)((JsonArray)((JsonObject)((JsonArray)full["items"]!)[0]!)["items"]!)[1]!;
        Assert.Equal("Inbox", mail2["titleContains"]!.GetValue<string>());
    }

    [Fact]
    public void ImportRoundTripsAndAppliesTheConflictPolicies()
    {
        var h = Fake();
        var file = ExportAll(h, true);
        var skip = WorkspaceImportExport.Plan(file, h.List, "skip", false, NewId, "t");
        Assert.All(skip.Entries, e => Assert.Equal("skip", e.Action));
        Assert.False(skip.Changes);

        var replace = WorkspaceImportExport.Plan(file, h.List, "replace", false, NewId, "t");
        Assert.Equal(4, replace.Replaced.Count);
        Assert.Equal(4, replace.Result.Count);
        Assert.All(replace.Result.Zip(h.List), p => Assert.True(WorkspaceApi.Same(p.First, p.Second)));

        var rename = WorkspaceImportExport.Plan(file, h.List, "rename", false, NewId, "t");
        Assert.Equal(8, rename.Result.Count);
        Assert.Equal("Morning setup 2", rename.Entries[0].NewName);
        Assert.NotEqual(rename.Result[4].Id, h.List[0].Id);
        Assert.Equal(8, rename.Result.Select(w => w.Id).Distinct().Count());
        Assert.Equal(4, rename.Summary()["rename"]!.GetValue<int>());

        var into = WorkspaceImportExport.Plan(file, new List<Workspace>(), "skip", false, NewId, "t");
        Assert.Equal(4, into.Summary()["create"]!.GetValue<int>());
        Assert.True(into.Entries.First(e => e.Name == "Other platform").NoTargetHere == false);
    }

    [Fact]
    public void RedactedItemsAreRefusedUnlessAllowed_AndNeverOverwriteWhatIsThere()
    {
        var h = Fake();
        var file = ExportAll(h, false);
        var refused = Assert.Throws<ApiFailure>(() => WorkspaceImportExport.Plan(file, h.List, "replace", false, NewId, "t")).Failure;
        Assert.Equal(ErrorCode.ValidationFailed, refused.Code);
        var ok = WorkspaceImportExport.Plan(file, h.List, "replace", true, NewId, "t");
        Assert.Equal("Inbox", ok.Result.First(w => w.Name == "Morning setup").Items[1].TitleContains);        // kept from what was there
        var fresh = WorkspaceImportExport.Plan(file, new List<Workspace>(), "skip", true, NewId, "t");
        Assert.Null(fresh.Result.First(w => w.Name == "Morning setup").Items[1].TitleContains);              // imports empty
    }

    [Fact]
    public void ImportReportsAMalformedItemAndAnythingThatIsNotAnExport()
    {
        var h = Fake();
        var file = ExportAll(h, true);
        ((JsonArray)file["items"]!).Add(JsonValue.Create(7));
        var plan = WorkspaceImportExport.Plan(file, new List<Workspace>(), "skip", false, NewId, "t");
        Assert.Equal(1, plan.Summary()["invalid"]!.GetValue<int>());
        Assert.Equal(4, plan.Result.Count);
        Assert.Equal(ErrorCode.ValidationFailed, Assert.Throws<ApiFailure>(() => WorkspaceImportExport.Plan(JsonNode.Parse("{\"format\":\"x\",\"items\":[]}"), h.List, "skip", false, NewId, "t")).Failure.Code);
        Assert.Equal(ErrorCode.ValidationFailed, Assert.Throws<ApiFailure>(() => WorkspaceImportExport.Plan(JsonValue.Create(3), h.List, "skip", false, NewId, "t")).Failure.Code);
    }

    // ---- item edits

    [Fact]
    public void ItemFieldsAreParsedStrictly()
    {
        Assert.Equal(ErrorCode.InvalidArgument, Assert.Throws<ApiFailure>(() => WorkspaceItemEdits.Parse((JsonObject)JsonNode.Parse("{\"display\":1}")!, false)).Failure.Code);
        Assert.Equal(ErrorCode.ValidationFailed, Assert.Throws<ApiFailure>(() => WorkspaceItemEdits.Parse((JsonObject)JsonNode.Parse("{\"launchTimeoutSeconds\":500}")!, false)).Failure.Code);
        Assert.Equal(ErrorCode.InvalidArgument, Assert.Throws<ApiFailure>(() => WorkspaceItemEdits.Parse((JsonObject)JsonNode.Parse("{\"layout\":\"left-half\",\"frame\":\"0,0,1,1\"}")!, false)).Failure.Code);
        Assert.Equal(ErrorCode.InvalidArgument, Assert.Throws<ApiFailure>(() => WorkspaceItemEdits.Parse(new JsonObject(), false)).Failure.Code);
        Assert.Equal(ErrorCode.InvalidArgument, Assert.Throws<ApiFailure>(() => WorkspaceItemEdits.Parse((JsonObject)JsonNode.Parse("{\"layout\":\"left-half\"}")!, true)).Failure.Code);
    }

    [Fact]
    public void ApplyingPlaceAndOptions_AndMovingItems()
    {
        var h = Fake();
        var item = Morning(h).Items[3];                         // Terminal: no frame
        var f = WorkspaceItemEdits.Parse((JsonObject)JsonNode.Parse("{\"display\":\"2\",\"titleContains\":\" zsh \",\"minimised\":true}")!, false);
        var o = WorkspaceItemEdits.Apply(f, item, h.Displays());
        Assert.Equal("Studio Display", o.Display!.Name);
        Assert.Equal(new FrameFraction(0, 0, 1, 1), o.Frame);               // a display with no place yet fills it
        Assert.Equal("zsh", o.TitleContains); Assert.True(o.Minimised);
        var l = WorkspaceItemEdits.Apply(WorkspaceItemEdits.Parse((JsonObject)JsonNode.Parse("{\"layout\":\"just-open\"}")!, false), o, h.Displays());
        Assert.Null(l.Frame);
        var ids = Morning(h).Items;
        var moved = WorkspaceItemEdits.Move(ids, ids[0].Id!, 3)!;
        Assert.Equal(new[] { "Mail", "Figma", "Safari", "Terminal", "Slack" }, moved.Select(i => i.AppName));
        Assert.Null(WorkspaceItemEdits.Move(ids, ids[0].Id!, 6));
        Assert.Null(WorkspaceItemEdits.Move(ids, ids[0].Id!, 0));
    }

    // ---- results, events

    [Fact]
    public void ARunIsPartialWhenSomethingFailedOrWasSkippedForAProblem_NotForWhatTheWorkspaceAsked()
    {
        WorkspaceRunItemResult R(string o, string? reason = null, string? note = null) => new(o, note, reason);
        Assert.Equal("ok", WorkspaceRunResults.Status(new[] { R("moved"), R("skipped", WorkspaceReason.NoTarget), R("skipped", WorkspaceReason.NotRunningLaunchOff), R("unchanged", WorkspaceReason.NoPlaceSaved) }));
        Assert.Equal("partial", WorkspaceRunResults.Status(new[] { R("moved"), R("failed") }));
        Assert.Equal("partial", WorkspaceRunResults.Status(new[] { R("skipped", WorkspaceReason.NotInstalled) }));
        Assert.Equal("partial", WorkspaceRunResults.Status(new[] { R("skipped", WorkspaceReason.FullScreen) }));
        Assert.Equal("Launched 1, moved 2, skipped 1: Foo has no Windows app",
            WorkspaceRunResults.Summary(new[] { R("launched"), R("moved"), R("moved"), R("skipped", WorkspaceReason.NoTarget, "Foo has no Windows app") }));
        Assert.Equal("Failed 3: a; b and 1 more", WorkspaceRunResults.Summary(new[] { R("failed", null, "a"), R("failed", null, "b"), R("failed", null, "c") }));
        Assert.Equal("Nothing to do", WorkspaceRunResults.Summary(Array.Empty<WorkspaceRunItemResult>()));
        var counts = WorkspaceRunResults.Counts(new[] { R("moved"), R("moved"), R("failed") });
        Assert.Equal(2, counts["moved"]); Assert.Equal(1, counts["failed"]);
    }

    [Fact]
    public void StepResultsMapToTheApisOutcomes()
    {
        var displays = Fake().Displays();
        var placed = WorkspacesHostPartConvert(new StepResult("Safari", StepOutcome.Moved, null, null, null, 77, new RectD(0, 25, 720, 800), 1), displays);
        Assert.Equal("moved", placed.Outcome); Assert.Equal("w77", placed.WindowId); Assert.Equal(displays[1].Id, placed.DisplayId); Assert.Equal(new RectD(0, 25, 720, 800), placed.Rect);
        Assert.Equal("failed", WorkspacesHostPartConvert(new StepResult("A", StepOutcome.Skipped, "x", "no-window-in-time", "timeout"), displays).Outcome);
        Assert.Equal("unchanged", WorkspacesHostPartConvert(new StepResult("A", StepOutcome.Skipped, "A has no place saved", WorkspaceReason.NoPlaceSaved), displays).Outcome);
        Assert.Equal("skipped", WorkspacesHostPartConvert(new StepResult("A", StepOutcome.Skipped, "x", WorkspaceReason.NoTarget), displays).Outcome);
    }

    // The conversion lives in the app project (it needs Windows); the same rules, restated, so the table above is pinned here too.
    private static WorkspaceRunItemResult WorkspacesHostPartConvert(StepResult r, IReadOnlyList<WorkspaceDisplay> displays)
    {
        var outcome = r.Outcome switch { StepOutcome.Launched => "launched", StepOutcome.Moved => "moved", _ => r.ErrorCode != null ? "failed" : r.Reason == WorkspaceReason.NoPlaceSaved ? "unchanged" : "skipped" };
        var displayId = r.DisplayIndex is { } i ? displays.FirstOrDefault(d => d.Info.Index == i)?.Id : null;
        return new WorkspaceRunItemResult(outcome, r.Note, r.Reason, r.ErrorCode, r.Handle is { } h ? "w" + h : null, displayId, r.Frame);
    }

    [Fact]
    public void ChangeEventsAreWorkedOutFromTwoLists()
    {
        var a = Fake().List;
        var b = WorkspaceApi.Copy(a);
        Assert.Empty(WorkspaceChangeEvents.Diff(a, b));
        b[0].Name = "Morning setup!";
        b[1].Items.Clear();
        b.RemoveAt(2);
        b.Add(new Workspace { Id = "N", Name = "New" });
        var d = WorkspaceChangeEvents.Diff(a, b);
        Assert.Equal(new[] { "rename:Morning setup!", "update:Mornings, quiet", "create:New", "delete:Evening" }, d.Select(c => c.Action + ":" + c.Name));
        var c2 = WorkspaceApi.Copy(a); (c2[0], c2[1]) = (c2[1], c2[0]);
        var r = WorkspaceChangeEvents.Diff(a, c2);
        Assert.Single(r); Assert.Equal("reorder", r[0].Action);
    }

    [Fact]
    public void ItemsWithoutAnIdGetTheSameOneEveryTime()
    {
        var w = new Workspace { Id = "W1", Name = "x", Items = { new WorkspaceItem { AppName = "A" }, new WorkspaceItem { AppName = "B" } } };
        var one = WorkspaceApi.WithIds(new[] { w }); var two = WorkspaceApi.WithIds(new[] { w });
        Assert.Equal(one[0].Items[0].Id, two[0].Items[0].Id);
        Assert.NotEqual(one[0].Items[0].Id, one[0].Items[1].Id);
        Assert.Null(w.Items[0].Id);                                    // the original is untouched
    }

    // ---- through the router, with the fake host

    private static (V2Fixture F, FakeWorkspacesHost H) Rig(Action<JsonObject>? tweak = null)
    {
        var f = new V2Fixture(withTestModule: false);
        var section = Section();
        tweak?.Invoke(section);
        var h = new FakeWorkspacesHost(section);
        h.Changed = () => f.Runtime.Revision.Bump();
        f.Host.With<IWorkspacesHost>(h);
        return (f, h);
    }

    [Fact]
    public async Task ListShowAndPlanThroughTheRouter()
    {
        var (f, _) = Rig();
        var (res, body) = await f.Call("GET", "/v2/workspaces");
        Assert.Equal(200, res.Status);
        Assert.Equal(new[] { "Evening", "Morning setup", "Mornings, quiet", "Other platform" }, ((JsonArray)body!["data"]!["items"]!).Select(i => i!["name"]!.GetValue<string>()));
        var (_, show) = await f.Call("GET", "/v2/workspaces/Morning%20s");
        Assert.Equal("prefix", show!["meta"]!["matched"]!.GetValue<string>());
        var (a, amb) = await f.Call("GET", "/v2/workspaces/Morning");
        Assert.Equal(409, a.Status); Assert.Equal("ambiguous", V2Fixture.Code(amb));
        var (_, plan) = await f.Call("GET", "/v2/workspaces/Morning%20setup/plan");
        Assert.Equal(1, plan!["data"]!["counts"]!["move"]!.GetValue<int>());
        var (_, dry) = await f.Call("POST", "/v2/workspaces/Morning%20setup/run?dryRun=true", new JsonObject());
        Assert.True(dry!["data"]!["dryRun"]!.GetValue<bool>());
    }

    [Fact]
    public async Task CreateDuplicateRenameDeleteWithEventsAndConfirmation()
    {
        var (f, h) = Rig();
        var (c, made) = await f.Call("POST", "/v2/workspaces", new JsonObject { ["name"] = "Evening" });
        Assert.Equal(201, c.Status);
        Assert.Equal("Evening 2", made!["data"]!["workspace"]!["name"]!.GetValue<string>());
        Assert.Contains("exists", made["meta"]!["warnings"]![0]!.GetValue<string>());
        var (_, dup) = await f.Call("POST", "/v2/workspaces/Evening%202/duplicate", new JsonObject { ["name"] = "Copy" });
        Assert.Equal("Copy", dup!["data"]!["workspace"]!["name"]!.GetValue<string>());
        var (_, ren) = await f.Call("PATCH", "/v2/workspaces/Copy", new JsonObject { ["name"] = "Night" });
        Assert.Equal("Renamed Copy to Night", ren!["data"]!["message"]!.GetValue<string>());
        var (d1, denied) = await f.Call("DELETE", "/v2/workspaces/Night");
        Assert.Equal(428, d1.Status);
        Assert.Contains("Deletes the workspace Night", denied!["error"]!["details"]!["effects"]![0]!.GetValue<string>());
        Assert.Contains(h.List, w => w.Name == "Night");
        var (d2, gone) = await f.Call("DELETE", "/v2/workspaces/Night?confirm=true");
        Assert.Equal(200, d2.Status);
        Assert.Equal("Deleted Night", h.LastUndo);
        Assert.DoesNotContain(h.List, w => w.Name == "Night");
        var events = f.Runtime.Events;
        using var sub = events.Open(1, EventFilter.All)!;
        var actions = sub.Replay.Where(e => e.Type == "workspace.changed").Select(e => e.Data["action"]!.GetValue<string>() + ":" + e.Data["name"]!.GetValue<string>()).ToList();
        Assert.Equal(new[] { "create:Evening 2", "create:Copy", "rename:Night", "delete:Night" }, actions);
    }

    [Fact]
    public async Task IfMatchGuardsAnUpdate()
    {
        var (f, _) = Rig();
        var (g, _) = await f.Call("GET", "/v2/workspaces/Evening");
        var stale = g.Headers["ETag"];
        await f.Call("PATCH", "/v2/workspaces/Evening", new JsonObject { ["name"] = "Dusk" });
        var (r, body) = await f.Call("PATCH", "/v2/workspaces/Dusk", new JsonObject { ["name"] = "Dawn" }, headers: new() { ["If-Match"] = stale });
        Assert.Equal(412, r.Status); Assert.Equal("conflict", V2Fixture.Code(body));
    }

    [Fact]
    public async Task ItemsCanBeAddedChangedMovedAndRemoved()
    {
        var (f, h) = Rig();
        var (a, added) = await f.Call("POST", "/v2/workspaces/Evening/items", new JsonObject { ["app"] = "Safari", ["display"] = "2", ["layout"] = "right-half" });
        Assert.Equal(201, a.Status);
        Assert.Equal("Safari", added!["data"]!["item"]!["appName"]!.GetValue<string>());
        Assert.Equal(1, added["data"]!["position"]!.GetValue<int>());
        var (_, set) = await f.Call("PATCH", "/v2/workspaces/Evening/items/Safari", new JsonObject { ["layout"] = "top-left", ["launchTimeoutSeconds"] = 30 });
        Assert.Equal(30, set!["data"]!["item"]!["launchTimeoutSeconds"]!.GetValue<double>());
        await f.Call("POST", "/v2/workspaces/Evening/items", new JsonObject { ["app"] = "Mail" });
        var (_, mv) = await f.Call("POST", "/v2/workspaces/Evening/items/Mail/move", new JsonObject { ["to"] = 1 });
        Assert.Equal(1, mv!["data"]!["position"]!.GetValue<int>());
        var (bad, badBody) = await f.Call("POST", "/v2/workspaces/Evening/items/Mail/move", new JsonObject { ["to"] = 9 });
        Assert.Equal(422, bad.Status);
        var (_, rm) = await f.Call("DELETE", "/v2/workspaces/Evening/items/Safari");
        Assert.Equal("Removed Safari from Evening", h.LastUndo);
        Assert.Single(h.List.First(w => w.Name == "Evening").Items);
        var (nf, _) = await f.Call("POST", "/v2/workspaces/Evening/items", new JsonObject { ["app"] = "NoSuchApp" });
        Assert.Equal(404, nf.Status);
    }

    [Fact]
    public async Task RunIsAJobWithPerItemResults()
    {
        var (f, _) = Rig();
        var (r, body) = await f.Call("POST", "/v2/workspaces/Morning%20setup/run?wait=5", new JsonObject());
        Assert.Equal(200, r.Status);
        var data = (JsonObject)body!["data"]!;
        Assert.Equal("succeeded", data["state"]!.GetValue<string>());
        Assert.Equal("partial", data["result"]!["status"]!.GetValue<string>());            // Slack is not installed
        Assert.Equal(new[] { "moved", "launched", "launched", "unchanged", "skipped" }, ((JsonArray)data["result"]!["items"]!).Select(i => i!["outcome"]!.GetValue<string>()));
        Assert.Equal(1, data["result"]!["counts"]!["moved"]!.GetValue<int>());
        Assert.Equal("workspace", data["target"]!["kind"]!.GetValue<string>());
    }

    [Fact]
    public async Task CancelStopsBeforeTheNextItem_AndTheRestAreReportedStopped()
    {
        var (f, h) = Rig(s => ((JsonObject)s["run"]!)["holdAfter"] = 1);
        var (r, body) = await f.Call("POST", "/v2/workspaces/Morning%20setup/run", new JsonObject());
        Assert.Equal(202, r.Status);
        var id = body!["data"]!["jobId"]!.GetValue<string>();
        Assert.Equal("running", body["data"]!["state"]!.GetValue<string>());
        var (_, status) = await f.Call("GET", "/v2/workspaces:status");
        Assert.True(status!["data"]!["running"]!.GetValue<bool>());
        var (b, busy) = await f.Call("POST", "/v2/workspaces/Mornings,%20quiet/run", new JsonObject());
        Assert.Equal(409, b.Status);
        var (_, c) = await f.Call("POST", "/v2/workspaces:cancel", new JsonObject());
        Assert.True(c!["data"]!["cancelled"]!.GetValue<bool>());
        var (_, done) = await f.Call("GET", $"/v2/jobs/{id}/wait?timeout=5");
        var data = (JsonObject)done!["data"]!;
        Assert.Equal("cancelled", data["state"]!.GetValue<string>());
        Assert.Equal(new[] { "moved", "stopped", "stopped", "stopped", "stopped" }, ((JsonArray)data["result"]!["items"]!).Select(i => i!["outcome"]!.GetValue<string>()));
        h.Background?.Join(2000);
        var (_, none) = await f.Call("POST", "/v2/workspaces:cancel", new JsonObject());
        Assert.False(none!["data"]!["cancelled"]!.GetValue<bool>());
    }

    [Fact]
    public async Task ImportNeedsConfirmationOnlyWhenItReplaces()
    {
        var (f, h) = Rig();
        var file = ExportAll(h, true);
        var (c0, _) = await f.Call("POST", "/v2/workspaces:import", new JsonObject { ["file"] = file.DeepClone(), ["onConflict"] = "skip" });
        Assert.Equal(200, c0.Status);
        var (c1, need) = await f.Call("POST", "/v2/workspaces:import", new JsonObject { ["file"] = file.DeepClone(), ["onConflict"] = "replace" });
        Assert.Equal(428, c1.Status);
        Assert.Contains("Replaces 4 existing workspaces", need!["error"]!["details"]!["effects"]![0]!.GetValue<string>());
        var (c2, ok) = await f.Call("POST", "/v2/workspaces:import", new JsonObject { ["file"] = file.DeepClone(), ["onConflict"] = "replace", ["confirm"] = true });
        Assert.Equal(200, c2.Status);
        Assert.Equal(4, ok!["data"]!["summary"]!["replace"]!.GetValue<int>());
        var (c3, _) = await f.Call("POST", "/v2/workspaces:import", new JsonObject { ["file"] = file.DeepClone(), ["onConflict"] = "replace" }, Channel.Link);
        Assert.Equal(403, c3.Status);
    }

    [Fact]
    public async Task ExportOfASensitiveFileIsGuarded_AndAWorkspaceWithACommaInItsNameWorks()
    {
        var (f, _) = Rig();
        var (a, _) = await f.Call("GET", "/v2/workspaces:export?includeSensitive=true", null, Channel.Link);
        Assert.Equal(403, a.Status);
        var (b, one) = await f.Call("GET", "/v2/workspaces:export?ids=Mornings,%20quiet");
        Assert.Equal(200, b.Status);
        Assert.Single((JsonArray)one!["data"]!["items"]!);
        var (_, two) = await f.Call("GET", "/v2/workspaces:export?ids=Evening,Other%20platform");
        Assert.Equal(2, ((JsonArray)two!["data"]!["items"]!).Count);
    }

    [Fact]
    public async Task CaptureListsAndSavesOpenWindows()
    {
        var (f, h) = Rig();
        var (_, list) = await f.Call("GET", "/v2/workspaces:capture");
        Assert.Equal(3, ((JsonArray)list!["data"]!["items"]!).Count);
        Assert.Equal("w4182", list["data"]!["items"]![0]!["id"]!.GetValue<string>());
        var (c, made) = await f.Call("POST", "/v2/workspaces:capture", new JsonObject { ["name"] = "Review", ["apps"] = new JsonArray("Terminal") });
        Assert.Equal(201, c.Status);
        Assert.Equal(2, ((JsonArray)made!["data"]!["workspace"]!["items"]!).Count);
        var (n, _) = await f.Call("POST", "/v2/workspaces:capture", new JsonObject { ["name"] = "None" });
        Assert.Equal(400, n.Status);
        var (e, _) = await f.Call("POST", "/v2/workspaces:capture", new JsonObject { ["windows"] = new JsonArray("w1") });
        Assert.Equal(404, e.Status);
        Assert.Contains(h.List, w => w.Name == "Review");
    }
}
