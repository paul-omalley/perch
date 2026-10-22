using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class PresentingTests
{
    [Fact]
    public void SettingsReadTheMacsFileAndKeepWhatTheyDoNotKnow()
    {
        var c = ConfigStore.Decode("{\"version\":2,\"bindings\":[],\"keepAwake\":{\"allowScreenSaver\":true,\"defaultMinutes\":90,\"fromTheFuture\":1}," +
            "\"mirror\":{\"shape\":\"squircle\",\"aspect\":\"sixteenNine\",\"size\":300,\"position\":\"topLeft\",\"cameraID\":\"abc\"},\"desktop\":{\"dimMode\":\"allWindowsOfActiveApp\",\"dimStrength\":0.7}}");
        var k = PointerConfig.KeepAwake(c);
        Assert.True(k.AllowScreenSaver); Assert.True(k.StopOnLowBattery); Assert.Equal(20, k.LowBatteryPercent); Assert.Equal(90, k.DefaultMinutes);
        var m = PointerConfig.Mirror(c);
        Assert.Equal(RingShape.Squircle, m.Shape); Assert.Equal(MirrorAspect.SixteenNine, m.Aspect); Assert.Equal(300, m.Size);
        Assert.Equal(ScreenPosition.TopLeft, m.Position); Assert.True(m.Flipped); Assert.Equal("abc", m.CameraID);
        var d = PointerConfig.Desktop(c);
        Assert.Equal(DimMode.AllWindowsOfActiveApp, d.DimMode); Assert.Equal(0.7, d.DimStrength); Assert.True(d.DimAnimates);

        PointerConfig.UpdateKeepAwake(c, x => x.LowBatteryPercent = 35);
        PointerConfig.UpdateMirror(c, x => x.Size = 333);
        var back = ConfigStore.Encode(c);
        Assert.Contains("\"fromTheFuture\"", back);
        Assert.Contains("\"sixteenNine\"", back);
        Assert.Contains("\"allWindowsOfActiveApp\"", back);
        var again = ConfigStore.Decode(back);
        Assert.Equal(35, PointerConfig.KeepAwake(again).LowBatteryPercent);
        Assert.Equal(333, PointerConfig.Mirror(again).Size);
    }

    [Fact]
    public void ClampingKeepsValuesSane()
    {
        var m = new MirrorSettings { Size = 5000, Opacity = 0, Contrast = 9 }.Clamped();
        Assert.Equal(900, m.Size); Assert.Equal(0.2, m.Opacity); Assert.Equal(1.5, m.Contrast);
        Assert.Equal(5, new KeepAwakeSettings { LowBatteryPercent = 1 }.Clamped().LowBatteryPercent);
        Assert.Equal(0.95, new DesktopSettings { DimStrength = 5 }.Clamped().DimStrength);
        Assert.Equal(300 / (16.0 / 9), new MirrorSettings { Aspect = MirrorAspect.SixteenNine, Size = 300 }.WindowSize().Height, 6);
    }

    [Fact]
    public void DurationsAreSaidInWords()
    {
        Assert.Equal("Until turned off", KeepAwakeSettings.Title(null));
        Assert.Equal("30 minutes", KeepAwakeSettings.Title(30));
        Assert.Equal("1 hour", KeepAwakeSettings.Title(60));
        Assert.Equal("4 hours", KeepAwakeSettings.Title(240));
        Assert.Equal("1 h 30 min", KeepAwakeSettings.Title(90));
        Assert.Equal("1:05:09", KeepAwakeSettings.Countdown(3909));
        Assert.Equal("4:30", KeepAwakeSettings.Countdown(270));
    }

    [Fact]
    public void KeepAwakeLetsGoOnALockedScreenAndOnALowBattery()
    {
        var s = new KeepAwakeSettings { LockScreenAllowsSleep = true, StopOnLowBattery = true, LowBatteryPercent = 20 };
        Assert.True(KeepAwakeRules.ShouldHold(s, false, 80, false));
        Assert.False(KeepAwakeRules.ShouldHold(s, true, 80, false));
        Assert.False(KeepAwakeRules.ShouldHold(s, false, 15, false));
        Assert.True(KeepAwakeRules.ShouldHold(s, false, 15, true));
        Assert.True(KeepAwakeRules.ShouldHold(s, false, null, false));          // no battery: a desktop PC
        Assert.True(KeepAwakeRules.ShouldStopForBattery(s, 20, false));
        Assert.False(KeepAwakeRules.ShouldStopForBattery(s, 21, false));
        var off = new KeepAwakeSettings { LockScreenAllowsSleep = false, StopOnLowBattery = false };
        Assert.True(KeepAwakeRules.ShouldHold(off, true, 3, false));
    }

    [Fact]
    public void FocusDimKeepsTheActiveWindowOrTheActiveAppsFrontWindowsBright()
    {
        // Front to back: a tool window, two windows of app 10, one of app 20, one more of app 10 further back.
        var windows = new[] { new ScreenWindow(1, 99, 25), new ScreenWindow(2, 10, 0), new ScreenWindow(3, 10, 0), new ScreenWindow(4, 20, 0), new ScreenWindow(5, 10, 0) };
        Assert.Equal(2, FocusDimRules.Anchor(DimMode.ActiveWindow, windows, 10)?.Number);
        Assert.Equal(new long[] { 2 }, FocusDimRules.Bright(DimMode.ActiveWindow, windows, 10).Select(w => w.Number));
        Assert.Equal(3, FocusDimRules.Anchor(DimMode.AllWindowsOfActiveApp, windows, 10)?.Number);      // the run at the front, not window 5
        Assert.Equal(new long[] { 2, 3 }, FocusDimRules.Bright(DimMode.AllWindowsOfActiveApp, windows, 10).Select(w => w.Number));
        Assert.Null(FocusDimRules.Anchor(DimMode.ActiveWindow, windows, 30));                          // no window: nothing is dimmed
        Assert.Empty(FocusDimRules.Bright(DimMode.ActiveWindow, Array.Empty<ScreenWindow>(), 10));
    }
}

public class WallpaperAndPictureTests
{
    [Fact]
    public void TheRegistryValuesMeanTheFitsWindowsDescribes()
    {
        Assert.Equal(WallpaperFit.Center, WallpaperLayout.From(0, false));
        Assert.Equal(WallpaperFit.Tile, WallpaperLayout.From(0, true));
        Assert.Equal(WallpaperFit.Stretch, WallpaperLayout.From(2, false));
        Assert.Equal(WallpaperFit.Fit, WallpaperLayout.From(6, false));
        Assert.Equal(WallpaperFit.Fill, WallpaperLayout.From(10, false));
        Assert.Equal(WallpaperFit.Span, WallpaperLayout.From(22, false));
    }

    [Fact]
    public void FillCoversTheScreenAndFitLeavesBars()
    {
        // A 4000 x 2000 picture on a 1920 x 1080 screen.
        var fill = WallpaperLayout.Place(WallpaperFit.Fill, 4000, 2000, 1920, 1080);
        Assert.Equal(2160, fill.Width, 6); Assert.Equal(1080, fill.Height, 6); Assert.Equal(-120, fill.X, 6); Assert.Equal(0, fill.Y, 6);
        var fit = WallpaperLayout.Place(WallpaperFit.Fit, 4000, 2000, 1920, 1080);
        Assert.Equal(1920, fit.Width, 6); Assert.Equal(960, fit.Height, 6); Assert.Equal(60, fit.Y, 6);
        var centre = WallpaperLayout.Place(WallpaperFit.Center, 800, 600, 1920, 1080);
        Assert.Equal(560, centre.X, 6); Assert.Equal(240, centre.Y, 6);
        var stretch = WallpaperLayout.Place(WallpaperFit.Stretch, 800, 600, 1920, 1080);
        Assert.Equal((0, 0, 1920, 1080), stretch);
    }

    [Fact]
    public void PictureAdjustmentsDoNothingWhenNeutralAndMoveLevelsWhenNot()
    {
        var px = new byte[] { 10, 100, 200, 255, 50, 50, 50, 255 };
        var same = (byte[])px.Clone();
        PictureAdjust.Apply(same, same.Length, 0, 1, 1);
        Assert.Equal(px, same);

        var bright = (byte[])px.Clone();
        PictureAdjust.Apply(bright, bright.Length, 0.2, 1, 1);
        Assert.True(bright[0] > px[0] && bright[1] > px[1] && bright[2] > px[2]);
        Assert.Equal(255, bright[3]);                                   // alpha is never touched

        var grey = (byte[])px.Clone();
        PictureAdjust.Apply(grey, grey.Length, 0, 1, 0);
        Assert.Equal(grey[0], grey[1]); Assert.Equal(grey[1], grey[2]); // no colour left

        var flat = (byte[])px.Clone();
        PictureAdjust.Apply(flat, flat.Length, 0, 0.5, 1);
        Assert.True(Math.Abs(flat[2] - flat[0]) < Math.Abs(px[2] - px[0]));
    }
}
