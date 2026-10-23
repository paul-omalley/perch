using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Always On Top and Workspaces as automation commands: the ids, the tiers, how they are checked, linked to and typed.</summary>
public class WindowToolsAutomationTests
{
    private static AutomationInvocation Inv(string command, params (string Key, JsonNode? Value)[] args) =>
        new(command, args.ToDictionary(a => a.Key, a => a.Value));

    [Fact]
    public void AlwaysOnTopHasOnOffAndToggleInTheSafeTier()
    {
        foreach (var verb in new[] { "on", "off", "toggle" })
        {
            var info = Automation.Info("always-on-top." + verb);
            Assert.NotNull(info);
            Assert.Equal(AutomationSafety.Safe, info!.Safety);
        }
        Assert.Contains("always-on-top", Automation.Toggles);
        Assert.Contains("front window", Automation.Info("always-on-top.on")!.Summary);
        Assert.Contains("every pinned", Automation.Info("always-on-top.off")!.Summary);
    }

    [Fact]
    public void RunningAWorkspaceIsGuardedBecauseItLaunchesApps()
    {
        Assert.Equal(AutomationSafety.Guarded, Automation.SafetyOf("workspace.run"));
        var byName = Inv("workspace.run", ("name", JsonValue.Create("Morning setup")));
        Assert.False(Automation.LinkMayRun(byName, allowAny: false));
        Assert.True(Automation.LinkMayRun(byName, allowAny: true));
        Assert.True(Automation.LinkMayRun(Inv("always-on-top.toggle"), allowAny: false));
    }

    [Fact]
    public void AWorkspaceRunNeedsAnIdOrAName()
    {
        Assert.NotNull(Automation.Problem(Inv("workspace.run")));
        Assert.NotNull(Automation.Problem(Inv("workspace.run", ("name", JsonValue.Create("  ")))));
        Assert.Null(Automation.Problem(Inv("workspace.run", ("name", JsonValue.Create("Morning setup")))));
        Assert.Null(Automation.Problem(Inv("workspace.run", ("id", JsonValue.Create("7B0F")))));
        Assert.Null(Automation.Problem(Inv("always-on-top.toggle")));
    }

    [Fact]
    public void ALinkRunsAWorkspaceByName()
    {
        var inv = Automation.FromUrl("perch://workspace/run?name=Morning%20setup")!;
        Assert.Equal("workspace.run", inv.Command);
        Assert.Equal("Morning setup", inv.String("name"));
        var pin = Automation.FromUrl("perch://always-on-top/toggle")!;
        Assert.Equal("always-on-top.toggle", pin.Command);
    }

    [Fact]
    public void AWorkspaceNamedWithDigitsIsStillItsName() =>
        Assert.Equal("2026", Automation.FromUrl("perch://workspace/run?name=2026")!.String("name"));

    [Fact]
    public void TheToolTakesWorkspaceRunWithAName()
    {
        var a = Automation.FromArguments(new[] { "workspace", "run", "Morning", "setup" })!;
        Assert.Equal("workspace.run", a.Command);
        Assert.Equal("Morning setup", a.String("name"));
        var b = Automation.FromArguments(new[] { "workspace", "run", "--name", "Demo" })!;
        Assert.Equal("Demo", b.String("name"));
        var c = Automation.FromArguments(new[] { "workspace", "run", "--id", "7B0F" })!;
        Assert.Equal("7B0F", c.String("id"));
        Assert.Equal("always-on-top.off", Automation.FromArguments(new[] { "always-on-top", "off" })!.Command);
    }

    [Fact]
    public void TheStateReportsAlwaysOnTopWithHowManyWindows()
    {
        var state = new AutomationState { AlwaysOnTop = new AutomationFeature(true, "2 windows") };
        var json = state.ToJson();
        Assert.True(json["features"]!["alwaysOnTop"]!["on"]!.GetValue<bool>());
        Assert.Equal("2 windows", json["features"]!["alwaysOnTop"]!["detail"]!.GetValue<string>());
        var back = AutomationState.FromJson(json);
        Assert.True(back.AlwaysOnTop.On);
        Assert.Equal("2 windows", back.AlwaysOnTop.Detail);
        Assert.False(new AutomationState().ToJson()["features"]!["alwaysOnTop"]!["on"]!.GetValue<bool>());
    }

    [Fact]
    public async Task ALinkIsRefusedForAWorkspaceUnlessLinksMayRunAnything()
    {
        var host = new RecordingHost();
        var refused = await AutomationLinks.RunAsync("perch://workspace/run?name=Demo", new AutomationSwitches(), host);
        Assert.NotNull(refused);
        Assert.Empty(host.Ran);
        var allowed = await AutomationLinks.RunAsync("perch://workspace/run?name=Demo", new AutomationSwitches(LinksRunAny: true), host);
        Assert.Null(allowed);
        Assert.Equal("workspace.run", host.Ran.Single().Command);
        Assert.Null(await AutomationLinks.RunAsync("perch://always-on-top/toggle", new AutomationSwitches(), host));
        Assert.Equal(2, host.Ran.Count);
    }

    private sealed class RecordingHost : IAutomationHost
    {
        public List<AutomationInvocation> Ran { get; } = new();
        public Task<AutomationState> SnapshotAsync() => Task.FromResult(new AutomationState());
        public Task<AutomationResult> ExecuteAsync(AutomationInvocation invocation) { Ran.Add(invocation); return Task.FromResult(AutomationResult.Done("ok")); }
    }
}
