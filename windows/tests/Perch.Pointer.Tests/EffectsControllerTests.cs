using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class EffectsControllerTests
{
    private sealed class FakeOutput : IEffectsOutput
    {
        public PointD Pointer = new(500, 400);
        public List<RectD> Screens = new() { new RectD(0, 0, 1920, 1080) };
        public List<string> Log = new();
        public PointD? Warped;
        public bool PointerFrozen;
        public PointD LastMove;
        public int Shows, Hides, FadeHides;

        public PointD PointerPosition() => Pointer;
        public IReadOnlyList<RectD> ScreenFrames() => Screens;
        public void Show(EffectKind kind, PointD position, bool followsPointer) { Shows++; LastMove = position; Log.Add($"show {kind} {(followsPointer ? "follow" : "free")}"); }
        public void Move(PointD position) => LastMove = position;
        public void Hide(bool fade) { Hides++; if (fade) FadeHides++; Log.Add(fade ? "hide fade" : "hide now"); }
        public void WarpPointer(PointD position) { Warped = position; Pointer = position; }
        public void SetPointerFrozen(bool frozen) { PointerFrozen = frozen; Log.Add(frozen ? "freeze" : "release"); }
        public void Flash(string text) => Log.Add("flash " + text);
    }

    private static (EffectsController C, FakeOutput O) Make(Action<EffectSettings>? tweak = null)
    {
        var o = new FakeOutput();
        var c = new EffectsController(o);
        var e = new EffectSettings();
        tweak?.Invoke(e);
        c.Configure(e, new GateConfig());
        return (c, o);
    }

    [Fact]
    public void NothingShowsWhenTheButtonGoesDownButThePointerFreezesAtOnce()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        Assert.Equal(0, o.Shows);
        Assert.True(o.PointerFrozen);
        Assert.True(c.WantsTicks);
    }

    [Fact]
    public void MovingFarEnoughStartsTheSpotlightAtThePointer()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        c.RawMotion(10, 10, 0.05);
        Assert.Equal(0, o.Shows);
        c.RawMotion(15, 15, 0.10);
        Assert.Equal(new[] { "freeze", "show Vignette free" }, o.Log);
        Assert.Equal(new PointD(500, 400), o.LastMove);
    }

    [Fact]
    public void AStillHoldOpensTheGateOnTheTimer()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        c.Tick(0.3);
        Assert.Equal(0, o.Shows);
        c.Tick(0.6);
        Assert.Equal(1, o.Shows);
    }

    [Fact]
    public void InHighlightFirstTheEffectMovesByRawCountsWhileThePointerStaysPut()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);               // opens the gate
        c.RawMotion(10, -5, 0.12);
        c.RawMotion(20, -5, 0.14);
        c.Tick(0.16);
        Assert.Equal(new PointD(530, 390), o.LastMove);
        Assert.Equal(new PointD(500, 400), o.Pointer);     // the real pointer was never moved
    }

    [Fact]
    public void TheMotionScaleMultipliesTheCounts()
    {
        var (c, o) = Make(e => e.MotionScale = 2);
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.RawMotion(10, 0, 0.12);
        c.Tick(0.14);
        Assert.Equal(520, o.LastMove.X);
    }

    [Fact]
    public void TheEffectIsKeptOnScreen()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.RawMotion(5000, 5000, 0.12);
        c.Tick(0.14);
        Assert.True(o.LastMove.X <= 1919 && o.LastMove.Y <= 1079);
    }

    [Fact]
    public void BoxingKeepsItOnTheScreenItStartedOn()
    {
        var (c, o) = Make(e => e.Boxing = true);
        o.Screens.Add(new RectD(1920, 0, 1920, 1080));
        o.Pointer = new PointD(1900, 500);
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.RawMotion(400, 0, 0.12);
        c.Tick(0.14);
        Assert.True(o.LastMove.X < 1920);
    }

    [Fact]
    public void WithoutBoxingItCanCrossToTheNextScreen()
    {
        var (c, o) = Make();
        o.Screens.Add(new RectD(1920, 0, 1920, 1080));
        o.Pointer = new PointD(1900, 500);
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.RawMotion(400, 0, 0.12);
        c.Tick(0.14);
        Assert.True(o.LastMove.X > 1920);
    }

    [Fact]
    public void LettingGoFadesTheEffectAndFreesThePointer()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.HoldUp(0.5);
        Assert.Equal("hide fade", o.Log[^1]);
        Assert.False(o.PointerFrozen);
        Assert.False(c.SessionOpen);
        Assert.False(c.WantsTicks);
    }

    [Fact]
    public void AShortPressShowsNothingAndFreesThePointer()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        c.HoldUp(0.2);
        Assert.Equal(0, o.Shows);
        Assert.False(o.PointerFrozen);
    }

    [Fact]
    public void ADoublePressCyclesTheEffect()
    {
        var (c, o) = Make();
        Assert.Equal(EffectKind.Vignette, c.CurrentEffect);
        c.HoldDown(0); c.HoldUp(0.1);
        c.HoldDown(0.4); c.HoldUp(0.5);
        Assert.Equal(EffectKind.Magnifier, c.CurrentEffect);
        Assert.Contains("flash Magnifier", o.Log);
        c.HoldDown(1.0); c.RawMotion(40, 0, 1.1);
        Assert.Equal("show Magnifier free", o.Log[^1]);
    }

    [Fact]
    public void CyclingWrapsAround()
    {
        var (c, _) = Make();
        for (var i = 0; i < 2; i++) { c.HoldDown(i * 10); c.HoldUp(i * 10 + 0.1); c.HoldDown(i * 10 + 0.3); c.HoldUp(i * 10 + 0.4); }
        Assert.Equal(EffectKind.Vignette, c.CurrentEffect);       // two effects, two cycles: back to the start
    }

    [Fact]
    public void CursorFirstFollowsTheRealPointer()
    {
        var (c, o) = Make(e => e.PointerMode = PointerMode.CursorFirst);
        c.HoldDown(0);
        Assert.False(o.PointerFrozen);
        c.RawMotion(30, 0, 0.1);
        Assert.Equal("show Vignette follow", o.Log[^1]);
        o.Pointer = new PointD(700, 300);
        c.Tick(0.12);
        Assert.Equal(new PointD(700, 300), o.LastMove);
    }

    [Fact]
    public void KeepTheEffectAfterReleaseUntilItIsDismissed()
    {
        var (c, o) = Make(e => e.Freeze = true);
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.HoldUp(0.5);
        Assert.True(c.IsFrozen);
        Assert.Equal(0, o.FadeHides);
        c.PointerMovedWhileFrozen(0.55);          // the tail of the release's own motion: ignored
        Assert.True(c.IsFrozen);
        c.PointerMovedWhileFrozen(0.8);
        Assert.False(c.IsFrozen);
        Assert.Equal(1, o.FadeHides);
    }

    [Fact]
    public void AClickDismissesAKeptEffect()
    {
        var (c, o) = Make(e => e.Freeze = true);
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.HoldUp(0.5);
        c.DismissFrozenEffect();
        Assert.False(c.IsFrozen);
        Assert.Equal(1, o.FadeHides);
    }

    [Fact]
    public void PressingAgainDismissesAKeptEffectFirst()
    {
        var (c, o) = Make(e => e.Freeze = true);
        c.HoldDown(0); c.RawMotion(30, 0, 0.1); c.HoldUp(0.5);
        c.HoldDown(2);
        Assert.False(c.IsFrozen);
        Assert.Equal(1, o.FadeHides);
    }

    [Fact]
    public void CentreOnStartWarpsThePointerToTheCentreOfItsScreen()
    {
        var (c, o) = Make(e => e.CenterOnStart = true);
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        Assert.Equal(new PointD(960, 540), o.Warped);
        Assert.Equal(new PointD(960, 540), o.LastMove);
    }

    // ---- toggle mode

    [Fact]
    public void ToggleTheFirstClickShowsTheEffectAtOnceAndItFollowsThePointer()
    {
        var (c, o) = Make();
        c.ToggleClicked(0);
        Assert.Equal("show Vignette follow", o.Log[^1]);
        Assert.True(c.WantsTicks);
        o.Pointer = new PointD(900, 200);
        c.Tick(0.1);
        Assert.Equal(new PointD(900, 200), o.LastMove);
    }

    [Fact]
    public void ToggleASingleClickTurnsItOffAfterTheWindow()
    {
        var (c, o) = Make();
        c.ToggleClicked(0);
        c.ToggleClicked(5);
        c.Tick(5.2);
        Assert.True(c.SessionOpen);
        c.Tick(5.45);
        Assert.False(c.SessionOpen);
        Assert.Equal("hide fade", o.Log[^1]);
        Assert.False(c.WantsTicks);
    }

    [Fact]
    public void ToggleADoubleClickCyclesWithoutFlickeringOff()
    {
        var (c, o) = Make();
        c.ToggleClicked(0);
        c.ToggleClicked(5);
        c.ToggleClicked(5.2);
        Assert.Equal(EffectKind.Magnifier, c.CurrentEffect);
        Assert.Equal("show Magnifier follow", o.Log[^1]);
        Assert.Contains("hide now", o.Log);                    // the old effect went at once, not by a fade
        c.Tick(6);
        Assert.True(c.SessionOpen);
    }

    // ---- safety

    [Fact]
    public void CancelAllLeavesNothingOnScreenAndFreesThePointer()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.CancelAll();
        Assert.False(c.SessionOpen);
        Assert.False(o.PointerFrozen);
        Assert.False(c.WantsTicks);
        Assert.Equal("hide fade", o.Log[^1]);
    }

    [Fact]
    public void ADisplayChangeDismissesAnEffectAtOnce()
    {
        var (c, o) = Make();
        c.ToggleClicked(0);
        c.ScreensChanged();
        Assert.False(c.SessionOpen);
        Assert.Equal("hide now", o.Log[^1]);
        Assert.False(c.ToggleIsOn);
    }

    [Fact]
    public void ADisplayChangeWithNothingShowingDoesNothing()
    {
        var (c, o) = Make();
        c.ScreensChanged();
        Assert.Empty(o.Log);
    }

    [Fact]
    public void AHoldWhoseReleaseWasLostEndsItself()
    {
        var (c, o) = Make();
        c.HoldDown(0);
        c.RawMotion(30, 0, 0.1);
        c.Tick(10);
        Assert.True(c.IsHolding);
        c.Tick(40);                          // 30 s of nothing
        Assert.False(c.IsHolding);
        Assert.False(o.PointerFrozen);
        Assert.False(c.SessionOpen);
    }

    [Fact]
    public void ARealHoldThatKeepsMovingIsNotCutOff()
    {
        var (c, _) = Make();
        c.HoldDown(0);
        for (var t = 1.0; t < 100; t += 1) c.RawMotion(5, 0, t);
        c.Tick(100.5);
        Assert.True(c.IsHolding);
    }

    [Fact]
    public void PreviewShowsForThreeSecondsThenFades()
    {
        var (c, o) = Make();
        c.Preview(EffectKind.Magnifier, 0);
        Assert.Equal("show Magnifier follow", o.Log[^1]);
        c.Tick(1);
        Assert.True(c.SessionOpen);
        c.Tick(3.1);
        Assert.False(c.SessionOpen);
        Assert.Equal("hide fade", o.Log[^1]);
        Assert.False(c.WantsTicks);
    }

    [Fact]
    public void APreviewIsIgnoredWhileSomethingElseIsShowing()
    {
        var (c, o) = Make();
        c.ToggleClicked(0);
        var shows = o.Shows;
        c.Preview(EffectKind.Vignette, 1);
        Assert.Equal(shows, o.Shows);
    }

    [Fact]
    public void ANoEffectsListStillShowsTheSpotlight()
    {
        var (c, _) = Make(e => e.Selected = new List<EffectKind>());
        Assert.Equal(EffectKind.Vignette, c.CurrentEffect);
    }
}
