using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The pointer tools' settings and pure logic: a port of Tests/RemapperCoreTests/PointerToolsTests.swift.</summary>
public class PointerToolsTests
{
    // Two 1000 x 800 displays side by side.
    private static readonly RectD Left = new(0, 0, 1000, 800);
    private static readonly RectD Right = new(1000, 0, 1000, 800);
    private static readonly RectD[] Both = { Left, Right };

    private static PointD P(double x, double y) => new(x, y);

    // ---- settings

    [Fact]
    public void SettingsRoundTripAndTolerateMissingKeys()
    {
        var s = new PointerToolsSettings { WrapEnabled = true, SpotlightKey = SpotlightKey.Option, JumpKeyCode = 38, JumpModifiers = { "control", "option" } };
        var back = ConfigJson.Deserialize<PointerToolsSettings>(ConfigJson.Serialize(s))!;
        Assert.Equal(s, back);
        Assert.Equal(new PointerToolsSettings(), ConfigJson.Deserialize<PointerToolsSettings>("{}"));
        var odd = ConfigJson.Deserialize<PointerToolsSettings>("""{"spotlightKey":"banana","hideAfterSeconds":"x"}""")!;
        Assert.True(odd.SpotlightKey == SpotlightKey.Control && odd.HideAfterSeconds == 3);
    }

    [Fact]
    public void WrongTypedKeysFallBackOneAtATimeAndTheRestAreKept()
    {
        var s = ConfigJson.Deserialize<PointerToolsSettings>("""{"wrapEnabled":"yes","hideEnabled":true,"spotlightRadius":[1],"spotlightDim":0.3,"jumpKeyCode":"j","jumpModifiers":["control",3],"jumpMapWidth":null}""")!;
        Assert.False(s.WrapEnabled);
        Assert.True(s.HideEnabled);
        Assert.Equal(140, s.SpotlightRadius);
        Assert.Equal(0.3, s.SpotlightDim);
        Assert.Null(s.JumpKeyCode);
        Assert.Empty(s.JumpModifiers);
        Assert.Equal(0.6, s.JumpMapWidth);
        Assert.Null(ConfigJson.Deserialize<PointerToolsSettings>("""{"jumpKeyCode":38.5}""")!.JumpKeyCode);
        Assert.Equal(38, ConfigJson.Deserialize<PointerToolsSettings>("""{"jumpKeyCode":38.0}""")!.JumpKeyCode);
    }

    [Fact]
    public void WritesTheMacsKeysAndLeavesOutNoKeyCode()
    {
        var json = JsonDocument.Parse(ConfigJson.Serialize(new PointerToolsSettings())).RootElement;
        var names = json.EnumerateObject().Select(p => p.Name).OrderBy(n => n, StringComparer.Ordinal).ToArray();
        Assert.Equal(new[]
        {
            "hideAfterSeconds", "hideEnabled", "hideWhileTyping", "jumpEnabled", "jumpMapWidth", "jumpModifiers", "jumpPreviews",
            "spotlightDim", "spotlightEnabled", "spotlightFadeSeconds", "spotlightKey", "spotlightRadius",
            "wrapEnabled", "wrapHorizontal", "wrapOnSingleDisplay", "wrapVertical", "wrapWhileDragging",
        }, names);
        Assert.Equal("control", json.GetProperty("spotlightKey").GetString());
        Assert.Equal(3, json.GetProperty("hideAfterSeconds").GetDouble());
        Assert.Equal(JsonValueKind.Array, json.GetProperty("jumpModifiers").ValueKind);
        var withKey = JsonDocument.Parse(ConfigJson.Serialize(new PointerToolsSettings { JumpKeyCode = 38, SpotlightKey = SpotlightKey.Command })).RootElement;
        Assert.Equal(38, withKey.GetProperty("jumpKeyCode").GetInt32());
        Assert.Equal("command", withKey.GetProperty("spotlightKey").GetString());
    }

    [Fact]
    public void ReadsWhatTheMacWrote()
    {
        const string mac = """{"wrapEnabled":true,"wrapHorizontal":false,"wrapVertical":true,"wrapOnSingleDisplay":false,"wrapWhileDragging":true,"hideEnabled":true,"hideAfterSeconds":5.5,"hideWhileTyping":false,"spotlightEnabled":true,"spotlightKey":"shift","spotlightRadius":200,"spotlightDim":0.75,"spotlightFadeSeconds":4,"jumpEnabled":true,"jumpKeyCode":38,"jumpModifiers":["control","option"],"jumpMapWidth":0.5,"jumpPreviews":false}""";
        var s = ConfigJson.Deserialize<PointerToolsSettings>(mac)!;
        Assert.True(s.WrapEnabled && !s.WrapHorizontal && s.WrapVertical && s.WrapWhileDragging);
        Assert.True(s.HideEnabled && s.HideAfterSeconds == 5.5 && !s.HideWhileTyping);
        Assert.True(s.SpotlightEnabled && s.SpotlightKey == SpotlightKey.Shift && s.SpotlightRadius == 200 && s.SpotlightDim == 0.75 && s.SpotlightFadeSeconds == 4);
        Assert.True(s.JumpEnabled && s.JumpKeyCode == 38 && s.JumpMapWidth == 0.5 && !s.JumpPreviews);
        Assert.Equal(new[] { "control", "option" }, s.JumpModifiers);
    }

    [Fact]
    public void KeysThisVersionDoesNotKnowSurviveASave()
    {
        var s = ConfigJson.Deserialize<PointerToolsSettings>("""{"wrapEnabled":true,"somethingNew":{"keep":"me"}}""")!;
        var again = JsonDocument.Parse(ConfigJson.Serialize(s)).RootElement;
        Assert.Equal("me", again.GetProperty("somethingNew").GetProperty("keep").GetString());
        Assert.True(again.GetProperty("wrapEnabled").GetBoolean());
    }

    [Fact]
    public void ClampsLimits()
    {
        var s = new PointerToolsSettings { HideAfterSeconds = 0, SpotlightRadius = 9999, SpotlightDim = 0, SpotlightFadeSeconds = -4, JumpMapWidth = 5 };
        var c = s.Clamped();
        Assert.True(c.HideAfterSeconds == 0.5 && c.SpotlightRadius == 400 && c.SpotlightDim == 0.1 && c.SpotlightFadeSeconds == 0 && c.JumpMapWidth == 0.9);
        var low = new PointerToolsSettings { HideAfterSeconds = 999, SpotlightRadius = 1, SpotlightDim = 5, SpotlightFadeSeconds = 99, JumpMapWidth = 0 }.Clamped();
        Assert.True(low.HideAfterSeconds == 60 && low.SpotlightRadius == 60 && low.SpotlightDim == 0.95 && low.SpotlightFadeSeconds == 30 && low.JumpMapWidth == 0.3);
    }

    [Fact]
    public void OffByDefault()
    {
        var s = new PointerToolsSettings();
        Assert.True(!s.WrapEnabled && !s.HideEnabled && !s.SpotlightEnabled && !s.JumpEnabled);
        Assert.Equal(s, PointerConfig.PointerTools(new AppConfig()));
        Assert.Equal("pointerTools", PointerConfig.PointerToolsSection);
    }

    [Fact]
    public void TheSectionIsSavedAndReadBack()
    {
        var c = new AppConfig();
        PointerConfig.UpdatePointerTools(c, p => { p.WrapEnabled = true; p.HideAfterSeconds = 9; });
        var again = ConfigStore.Decode(ConfigStore.Encode(c));
        Assert.True(PointerConfig.PointerTools(again).WrapEnabled);
        Assert.Equal(9, PointerConfig.PointerTools(again).HideAfterSeconds);
    }

    // ---- Cursor Wrap

    private static PointD? Wrap(PointD at, PointD delta, IReadOnlyList<RectD> displays, bool h = true, bool v = true, bool single = false) =>
        CursorWrap.Target(at, delta, displays, h, v, single);

    [Fact]
    public void WrapsLeftEdgeToTheFarRight() => Assert.Equal(P(1998, 300), Wrap(P(0, 300), P(-5, 0), Both));

    [Fact]
    public void WrapsRightEdgeToTheFarLeft() => Assert.Equal(P(2, 120), Wrap(P(1999, 120), P(4, 0), Both));

    [Fact]
    public void DoesNotWrapAtTheSeamBetweenDisplays()
    {
        Assert.Null(Wrap(P(999, 300), P(5, 0), Both));
        Assert.Null(Wrap(P(1000, 300), P(-5, 0), Both));
    }

    [Fact]
    public void OnlyWrapsWhenPushingOutward()
    {
        Assert.Null(Wrap(P(0, 300), P(5, 0), Both));
        Assert.Null(Wrap(P(0, 300), P(0, 0), Both));
    }

    [Fact]
    public void WrapsVerticallyAndRespectsTheAxisSettings()
    {
        Assert.Equal(P(400, 798), Wrap(P(400, 0), P(0, -3), Both));
        Assert.Equal(P(1400, 2), Wrap(P(1400, 799), P(0, 3), Both));
        Assert.Null(Wrap(P(400, 0), P(0, -3), Both, v: false));
        Assert.Null(Wrap(P(0, 300), P(-5, 0), Both, h: false));
    }

    [Fact]
    public void ASingleDisplayDoesNotWrapUnlessAllowed()
    {
        var one = new[] { Left };
        Assert.Null(Wrap(P(0, 300), P(-5, 0), one));
        Assert.Equal(P(998, 300), Wrap(P(0, 300), P(-5, 0), one, single: true));
    }

    [Fact]
    public void StaggeredDisplaysLandOnTheLevelOneOrTheNearest()
    {
        // The right display sits lower than the left one, so only part of the height is level.
        var a = new RectD(0, 0, 1000, 800);
        var b = new RectD(1000, 500, 1000, 800);
        // Level with b: lands on b at the same height.
        Assert.Equal(P(1998, 600), Wrap(P(0, 600), P(-5, 0), new[] { a, b }, v: false));
        // Above b: nothing is level, so it lands on b's nearest edge.
        Assert.Equal(P(1998, 501), Wrap(P(0, 100), P(-5, 0), new[] { a, b }, v: false));
    }

    [Fact]
    public void NegativeCoordinatesWorkLikeAnyOther()
    {
        // A monitor to the left of the primary one, as Windows lays them out (the primary display is at 0,0).
        var left = new RectD(-1920, 0, 1920, 1080);
        var primary = new RectD(0, 0, 2560, 1440);
        var displays = new[] { primary, left };
        Assert.Equal(P(2558, 300), Wrap(P(-1920, 300), P(-4, 0), displays));
        Assert.Equal(P(-1918, 300), Wrap(P(2559, 300), P(4, 0), displays));
        Assert.Null(Wrap(P(-1, 300), P(-4, 0), displays));                                       // the seam between the two
        Assert.Equal(P(500, 1438), Wrap(P(500, 0), P(0, -2), displays));                         // the tallest display's far edge
    }

    // ---- Auto Hide Cursor

    [Fact]
    public void HidesAfterTheDelayAndShowsOnMovement()
    {
        var h = new AutoHideCursor(3, false, 0);
        Assert.Equal(CursorChange.None, h.Tick(2.9));
        Assert.Equal(CursorChange.Hide, h.Tick(3.0));
        Assert.Equal(CursorChange.None, h.Tick(4));                      // already hidden
        Assert.Equal(CursorChange.Show, h.Moved(5));
        Assert.Equal(CursorChange.None, h.Moved(5.1));
        Assert.Equal(CursorChange.None, h.Tick(7.9));
        Assert.Equal(CursorChange.Hide, h.Tick(8.2));
    }

    [Fact]
    public void TypingHidesAtOnceWhenAsked()
    {
        var on = new AutoHideCursor(3, true, 0);
        Assert.Equal(CursorChange.Hide, on.KeyPressed(1));
        Assert.Equal(CursorChange.None, on.KeyPressed(1.1));
        Assert.Equal(CursorChange.Show, on.Moved(2));
        var off = new AutoHideCursor(3, false, 0);
        Assert.Equal(CursorChange.None, off.KeyPressed(1));
    }

    [Fact]
    public void ResetBringsThePointerBack()
    {
        var h = new AutoHideCursor(1, false, 0);
        h.Tick(2);
        Assert.Equal(CursorChange.Show, h.Reset(3));
        Assert.Equal(CursorChange.None, h.Reset(3));
    }

    // ---- Double tap

    [Fact]
    public void TwoQuickTapsFire()
    {
        var d = new DoubleTapDetector();
        Assert.False(d.Pressed(0)); d.Released(0.08);
        Assert.True(d.Pressed(0.25));
    }

    [Fact]
    public void SlowTapsAndLongHoldsDoNotFire()
    {
        var d = new DoubleTapDetector();
        Assert.False(d.Pressed(0)); d.Released(0.08);
        Assert.False(d.Pressed(0.6));                       // too slow
        d.Released(0.65);
        var held = new DoubleTapDetector();
        Assert.False(held.Pressed(0)); held.Released(0.9);       // held, not tapped
        Assert.False(held.Pressed(1.0));
    }

    [Fact]
    public void UsingAnotherKeyBetweenCancels()
    {
        var d = new DoubleTapDetector();
        Assert.False(d.Pressed(0)); d.Released(0.05);
        d.Interrupted();                                    // Ctrl+C
        Assert.False(d.Pressed(0.2));
    }

    [Fact]
    public void AThirdTapStartsOver()
    {
        var d = new DoubleTapDetector();
        d.Pressed(0); d.Released(0.05);
        Assert.True(d.Pressed(0.2)); d.Released(0.25);
        Assert.False(d.Pressed(0.4));
    }

    // ---- the key watcher that feeds the detector

    private static bool Tap(SpotlightKeyWatcher w, PointerModifiers key, double at, double heldFor = 0.06)
    {
        var fired = w.ModifiersChanged(key, at);
        w.ModifiersChanged(PointerModifiers.None, at + heldFor);
        return fired;
    }

    [Fact]
    public void TappingTheChosenKeyTwiceFires()
    {
        var w = new SpotlightKeyWatcher { Key = SpotlightKey.Option };
        Assert.False(Tap(w, PointerModifiers.Option, 0));
        Assert.True(Tap(w, PointerModifiers.Option, 0.2));
    }

    [Fact]
    public void TheOtherModifiersDoNotCountAndSpoilATap()
    {
        var w = new SpotlightKeyWatcher { Key = SpotlightKey.Control };
        Assert.False(Tap(w, PointerModifiers.Shift, 0));
        Assert.False(Tap(w, PointerModifiers.Shift, 0.2));
        // Ctrl+Shift is not a tap of Ctrl, and cancels one in progress.
        Assert.False(Tap(w, PointerModifiers.Control, 1));
        w.ModifiersChanged(PointerModifiers.Control | PointerModifiers.Shift, 1.2);
        w.ModifiersChanged(PointerModifiers.None, 1.25);
        Assert.False(Tap(w, PointerModifiers.Control, 1.3));
    }

    [Fact]
    public void ATypedKeyBetweenTapsCancels()
    {
        var w = new SpotlightKeyWatcher { Key = SpotlightKey.Control };
        Assert.False(Tap(w, PointerModifiers.Control, 0));
        w.OtherKey();                                       // Ctrl, C
        Assert.False(Tap(w, PointerModifiers.Control, 0.2));
    }

    [Fact]
    public void ChangingTheKeyStartsOver()
    {
        var w = new SpotlightKeyWatcher { Key = SpotlightKey.Control };
        Assert.False(Tap(w, PointerModifiers.Control, 0));
        w.Key = SpotlightKey.Shift;
        Assert.False(Tap(w, PointerModifiers.Shift, 0.2));
        Assert.True(Tap(w, PointerModifiers.Shift, 0.4));
    }

    // ---- Mouse Jump map

    [Fact]
    public void MapFitsAndMapsClicksBack()
    {
        var map = JumpMap.Layout(Both, 432, 16, 0);
        Assert.Equal(432, map.Size.Width);
        Assert.Equal(2, map.Entries.Count);
        // 2000 pixels across 400 units of map: scale 0.2.
        Assert.True(Math.Abs(map.Scale - 0.2) < 0.0001);
        Assert.Equal(P(500, 200), map.RealPoint(P(16 + 100, 16 + 40)));          // 100 map units in = 500 real
        Assert.Equal(P(1500, 500), map.RealPoint(P(16 + 300, 16 + 100)));
    }

    [Fact]
    public void ClicksBetweenDisplaysGoNowhere()
    {
        var map = JumpMap.Layout(Both, 432, 16, 6);
        Assert.Null(map.RealPoint(P(16 + 200, 40)));                // the gap at the seam
        Assert.Null(map.RealPoint(P(2, 2)));
    }

    [Fact]
    public void PointerMarkerMapsOntoTheDrawnDisplay()
    {
        var map = JumpMap.Layout(Both, 432, 16, 0);
        Assert.Equal(P(16 + 300, 16 + 80), map.MapPoint(P(1500, 400)));
        Assert.Null(map.MapPoint(P(5000, 5)));
    }

    [Fact]
    public void ADisplayAboveOrBelowKeepsItsPlace()
    {
        var below = new RectD(0, 800, 1000, 600);
        var map = JumpMap.Layout(new[] { Left, below }, 232, 16, 0);
        Assert.True(map.Entries[1].Drawn.MinY > map.Entries[0].Drawn.MaxY - 0.01);
        Assert.True(map.Size.Height > 232 * 0.7);
    }

    [Fact]
    public void ADisplayLeftOfTheOriginKeepsItsPlace()
    {
        var left = new RectD(-1920, 0, 1920, 1080);
        var primary = new RectD(0, 0, 2560, 1440);
        var map = JumpMap.Layout(new[] { primary, left }, 500, 16, 0);
        Assert.True(map.Entries[1].Drawn.MaxX <= map.Entries[0].Drawn.MinX + 0.01);
        var click = map.MapPoint(P(-960, 540))!.Value;
        var back = map.RealPoint(click)!.Value;
        Assert.True(Math.Abs(back.X + 960) < 0.001 && Math.Abs(back.Y - 540) < 0.001);
        Assert.Equal(1, map.IndexAt(click));
    }

    [Fact]
    public void NoDisplaysMeansAnEmptyMap()
    {
        var map = JumpMap.Layout(Array.Empty<RectD>(), 400);
        Assert.Empty(map.Entries);
        Assert.Null(map.RealPoint(P(1, 1)));
    }
}
