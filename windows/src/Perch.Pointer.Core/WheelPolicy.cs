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
        foreach (var kind in PointerConfig.DeviceSettingsKinds(config))
        {
            // The MX Master 3S reverses its own wheel in hardware (the Logitech feature sets it), so flipping here too would flip it back.
            // Only the flip is skipped, and only for that exact kind: smoothing still applies to it, and every other mouse is untouched.
            var hardwareFlip = kind == DeviceKinds.MxMaster3S;
            var flipV = !hardwareFlip && PointerConfig.ReverseVertical(config, kind);
            var flipH = !hardwareFlip && PointerConfig.ReverseHorizontal(config, kind);
            var pref = PointerConfig.ScrollDirection(config, kind);
            if (!hardwareFlip && pref != ScrollDirectionPreference.FollowSystem) { flipV = flipH = pref.NeedsFlip(systemIsNatural); }
            var smooth = PointerConfig.SmoothScroll(config, kind);
            var policy = new WheelPolicy(flipV, flipH, smooth is { Enabled: true } ? smooth : null);
            if (!policy.IsEmpty) result[kind] = policy;
        }
        return result;
    }

    /// <summary>The Logitech mice whose receiver can hide which mouse a wheel event came from.</summary>
    private static readonly string[] LogitechMouseKinds = { DeviceKinds.ProX2Superstrike, DeviceKinds.MxMaster3S };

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
        if (device.StartsWith("usb-046d-", StringComparison.Ordinal))
        {
            var candidates = LogitechMouseKinds.Where(policies.ContainsKey).ToList();
            if (candidates.Count == 1) { via = "receiver " + device["usb-".Length..]; return policies[candidates[0]]; }
        }
        return null;
    }
}
