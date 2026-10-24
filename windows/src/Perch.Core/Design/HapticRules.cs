namespace Perch.Core.Design;

// When Perch's own window gives a light tap (a haptic touchpad, or a device that can buzz). It is sparing on purpose: a tap means "that landed"
// and nothing else, so it is never given to every tick of a slider. The rules are here so they are the same on every platform and can be
// tested; the part that touches hardware is the platform's. A port of the Mac's HapticRules.swift. Windows has no Force Touch trackpad to tap,
// so the UI need not use this, but the rule set stays so a future haptic device follows the same moments.

/// <summary>The few moments that earn a tap.</summary>
public enum HapticMoment
{
    /// <summary>A typed or dragged value was moved to the nearest step the device really has.</summary>
    SnapToStep,
    /// <summary>A value reached its default.</summary>
    SnapToDefault,
    /// <summary>A command finished: a quick action switched on or off.</summary>
    CommandCompleted,
    /// <summary>Undo put something back.</summary>
    Undo,
}

/// <summary>The two feels: a light alignment tick, and a firmer level change.</summary>
public enum HapticFeel { Tick, Snap }

public static class HapticRules
{
    /// <summary>The key the preference is saved under, and its default (on).</summary>
    public const string DefaultsKey = "hapticFeedback";
    public const bool DefaultEnabled = true;

    /// <summary>Two taps closer than this (in seconds) are one: a burst of changes (a slider crossing its default twice) gives one tap.</summary>
    public const double MinimumGap = 0.12;

    /// <summary>What each moment feels like. Landing on a value is the firmer snap; finishing a command or undoing is the light tick.</summary>
    public static HapticFeel Feel(HapticMoment moment) => moment switch
    {
        HapticMoment.SnapToStep or HapticMoment.SnapToDefault => HapticFeel.Snap,
        _ => HapticFeel.Tick,
    };

    /// <summary>Whether a tap should be given now.</summary>
    public static bool ShouldFire(bool enabled, DateTimeOffset? lastFired, DateTimeOffset now)
    {
        if (!enabled) return false;
        if (lastFired is not { } last) return true;
        return (now - last).TotalSeconds >= MinimumGap;
    }

    /// <summary>
    /// A value has just arrived at its default (it was not on it a moment ago). Sliders move on a grid that includes the default, so arriving
    /// means landing exactly on it; sitting on it and being nudged to the same value gives nothing.
    /// </summary>
    public static bool ArrivedAtDefault(double oldValue, double newValue, double defaultValue, double tolerance = 1e-9) =>
        Math.Abs(newValue - defaultValue) <= tolerance && Math.Abs(oldValue - defaultValue) > tolerance;

    /// <summary>A typed number was not one the device has, so it was moved to the nearest that it does have.</summary>
    public static bool SnappedToStep(double typed, double landed, double tolerance = 1e-9) => Math.Abs(typed - landed) > tolerance;

    /// <summary>Whether a switch changed state, so the command is known to have completed (the quick action's tile lit or unlit).</summary>
    public static bool Completed(bool wasOn, bool isOn) => wasOn != isOn;
}
