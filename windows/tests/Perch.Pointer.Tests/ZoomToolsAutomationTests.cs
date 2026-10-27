using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Zoom, Draw and the break timer as automation commands, the self check report, and the button actions Windows can run.</summary>
public class ZoomToolsAutomationTests
{
    private static AutomationInvocation Inv(string command, params (string Key, JsonNode? Value)[] args) =>
        new(command, args.ToDictionary(a => a.Key, a => a.Value));

    [Theory]
    [InlineData("zoom.show")]
    [InlineData("draw.show")]
    [InlineData("break.start")]
    [InlineData("break.stop")]
    public void TheFourCommandsAreInTheSafeTier(string command)
    {
        Assert.Equal(AutomationSafety.Safe, Automation.SafetyOf(command));
        Assert.True(Automation.LinkMayRun(Inv(command), allowAny: false));          // a link may run them
        Assert.Null(Automation.Problem(Inv(command)));
    }

    [Fact]
    public void BreakStartTakesMinutes()
    {
        Assert.Equal(new[] { "minutes" }, Automation.Info("break.start")!.Args);
        Assert.Null(Automation.Problem(Inv("break.start", ("minutes", JsonValue.Create(5.0)))));
        Assert.Null(Automation.Problem(Inv("break.start", ("minutes", JsonValue.Create("20")))));
        Assert.Null(Automation.Problem(Inv("break.start", ("minutes", JsonValue.Create(180.0)))));
        Assert.NotNull(Automation.Problem(Inv("break.start", ("minutes", JsonValue.Create(0.0)))));
        Assert.NotNull(Automation.Problem(Inv("break.start", ("minutes", JsonValue.Create(181.0)))));
        Assert.NotNull(Automation.Problem(Inv("break.start", ("minutes", JsonValue.Create("soon")))));
        Assert.Empty(Automation.Info("zoom.show")!.Args);
        Assert.Empty(Automation.Info("break.stop")!.Args);
    }

    [Fact]
    public void TheCommandLineForms()
    {
        Assert.Equal(Inv("zoom.show"), Automation.FromArguments(new[] { "zoom", "show" }));
        Assert.Equal(Inv("draw.show"), Automation.FromArguments(new[] { "draw", "show" }));
        var start = Automation.FromArguments(new[] { "break", "start", "--minutes", "5" })!;
        Assert.Equal("break.start", start.Command);
        Assert.Equal(5, start.Number("minutes"));
        Assert.Equal("break.start", Automation.FromArguments(new[] { "break", "start" })!.Command);
        Assert.Equal("break.stop", Automation.FromArguments(new[] { "break", "stop" })!.Command);
        Assert.Equal(15, Automation.FromArguments(new[] { "break", "start", "--minutes=15" })!.Number("minutes"));
    }

    [Fact]
    public void ALinkRunsThem()
    {
        Assert.Equal("zoom.show", Automation.FromUrl("perch://zoom/show")!.Command);
        var link = Automation.FromUrl("perch://break/start?minutes=7")!;
        Assert.Equal("break.start", link.Command);
        Assert.Equal(7, link.Number("minutes"));
    }

    [Fact]
    public void TheUsageTextMentionsThem()
    {
        // The top-level help lists each feature; its own help lists the verbs (the old one-page usage is now generated from the command table).
        var table = Perch.Pointer.Core.Cli.CliTable.Default();
        foreach (var word in new[] { "zoom", "draw", "break" }) Assert.Contains(word + " ", AutomationCli.UsageText);
        Assert.Contains("show", Perch.Pointer.Core.Cli.Help.ForGroup(table, new[] { "zoom" }));
        Assert.Contains("show", Perch.Pointer.Core.Cli.Help.ForGroup(table, new[] { "draw" }));
        Assert.Contains("start", Perch.Pointer.Core.Cli.Help.ForGroup(table, new[] { "break" }));
        Assert.Contains("stop", Perch.Pointer.Core.Cli.Help.ForGroup(table, new[] { "break" }));
    }

    [Fact]
    public void ALinkForABreakOfTheWrongLengthIsRefusedBeforeItRuns()
    {
        var host = new RecordingHost();
        var notice = AutomationLinks.RunAsync("perch://break/start?minutes=900", new AutomationSwitches(), host).GetAwaiter().GetResult();
        Assert.Contains("1 to 180", notice);
        Assert.Empty(host.Ran);
        Assert.Null(AutomationLinks.RunAsync("perch://break/start?minutes=3", new AutomationSwitches(), host).GetAwaiter().GetResult());
        Assert.Equal("break.start", Assert.Single(host.Ran).Command);
    }

    private sealed class RecordingHost : IAutomationHost
    {
        public List<AutomationInvocation> Ran { get; } = new();
        public Task<AutomationState> SnapshotAsync() => Task.FromResult(new AutomationState());
        public Task<AutomationResult> ExecuteAsync(AutomationInvocation invocation) { Ran.Add(invocation); return Task.FromResult(AutomationResult.Done("ok")); }
    }

    [Fact]
    public void TheButtonActionsAreFeatureActionsOnWindowsToo()
    {
        foreach (var name in new[] { "zoomStill", "zoomDraw", "breakTimer" })
        {
            Assert.Contains(name, PointerKinds.RingActions);
            var entry = Perch.Core.Catalog.ActionCatalog.Entry(name);
            Assert.NotNull(entry);                                              // in the catalogue generated from the Mac's
            Assert.Equal(name, entry!.Spec!.SystemAction);
            Assert.True(Perch.Core.Actions.WindowsTable.Map.ContainsKey(name));
        }
    }

    [Fact]
    public void TheSelfCheckPassesOnItsBuiltInFixturesAndWritesAReport()
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-zoom-check-" + Guid.NewGuid().ToString("N"));
        try
        {
            var code = ZoomToolsCheck.Run(Path.Combine(dir, "run"), out var report, version: "test");
            var text = File.ReadAllText(report);
            Assert.True(code == 0, text);
            Assert.Equal(Path.Combine(dir, "run-report.txt"), report);
            Assert.Contains("Result:", text);
            Assert.DoesNotContain("FAIL", text);
            Assert.Contains("PASS  the point under the pointer stays under it", text);
            Assert.Contains("PASS  counts down, expires once, counts up", text);
            Assert.DoesNotContain("This PC (read only)", text);            // no real displays were given
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [Fact]
    public void GivenThisPcsDisplaysTheReportListsThemAndTheScreenCopyOutcome()
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-zoom-check-" + Guid.NewGuid().ToString("N"));
        try
        {
            var displays = new[] { new DisplayFact(0, 0, 0, 2560, 1440, 1.5, true) };
            var snapshots = new[] { new SnapshotFact(0, true, 2560, 1440, null), new SnapshotFact(1, false, 0, 0, "refused") };
            Assert.Equal(0, ZoomToolsCheck.Run(Path.Combine(dir, "run"), out var report, displays, snapshots));
            var text = File.ReadAllText(report);
            Assert.Contains("2560x1440", text);
            Assert.Contains("worked, 2560x1440", text);
            Assert.Contains("failed", text);
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [Fact]
    public void AReportThatCannotBeWrittenIsExitCodeTwo()
    {
        var file = Path.GetTempFileName();
        try { Assert.Equal(2, ZoomToolsCheck.Run(Path.Combine(file, "sub", "run"), out _)); }
        finally { File.Delete(file); }
    }
}
