namespace Perch.Pointer.Core.Momentum;

/// <summary>What a cursor glide does at the edge of the display layout (ported from MomentumEdgeRules.swift).</summary>
public static class MomentumEdgeRules
{
    public const double BounceRetention = 0.5;

    public static (PointD Position, PointD Velocity) Resolve(PointD position, PointD step, PointD velocity, IReadOnlyList<RectD> bounds, MomentumEdge mode)
    {
        var target = new PointD(position.X + step.X, position.Y + step.Y);
        if (bounds.Count == 0) return (target, velocity);
        foreach (var b in bounds)
            if (target.X >= b.X && target.X < b.X + b.Width && target.Y >= b.Y && target.Y < b.Y + b.Height)
                return (target, velocity);
        var held = Geometry.Clamp(target, bounds);
        var vx = velocity.X;
        var vy = velocity.Y;
        if (held.X != target.X) vx = mode == MomentumEdge.Bounce ? -vx * BounceRetention : 0;
        if (held.Y != target.Y) vy = mode == MomentumEdge.Bounce ? -vy * BounceRetention : 0;
        return (held, new PointD(vx, vy));
    }
}
