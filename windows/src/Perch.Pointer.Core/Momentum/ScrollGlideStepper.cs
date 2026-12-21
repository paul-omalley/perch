namespace Perch.Pointer.Core.Momentum;

/// <summary>One scroll glide as a stream of integer scroll steps with optional phase markers.</summary>
public sealed class ScrollGlideStepper
{
    public enum Phase { None, Began, Changed, Ended }
    public readonly record struct Step(int Horizontal, int Vertical, Phase Phase);

    private readonly MomentumGlide glide;
    private readonly bool phases;
    private bool gestureOpen;

    public ScrollGlideStepper(MomentumTuning tuning, bool phases, bool gestureOpen)
    {
        glide = new MomentumGlide(tuning);
        this.phases = phases;
        this.gestureOpen = phases && gestureOpen;
    }

    public bool IsActive => glide.IsActive;

    public bool Launch(double vx, double vy)
    {
        glide.Launch(vx, vy);
        return glide.IsActive;
    }

    public List<Step> Tick(double dt)
    {
        var steps = new List<Step>();
        if (!glide.IsActive || glide.Tick(dt) is not { } move) return steps;
        if (move.Dx != 0 || move.Dy != 0)
        {
            var phase = phases ? (gestureOpen ? Phase.Changed : Phase.Began) : Phase.None;
            steps.Add(new Step(move.Dx, move.Dy, phase));
            if (phases) gestureOpen = true;
        }
        if (!glide.IsActive && Close() is { } end) steps.Add(end);
        return steps;
    }

    public Step? Cancel()
    {
        glide.Cancel();
        return Close();
    }

    private Step? Close()
    {
        if (!phases || !gestureOpen) return null;
        gestureOpen = false;
        return new Step(0, 0, Phase.Ended);
    }
}
