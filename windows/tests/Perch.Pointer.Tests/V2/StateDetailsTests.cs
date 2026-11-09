using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>The <c>details</c> and <c>firstRun</c> members of the state: only what the config and the app can say, and nothing that names a person's data.</summary>
public class StateDetailsTests
{
    [Fact]
    public void AFreshConfigGivesTheDefaultsAndNoCamera()
    {
        var d = StateDetails.Details(new AppConfig(), zoomShowing: false, drawShowing: false);
        Assert.Equal(new[] { "mirror", "keystrokes", "focusDim", "hideDesktop", "zoom", "draw" }, d.Select(kv => kv.Key).ToArray());
        Assert.Empty(d["mirror"]!.AsObject());
        Assert.True(d["keystrokes"]!["keys"]!.GetValue<bool>());
        Assert.False(d["keystrokes"]!["sound"]!.GetValue<bool>());
        Assert.Equal("activeWindow", d["focusDim"]!["mode"]!.GetValue<string>());
        Assert.Equal(0.55, d["focusDim"]!["strength"]!.GetValue<double>());
        Assert.Empty(d["hideDesktop"]!.AsObject());
        Assert.False(d["zoom"]!["showing"]!.GetValue<bool>()); Assert.False(d["draw"]!["showing"]!.GetValue<bool>());
    }

    [Fact]
    public void WhatTheConfigAndTheAppSayIsReported()
    {
        var c = new AppConfig();
        PointerConfig.UpdateMirror(c, m => m.CameraID = "cam-1");
        PointerConfig.UpdateKeystrokes(c, k => { k.ShowKeys = false; k.SoundEnabled = true; });
        PointerConfig.UpdateDesktop(c, x => { x.DimMode = DimMode.AllWindowsOfActiveApp; x.DimStrength = 0.7234; });
        var d = StateDetails.Details(c, zoomShowing: true, drawShowing: true);
        Assert.Equal("cam-1", d["mirror"]!["camera"]!.GetValue<string>());
        Assert.False(d["keystrokes"]!["keys"]!.GetValue<bool>()); Assert.True(d["keystrokes"]!["sound"]!.GetValue<bool>());
        Assert.Equal("allWindowsOfActiveApp", d["focusDim"]!["mode"]!.GetValue<string>());
        Assert.Equal(0.72, d["focusDim"]!["strength"]!.GetValue<double>());
        Assert.True(d["zoom"]!["showing"]!.GetValue<bool>()); Assert.True(d["draw"]!["showing"]!.GetValue<bool>());
        Assert.True(StateDetails.FirstRun(true)["welcomeShown"]!.GetValue<bool>());
        Assert.False(StateDetails.FirstRun(false)["welcomeShown"]!.GetValue<bool>());
    }
}
