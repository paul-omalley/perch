using System.Text;
using System.Text.Json.Nodes;
using Perch.Core.Catalog;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>The pure parts of the windows area (contract section 9): display ids, window ids, display refs, window targeting, the action table and layout geometry.</summary>
public class WindowsAreaTests
{
    private static readonly WRect D1 = new(0, 0, 1512, 982), D1Usable = new(0, 25, 1512, 957), D2 = new(1512, 0, 2560, 1440), D2Usable = new(1512, 0, 2560, 1415);

    private static List<NumberedDisplay> Displays() => DisplayCatalog.Number(new[]
    {
        DisplayRecord.Make("5a1f0c9e-7b3d-4e21-8c64-2f9d1b0a7e55", "DELL U2720Q", false, D2, D2Usable),
        DisplayRecord.Make("37d8832a-2d66-02ca-b9f7-8f30a301b230", "Built-in Retina Display", true, D1, D1Usable, 2),
    });

    private static WindowRecord W(string id, string app, string title, WRect frame, string? bundle = null, bool minimised = false, bool ordinary = true) =>
        new() { Id = id, AppName = app, BundleId = bundle ?? "com.example." + app, Title = title, Frame = frame, Minimised = minimised, Ordinary = ordinary };

    private static List<WindowRecord> Desk() => new()
    {
        W("w101", "Safari", "Perch", new(0, 25, 900, 700)),
        W("w102", "Safari", "Docs - Reference", new(100, 100, 800, 600)),
        W("w103", "Terminal", "zsh", new(1612, 100, 1000, 700)),
        W("w105", "Mail", "Inbox", new(50, 50, 700, 500), minimised: true),
        W("w106", "Safari", "Palette", new(300, 300, 200, 150), ordinary: false),
        W("w108", "TextEdit", "Untitled", new(2400, 300, 640, 480)),
    };

    private static ResolvedWindow Resolve(TargetSpec t, string? front = "w101", bool fuzzy = false) => WindowTargeting.Resolve(t, Desk(), Displays(), front, fuzzy);
    private static Failure Fails(Action a) => Assert.Throws<ApiFailure>(a).Failure;

    // ---- ids

    [Fact]
    public void WindowsDisplayIdsAreStableAndShapedLikeTheContract()
    {
        var a = DisplayIds.Windows(@"\\?\DISPLAY#DELA0A4#5&1234&0&UID4352#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}");
        Assert.Equal(a, DisplayIds.Windows(@"\\?\DISPLAY#DELA0A4#5&1234&0&UID4352#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}"));
        Assert.NotEqual(a, DisplayIds.Windows(@"\\?\DISPLAY#DELA0A4#5&1234&0&UID4353#{e6f07b5f-ee97-4a90-b076-33f57bf4eaa7}"));
        Assert.Matches("^d-[0-9a-f]{12}$", a);
    }

    [Fact] public void MacDisplayIdsAreLowerCaseUuids() => Assert.Equal("37d8832a-2d66-02ca-b9f7-8f30a301b230", DisplayIds.Mac(" 37D8832A-2D66-02CA-B9F7-8F30A301B230 "));

    [Theory]
    [InlineData("w4182", "w4182")] [InlineData("4182", "w4182")] [InlineData("W4182", "w4182")] [InlineData(" w007 ", "w7")]
    [InlineData("", null)] [InlineData("w", null)] [InlineData("Safari", null)] [InlineData("w12a", null)] [InlineData("1234567890123456789", null)]
    public void WindowIdsNormalise(string text, string? expected) => Assert.Equal(expected, WindowIds.Normalise(text));

    // ---- displays

    [Fact]
    public void DisplaysAreNumberedLeftToRight()
    {
        var d = Displays();
        Assert.Equal(new[] { 1, 2 }, d.Select(x => x.Index));
        Assert.Equal("Built-in Retina Display", d[0].Record.Name);
    }

    [Fact]
    public void ADisplayHoldsMostOfAWindowOrTheNearestWhenNoneOverlaps()
    {
        var d = Displays();
        Assert.Equal(1, DisplayCatalog.Holding(new WRect(100, 100, 500, 500), d)!.Index);
        Assert.Equal(2, DisplayCatalog.Holding(new WRect(1400, 100, 500, 500), d)!.Index);       // 112 px on the first, 388 on the second
        Assert.Equal(2, DisplayCatalog.Holding(new WRect(9000, 100, 100, 100), d)!.Index);       // nowhere: the nearest
        Assert.Null(DisplayCatalog.Holding(new WRect(0, 0, 1, 1), new List<NumberedDisplay>()));
    }

    [Theory]
    [InlineData("main", 1)] [InlineData("Primary", 1)] [InlineData("2", 2)] [InlineData("1", 1)]
    [InlineData("37D8832A-2D66-02CA-B9F7-8F30A301B230", 1)] [InlineData("dell u2720q", 2)] [InlineData("Built", 1)]
    public void DisplayRefsResolve(string text, int index) => Assert.Equal(index, DisplayCatalog.Resolve(text, Displays()).Display.Index);

    [Fact]
    public void DisplayRefsReportHowTheyMatched()
    {
        Assert.Equal("id", DisplayCatalog.Resolve("5a1f0c9e-7b3d-4e21-8c64-2f9d1b0a7e55", Displays()).Matched);
        Assert.Equal("name", DisplayCatalog.Resolve("DELL U2720Q", Displays()).Matched);
        Assert.Equal("prefix", DisplayCatalog.Resolve("DELL", Displays()).Matched);
        Assert.Null(DisplayCatalog.Resolve("2", Displays()).Matched);
    }

    [Fact]
    public void DisplayRefsFailTheWayTheContractSays()
    {
        Assert.Equal(ErrorCode.NotFound, Fails(() => DisplayCatalog.Resolve("3", Displays())).Code);
        Assert.Equal(ErrorCode.NotFound, Fails(() => DisplayCatalog.Resolve("Retina", Displays())).Code);                 // contains needs fuzzy
        Assert.Equal(1, DisplayCatalog.Resolve("Retina", Displays(), fuzzy: true).Display.Index);
        Assert.Equal(ErrorCode.InvalidArgument, Fails(() => DisplayCatalog.Resolve("  ", Displays())).Code);
        var two = DisplayCatalog.Number(new[] { DisplayRecord.Make("a", "Monitor", true, D1), DisplayRecord.Make("b", "Monitor", false, D2) });
        Assert.Equal(ErrorCode.Ambiguous, Fails(() => DisplayCatalog.Resolve("Monitor", two)).Code);
        Assert.Equal(ErrorCode.NotFound, Fails(() => DisplayCatalog.Resolve("1", Array.Empty<NumberedDisplay>())).Code);
    }

    [Fact]
    public void AMonitorCalledTwoBeatsTheNumberTwo()
    {
        var d = DisplayCatalog.Number(new[] { DisplayRecord.Make("a", "2", false, D1), DisplayRecord.Make("b", "Other", true, D2) });
        Assert.Equal("a", DisplayCatalog.Resolve("2", d).Display.Id);
    }

    // ---- target parsing

    private static Dictionary<string, string> NoQuery => new();

    [Fact]
    public void TargetComesFromTheBodyAndTheQueryAndTheBodyWins()
    {
        var t = TargetSpec.Parse(JsonNode.Parse("""{"target":{"app":"Notes","window":103}}""")!.AsObject(), new Dictionary<string, string> { ["app"] = "Terminal", ["title"] = "zsh" });
        Assert.Equal(new TargetSpec(Window: "103", App: "Notes", Title: "zsh"), t);
        Assert.True(TargetSpec.Parse(new JsonObject(), NoQuery).IsEmpty);
    }

    [Theory]
    [InlineData("""{"target":"Safari"}""", "wrong-type")]
    [InlineData("""{"target":{"colour":"red"}}""", "unknown-member")]
    [InlineData("""{"target":{"app":" "}}""", "empty-ref")]
    [InlineData("""{"target":{"app":true}}""", "wrong-type")]
    public void BadTargetsAreInvalidArguments(string body, string reason)
    {
        var f = Fails(() => TargetSpec.Parse(JsonNode.Parse(body)!.AsObject(), NoQuery));
        Assert.Equal(ErrorCode.InvalidArgument, f.Code);
        Assert.Equal(reason, f.Details!["reason"]!.GetValue<string>());
    }

    [Fact] public void AnEmptyQueryTargetIsRefused() => Assert.Equal("empty-ref", Fails(() => TargetSpec.Parse(new JsonObject(), new Dictionary<string, string> { ["app"] = "" })).Details!["reason"]!.GetValue<string>());

    // ---- window targeting

    [Fact] public void NoTargetIsTheFrontWindow() { var r = Resolve(new TargetSpec()); Assert.Equal(("w101", "front"), (r.Window.Id, r.Matched)); }

    [Fact]
    public void NoFrontWindowIsNotFound()
    {
        Assert.Equal(ErrorCode.NotFound, Fails(() => Resolve(new TargetSpec(), front: null)).Code);
        Assert.Equal(ErrorCode.NotFound, Fails(() => Resolve(new TargetSpec(), front: "w999")).Code);
    }

    [Fact]
    public void AWindowIdWinsAndMayBeAnyWindow()
    {
        var r = Resolve(new TargetSpec(Window: "w106", App: "Terminal"));
        Assert.Equal(("w106", "window"), (r.Window.Id, r.Matched));
        Assert.Equal("w103", Resolve(new TargetSpec(Window: "103")).Window.Id);
        Assert.Equal(ErrorCode.NotFound, Fails(() => Resolve(new TargetSpec(Window: "w999"))).Code);
    }

    [Fact]
    public void WindowTextThatIsNotAnIdIsATitle()
    {
        var r = Resolve(new TargetSpec(Window: "ZSH"));
        Assert.Equal(("w103", "title"), (r.Window.Id, r.Matched));
        var f = Fails(() => Resolve(new TargetSpec(Window: "Nothing like it")));
        Assert.Equal(ErrorCode.NotFound, f.Code);
        Assert.Contains("read as part of a title", f.Hint);
    }

    [Fact]
    public void AnAppGivesItsFrontWindowOrOneByTitle()
    {
        var r = Resolve(new TargetSpec(App: "Safari"));
        Assert.Equal(("w101", "app-front"), (r.Window.Id, r.Matched));          // the palette is not an ordinary window
        r = Resolve(new TargetSpec(App: "safari", Title: "DOCS"));
        Assert.Equal(("w102", "app-title"), (r.Window.Id, r.Matched));
        Assert.Equal("w103", Resolve(new TargetSpec(App: "com.example.Terminal")).Window.Id);
    }

    [Fact]
    public void ATitleThatFitsTwoWindowsIsAmbiguousWithCandidates()
    {
        var f = Fails(() => Resolve(new TargetSpec(App: "Safari", Title: "e")));
        Assert.Equal(ErrorCode.Ambiguous, f.Code);
        Assert.Equal(new[] { "w101", "w102" }, f.Details!["candidates"]!.AsArray().Select(c => c!["id"]!.GetValue<string>()));
        Assert.Equal(ErrorCode.NotFound, Fails(() => Resolve(new TargetSpec(App: "Safari", Title: "zzz"))).Code);
    }

    [Fact]
    public void AnAppNameThatFitsTwoAppsIsAmbiguousUnlessLongerOrExact()
    {
        Assert.Equal(ErrorCode.Ambiguous, Fails(() => Resolve(new TargetSpec(App: "Te"))).Code);
        Assert.Equal("w108", Resolve(new TargetSpec(App: "Tex")).Window.Id);
        Assert.Equal(ErrorCode.NotFound, Fails(() => Resolve(new TargetSpec(App: "ext"))).Code);
        Assert.Equal("w108", Resolve(new TargetSpec(App: "ext"), fuzzy: true).Window.Id);
        Assert.Equal(ErrorCode.NotFound, Fails(() => Resolve(new TargetSpec(App: "Nope"))).Code);
    }

    [Fact]
    public void ADisplayGivesItsFrontWindowAndNarrowsAnApp()
    {
        var r = Resolve(new TargetSpec(Display: "2"));
        Assert.Equal(("w103", "display-front"), (r.Window.Id, r.Matched));
        Assert.Equal("w101", Resolve(new TargetSpec(Display: "main")).Window.Id);
        Assert.Equal("w103", Resolve(new TargetSpec(App: "Terminal", Display: "DELL")).Window.Id);
        var f = Fails(() => Resolve(new TargetSpec(App: "Safari", Display: "2")));
        Assert.Equal(ErrorCode.NotFound, f.Code);
        Assert.Contains("Safari", f.Message);
        Assert.Equal(ErrorCode.NotFound, Fails(() => Resolve(new TargetSpec(Display: "7"))).Code);
    }

    [Fact]
    public void AnAppWithOnlyAMinimisedWindowStillGivesIt()
    {
        var r = Resolve(new TargetSpec(App: "Mail"));
        Assert.Equal("w105", r.Window.Id);
        Assert.True(r.Window.Minimised);
    }

    [Fact]
    public void AnEmptyDisplayWindowListIsNotFound()
    {
        var f = Fails(() => WindowTargeting.Resolve(new TargetSpec(Display: "1"), new List<WindowRecord>(), Displays(), null));
        Assert.Equal(ErrorCode.NotFound, f.Code);
        Assert.Contains("on that display", f.Message);
    }

    // ---- actions

    [Fact]
    public void TheTableCoversTheWholeCatalogue()
    {
        var all = ActionTable.All();
        Assert.Equal(155, all.Count);
        Assert.Equal(ActionCatalog.Entries.Select(e => e.Id), all.Select(a => a.Id));
        Assert.Equal(8, all.Count(a => !a.WindowsAvailable));
        Assert.Equal(new[] { "appExpose", "nextWindow", "previousWindow", "hideApp", "hideOthers", "toggleDock", "lookUp", "screenshotTimer" }.OrderBy(x => x), all.Where(a => !a.WindowsAvailable).Select(a => a.Id).OrderBy(x => x));
        Assert.All(all, a => Assert.True(a.MacAvailable));
    }

    [Fact]
    public void TwelveActionsCannotRunOnTheirOwn()
    {
        var no = ActionTable.All().Where(a => !a.Runnable).ToDictionary(a => a.Id, a => a.NotRunnableReason);
        Assert.Equal(12, no.Count);
        foreach (var id in new[] { "highlighter", "slowPointer", "scrollMode", "gesture", "press", "ring", "haptic" }) Assert.Equal("needs-held-button", no[id]);
        foreach (var id in new[] { "shortcut", "launch", "shell", "text" }) Assert.Equal("needs-parameter", no[id]);
        Assert.Equal("use-macro-run", no["macro"]);
        Assert.All(ActionTable.All().Where(a => !a.Runnable), a => Assert.NotEmpty(a.Parameters));
        Assert.All(ActionTable.All().Where(a => a.Runnable), a => Assert.Empty(a.Parameters));
    }

    [Fact]
    public void TargetableActionsAreTheLayoutsPlusMinimiseAndPin()
    {
        var targetable = ActionTable.All().Where(a => a.Targetable).Select(a => a.Id).ToHashSet();
        var expected = ActionTable.LayoutByAction.Keys.Append("minimise").Append("toggleAlwaysOnTop").ToHashSet();
        Assert.Equal(28, ActionTable.LayoutByAction.Count);
        Assert.Equal(expected, targetable);
        Assert.Equal(30, targetable.Count);
        Assert.All(ActionTable.LayoutByAction.Values, v => Assert.Contains(v, LayoutNames.All));
        Assert.Equal(LayoutNames.All.OrderBy(x => x), ActionTable.LayoutByAction.Values.OrderBy(x => x));
    }

    [Fact]
    public void EveryReadableAliasNamesARealAction()
    {
        Assert.All(ActionTable.Cli, kv => Assert.NotNull(ActionCatalog.Entry(kv.Key)));
        Assert.All(ActionTable.Cli, kv => Assert.StartsWith("window ", kv.Value));
        Assert.Equal(ActionTable.Cli.Count, ActionTable.Cli.Values.Distinct().Count());
        Assert.Equal("window snap left", ActionTable.All().First(a => a.Id == "snapLeft").Cli);
    }

    [Fact]
    public void ADescriptorHasTheShapeTheCasesPin()
    {
        var j = ActionTable.All().First(a => a.Id == "snapLeft").ToJson();
        Assert.Equal("guarded", j["tier"]!.GetValue<string>());
        Assert.Equal(new[] { "accessibility", "unelevated-window" }, j["needs"]!.AsArray().Select(n => n!.GetValue<string>()));
        Assert.Equal(new[] { "window", "app", "title", "display" }, j["target"]!["members"]!.AsArray().Select(n => n!.GetValue<string>()));
        var plain = ActionTable.All().First(a => a.Id == "copy").ToJson();
        Assert.Null(plain["target"]); Assert.Null(plain["cli"]); Assert.Null(plain["needs"]);
        Assert.Equal("Windows has no App Exposé equivalent", ActionTable.All().First(a => a.Id == "appExpose").ToJson()["windowsReason"]!.GetValue<string>());
    }

    [Theory]
    [InlineData("left-half", "leftHalf")] [InlineData("leftHalf", "leftHalf")] [InlineData("snapLeft", "leftHalf")] [InlineData("SNAPRIGHT", "rightHalf")]
    [InlineData("centreWindow", "centre")] [InlineData("restore-window", "restoreWindow")] [InlineData("first-two-thirds", "firstTwoThirds")] [InlineData("upside-down", null)]
    public void LayoutNamesNormalise(string text, string? expected) => Assert.Equal(expected, LayoutNames.Normalise(text));

    // ---- layout geometry (the same numbers as the Mac's WindowLayout on this display)

    private static void Near(WRect expected, WRect? actual)
    {
        Assert.NotNull(actual);
        Assert.True(Math.Abs(expected.X - actual!.Value.X) < 1e-6 && Math.Abs(expected.Y - actual.Value.Y) < 1e-6 && Math.Abs(expected.W - actual.Value.W) < 1e-6 && Math.Abs(expected.H - actual.Value.H) < 1e-6,
            $"expected {expected}, got {actual}");
    }

    [Fact]
    public void LayoutsGiveTheMacNumbers()
    {
        var cur = new WRect(100, 100, 800, 600);
        WRect? T(string l) => LayoutMath.Target(l, D1Usable, cur);
        Near(new(0, 25, 756, 957), T("leftHalf")); Near(new(756, 25, 756, 957), T("rightHalf")); Near(new(378, 25, 756, 957), T("centreHalf"));
        Near(new(0, 25, 1512, 478.5), T("topHalf")); Near(new(0, 503.5, 1512, 478.5), T("bottomHalf"));
        Near(new(0, 25, 756, 478.5), T("topLeft")); Near(new(756, 25, 756, 478.5), T("topRight")); Near(new(0, 503.5, 756, 478.5), T("bottomLeft")); Near(new(756, 503.5, 756, 478.5), T("bottomRight"));
        Near(new(0, 25, 504, 957), T("firstThird")); Near(new(504, 25, 504, 957), T("centreThird")); Near(new(1008, 25, 504, 957), T("lastThird"));
        Near(new(0, 25, 1008, 957), T("firstTwoThirds")); Near(new(252, 25, 1008, 957), T("centreTwoThirds")); Near(new(504, 25, 1008, 957), T("lastTwoThirds"));
        Near(new(0, 25, 1512, 957), T("maximise")); Near(new(37.8, 48.925, 1436.4, 909.15), T("almostMaximise"));
        Near(new(100, 25, 800, 957), T("maximiseHeight")); Near(new(356, 203.5, 800, 600), T("centre"));
        Near(new(137.8, 123.925, 724.4, 552.15), T("makeSmaller"));
        Near(new(24.4, 100, 800, 600), T("moveLeft")); Near(new(175.6, 100, 800, 600), T("moveRight")); Near(new(100, 52.15, 800, 600), T("moveUp")); Near(new(100, 147.85, 800, 600), T("moveDown"));
        Assert.Null(T("nextDisplay")); Assert.Null(T("restoreWindow")); Assert.Null(T("nonsense"));
    }

    [Fact]
    public void AWindowMovedToAnotherDisplayKeepsItsRelativePlaceAndSize()
    {
        var m = LayoutMath.Moved(new WRect(1612, 100, 1000, 700), D2Usable, D1Usable);
        Near(new(59.0625, 25 + 100.0 / 1415 * 957, 590.625, 700.0 / 1415 * 957), m);
        // Too big for the new display: it is shrunk to fit and kept inside.
        var big = LayoutMath.Moved(new WRect(1512, 0, 2560, 1415), D2Usable, D1Usable);
        Near(D1Usable, big);
        Assert.Equal(new WRect(5, 5, 5, 5), LayoutMath.Moved(new WRect(5, 5, 5, 5), new WRect(0, 0, 0, 0), D1Usable));
    }

    [Fact]
    public void RectsAreRoundedToTwoDecimalsAndParsed()
    {
        Assert.Equal(48.93, new WRect(0, 48.925, 1, 1).ToJson()["y"]!.GetValue<double>());
        Assert.Equal(new WRect(1, 2, 3, 4), WRect.Parse(JsonValue.Create("1, 2,3,4")));
        Assert.Equal(new WRect(1, 2, 3, 4), WRect.Parse(JsonNode.Parse("""{"x":1,"y":2,"width":3,"height":4}""")));
        Assert.Null(WRect.Parse(JsonValue.Create("1,2,3"))); Assert.Null(WRect.Parse(JsonValue.Create(5))); Assert.Null(WRect.Parse(null));
    }

    [Fact]
    public void DisplayChangedCarriesTheCountAndEachDisplayWithoutWindows()
    {
        var data = WindowsModule.DisplayChangedData(Displays().Select(n => n.Record));
        Assert.Equal(2, data["count"]!.GetValue<int>());
        var first = data["displays"]![0]!.AsObject();
        Assert.Equal("37d8832a-2d66-02ca-b9f7-8f30a301b230", first["id"]!.GetValue<string>());
        Assert.Equal(1, first["index"]!.GetValue<int>());
        Assert.Null(first["windows"]);
    }

    // ---- through the router: a paused Perch, and the stub

    private sealed class PausedApp : IAutomationHost
    {
        public Task<AutomationState> SnapshotAsync() => Task.FromResult(new AutomationState { Version = "9.9.9", Platform = "windows", Paused = true });
        public Task<AutomationResult> ExecuteAsync(AutomationInvocation invocation) => Task.FromResult(AutomationResult.Done("Ran " + invocation.Command));
    }

    private static async Task<(int Status, JsonObject? Body)> Call(BasicHost host, IEnumerable<IAutomationModule> modules, string method, string path, object? body = null)
    {
        var rt = V2Runtime.Create(host, modules.ToList(), new FixedClock(new DateTimeOffset(2026, 10, 27, 9, 0, 0, TimeSpan.FromHours(11))), TimeSpan.Zero);
        const string token = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
        rt.Bind(() => token, () => 47615);
        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) { ["Host"] = "127.0.0.1:47615", ["Authorization"] = "Bearer " + token };
        var bytes = Array.Empty<byte>();
        if (body != null) { bytes = Encoding.UTF8.GetBytes(System.Text.Json.JsonSerializer.Serialize(body)); headers["Content-Type"] = "application/json; charset=utf-8"; }
        var res = await rt.Router.HandleAsync(ApiRequest.From(method, path, headers, bytes));
        return (res.Status, res.Body.Length > 0 ? JsonNode.Parse(res.Body) as JsonObject : null);
    }

    [Fact]
    public async Task APausedPerchWillNotRunAnAction()
    {
        var fake = new FakeWindowsHost(); fake.DisplayList.Add(DisplayRecord.Make("a", "Main", true, D1, D1Usable)); fake.WindowList.AddRange(Desk()); fake.Front = "w101";
        var modules = AutomationModules.All().Select(m => m is WindowsModule ? new WindowsModule(fake) : m).ToList();
        var host = new BasicHost(new PausedApp(), "9.9.9");
        var (status, body) = await Call(host, modules, "POST", "/v2/actions/snapLeft/run", new { });
        Assert.Equal(409, status);
        Assert.Equal("busy", body!["error"]!["code"]!.GetValue<string>());
        Assert.Equal("Perch is paused.", body["error"]!["message"]!.GetValue<string>());
        (status, body) = await Call(host, modules, "POST", "/v2/actions/copy/run", new { });
        Assert.Equal(409, status);
        (status, body) = await Call(host, modules, "POST", "/v2/actions/snapLeft/check", new { });
        Assert.Equal(200, status);
        Assert.False(body!["data"]!["canRun"]!.GetValue<bool>());
        Assert.Equal("paused", body["data"]!["reasons"]![0]!["code"]!.GetValue<string>());
        Assert.Empty(fake.Calls);
    }

    [Fact]
    public async Task WithNoHostTheAreaIsAStubThatSaysSo()
    {
        WindowsModule.Default = null;
        var host = new BasicHost(new PausedApp(), "9.9.9");
        var (status, body) = await Call(host, AutomationModules.All(), "GET", "/v2/capabilities");
        Assert.Equal(200, status);
        Assert.False(body!["data"]!["areas"]!["windows"]!["available"]!.GetValue<bool>());
        Assert.False(body["data"]!["features"]!["windowTargeting"]!["available"]!.GetValue<bool>());
        (status, body) = await Call(host, AutomationModules.All(), "GET", "/v2/displays");
        Assert.Equal(501, status);
        Assert.Equal("unsupported-on-platform", body!["error"]!["code"]!.GetValue<string>());
    }
}
