using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Capturing open windows into a workspace: which windows are offered (a window list fixture), what they become, and updating from what is open.</summary>
public class WorkspaceCaptureTests
{
    private static readonly WorkDisplay Main = new(0, "DELL U2415", new RectD(0, 0, 1920, 1040), new RectD(0, 0, 1920, 1080), IsMain: true);
    private static readonly WorkDisplay Side = new(1, "LG HDR 4K", new RectD(1920, 0, 3840, 2080), new RectD(1920, 0, 3840, 2160), Scale: 1.5);
    private static readonly IReadOnlyList<WorkDisplay> Two = new[] { Main, Side };

    private static OpenWindow Open(long handle, string title, string exe, RectD? frame = null, string cls = "Chrome_WidgetWin_1", bool visible = true, bool minimised = false,
        bool cloaked = false, bool tool = false, bool appWindow = false, bool owner = false, bool own = false) =>
        new(new WindowFacts(handle, title, cls, exe, (int)handle, IsVisible: visible, IsMinimised: minimised, IsCloaked: cloaked, IsToolWindow: tool, IsAppWindow: appWindow,
            HasOwner: owner, IsOwnProcess: own), frame ?? new RectD(100, 100, 900, 700));

    /// <summary>A desktop as EnumWindows might see it, front first: some real windows and a lot of things that are not.</summary>
    private static List<OpenWindow> Desktop() => new()
    {
        Open(1, "Inbox - Gmail - Google Chrome", @"C:\Program Files\Google\Chrome\Application\chrome.exe", new RectD(0, 0, 960, 1040)),
        Open(2, "Perch", @"C:\Perch\Perch.exe", cls: "Window", own: true),
        Open(3, "", @"C:\Windows\explorer.exe", new RectD(0, 1040, 1920, 40), cls: "Shell_TrayWnd").Titled("Taskbar"),
        Open(4, "Program Manager", @"C:\Windows\explorer.exe", new RectD(0, 0, 1920, 1080), cls: "Progman"),
        Open(5, "Notes", @"C:\Windows\notepad.exe", minimised: true),
        Open(6, "Settings", @"C:\Windows\ImmersiveControlPanel\SystemSettings.exe", cloaked: true),
        Open(7, "Find", @"C:\Windows\notepad.exe", tool: true),
        Open(8, "Save As", @"C:\Windows\notepad.exe", owner: true),
        Open(9, "Hidden thing", @"C:\apps\hidden.exe", visible: false),
        Open(10, "Untitled", @"C:\apps\titleless.exe").Titled(""),
        Open(11, "Mystery", null!),
        Open(12, "Windows Input Experience", @"C:\Windows\SystemApps\TextInputHost.exe"),
        Open(13, "Tiny", @"C:\apps\tiny.exe", new RectD(0, 0, 40, 20)),
        Open(14, "Visual Studio Code", @"C:\Users\p\AppData\Local\Programs\Microsoft VS Code\Code.exe", new RectD(1920 + 1920, 0, 1920, 2080)),
        Open(15, "Calculator", @"C:\Windows\System32\ApplicationFrameHost.exe", cls: "ApplicationFrameHost"),
        Open(16, "Docs", @"C:\apps\docs.exe", tool: true, appWindow: true),
        Open(17, "Tool with owner", @"C:\apps\viewer.exe", owner: true, appWindow: true),
    };

    [Fact]
    public void OnlyOrdinaryTitledVisibleWindowsOfRegularAppsAreOffered()
    {
        var offered = WorkspaceCapture.Candidates(Desktop(), Two).Select(c => c.Window.Facts.Handle).ToList();
        // Chrome, Code, Calculator (a Store app), the tool window that says it is an app window, and the owned one that says so too.
        Assert.Equal(new long[] { 1, 14, 15, 16, 17 }, offered);
    }

    [Theory]
    [InlineData(2, "Perch's own window")]
    [InlineData(3, "the desktop or taskbar")]
    [InlineData(4, "the desktop or taskbar")]
    [InlineData(5, "minimised")]
    [InlineData(6, "on another desktop or suspended")]
    [InlineData(7, "a tool window")]
    [InlineData(8, "a dialog or helper window")]
    [InlineData(9, "hidden")]
    [InlineData(10, "no title")]
    [InlineData(11, "its program is not known")]
    [InlineData(12, "a system helper")]
    [InlineData(13, "too small")]
    public void EachRuleSaysWhy(long handle, string reason)
    {
        var w = Desktop().First(x => x.Facts.Handle == handle);
        Assert.Equal(reason, WorkspaceCapture.Exclusion(w.Facts, w.Frame));
    }

    [Fact]
    public void ACandidateKnowsItsDisplayItsPlaceAndItsName()
    {
        var all = WorkspaceCapture.Candidates(Desktop(), Two, exe => exe.EndsWith("chrome.exe") ? "Google Chrome" : null);
        var chrome = all[0];
        Assert.Equal("Google Chrome", chrome.AppName);
        Assert.Same(Main, chrome.Display);
        Assert.Equal(new FrameFraction(0, 0, 0.5, 1), chrome.Fraction);
        Assert.Equal("Left half of DELL U2415", chrome.Where);
        Assert.True(chrome.Launchable);
        var code = all[1];
        Assert.Equal("Code", code.AppName);                       // no description: made from the file name
        Assert.Same(Side, code.Display);
        Assert.Equal(new FrameFraction(0.5, 0, 0.5, 1), code.Fraction);
    }

    [Fact]
    public void AStoreAppIsOfferedButCannotBeLaunched()
    {
        var calc = WorkspaceCapture.Candidates(Desktop(), Two).First(c => c.Window.Facts.Handle == 15);
        Assert.False(calc.Launchable);
        var item = WorkspaceCapture.ItemFor(calc);
        Assert.False(item.LaunchIfClosed);
        Assert.False(WorkspaceCapture.Launchable(@"C:\Windows\System32\ApplicationFrameHost.exe"));
        Assert.False(WorkspaceCapture.Launchable(null));
        Assert.True(WorkspaceCapture.Launchable(@"C:\a.exe"));
    }

    [Fact]
    public void AChosenWindowBecomesAnItemTheMacCanReadToo()
    {
        var chrome = WorkspaceCapture.Candidates(Desktop(), Two, _ => "Google Chrome")[0];
        var item = WorkspaceCapture.ItemFor(chrome, "  Gmail ");
        Assert.Equal("Google Chrome", item.AppName);
        Assert.EndsWith("chrome.exe", item.Windows!.Exe);
        Assert.Null(item.Mac);
        Assert.False(string.IsNullOrEmpty(item.Id));
        Assert.Equal("Gmail", item.TitleContains);
        Assert.Equal(0, item.Display!.Index);
        Assert.Equal("DELL U2415", item.Display.Name);
        Assert.Equal(new FrameFraction(0, 0, 0.5, 1), item.Frame);
        Assert.True(item.LaunchIfClosed);
        Assert.Equal(15, item.LaunchTimeoutSeconds);
        Assert.False(item.Minimised);
        Assert.Null(WorkspaceCapture.ItemFor(chrome, "   ").TitleContains);
    }

    [Fact]
    public void TheCapturedWorkspaceRunsBackToTheSamePlaces()
    {
        var chosen = WorkspaceCapture.Candidates(Desktop(), Two).Where(c => c.Window.Facts.Handle is 1 or 14).ToList();
        var w = WorkspaceEdit.NewWorkspace("Coding", Array.Empty<string>(), WorkspaceCapture.ItemsFor(chosen));
        var steps = WorkspacePlan.Build(w, Desktop().Select(o => o.Facts).ToList(), Two);
        Assert.All(steps, s => Assert.Equal(StepKind.Move, s.Kind));
        Assert.Equal(new RectD(0, 0, 960, 1040), steps[0].Placement!.Frame);
        Assert.Equal(new RectD(1920 + 1920, 0, 1920, 2080), steps[1].Placement!.Frame);
    }

    [Fact]
    public void ARunMayUseAMinimisedWindowButNotAHiddenOrCloakedOne()
    {
        bool Matchable(long h) { var w = Desktop().First(x => x.Facts.Handle == h); return WorkspaceCapture.Matchable(w.Facts, w.Frame); }
        Assert.True(Matchable(1));
        Assert.True(Matchable(5));                // minimised
        Assert.False(Matchable(6));               // cloaked
        Assert.False(Matchable(9));               // hidden
        Assert.False(Matchable(2));               // Perch itself
        Assert.False(Matchable(7));               // a tool window
    }

    [Fact]
    public void NamesAreMadeFromTheFileWhenThereIsNoDescription()
    {
        Assert.Equal("Msedge", WorkspaceCapture.NameFromExe(@"C:\x\msedge.exe"));
        Assert.Equal("App", WorkspaceCapture.NameFromExe(null));
        Assert.Equal("App", WorkspaceCapture.NameFromExe(""));
    }

    // ---- update from open windows

    [Fact]
    public void UpdateRecapturesTheAppsThatAreOpenAndNamesTheOnesThatAreNot()
    {
        var w = new Workspace
        {
            Items =
            {
                new WorkspaceItem { AppName = "Chrome", Windows = new WindowsTarget { Exe = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, Display = new DisplayRef(1, "LG HDR 4K") { Extra = new() { ["uuid"] = System.Text.Json.JsonDocument.Parse("\"U\"").RootElement.Clone() } }, Frame = new FrameFraction(0.5, 0, 0.5, 1) },
                new WorkspaceItem { AppName = "Slack", Windows = new WindowsTarget { Exe = @"C:\slack.exe" } },
                new WorkspaceItem { AppName = "Mac only", Mac = new MacTarget { BundleID = "x" } },
            },
        };
        var outcome = WorkspaceCapture.Update(w, WorkspaceCapture.Candidates(Desktop(), Two));
        Assert.Equal(1, outcome.Updated);
        Assert.Equal(new[] { "Slack" }, outcome.NotOpen);
        var chrome = w.Items[0];
        Assert.Equal(0, chrome.Display!.Index);
        Assert.Equal("DELL U2415", chrome.Display.Name);
        Assert.Equal(new FrameFraction(0, 0, 0.5, 1), new FrameFraction(chrome.Frame.X, chrome.Frame.Y, chrome.Frame.W, chrome.Frame.H));
        Assert.True(chrome.Display.Extra!.ContainsKey("uuid"));                     // what the Mac wrote there is kept
        Assert.Null(w.Items[1].Frame);                                                // an app that is not open is left as it was
    }

    [Fact]
    public void UpdateDoesNotUseAMinimisedOrHiddenWindow()
    {
        var w = new Workspace { Items = { new WorkspaceItem { AppName = "Notes", Windows = new WindowsTarget { Exe = @"C:\Windows\notepad.exe" }, Frame = new FrameFraction(0.1, 0.1, 0.2, 0.2) } } };
        var outcome = WorkspaceCapture.Update(w, WorkspaceCapture.Candidates(Desktop(), Two));
        Assert.Equal(0, outcome.Updated);
        Assert.Equal(0.1, w.Items[0].Frame.X);
    }
}

internal static class OpenWindowExtensions
{
    /// <summary>The same window with another title (a helper for the fixture, which is built from a list of arguments).</summary>
    public static OpenWindow Titled(this OpenWindow w, string title) => w with { Facts = w.Facts with { Title = title } };
}
