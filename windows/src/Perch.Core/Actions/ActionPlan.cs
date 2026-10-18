using Perch.Core.Config;

namespace Perch.Core.Actions;

/// <summary>What Windows should do for a binding. Built by <see cref="ActionPlanner"/>; carried out by the Windows layer.</summary>
public abstract record ActionPlan;

/// <summary>Swallow the control and do nothing.</summary>
public sealed record NothingPlan : ActionPlan;

/// <summary>Cannot be done on Windows (yet). The control is left alone rather than killed.</summary>
public sealed record UnavailablePlan(string Reason) : ActionPlan;

/// <summary>Hold these keys down on press, release them on release (so held shortcuts stay held).</summary>
public sealed record ChordPlan(IReadOnlyList<ushort> Keys) : ActionPlan;

/// <summary>Tap each chord in turn on press.</summary>
public sealed record SequencePlan(IReadOnlyList<IReadOnlyList<ushort>> Chords) : ActionPlan;

/// <summary>Click a mouse button (0 left, 1 right, 2 middle, 3 back, 4 forward), once or twice.</summary>
public sealed record ClickPlan(int Button, int Count) : ActionPlan;

/// <summary>One wheel notch: horizontal and vertical, in notches (positive is right and up).</summary>
public sealed record WheelPlan(int Dx, int Dy) : ActionPlan;

public sealed record MediaPlan(ushort Vk) : ActionPlan;
public sealed record LaunchPlan(string Target) : ActionPlan;
public sealed record ShellPlan(string Command) : ActionPlan;
public sealed record TypeTextPlan(string Text) : ActionPlan;

/// <summary>A named helper the Windows layer implements (lock, dark mode, typing the date, and so on).</summary>
public sealed record HelperPlan(string Name) : ActionPlan;

/// <summary>A short press and a long press that do different things.</summary>
public sealed record PressPlan(ActionPlan? Short, ActionPlan? Long, double LongSeconds) : ActionPlan;

/// <summary>
/// A plan a feature supplies for its own action kind. The feature that registered the kind is told when the control goes
/// down and up, so it can run a held mode (scroll mode, slow pointer, a gesture) as well as a one-shot action.
/// </summary>
public sealed record FeaturePlan(string Feature, string Kind, ActionSpec Spec) : ActionPlan;
