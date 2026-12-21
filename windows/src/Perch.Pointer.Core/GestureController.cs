using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>What a gesture needs from Windows: the trail and label, the pointer freeze, and a way to run an action.</summary>
public interface IGestureOutput
{
    /// <summary>The trail starts at the pointer.</summary>
    void BeginFeedback();
    /// <summary>The ball moved (raw counts, y down).</summary>
    void AddMovement(double dx, double dy);
    /// <summary>Show what letting go would do. A null direction hides the label, unless it is cancelled.</summary>
    void UpdateFeedback(GestureDirection? direction, string? title, bool cancelled = false);
    /// <summary>The trail goes at once; the label stays for the given seconds so you see what ran.</summary>
    void FinishFeedback(double labelLingerSeconds);
    void SetPointerFrozen(bool frozen);
    /// <summary>Run a gesture's action as an instant press and release.</summary>
    void Fire(ActionSpec action);
    /// <summary>A short name for an action, for the label ("Mission Control").</summary>
    string? TitleOf(ActionSpec? action);
    /// <summary>Play a subtle haptic tick when a continuous mouse gesture fires or cancels.</summary>
    void TickHaptic() { }
}

/// <summary>
/// The gesture flow (ported from Engine.swift): hold the button, swipe the ball (or mouse), release. With the trail on (ball style),
/// the swipe is previewed and runs on release. With the trail off, or in mouse style, it runs the moment the swipe is long enough.
/// </summary>
public sealed class GestureController
{
    /// <summary>Rolling on in the same direction does not run it again; a different direction does, and so does a pause this long.</summary>
    public const double RepeatPause = 0.25;
    /// <summary>If the ball has not moved for this long, the release is assumed lost and the gesture ends (as a cancel).</summary>
    public const double IdleLimitSeconds = 30;

    private readonly IGestureOutput output;
    private GestureSpec? spec;
    private object? owner;
    private readonly GestureRecognizer recognizer = new();
    private readonly GestureStepper stepper = new();
    private bool useMouseStepper;
    private bool fired;
    private GestureDirection? lastDirection;
    private double lastMotion;
    private double lastActivity;

    public GestureController(IGestureOutput output) { this.output = output; }

    public bool IsActive => spec != null;

    /// <summary>The button went down. <paramref name="owner"/> identifies the button so only its release ends the gesture.</summary>
    public void Begin(object owner, GestureSpec gesture, double t)
    {
        if (spec != null) return;
        spec = gesture;
        this.owner = owner;
        fired = false;
        lastDirection = null;
        lastMotion = t;
        lastActivity = t;
        useMouseStepper = gesture.StyleValue == GestureStyle.Mouse;
        if (useMouseStepper)
        {
            stepper.Threshold = gesture.Threshold;
            stepper.Begin(t);
        }
        else
        {
            recognizer.Threshold = gesture.Threshold;
            recognizer.Reset();
            if (gesture.ShowFeedback) output.BeginFeedback();
        }
        if (gesture.FreezePointer) output.SetPointerFrozen(true);
    }

    public void Moved(double dx, double dy, double t)
    {
        if (spec is not { } g) return;
        lastActivity = t;
        if (useMouseStepper)
        {
            if (stepper.Move(dx, dy, t) is { } dir)
            {
                fired = true;
                output.TickHaptic();
                if (g.ActionFor(dir) is { } action) output.Fire(action);
            }
            return;
        }
        if (g.ShowFeedback) output.AddMovement(dx, dy);
        if (t - lastMotion > RepeatPause) lastDirection = null;
        lastMotion = t;
        if (!recognizer.Move(dx, dy)) return;
        var direction = recognizer.Direction;
        if (g.ShowFeedback)
        {
            // Preview what letting go would do. It runs on release.
            var action = direction is { } d ? g.ActionFor(d) : null;
            output.UpdateFeedback(direction, direction == null ? null : (output.TitleOf(action) ?? "No action"));
        }
        else if (direction is { } dir)
        {
            // No trail: run it the moment the swipe is long enough, then start measuring afresh.
            recognizer.Reset();
            if (dir == lastDirection) return;           // still rolling the same way: not again
            lastDirection = dir;
            fired = true;
            if (g.ActionFor(dir) is { } a) output.Fire(a);
        }
    }

    /// <summary>The button was let go. Returns what the gesture amounted to (the action has already been fired).</summary>
    public GestureOutcome? End(object owner, double t = 0)
    {
        if (spec is not { } g || !ReferenceEquals(this.owner, owner) && !Equals(this.owner, owner)) return null;
        spec = null;
        this.owner = null;
        output.SetPointerFrozen(false);
        var alreadyRan = fired;
        fired = false;
        if (useMouseStepper)
        {
            useMouseStepper = false;
            if (alreadyRan) return GestureOutcome.Cancelled;
            if (stepper.IsTap(t))
            {
                var outcome = GestureOutcome.Tap(g.TapAction);
                if (outcome.Action is { } tap) output.Fire(tap);
                return outcome;
            }
            return GestureOutcome.Cancelled;
        }
        var ballOutcome = recognizer.Outcome(g);
        if (alreadyRan)
        {
            if (g.ShowFeedback) output.FinishFeedback(0);
            return ballOutcome;
        }
        if (g.ShowFeedback)
        {
            if (ballOutcome.IsCancelled)
            {
                output.UpdateFeedback(null, null, cancelled: true);
                output.FinishFeedback(0.25);
            }
            else if (ballOutcome.Result == GestureOutcome.Kind.Swipe && ballOutcome.Direction is { } d)
            {
                output.UpdateFeedback(d, output.TitleOf(ballOutcome.Action) ?? "No action");
                output.FinishFeedback(ballOutcome.Action == null ? 0.25 : 0.4);
            }
            else output.FinishFeedback(0);
        }
        if (ballOutcome.Action is { } action) output.Fire(action);
        return ballOutcome;
    }

    /// <summary>Call now and then: a gesture whose release was lost ends itself after <see cref="IdleLimitSeconds"/> of stillness.</summary>
    public void Tick(double t)
    {
        if (spec != null && t - lastActivity > IdleLimitSeconds) Cancel();
    }

    /// <summary>Drop the gesture without running anything (pause, exit, a lost release).</summary>
    public void Cancel()
    {
        if (spec == null) return;
        var showed = !useMouseStepper && spec.ShowFeedback;
        spec = null;
        owner = null;
        fired = false;
        useMouseStepper = false;
        output.SetPointerFrozen(false);
        if (showed) output.FinishFeedback(0);
    }
}
