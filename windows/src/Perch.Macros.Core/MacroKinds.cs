using Perch.Core.Actions;
using Perch.Core.Config;

namespace Perch.Macros.Core;

/// <summary>The action kind that runs a macro: <c>{"kind":"macro","target":"&lt;macro id&gt;"}</c>.</summary>
public static class MacroKinds
{
    public const string Kind = "macro";
    public const string FeatureId = "macros";

    /// <summary>Teach the shared planner about the kind. Safe to call any number of times.</summary>
    public static void Register() => ActionPlanner.RegisterKind(Kind, spec => new FeaturePlan(FeatureId, Kind, spec));

    /// <summary>The action to store for a binding that runs this macro.</summary>
    public static ActionSpec SpecFor(string macroId) => new(Kind) { Target = macroId };

    /// <summary>The action kinds a macro's <c>action</c> step may use. Never <c>shell</c>, never another macro.</summary>
    public static readonly IReadOnlySet<string> StepActionKinds = new HashSet<string>(StringComparer.Ordinal)
    {
        ActionKinds.Shortcut, ActionKinds.System, ActionKinds.Media, ActionKinds.Launch,
        ActionKinds.TypeText, ActionKinds.MouseClick, ActionKinds.ScrollStep,
    };

    public static bool IsAllowedStepAction(string? kind) => kind != null && StepActionKinds.Contains(kind);
}
