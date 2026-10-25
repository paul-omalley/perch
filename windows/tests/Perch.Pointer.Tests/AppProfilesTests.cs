using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Per-app profiles: ids from what a person picks or types, friendly names, the list, adding, and removing with Undo.</summary>
public class AppProfilesTests
{
    [Theory]
    [InlineData("chrome.exe", "chrome.exe")]
    [InlineData("Chrome.EXE", "chrome.exe")]
    [InlineData("chrome", "chrome.exe")]
    [InlineData("  \"C:\\Program Files\\Google\\Chrome\\Application\\Chrome.exe\"  ", "chrome.exe")]
    [InlineData("C:/Tools/My App.exe", "my app.exe")]
    [InlineData("WINWORD", "winword.exe")]
    public void AnIdIsTheProgramsFileNameInLowerCase(string text, string id) => Assert.Equal(id, AppProfiles.IdFor(text));

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("(unknown)")]
    [InlineData(".exe")]
    [InlineData("notes.txt")]
    [InlineData("C:\\Tools\\")]
    [InlineData("a|b.exe")]
    public void ThingsThatAreNotAProgramHaveNoId(string? text) => Assert.Null(AppProfiles.IdFor(text));

    [Theory]
    [InlineData("chrome.exe", "Chrome")]
    [InlineData("WINWORD.EXE", "WINWORD")]
    [InlineData("code", "Code")]
    public void AFriendlyNameComesFromTheFileName(string id, string name) => Assert.Equal(name, AppProfiles.FriendlyName(id));

    [Fact]
    public void AnAppIsNamedByItsProfileThenByItsFileName()
    {
        var c = new AppConfig { Profiles = { new BindingProfile { App = "code.exe", AppName = "Visual Studio Code" }, new BindingProfile { App = "slack.exe" } } };
        Assert.Equal("Visual Studio Code", AppProfiles.NameOf(c, "code.exe"));
        Assert.Equal("Slack", AppProfiles.NameOf(c, "slack.exe"));
        Assert.Equal("Notepad", AppProfiles.NameOf(c, "notepad.exe"));
    }

    [Fact]
    public void TheListHoldsEachAppOnceInTheOrderItWasAdded()
    {
        var c = new AppConfig
        {
            Profiles =
            {
                new BindingProfile { App = "b.exe", Device = DeviceKinds.IstPro }, new BindingProfile { Device = DeviceKinds.IstPro },
                new BindingProfile { App = "a.exe" }, new BindingProfile { App = "b.exe", Device = DeviceKinds.MxMaster3S },
            },
        };
        Assert.Equal(new[] { "b.exe", "a.exe" }, AppProfiles.Profiled(c).Select(a => a.Id));
        Assert.True(AppProfiles.Has(c, "a.exe"));
        Assert.False(AppProfiles.Has(c, "z.exe"));
        Assert.False(AppProfiles.Has(c, null));
    }

    [Fact]
    public void AddingMakesAnEmptyProfileOnceAndKeepsTheName()
    {
        var c = new AppConfig();
        Assert.True(AppProfiles.Add(c, "code.exe", "Visual Studio Code"));
        Assert.False(AppProfiles.Add(c, "code.exe", "Something else"));
        var p = Assert.Single(c.Profiles);
        Assert.Equal("code.exe", p.App);
        Assert.Equal("Visual Studio Code", p.AppName);
        Assert.Empty(p.Bindings);
        Assert.Null(p.Device);
        // It survives a save and load, so the app stays in the list.
        var back = ConfigStore.Decode(ConfigStore.Encode(c));
        Assert.Equal("code.exe", Assert.Single(back.Profiles).App);
    }

    [Fact]
    public void AddingWithNoNameUsesTheFileName()
    {
        var c = new AppConfig();
        AppProfiles.Add(c, "slack.exe", null);
        Assert.Equal("Slack", c.Profiles[0].AppName);
    }

    [Fact]
    public void RemovingAProfileUndoesToTheSameConfig()
    {
        var c = new AppConfig();
        AppProfiles.Add(c, "code.exe", "Visual Studio Code");
        c.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(4), new ActionSpec(ActionKinds.System) { SystemAction = "mouseBack" }) }, new BindingScope(DeviceKinds.IstPro, "code.exe"), "Visual Studio Code");
        var before = ConfigStore.Encode(c);
        var undo = ConfigEdits.RemoveAppProfiles("code.exe", c);
        Assert.NotNull(undo);
        Assert.Empty(c.Profiles);
        undo!.Restore(c);
        Assert.Equal(before, ConfigStore.Encode(c));
        Assert.Null(ConfigEdits.RemoveAppProfiles("nothing.exe", c));
    }

    // ---- the running list

    private static OpenWindow Window(string exe, string title = "A window", long handle = 1, bool own = false, string className = "Window", bool tool = false) =>
        new(new WindowFacts(handle, title, className, exe, 100 + (int)handle, IsToolWindow: tool, IsAppWindow: !tool, IsOwnProcess: own), new RectD(0, 0, 800, 600));

    [Fact]
    public void TheRunningListHasEachProgramOnceByName()
    {
        var windows = new[]
        {
            Window(@"C:\Apps\Zed.exe", handle: 1), Window(@"C:\Apps\Alpha.exe", handle: 2), Window(@"C:\Apps\Alpha.exe", "Second window", 3),
        };
        var list = AppProfiles.Running(windows, exe => exe.EndsWith("Zed.exe") ? "Zed Editor" : null);
        Assert.Equal(new[] { "Alpha", "Zed Editor" }, list.Select(a => a.Name));
        Assert.Equal(new[] { "alpha.exe", "zed.exe" }, list.Select(a => a.Id));
    }

    [Fact]
    public void TheRunningListLeavesOutProfiledAppsAndWindowsNobodyWouldChoose()
    {
        var windows = new[]
        {
            Window(@"C:\Apps\Keep.exe", handle: 1), Window(@"C:\Apps\Done.exe", handle: 2), Window(@"C:\Apps\Perch.exe", handle: 3, own: true),
            Window(@"C:\Windows\System32\ApplicationFrameHost.exe", handle: 4), Window(@"C:\Apps\Tip.exe", handle: 5, tool: true),
            Window(@"C:\Windows\System32\TextInputHost.exe", handle: 6), Window(@"C:\Apps\NoTitle.exe", "", 7), Window(null!, handle: 8),
        };
        var list = AppProfiles.Running(windows, null, new[] { "DONE.EXE" });
        Assert.Equal(new[] { "keep.exe" }, list.Select(a => a.Id));
    }
}
