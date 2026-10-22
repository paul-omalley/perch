namespace Perch.Pointer.Core;

/// <summary>
/// The ring's shape and motion, with no Windows in it so they are tested anywhere: the outline of each shape, the 3D tilt of a click
/// (a turn about the vertical axis with perspective, drawn by moving each point of the outline), and the springs that animate it.
/// </summary>
public static class RingMath
{
    /// <summary>
    /// How square each shape is: the exponent of a superellipse |x|^n + |y|^n = r^n. 2 is a circle, 4 the smooth squircle, 8 a square
    /// with rounded corners, and 1 a diamond.
    /// </summary>
    public static double Exponent(RingShape shape) => shape switch
    {
        RingShape.Square => 8,
        RingShape.Squircle => 4,
        RingShape.Rhombus => 1.15,
        _ => 2,
    };

    /// <summary>The outline of a shape around (0, 0), as <paramref name="count"/> points going clockwise from the top. <paramref name="radius"/> is the half width.</summary>
    public static PointD[] Outline(RingShape shape, double radius, int count = 96)
    {
        var n = Exponent(shape);
        var points = new PointD[count];
        for (var i = 0; i < count; i++)
        {
            var a = 2 * Math.PI * i / count;
            var s = Math.Sin(a); var c = Math.Cos(a);
            var x = Math.Sign(s) * Math.Pow(Math.Abs(s), 2 / n);
            var y = -Math.Sign(c) * Math.Pow(Math.Abs(c), 2 / n);
            points[i] = new PointD(x * radius, y * radius);
        }
        return points;
    }

    /// <summary>
    /// Turn the outline about the vertical axis by <paramref name="degrees"/> (positive tips the right side away) and look at it with
    /// perspective from <paramref name="distance"/> away. Zero leaves it flat.
    /// </summary>
    public static PointD[] Tilt(PointD[] outline, double degrees, double distance)
    {
        if (Math.Abs(degrees) < 0.01) return outline;
        var t = degrees * Math.PI / 180;
        var sin = Math.Sin(t); var cos = Math.Cos(t);
        var result = new PointD[outline.Length];
        for (var i = 0; i < outline.Length; i++)
        {
            var p = outline[i];
            var depth = p.X * sin;                          // how far the point has gone away from the viewer
            var k = distance / Math.Max(distance + depth, distance * 0.2);
            result[i] = new PointD(p.X * cos * k, p.Y * k);
        }
        return result;
    }

    /// <summary>The perspective distance for a ring of this radius: the nearer, the stronger the tilt looks.</summary>
    public static double PerspectiveDistance(double radius) => Math.Max(radius, 8) * 5;

    /// <summary>A line made of dashes this long (in line widths), for the dashed style.</summary>
    public const double DashLength = 2.2, DashGap = 2.0;
}

/// <summary>A value that springs toward a target. Press uses a stiff, well damped spring; release a looser one that overshoots a little.</summary>
public sealed class Spring
{
    public double Value { get; private set; }
    public double Velocity { get; private set; }
    public double Target { get; set; }
    public double Stiffness { get; set; } = 420;
    public double Damping { get; set; } = 26;

    public Spring(double value = 0) { Value = Target = value; }

    public bool Settled => Math.Abs(Value - Target) < 0.0005 && Math.Abs(Velocity) < 0.0005;

    public void Snap(double value) { Value = Target = value; Velocity = 0; }

    /// <summary>Give it a kick (for the pulse), as a change of velocity.</summary>
    public void Kick(double velocity) => Velocity += velocity;

    public void Step(double seconds)
    {
        // Small fixed steps keep a stiff spring stable however long a frame took.
        var left = Math.Min(seconds, 0.1);
        while (left > 0)
        {
            var dt = Math.Min(left, 1.0 / 240);
            var accel = Stiffness * (Target - Value) - Damping * Velocity;
            Velocity += accel * dt;
            Value += Velocity * dt;
            left -= dt;
        }
        if (Settled) { Value = Target; Velocity = 0; }
    }
}

/// <summary>What the ring looks like at one moment: where its springs are, and the colour for the buttons held.</summary>
public sealed class RingMotion
{
    public readonly Spring Scale = new(1);
    /// <summary>Tilt in degrees.</summary>
    public readonly Spring Tilt = new(0);

    /// <summary>Aim the springs at what the buttons say. Press is quick and firm; letting go is looser, so the ring settles back with a little bounce.</summary>
    public void Aim(RingSettings s, bool left, bool right)
    {
        var down = left || right;
        var scale = down ? s.ClickBehavior switch { ClickBehavior.Shrink => s.PressedScale, ClickBehavior.Grow => 1.0 / Math.Max(s.PressedScale, 0.3) * 0.96 + 0.04, _ => 1.0 } : 1.0;
        var tilt = down && s.ClickUsesPerspective && s.ClickBehavior != ClickBehavior.None ? RingSettings.Tilt(left, right) : 0;
        Scale.Target = scale; Tilt.Target = tilt;
        foreach (var spring in new[] { Scale, Tilt })
        {
            spring.Stiffness = down ? 900 : 360;
            spring.Damping = down ? 56 : 17;
        }
    }

    public bool Settled => Scale.Settled && Tilt.Settled;

    public void Step(double seconds) { Scale.Step(seconds); Tilt.Step(seconds); }
}
