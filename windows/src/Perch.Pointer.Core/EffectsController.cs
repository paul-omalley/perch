namespace Perch.Pointer.Core;

/// <summary>What the effects flow needs from Windows: where the pointer and screens are, and a way to show, move and hide an effect.</summary>
public interface IEffectsOutput
{
    /// <summary>The real pointer, in virtual desktop pixels.</summary>
    PointD PointerPosition();
    /// <summary>Every screen, in virtual desktop pixels.</summary>
    IReadOnlyList<RectD> ScreenFrames();
    /// <summary>Put an effect on screen. When <paramref name="followsPointer"/> the effect tracks the real pointer by itself.</summary>
    void Show(EffectKind kind, PointD position, bool followsPointer);
    void Move(PointD position);
    /// <summary>Take the effect away: fade out, or at once.</summary>
    void Hide(bool fade);
    /// <summary>Move the real pointer.</summary>
    void WarpPointer(PointD position);
    /// <summary>Hold the real pointer still (highlight first) or let it go.</summary>
    void SetPointerFrozen(bool frozen);
    /// <summary>A short message for the user ("Magnifier").</summary>
    void Flash(string text);
}

/// <summary>
/// The effects flow for the spotlight and magnifier, ported from the Mac's Engine.swift: hold the button (the activation gate),
/// or click to toggle (a double click cycles). All time is injected, and everything Windows-specific goes through
/// <see cref="IEffectsOutput"/>, so the whole flow is unit tested. Not thread safe: call it from one thread (the UI thread).
/// </summary>
public sealed class EffectsController
{
    /// <summary>A hold whose ball and button have been still this long is assumed to have lost its release, and ends.</summary>
    public const double HoldIdleLimitSeconds = 30;
    /// <summary>Ignore the tail of the motion that was happening at release before a frozen effect is dismissed by movement.</summary>
    public const double FrozenMoveGraceSeconds = 0.15;
    public const double PreviewSeconds = 3;

    private readonly IEffectsOutput output;
    private readonly ActivationGate gate = new();
    private readonly ToggleClickDetector toggle = new();
    private MotionAccumulator motion;
    private EffectSettings effects = new();
    private int effectIndex;
    private PointD position;
    private bool holding;
    private bool sessionOpen;
    private bool frozen;
    private double frozenAt;
    private double lastActivity;
    private double? previewEnd;
    private bool pointerFrozen;

    public EffectsController(IEffectsOutput output) { this.output = output; }

    public bool IsHolding => holding;
    public bool IsFrozen => frozen;
    public bool SessionOpen => sessionOpen;
    public bool IsPreviewing => previewEnd != null;
    public bool ToggleIsOn => toggle.IsOn;
    public PointD Position => position;

    /// <summary>True while the controller needs <see cref="Tick"/> (about every 20 ms).</summary>
    public bool WantsTicks => holding || toggle.IsOn || toggle.HasPendingOff || previewEnd != null;

    /// <summary>Whether the cursor ring is shown at all times, which takes it out of the cycle of effects.</summary>
    private bool ringAlwaysOn;

    public EffectKind CurrentEffect
    {
        get
        {
            var list = effects.Cycle(ringAlwaysOn);
            return list[effectIndex % list.Count];
        }
    }

    /// <summary>
    /// The settings for the mouse in use. How a held button starts an effect (the gate) is never changed in the middle of a press.
    /// </summary>
    public void Configure(EffectSettings settings, GateConfig gateConfig, bool ringAlwaysOn = false)
    {
        effects = settings;
        this.ringAlwaysOn = ringAlwaysOn;
        effectIndex = Math.Min(effectIndex, Math.Max(settings.Cycle(ringAlwaysOn).Count - 1, 0));
        if (!gate.IsDown)
        {
            gate.Config = gateConfig;
            toggle.Window = gateConfig.ToggleClickWindow;
        }
    }

    // ---- hold mode

    public void HoldDown(double t)
    {
        if (holding) return;
        if (frozen) DismissFrozen();
        holding = true;
        lastActivity = t;
        motion.Clear();
        gate.ButtonDown(t);
        UpdatePointerFreeze();
    }

    public void HoldUp(double t)
    {
        if (!holding) return;
        holding = false;
        var release = gate.ButtonUp(t);
        UpdatePointerFreeze();
        switch (release)
        {
            case ActivationGate.Release.Active: FinishActive(t); break;
            case ActivationGate.Release.DoublePress: CycleEffect(); break;
        }
    }

    /// <summary>Raw movement of the mouse (counts, y down). Only matters while a button is held.</summary>
    public void RawMotion(double dx, double dy, double t)
    {
        if (!holding) return;
        lastActivity = t;
        if (gate.Motion(dx, dy, t)) GateOpened();
        else if (gate.IsActive)
        {
            var s = effects.MotionScale;
            motion.Add(dx * s, dy * s);
        }
    }

    // ---- toggle mode

    public void ToggleClicked(double t)
    {
        if (frozen) DismissFrozen();
        switch (toggle.Click(t))
        {
            case ToggleClickDetector.Action.TurnOn:
                StartToggleEffect();
                break;
            case ToggleClickDetector.Action.Cycle:
                CycleEffect();
                RestartToggleEffect();
                break;
        }
    }

    private void StartToggleEffect()
    {
        position = output.PointerPosition();
        BeginEffect(CurrentEffect);
    }

    private void RestartToggleEffect()
    {
        if (sessionOpen) { output.Hide(fade: false); sessionOpen = false; }
        position = output.PointerPosition();
        BeginEffect(CurrentEffect);
    }

    private void StopToggleEffect()
    {
        if (sessionOpen) { output.Hide(fade: true); sessionOpen = false; }
    }

    // ---- the 20 ms tick

    public void Tick(double t)
    {
        if (previewEnd is { } end)
        {
            if (t >= end) { EndPreview(); return; }
            position = output.PointerPosition();
            if (sessionOpen) output.Move(position);
            return;
        }

        // A hold that has gone quiet for too long lost its release (an unplug, say).
        if (holding && t - lastActivity > HoldIdleLimitSeconds) { HoldUp(t); return; }

        // Toggle mode: the effect follows the real pointer, and a deferred turn-off fires once the double click window has passed.
        if (toggle.IsOn || toggle.HasPendingOff)
        {
            if (toggle.Tick(t) == ToggleClickDetector.Action.TurnOff) { StopToggleEffect(); return; }
            position = output.PointerPosition();
            if (sessionOpen) output.Move(position);
        }

        if (gate.Tick(t)) GateOpened();
        if (!gate.IsActive) return;

        var d = motion.Drain();
        switch (effects.PointerMode)
        {
            case PointerMode.HighlightFirst:
                // The real pointer is frozen. The effect moves by raw counts: one count is one pixel (scaled by the motion scale).
                // The screen to box into is the one the effect is on before this step, not the one it would have moved onto.
                var frames = AllowedFrames();
                position = Geometry.Clamp(new PointD(position.X + d.Dx, position.Y + d.Dy), frames);
                break;
            default:
                // The real pointer moves normally and the effect follows it.
                position = output.PointerPosition();
                break;
        }
        if (sessionOpen) output.Move(position);
    }

    // ---- showing, finishing, cycling

    private void GateOpened()
    {
        var start = StartPosition();
        if (effects.CenterOnStart) output.WarpPointer(start);
        position = start;
        BeginEffect(CurrentEffect);
    }

    private PointD StartPosition()
    {
        var pointer = output.PointerPosition();
        if (!effects.CenterOnStart) return pointer;
        var frame = Geometry.FrameContaining(pointer, output.ScreenFrames());
        return frame?.Centre ?? pointer;
    }

    /// <summary>Toggle mode, preview, or hold mode with "pointer moves, effect follows", tracks the real pointer.</summary>
    private bool EffectFollowsPointer => previewEnd != null || toggle.IsOn || effects.PointerMode == PointerMode.CursorFirst;

    private void BeginEffect(EffectKind kind)
    {
        if (sessionOpen) output.Hide(fade: false);
        sessionOpen = true;
        output.Show(kind, position, EffectFollowsPointer);
    }

    private void FinishActive(double t)
    {
        if (!sessionOpen) return;
        if (effects.Freeze)
        {
            frozen = true;
            frozenAt = t;
        }
        else
        {
            sessionOpen = false;
            output.Hide(fade: true);
        }
    }

    private void DismissFrozen()
    {
        if (!frozen) return;
        frozen = false;
        if (sessionOpen) { sessionOpen = false; output.Hide(fade: true); }
    }

    /// <summary>A click, a dismiss key, or the pointer moving (see <see cref="PointerMovedWhileFrozen"/>) takes a kept effect away.</summary>
    public void DismissFrozenEffect() => DismissFrozen();

    /// <summary>The real pointer moved while an effect is being kept on screen. It is dismissed once the release's own tail has passed.</summary>
    public void PointerMovedWhileFrozen(double t)
    {
        if (frozen && t - frozenAt > FrozenMoveGraceSeconds) DismissFrozen();
    }

    private void CycleEffect()
    {
        var count = effects.Cycle(ringAlwaysOn).Count;
        effectIndex = (effectIndex + 1) % count;
        output.Flash(CurrentEffect switch { EffectKind.Vignette => "Spotlight", EffectKind.Ring => "Cursor ring", _ => "Magnifier" });
    }

    private IReadOnlyList<RectD> AllowedFrames()
    {
        var frames = output.ScreenFrames();
        if (effects.Boxing && Geometry.FrameContaining(position, frames) is { } f) return new[] { f };
        return frames;
    }

    private void UpdatePointerFreeze()
    {
        var want = effects.PointerMode == PointerMode.HighlightFirst && holding;
        if (want == pointerFrozen) return;
        pointerFrozen = want;
        output.SetPointerFrozen(want);
    }

    // ---- preview, display changes and cancelling

    /// <summary>Show an effect for a few seconds, following the real pointer, with no button involved (for tuning how it looks).</summary>
    public void Preview(EffectKind kind, double t)
    {
        if (sessionOpen || holding || frozen || toggle.IsOn) return;
        previewEnd = t + PreviewSeconds;
        position = output.PointerPosition();
        BeginEffect(kind);
    }

    private void EndPreview()
    {
        previewEnd = null;
        if (sessionOpen) { sessionOpen = false; output.Hide(fade: true); }
    }

    /// <summary>The display configuration changed: an effect on the old layout would be in the wrong place.</summary>
    public void ScreensChanged()
    {
        if (sessionOpen || gate.IsDown || frozen || toggle.IsOn) CancelAll(fast: true);
    }

    /// <summary>Drop everything now (paused, exiting, display change). Nothing is left on screen and the pointer is let go.</summary>
    public void CancelAll(bool fast = false)
    {
        gate.Reset();
        toggle.Reset();
        motion.Clear();
        holding = false;
        frozen = false;
        previewEnd = null;
        UpdatePointerFreeze();
        if (sessionOpen) { sessionOpen = false; output.Hide(fade: !fast); }
    }
}
