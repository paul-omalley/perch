using Perch.Core.Config;

namespace Perch.Pointer.Core.Momentum;

/// <summary>Config slice Momentum watches so unrelated config edits never restart active drivers.</summary>
public sealed class MomentumInputs : IEquatable<MomentumInputs>
{
    public Dictionary<string, MomentumSettings> Devices { get; }
    public MomentumSettings? Shared { get; }
    public bool SharedOnTrackpad { get; }
    public Dictionary<string, SmoothScrollSettings> SmoothDevices { get; }
    public SmoothScrollSettings? SharedSmooth { get; }

    public MomentumInputs(AppConfig config)
    {
        Devices = new Dictionary<string, MomentumSettings>();
        foreach (var k in PointerConfig.DeviceSettingsKinds(config))
            if (PointerConfig.OwnMomentum(config, k) is { } m) Devices[k] = m;
        var sw = PointerConfig.SharedWheel(config);
        Shared = sw.Momentum?.Clone();
        SharedOnTrackpad = sw.MomentumOnTrackpad == true;
        SmoothDevices = new Dictionary<string, SmoothScrollSettings>();
        if (WheelFlywheelRules.AnyEnabled(config))
        {
            foreach (var k in PointerConfig.DeviceSettingsKinds(config))
                if (PointerConfig.OwnSmoothScroll(config, k) is { } s) SmoothDevices[k] = s;
            SharedSmooth = sw.SmoothScroll?.Clone();
        }
    }

    public bool Equals(MomentumInputs? other)
    {
        if (other == null) return false;
        if (SharedOnTrackpad != other.SharedOnTrackpad) return false;
        if (!Equals(Shared, other.Shared) || !Equals(SharedSmooth, other.SharedSmooth)) return false;
        if (Devices.Count != other.Devices.Count || SmoothDevices.Count != other.SmoothDevices.Count) return false;
        foreach (var (k, v) in Devices) if (!other.Devices.TryGetValue(k, out var o) || !v.Equals(o)) return false;
        foreach (var (k, v) in SmoothDevices) if (!other.SmoothDevices.TryGetValue(k, out var o) || !v.Equals(o)) return false;
        return true;
    }

    public override bool Equals(object? obj) => Equals(obj as MomentumInputs);
    public override int GetHashCode() => HashCode.Combine(Devices.Count, SharedOnTrackpad, Shared);
}

public static class MomentumPadRules
{
    public static bool MomentumWantsPad(AppConfig config)
    {
        var m = PointerConfig.Momentum(config, "trackpad");
        return m.Cursor.Enabled || m.Scroll.Enabled;
    }
}
