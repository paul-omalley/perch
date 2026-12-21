using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>What to do with one mouse's wheel: flip it, glide it, both or neither.</summary>
public sealed record WheelPolicy(bool FlipVertical, bool FlipHorizontal, SmoothScrollSettings? Smooth)
{
    public bool IsEmpty => !FlipVertical && !FlipHorizontal && Smooth is not { Enabled: true };
    public bool Smoothing => Smooth is { Enabled: true };
}

public static class WheelPolicies
{
    /// <summary>
    /// The policy for each device that has one, from its device settings. A scroll direction choice wins over the older
    /// "reverse" switches (as on the Mac). Windows mice are traditional, so "natural" flips and "traditional" does not.
    /// A device with nothing to do has no entry, so the wheel hook can leave its wheel completely alone.
    /// </summary>
    public static Dictionary<string, WheelPolicy> Build(AppConfig config, bool systemIsNatural = false)
    {
        var result = new Dictionary<string, WheelPolicy>();
        var sharedPolicy = SharedPolicy(config, systemIsNatural);
        foreach (var kind in PointerConfig.DeviceSettingsKinds(config))
        {
            // MX Master 3S and 4 reverse their own wheel in hardware (the Logitech feature sets it), so flipping here too would flip it back.
            // Only the flip is skipped, and only for those kinds: smoothing still applies to them, and every other mouse is untouched.
            var hardwareFlip = kind is DeviceKinds.MxMaster3S or DeviceKinds.MxMaster4;
            var flipV = !hardwareFlip && PointerConfig.ReverseVertical(config, kind);
            var flipH = !hardwareFlip && PointerConfig.ReverseHorizontal(config, kind);
            var pref = PointerConfig.ScrollDirection(config, kind);
            if (!hardwareFlip && pref != ScrollDirectionPreference.FollowSystem) { flipV = flipH = pref.NeedsFlip(systemIsNatural); }
            var smooth = PointerConfig.SmoothScroll(config, kind);
            var policy = new WheelPolicy(flipV, flipH, smooth is { Enabled: true } ? smooth : null);
            // A mouse with a choice of its own keeps its entry even when it does nothing, so it is not given the shared policy instead.
            if (!policy.IsEmpty || !sharedPolicy.IsEmpty) result[kind] = policy;
        }
        if (!sharedPolicy.IsEmpty) result[SharedKey] = sharedPolicy;
        return result;
    }

    /// <summary>The key of the policy every mouse without an entry of its own gets (the shared wheel settings).</summary>
    public const string SharedKey = "*";

    /// <summary>What the shared wheel settings alone do: used for a mouse that has no device settings of its own.</summary>
    public static WheelPolicy SharedPolicy(AppConfig config, bool systemIsNatural = false)
    {
        var shared = PointerConfig.SharedWheel(config);
        var flip = shared.ScrollDirection is { } p && p != ScrollDirectionPreference.FollowSystem && p.NeedsFlip(systemIsNatural);
        return new WheelPolicy(flip, flip, shared.SmoothScroll is { Enabled: true } ? shared.SmoothScroll : null);
    }

    /// <summary>The Logitech mice whose receiver can hide which mouse a wheel event came from.</summary>
    private static readonly string[] LogitechMouseKinds = { DeviceKinds.ProX2Superstrike, DeviceKinds.MxMaster3S, DeviceKinds.MxMaster4 };

    /// <summary>
    /// The policy for the mouse Raw Input named. Normally an exact match. A Logitech receiver that the Logitech feature has not yet
    /// matched to its one mouse is named by its USB id ("usb-046d-c54d"), which no setting is stored under; if exactly one Logitech
    /// mouse has a policy, that receiver's wheel is taken to be that mouse's (reported in <paramref name="via"/>).
    /// </summary>
    public static WheelPolicy? Find(IReadOnlyDictionary<string, WheelPolicy> policies, string? device, out string? via)
    {
        via = null;
        if (device == null || policies.Count == 0) return null;
        if (policies.TryGetValue(device, out var exact)) return exact;
        if (device != "trackpad" && !device.StartsWith("usb-046d-", StringComparison.Ordinal) && policies.TryGetValue(SharedKey, out var shared)) return shared;
        if (device.StartsWith("usb-046d-", StringComparison.Ordinal))
        {
            var candidates = LogitechMouseKinds.Where(policies.ContainsKey).ToList();
            if (candidates.Count == 1) { via = "receiver " + device["usb-".Length..]; return policies[candidates[0]]; }
        }
        return null;
    }
}
