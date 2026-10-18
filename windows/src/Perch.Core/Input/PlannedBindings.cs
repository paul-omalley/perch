using Perch.Core.Actions;
using Perch.Core.Config;

namespace Perch.Core.Input;

/// <summary>A binding with its Windows plan worked out ahead of time, so the hooks do no planning on the hot path.</summary>
public sealed record PlannedBinding(ButtonBinding Binding, ActionPlan Plan, bool Runnable);

/// <summary>The resolved bindings for one device in one app, planned and ready for fast lookups.</summary>
public sealed class PlannedBindings
{
    public static readonly PlannedBindings Empty = new(ResolvedBindings.Empty);

    private readonly Dictionary<Trigger, PlannedBinding> map = new();
    public ResolvedBindings Raw { get; }

    public PlannedBindings(ResolvedBindings resolved)
    {
        Raw = resolved;
        foreach (var (trigger, binding) in resolved.Pairs)
        {
            var plan = ActionPlanner.Plan(binding.Action);
            map[trigger] = new PlannedBinding(binding, plan, ActionPlanner.IsRunnable(binding.Action));
        }
    }

    public PlannedBinding? Get(Trigger t) => map.GetValueOrDefault(t);

    /// <summary>True if the trigger has a binding that does something on Windows, so the control should be swallowed.</summary>
    public bool IsBound(Trigger t) => map.TryGetValue(t, out var p) && p.Runnable;
}

/// <summary>A button going down or up, or one wheel notch.</summary>
public readonly record struct TriggerEvent(string? Device, Trigger Trigger, bool Down, bool Instant);
