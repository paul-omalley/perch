using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>A desktop made of plain windows. Explorer's answer to the toggle command is configurable.</summary>
internal sealed class FakeDesktopShell : IDesktopShell
{
    public DesktopWindow Progman = new() { Handle = 1, Class = "Progman", Visible = true, StyleVisible = true };
    public DesktopWindow DefView = new() { Handle = 2, Class = "SHELLDLL_DefView", Visible = true, StyleVisible = true };
    public DesktopWindow? List = new() { Handle = 3, Class = "SysListView32", Visible = true, StyleVisible = true };
    public List<DesktopWindow> Extra = new();
    public int? HideIcons = 0;
    public bool CommandWorks = true, CommandDelivered = true, DirectWorks = true;
    public int Commands, Directs, Sleeps;
    public List<string> Order = new();

    public FakeDesktopShell() { Rebuild(); }

    public void Rebuild()
    {
        DefView.Children.Clear();
        if (List != null) DefView.Children.Add(List);
        Progman.Children.Clear();
        Progman.Children.Add(DefView);
    }

    public void SetLayer(bool visible) { List!.Visible = List.StyleVisible = visible; }

    public DesktopObservation Observe() => new() { Roots = new[] { Progman }.Concat(Extra).ToList(), HideIcons = HideIcons, WindowsBuild = 26100 };

    public bool SendToggleCommand(long defView)
    {
        Commands++; Order.Add("command");
        if (!CommandDelivered) return false;
        if (CommandWorks && List != null)
        {
            var hidden = HideIcons == 1;
            HideIcons = hidden ? 0 : 1;
            SetLayer(hidden);
        }
        return true;
    }

    public void SetWindowVisible(long window, bool visible)
    {
        Directs++; Order.Add("direct");
        if (DirectWorks && List != null && List.Handle == window) SetLayer(visible);
    }

    public void Sleep(int milliseconds) => Sleeps++;
}

internal sealed class FakeDesktopMarker : IDesktopIconMarker
{
    public bool Exists { get; set; }
    public void Write() => Exists = true;
    public void Clear() => Exists = false;
}

public class DesktopIconHiderTests
{
    private static DesktopIconController Make(FakeDesktopShell shell, FakeDesktopMarker marker, List<string>? log = null)
        => new(shell, marker, log == null ? null : log.Add, settleMs: 200, pollMs: 50);

    // ---- finding the icons

    [Fact]
    public void FindsTheViewInsideProgman()
    {
        var shell = new FakeDesktopShell();
        var view = DesktopTree.Analyse(shell.Observe());
        Assert.Equal(2, view.DefView!.Handle);
        Assert.Equal(3, view.ListView!.Handle);
        Assert.Equal("Progman", view.Host!.Class);
        Assert.False(view.IconsHidden);
    }

    [Fact]
    public void FindsTheViewInsideAWorkerWWhenASlideshowMovedIt()
    {
        var shell = new FakeDesktopShell();
        shell.Progman.Children.Clear();                                           // Progman no longer holds it
        var worker = new DesktopWindow { Handle = 10, Class = "WorkerW", Visible = true, StyleVisible = true };
        worker.Add(shell.DefView);
        var emptyWorker = new DesktopWindow { Handle = 11, Class = "WorkerW", Visible = false, StyleVisible = false };
        var view = DesktopTree.Analyse(new DesktopObservation { Roots = new[] { shell.Progman, emptyWorker, worker } });
        Assert.Equal("WorkerW", view.Host!.Class);
        Assert.Equal(10, view.Host.Handle);
        Assert.Equal(3, view.ListView!.Handle);
    }

    [Fact]
    public void FindsAViewNestedDeeperInTheTree()
    {
        // Windows 11 24H2 can nest the windows differently: Progman > WorkerW > SHELLDLL_DefView.
        var shell = new FakeDesktopShell();
        shell.Progman.Children.Clear();
        var inner = new DesktopWindow { Handle = 20, Class = "WorkerW", Visible = true, StyleVisible = true };
        inner.Add(shell.DefView);
        shell.Progman.Add(inner);
        var view = DesktopTree.Analyse(shell.Observe());
        Assert.Equal(20, view.Host!.Handle);
        Assert.Equal(3, view.ListView!.Handle);
    }

    [Fact]
    public void WithTwoViewsTheVisibleOneIsChosen()
    {
        var shell = new FakeDesktopShell();
        var hiddenView = new DesktopWindow { Handle = 30, Class = "SHELLDLL_DefView", Visible = false, StyleVisible = true };
        hiddenView.Add(new DesktopWindow { Handle = 31, Class = "SysListView32", Visible = false, StyleVisible = true });
        var worker = new DesktopWindow { Handle = 32, Class = "WorkerW", Visible = false, StyleVisible = true };
        worker.Add(hiddenView);
        var view = DesktopTree.Analyse(new DesktopObservation { Roots = new[] { worker, shell.Progman } });
        Assert.Equal(2, view.DefViewCount);
        Assert.Equal(2, view.DefView!.Handle);
    }

    [Fact]
    public void NoViewMeansNothingToActOn()
    {
        var view = DesktopTree.Analyse(new DesktopObservation { Roots = new[] { new DesktopWindow { Handle = 1, Class = "Progman", Visible = true } }, HideIcons = 0 });
        Assert.False(view.HasDefView);
        Assert.Equal(DesktopIconPlanner.Step.CannotAct, DesktopIconPlanner.First(view, true));
        Assert.Contains("no desktop icon view", DesktopIconPlanner.Describe(view, true));
    }

    [Fact]
    public void WithNoLayerTheHideIconsSettingIsAllThereIs()
    {
        var shell = new FakeDesktopShell { List = null, HideIcons = 1 };
        shell.Rebuild();
        var view = DesktopTree.Analyse(shell.Observe());
        Assert.Null(view.ListView);
        Assert.True(view.IconsHidden);
    }

    // ---- what to try first

    private static DesktopIconPlanner.Step First(int hideIcons, bool layerVisible, bool wantHidden)
    {
        var shell = new FakeDesktopShell { HideIcons = hideIcons };
        shell.SetLayer(layerVisible);
        return DesktopIconPlanner.First(DesktopTree.Analyse(shell.Observe()), wantHidden);
    }

    [Fact]
    public void TheCommandOnlyGoesTheWayExplorerWillFlip()
    {
        Assert.Equal(DesktopIconPlanner.Step.SendCommand, First(0, true, true));         // shown, Explorer thinks shown, want hidden: its command
        Assert.Equal(DesktopIconPlanner.Step.SendCommand, First(1, false, false));       // hidden, Explorer thinks hidden, want shown: its command
        Assert.Equal(DesktopIconPlanner.Step.ShowWindowDirect, First(1, true, true));    // shown although Explorer thinks hidden: the command would show them, so hide the layer itself
        Assert.Equal(DesktopIconPlanner.Step.ShowWindowDirect, First(0, false, false));  // hidden by Perch directly (Explorer thinks shown): show the layer itself
        Assert.Equal(DesktopIconPlanner.Step.Nothing, First(0, false, true));
        Assert.Equal(DesktopIconPlanner.Step.Nothing, First(1, true, false));
    }

    // ---- hiding and showing

    [Fact]
    public void HidingUsesExplorersOwnCommandAndVerifiesIt()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker();
        var c = Make(shell, marker);
        var r = c.Hide();
        Assert.True(r.Ok);
        Assert.Equal(DesktopMethod.Command, r.Method);
        Assert.Equal(1, shell.Commands);
        Assert.Equal(0, shell.Directs);
        Assert.False(shell.List!.Visible);
        Assert.Equal(1, shell.HideIcons);
        Assert.True(marker.Exists);
        Assert.True(c.Active); Assert.True(c.PerchHid);
    }

    [Fact]
    public void WhenTheCommandChangesNothingTheLayerIsHiddenDirectly()
    {
        var shell = new FakeDesktopShell { CommandWorks = false }; var marker = new FakeDesktopMarker();
        var r = Make(shell, marker).Hide();
        Assert.True(r.Ok);
        Assert.Equal(DesktopMethod.Direct, r.Method);
        Assert.Equal(new[] { "command", "direct" }, shell.Order);
        Assert.False(shell.List!.Visible);
        Assert.True(shell.Sleeps >= 4);                                         // it waited out the settle time before falling back
    }

    [Fact]
    public void WhenExplorerDoesNotAnswerTheLayerIsHiddenDirectlyAtOnce()
    {
        var shell = new FakeDesktopShell { CommandDelivered = false }; var marker = new FakeDesktopMarker();
        var r = Make(shell, marker).Hide();
        Assert.True(r.Ok);
        Assert.Equal(DesktopMethod.Direct, r.Method);
    }

    [Fact]
    public void AFailureIsReportedWithWhatWasFoundAndStaysOff()
    {
        var shell = new FakeDesktopShell { CommandWorks = false, DirectWorks = false }; var marker = new FakeDesktopMarker();
        var c = Make(shell, marker);
        var r = c.Hide();
        Assert.False(r.Ok);
        Assert.StartsWith("Explorer did not hide the icons:", r.Reason);
        Assert.Contains("visible", r.Reason);
        Assert.False(c.Active);
        Assert.False(c.PerchHid);
        Assert.False(marker.Exists);                                            // nothing to repair
    }

    [Fact]
    public void NoViewIsAFailureNotAPretence()
    {
        var shell = new FakeDesktopShell(); shell.Progman.Children.Clear();
        var marker = new FakeDesktopMarker();
        var r = Make(shell, marker).Hide();
        Assert.False(r.Ok);
        Assert.Contains("no desktop icon view", r.Reason);
        Assert.Equal(0, shell.Commands + shell.Directs);
        Assert.False(marker.Exists);
    }

    [Fact]
    public void ShowingPutsThemBackThroughTheSameWayAndClearsTheNote()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker();
        var c = Make(shell, marker);
        c.Hide();
        var r = c.Show();
        Assert.True(r.Ok);
        Assert.True(shell.List!.Visible);
        Assert.Equal(0, shell.HideIcons);
        Assert.False(marker.Exists);
        Assert.False(c.Active); Assert.False(c.PerchHid);
    }

    [Fact]
    public void IconsHiddenDirectlyAreShownDirectlyNotWithTheCommand()
    {
        var shell = new FakeDesktopShell { CommandWorks = false }; var marker = new FakeDesktopMarker();
        var c = Make(shell, marker);
        c.Hide();                                                                // fell back to the layer; HideIcons is still 0
        shell.Commands = 0; shell.Directs = 0;
        shell.CommandWorks = true;                                               // the command would now hide them: it must not be used
        var r = c.Show();
        Assert.True(r.Ok);
        Assert.Equal(0, shell.Commands);
        Assert.Equal(1, shell.Directs);
        Assert.True(shell.List!.Visible);
    }

    [Fact]
    public void IconsTheUserHidThemselvesAreNeverShown()
    {
        var shell = new FakeDesktopShell { HideIcons = 1 }; var marker = new FakeDesktopMarker();
        shell.SetLayer(false);
        var c = Make(shell, marker);
        var r = c.Hide();
        Assert.True(r.Ok); Assert.True(r.AlreadyThere);
        Assert.True(c.Active);
        Assert.False(c.PerchHid);
        Assert.False(marker.Exists);
        Assert.Equal(0, shell.Commands + shell.Directs);
        c.Show();
        Assert.False(c.Active);
        Assert.False(shell.List!.Visible);                                       // still hidden
        Assert.Equal(1, shell.HideIcons);
        Assert.Equal(0, shell.Commands + shell.Directs);
    }

    [Fact]
    public void AFailedRestoreKeepsTheNoteSoTheNextStartTriesAgain()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker();
        var c = Make(shell, marker);
        c.Hide();
        shell.CommandWorks = false; shell.DirectWorks = false;
        var r = c.Show();
        Assert.False(r.Ok);
        Assert.True(marker.Exists);
        Assert.True(c.PerchHid);                                                 // the exit handler will try again
    }

    // ---- recovery at start

    [Fact]
    public void ANoteFromAKilledRunIsRepairedAtStart()
    {
        var shell = new FakeDesktopShell { HideIcons = 1 }; var marker = new FakeDesktopMarker { Exists = true };
        shell.SetLayer(false);
        Assert.True(Make(shell, marker).RecoverFromLastRun());
        Assert.True(shell.List!.Visible);
        Assert.Equal(0, shell.HideIcons);
        Assert.False(marker.Exists);
    }

    [Fact]
    public void ANoteWithTheIconsAlreadyShownJustClears()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker { Exists = true };
        Assert.True(Make(shell, marker).RecoverFromLastRun());
        Assert.False(marker.Exists);
        Assert.Equal(0, shell.Commands + shell.Directs);
    }

    [Fact]
    public void NoNoteMeansNothingIsTouchedAtStart()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker();
        Assert.False(Make(shell, marker).RecoverFromLastRun());
        Assert.Equal(0, shell.Commands + shell.Directs);
    }

    // ---- the watcher

    [Fact]
    public void ExplorerShowingTheIconsAgainIsHiddenAgainButOnlyWhileOn()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker();
        var c = Make(shell, marker);
        Assert.Null(c.KeepHidden());                                             // off: leave Explorer alone
        c.Hide();
        Assert.Null(c.KeepHidden());                                             // still hidden: nothing to do
        shell.SetLayer(true);                                                    // something showed the layer (Explorer's setting still says hidden)
        var r = c.KeepHidden();
        Assert.NotNull(r); Assert.True(r!.Ok);
        Assert.False(shell.List!.Visible);
        c.Show();
        shell.SetLayer(true);
        Assert.Null(c.KeepHidden());
    }

    [Fact]
    public void ARestartedExplorerWithANewVisibleLayerIsHandled()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker();
        var c = Make(shell, marker);
        c.Hide();
        // Explorer restarted: new windows, icons showing, and HideIcons is back to 0.
        shell.List = new DesktopWindow { Handle = 99, Class = "SysListView32", Visible = true, StyleVisible = true };
        shell.DefView = new DesktopWindow { Handle = 98, Class = "SHELLDLL_DefView", Visible = true, StyleVisible = true };
        shell.HideIcons = 0;
        shell.Rebuild();
        var r = c.KeepHidden();
        Assert.True(r!.Ok);
        Assert.False(shell.List.Visible);
    }

    [Fact]
    public void TheWatcherDoesNotFightIconsTheUserHid()
    {
        var shell = new FakeDesktopShell { HideIcons = 1 }; var marker = new FakeDesktopMarker();
        shell.SetLayer(false);
        var c = Make(shell, marker);
        c.Hide();
        shell.SetLayer(true);                                                    // the user showed them from the View menu
        Assert.Null(c.KeepHidden());
        Assert.True(shell.List!.Visible);
    }

    [Fact]
    public void TheWatcherGivesUpAfterAFewFailures()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker();
        var c = Make(shell, marker);
        c.Hide();
        shell.CommandWorks = false; shell.DirectWorks = false;
        shell.SetLayer(true);
        var tries = 0;
        for (var i = 0; i < 20; i++) if (c.KeepHidden() != null) tries++;
        Assert.Equal(5, tries);
    }

    // ---- the report

    [Fact]
    public void TheReportNamesTheTreeAndWhatWasFound()
    {
        var shell = new FakeDesktopShell { HideIcons = 1 };
        var text = DesktopReport.Build("2.5.0", new DateTime(2026, 10, 24, 9, 0, 0), "Windows 11 24H2 (build 26100.1)", shell.Observe(), new List<(string, DesktopIconResult?, DesktopView)>(), "none");
        Assert.Contains("Windows 11 24H2 (build 26100.1)", text);
        Assert.Contains("HideIcons", text);
        Assert.Contains("Progman  1  visible", text);
        Assert.Contains("SHELLDLL_DefView  2", text);
        Assert.Contains("SysListView32 (the icon layer): 3", text);
        Assert.Contains("Nothing was changed", text);
    }

    [Fact]
    public void TheReportShowsEachStepOfATry()
    {
        var shell = new FakeDesktopShell(); var marker = new FakeDesktopMarker();
        var hide = Make(shell, marker).Hide();
        var after = DesktopTree.Analyse(shell.Observe());
        var text = DesktopReport.Build("2.5.0", DateTime.Now, "Windows", shell.Observe(), new[] { ("Hide the icons", (DesktopIconResult?)hide, after) }, "present");
        Assert.Contains("== Trying it once", text);
        Assert.Contains("sent Explorer's", text);
        Assert.Contains("result: OK, by Command", text);
    }
}
