using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core.Momentum;

/// <summary>A named starting point for the three tuning sliders. Custom means the sliders were moved by hand.</summary>
[JsonConverter(typeof(CamelEnum<MomentumPreset>))]
public enum MomentumPreset { Off, LightBall, HeavyBall, Silky, Custom }

/// <summary>What a cursor glide does when it reaches the edge of the display layout.</summary>
[JsonConverter(typeof(CamelEnum<MomentumEdge>))]
public enum MomentumEdge { Slide, Bounce }

/// <summary>The three sliders behind a glide, each 0 to 1.</summary>
public sealed class MomentumTuning : IEquatable<MomentumTuning>
{
    public MomentumPreset Preset { get; set; } = MomentumPreset.Custom;
    public double Glide { get; set; } = 0.6;
    public double Firmness { get; set; } = 0.5;
    public double Sensitivity { get; set; } = 0.7;

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public MomentumTuning() { }
    public MomentumTuning(MomentumPreset preset, double glide, double firmness, double sensitivity)
    {
        Preset = preset;
        Glide = glide;
        Firmness = firmness;
        Sensitivity = sensitivity;
    }

    public MomentumTuning Clone() => new(Preset, Glide, Firmness, Sensitivity)
    {
        Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra),
    };

    public MomentumTuning Clamped()
    {
        static double Unit(double v, double fallback) => double.IsNaN(v) || double.IsInfinity(v) ? fallback : Math.Clamp(v, 0, 1);
        var d = new MomentumTuning();
        return new MomentumTuning(Preset, Unit(Glide, d.Glide), Unit(Firmness, d.Firmness), Unit(Sensitivity, d.Sensitivity))
        {
            Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra),
        };
    }

    public static MomentumTuning ForPreset(MomentumPreset p) => p switch
    {
        MomentumPreset.Off => new(MomentumPreset.Off, 0, 0.5, 0.7),
        MomentumPreset.LightBall => new(MomentumPreset.LightBall, 0.4, 0.6, 0.7),
        MomentumPreset.HeavyBall => new(MomentumPreset.HeavyBall, 0.75, 0.35, 0.6),
        MomentumPreset.Silky => new(MomentumPreset.Silky, 0.95, 0.1, 0.8),
        _ => new(),
    };

    public bool Equals(MomentumTuning? other) =>
        other != null && Preset == other.Preset && Glide.Equals(other.Glide) && Firmness.Equals(other.Firmness) && Sensitivity.Equals(other.Sensitivity);
    public override bool Equals(object? obj) => Equals(obj as MomentumTuning);
    public override int GetHashCode() => HashCode.Combine(Preset, Glide, Firmness, Sensitivity);
}

/// <summary>Cursor coast (trackpads): flick and lift, and the pointer keeps gliding.</summary>
public sealed class CursorMomentum : IEquatable<CursorMomentum>
{
    public bool Enabled { get; set; }
    public MomentumTuning Tuning { get; set; } = new();
    public MomentumEdge Edge { get; set; } = MomentumEdge.Slide;
    public bool StopOnKey { get; set; } = true;

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public CursorMomentum Clone() => new()
    {
        Enabled = Enabled,
        Tuning = Tuning.Clone(),
        Edge = Edge,
        StopOnKey = StopOnKey,
        Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra),
    };

    public CursorMomentum Clamped()
    {
        var s = Clone();
        s.Tuning = Tuning.Clamped();
        return s;
    }

    public bool Equals(CursorMomentum? other) =>
        other != null && Enabled == other.Enabled && Tuning.Equals(other.Tuning) && Edge == other.Edge && StopOnKey == other.StopOnKey;
    public override bool Equals(object? obj) => Equals(obj as CursorMomentum);
    public override int GetHashCode() => HashCode.Combine(Enabled, Tuning, Edge, StopOnKey);
}

/// <summary>Inertia scrolling: the mouse wheel flywheel, trackball scroll mode and trackpad scroll all read this.</summary>
public sealed class ScrollMomentum : IEquatable<ScrollMomentum>
{
    public bool Enabled { get; set; }
    public MomentumTuning Tuning { get; set; } = new();
    public bool KeepGlidingAfterBallRelease { get; set; } = true;
    public bool StopOnClick { get; set; } = true;

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public ScrollMomentum Clone() => new()
    {
        Enabled = Enabled,
        Tuning = Tuning.Clone(),
        KeepGlidingAfterBallRelease = KeepGlidingAfterBallRelease,
        StopOnClick = StopOnClick,
        Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra),
    };

    public ScrollMomentum Clamped()
    {
        var s = Clone();
        s.Tuning = Tuning.Clamped();
        return s;
    }

    public bool Equals(ScrollMomentum? other) =>
        other != null && Enabled == other.Enabled && Tuning.Equals(other.Tuning)
        && KeepGlidingAfterBallRelease == other.KeepGlidingAfterBallRelease && StopOnClick == other.StopOnClick;
    public override bool Equals(object? obj) => Equals(obj as ScrollMomentum);
    public override int GetHashCode() => HashCode.Combine(Enabled, Tuning, KeepGlidingAfterBallRelease, StopOnClick);
}

/// <summary>Everything momentum, for one device: cursor coast, inertia scrolling, and the apps where neither runs.</summary>
public sealed class MomentumSettings : IEquatable<MomentumSettings>
{
    public CursorMomentum Cursor { get; set; } = new();
    public ScrollMomentum Scroll { get; set; } = new();
    public List<string> DisabledApps { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public MomentumSettings Clone() => new()
    {
        Cursor = Cursor.Clone(),
        Scroll = Scroll.Clone(),
        DisabledApps = new List<string>(DisabledApps),
        Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra),
    };

    public MomentumSettings Clamped()
    {
        var s = Clone();
        s.Cursor = Cursor.Clamped();
        s.Scroll = Scroll.Clamped();
        return s;
    }

    public bool Equals(MomentumSettings? other) =>
        other != null && Cursor.Equals(other.Cursor) && Scroll.Equals(other.Scroll) && DisabledApps.SequenceEqual(other.DisabledApps);
    public override bool Equals(object? obj) => Equals(obj as MomentumSettings);
    public override int GetHashCode() => HashCode.Combine(Cursor, Scroll, DisabledApps.Count);
}
