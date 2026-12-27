using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class LiveDrawTests
{
    private static readonly PenState Pen = new(new ZoomToolsSettings());

    private static void Line(LiveInk ink, double now)
    {
        ink.Begin(new PointD(0, 0), Pen, StrokeKind.Line);
        ink.Move(new PointD(10, 10));
        ink.End(now);
    }

    [Fact]
    public void ModesToggle()
    {
        Assert.Equal(LiveDrawMode.Draw, LiveDrawModes.Toggle(LiveDrawMode.Off));
        Assert.Equal(LiveDrawMode.Off, LiveDrawModes.Toggle(LiveDrawMode.Draw));
        Assert.Equal(LiveDrawMode.Off, LiveDrawModes.Toggle(LiveDrawMode.ClickThrough));
        Assert.Equal(LiveDrawMode.Draw, LiveDrawModes.ToggleThrough(LiveDrawMode.Off));
        Assert.Equal(LiveDrawMode.ClickThrough, LiveDrawModes.ToggleThrough(LiveDrawMode.Draw));
        Assert.Equal(LiveDrawMode.Draw, LiveDrawModes.ToggleThrough(LiveDrawMode.ClickThrough));
    }

    [Fact]
    public void LaserInkFadesAndGoesWhileOtherInkStays()
    {
        var ink = new LiveInk();
        Line(ink, 0);
        ink.Laser = true; ink.LaserSeconds = 2;
        Line(ink, 10);
        var laser = ink.Items[1];
        Assert.Equal(1, LiveInk.Opacity(laser, 11));
        Assert.Equal(0.5, LiveInk.Opacity(laser, 12 - LiveInk.FadeSeconds / 2), 6);
        Assert.False(ink.Expire(11.9));
        Assert.True(ink.Expire(12));
        Assert.Single(ink.Items);
        Assert.False(ink.HasLaserInk);
        Assert.True(ink.Undo());                 // the solid stroke, not the faded one
        Assert.Empty(ink.Items);
        Assert.False(ink.Undo());
    }

    [Fact]
    public void UndoingAnEraseNeverBringsBackFadedInk()
    {
        var ink = new LiveInk { Laser = true, LaserSeconds = 2 };
        Line(ink, 0);
        ink.EraseAll();
        Assert.False(ink.Expire(5));             // nothing on screen went
        Assert.False(ink.Undo());
        Assert.Empty(ink.Items);
    }

    [Theory]
    [InlineData(0.1, 1.5)]
    [InlineData(99, 4)]
    public void LaserSecondsAreHeldToTheirLimits(double asked, double used)
    {
        var ink = new LiveInk { Laser = true, LaserSeconds = asked };
        Line(ink, 0);
        Assert.Equal(used, ink.Items[0].DiesAt);
    }

    [Fact]
    public void StampsCountUpAndUndoAndEraseGiveNumbersBack()
    {
        var ink = new LiveInk { Laser = true };
        Assert.Equal(1, ink.Stamp(new PointD(1, 1), Pen.Colour).Number);
        Assert.Equal(2, ink.Stamp(new PointD(2, 2), Pen.Colour).Number);
        Assert.False(ink.HasLaserInk);
        ink.Undo();
        Assert.Equal(2, ink.NextStamp);
        Assert.True(ink.EraseAll());
        Assert.Equal(1, ink.NextStamp);
        ink.Undo();
        Assert.Equal(2, ink.NextStamp);
    }

    [Fact]
    public void KeysAreDrawsPlusSpaceLAndN()
    {
        Assert.Equal(LiveKey.ClickThrough, LiveKeyMap.For("Space", false, false, false, out _));
        Assert.Equal(LiveKey.ToggleLaser, LiveKeyMap.For("L", false, false, false, out _));
        Assert.Equal(LiveKey.ToggleStamp, LiveKeyMap.For("N", false, false, false, out _));
        Assert.Equal(LiveKey.Leave, LiveKeyMap.For("Escape", false, false, false, out _));
        Assert.Equal(LiveKey.Draw, LiveKeyMap.For("Z", true, false, false, out var undo));
        Assert.Equal(DrawCommandKind.Undo, undo.Kind);
        foreach (var key in new[] { "W", "K", "T" }) Assert.Equal(LiveKey.None, LiveKeyMap.For(key, false, false, false, out _));
        Assert.Equal(LiveKey.None, LiveKeyMap.For("S", true, false, false, out _));
    }
}
