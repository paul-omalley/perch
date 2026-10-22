using System.Text.Json;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The same cases as the Mac's FocusDimFollowTests, so Focus Dim follows focus identically on both.</summary>
public class FocusDimFollowTests
{
    [Fact]
    public void FirstWindowShowsAtOnce()
    {
        var f = new DimFollower();
        Assert.Equal(DimFollower.Action.CommitTo(10), f.Update(10, 0, 0.2));
        Assert.Equal(10, f.Current);
    }

    [Fact]
    public void AFocusStealerForAMomentChangesNothing()
    {
        var f = new DimFollower();
        f.Update(10, 0, 0.2);
        Assert.Equal(DimFollower.Action.None, f.Update(99, 1.00, 0.2));      // a prompt grabs the focus
        Assert.Equal(DimFollower.Action.None, f.Update(99, 1.10, 0.2));
        Assert.Equal(DimFollower.Action.None, f.Update(10, 1.15, 0.2));      // and gives it back
        Assert.Equal(10, f.Current);
        Assert.Equal(DimFollower.Action.None, f.Update(10, 5, 0.2));
    }

    [Fact]
    public void AWindowThatStaysIsFollowed()
    {
        var f = new DimFollower();
        f.Update(10, 0, 0.2);
        Assert.Equal(DimFollower.Action.None, f.Update(20, 1.0, 0.2));
        Assert.Equal(DimFollower.Action.None, f.Update(20, 1.1, 0.2));
        Assert.Equal(DimFollower.Action.CommitTo(20), f.Update(20, 1.21, 0.2));
        Assert.Equal(20, f.Current);
    }

    [Fact]
    public void ChangingYourMindRestartsTheWait()
    {
        var f = new DimFollower();
        f.Update(10, 0, 0.2);
        f.Update(20, 1.0, 0.2);
        Assert.Equal(DimFollower.Action.None, f.Update(30, 1.15, 0.2));      // a different window: the clock starts again
        Assert.Equal(DimFollower.Action.None, f.Update(30, 1.30, 0.2));
        Assert.Equal(DimFollower.Action.CommitTo(30), f.Update(30, 1.36, 0.2));
    }

    [Fact]
    public void NoSettleTimeFollowsAtOnce()
    {
        var f = new DimFollower();
        f.Update(10, 0, 0);
        Assert.Equal(DimFollower.Action.CommitTo(20), f.Update(20, 0.01, 0));
    }

    [Fact]
    public void NothingToStandBehindIsAlsoSettled()
    {
        var f = new DimFollower();
        f.Update(10, 0, 0.2);
        Assert.Equal(DimFollower.Action.None, f.Update(null, 1, 0.2));
        Assert.Equal(DimFollower.Action.CommitTo(null), f.Update(null, 1.25, 0.2));
    }

    [Fact]
    public void ResetShowsTheNextWindowAtOnce()
    {
        var f = new DimFollower();
        f.Update(10, 0, 0.2);
        f.Reset();
        Assert.Equal(DimFollower.Action.CommitTo(20), f.Update(20, 0.05, 0.2));
    }

    [Fact]
    public void TransientApps()
    {
        Assert.True(FocusDimRules.IsTransientApp("com.apple.SecurityAgent", true));
        Assert.True(FocusDimRules.IsTransientApp("com.example.launcher", false));
        Assert.False(FocusDimRules.IsTransientApp("com.apple.Safari", true));
        Assert.False(FocusDimRules.IsTransientApp(null, true));
    }

    [Fact]
    public void TransientWindowsOnWindows()
    {
        Assert.True(FocusDimRules.IsTransientWindow("consent.exe", "Credential Dialog Xaml Host", false));
        Assert.True(FocusDimRules.IsTransientWindow("CredentialUIBroker", null, false));
        Assert.True(FocusDimRules.IsTransientWindow("SearchHost.exe", "Windows.UI.Core.CoreWindow", false));
        Assert.True(FocusDimRules.IsTransientWindow("MyLauncher", "LauncherWnd", true));               // a tool window with no owner
        Assert.True(FocusDimRules.IsTransientWindow("explorer", "NotifyIconOverflowWindow", false));
        Assert.False(FocusDimRules.IsTransientWindow("chrome.exe", "Chrome_WidgetWin_1", false));
        Assert.False(FocusDimRules.IsTransientWindow(null, null, false));
    }

    [Fact]
    public void SettingsTolerateOldConfigAndClamp()
    {
        var old = JsonSerializer.Deserialize<DesktopSettings>("{\"dimStrength\":0.4}")!;
        Assert.Equal(0.15, old.DimSettleSeconds); Assert.Equal(0.3, old.DimFadeSeconds); Assert.True(old.DimIgnoreSystemPrompts); Assert.Equal(DimStyle.Dim, old.DimStyle);
        var s = new DesktopSettings { DimSettleSeconds = 9, DimFadeSeconds = 0 }.Clamped();
        Assert.Equal(1, s.DimSettleSeconds); Assert.Equal(0.05, s.DimFadeSeconds);
        var back = JsonSerializer.Deserialize<DesktopSettings>(JsonSerializer.Serialize(new DesktopSettings { DimStyle = DimStyle.Blur }))!;
        Assert.Equal(DimStyle.Blur, back.DimStyle);
    }
}
