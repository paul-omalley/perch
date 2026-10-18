using System.Text.RegularExpressions;

namespace Perch.Macros.Core;

/// <summary>Checks a macro against the shared format and fixes what can be fixed by clamping. Messages are written for the person using the editor.</summary>
public static class MacroValidator
{
    private static readonly Regex IdPattern = new("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", RegexOptions.Compiled);

    public static bool IsValidId(string? id) => id != null && IdPattern.IsMatch(id);

    /// <summary>Why a step will not play, or null if it will. Numbers outside their limits are not a problem: they are clamped when played.</summary>
    public static string? StepProblem(MacroStep step)
    {
        switch (step.Type)
        {
            case StepTypes.Key:
                if (step.Usage is not { } usage) return "This key step has no key.";
                if (!UsageKeys.IsKeyboardUsage(usage)) return "This is not a keyboard key.";
                if (!UsageKeys.IsSupported(usage)) return $"Windows cannot press {UsageNames.Name(usage)}, so it is skipped.";
                if (step.Action != null && !KeyActions.All.Contains(step.GetActionName()?.ToLowerInvariant() ?? "")) return "This key step does something Perch does not know (tap, hold or release).";
                return null;
            case StepTypes.Text:
                return string.IsNullOrEmpty(step.Text) ? "This step has no text to type." : null;
            case StepTypes.Wait:
                return null;
            case StepTypes.Mouse:
                if (MacroPlanner.ParseButton(step.Button) == null) return "This mouse step uses a button Perch does not know.";
                if (step.Action != null && !MouseActions.All.Contains(step.GetActionName()?.ToLowerInvariant() ?? "")) return "This mouse step does something Perch does not know (click, hold or release).";
                return null;
            case StepTypes.Scroll:
                return (step.X ?? 0) == 0 && (step.Y ?? 0) == 0 ? "This scroll step does not scroll anywhere." : null;
            case StepTypes.Action:
            {
                var spec = step.GetActionSpec();
                if (spec == null) return "This step has no action.";
                if (!MacroKinds.IsAllowedStepAction(spec.Kind)) return "A macro cannot run this kind of action.";
                return MacroPlanner.StepOps(step).Count == 0 ? "This action does nothing on Windows, so it is skipped." : null;
            }
            default:
                return "This step is a kind this version of Perch does not know, so it is skipped. It is kept in case another version needs it.";
        }
    }

    /// <summary>Everything wrong with the macro, in words. Empty means it is fine.</summary>
    public static List<string> Validate(Macro macro)
    {
        var problems = new List<string>();
        if (macro.IsUnreadable) { problems.Add("This macro could not be read. It is kept as it is."); return problems; }
        if (string.IsNullOrWhiteSpace(macro.Name)) problems.Add("Give the macro a name.");
        if (!IsValidId(macro.Id)) problems.Add("The macro's id is not a lower-case UUID.");
        if (macro.Steps.Count == 0) problems.Add("Add at least one step.");
        if (macro.Steps.Count > MacroLimits.MaxSteps) problems.Add($"A macro can have {MacroLimits.MaxSteps} steps at most; the rest are ignored.");
        var i = 0;
        foreach (var s in macro.Steps)
        {
            i++;
            if (StepProblem(s) is { } p) problems.Add($"Step {i}: {p}");
        }
        return problems;
    }

    /// <summary>
    /// A copy with every number inside the format's limits and the words in their canonical spelling. Unknown steps and members
    /// are kept. A missing id is made; nothing else about the macro is invented.
    /// </summary>
    public static Macro Normalise(Macro macro)
    {
        var m = macro.Clone();
        if (m.IsUnreadable) return m;
        if (string.IsNullOrWhiteSpace(m.Id)) m.Id = MacroStore.NewId();
        m.Name = (m.Name ?? "").Trim();
        if (m.Name.Length == 0) m.Name = "Macro";
        m.Mode = MacroModes.Normalise(m.Mode);
        m.IfRunning = MacroIfRunning.Normalise(m.IfRunning);
        if (m.Mode == MacroModes.RepeatCount) m.RepeatCount = m.EffectiveRepeatCount;
        else if (m.RepeatCount.HasValue) m.RepeatCount = Math.Clamp(m.RepeatCount.Value, MacroLimits.MinRepeatCount, MacroLimits.MaxRepeatCount);
        if (m.GapMs.HasValue) m.GapMs = Math.Clamp(m.GapMs.Value, MacroLimits.MinGapMs, MacroLimits.MaxGapMs);
        if (m.Steps.Count > MacroLimits.MaxSteps) m.Steps = m.Steps.Take(MacroLimits.MaxSteps).ToList();
        foreach (var s in m.Steps) NormaliseStep(s);
        return m;
    }

    private static void NormaliseStep(MacroStep s)
    {
        switch (s.Type)
        {
            case StepTypes.Wait:
                s.Ms = Math.Clamp(s.Ms ?? MacroLimits.MinWaitMs, MacroLimits.MinWaitMs, MacroLimits.MaxWaitMs);
                break;
            case StepTypes.Key:
                if (s.Action == null) s.SetActionName(KeyActions.Tap);
                else if (s.GetActionName() is { } ka && KeyActions.All.Contains(ka.ToLowerInvariant())) s.SetActionName(ka.ToLowerInvariant());
                break;
            case StepTypes.Mouse:
                s.Button = s.Button == null ? MouseButtons.Left : MouseButtons.All.FirstOrDefault(b => string.Equals(b, s.Button, StringComparison.OrdinalIgnoreCase)) ?? s.Button;
                if (s.Action == null) s.SetActionName(MouseActions.Click);
                else if (s.GetActionName() is { } ma && MouseActions.All.Contains(ma.ToLowerInvariant())) s.SetActionName(ma.ToLowerInvariant());
                if (s.Count.HasValue) s.Count = Math.Clamp(s.Count.Value, MacroLimits.MinClickCount, MacroLimits.MaxClickCount);
                break;
            case StepTypes.Scroll:
                if (s.X.HasValue) s.X = Clamp(s.X.Value);
                if (s.Y.HasValue) s.Y = Clamp(s.Y.Value);
                break;
        }
    }

    private static double Clamp(double v) => double.IsNaN(v) ? 0 : Math.Clamp(v, -MacroLimits.MaxScrollLines, MacroLimits.MaxScrollLines);
}
