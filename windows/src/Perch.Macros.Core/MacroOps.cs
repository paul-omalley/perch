using Perch.Core.Actions;
using Perch.Core.Config;

namespace Perch.Macros.Core;

public enum MacroOpKind { KeyDown, KeyUp, MouseDown, MouseUp, Wheel, Text, Wait, Action }

public enum MacroMouseButton { Left, Right, Middle, Back, Forward }

/// <summary>
/// One primitive thing to do while a macro plays. The player turns each into a Windows call; the planner only decides which, and in what order.
/// Its text is never written to a log: <see cref="ToString"/> names the kind only.
/// </summary>
public sealed record MacroOp(MacroOpKind Kind)
{
    /// <summary>The HID usage, for a key down or up.</summary>
    public int Usage { get; init; }
    public MacroMouseButton Button { get; init; }
    public string? Text { get; init; }
    /// <summary>How long to wait, for a wait.</summary>
    public int Ms { get; init; }
    /// <summary>Wheel lines (positive is right).</summary>
    public double X { get; init; }
    /// <summary>Wheel lines (positive is up).</summary>
    public double Y { get; init; }
    public ActionSpec? Action { get; init; }

    public static MacroOp KeyDown(int usage) => new(MacroOpKind.KeyDown) { Usage = usage };
    public static MacroOp KeyUp(int usage) => new(MacroOpKind.KeyUp) { Usage = usage };
    public static MacroOp MouseDown(MacroMouseButton b) => new(MacroOpKind.MouseDown) { Button = b };
    public static MacroOp MouseUp(MacroMouseButton b) => new(MacroOpKind.MouseUp) { Button = b };
    public static MacroOp Wheel(double x, double y) => new(MacroOpKind.Wheel) { X = x, Y = y };
    public static MacroOp TypeText(string text) => new(MacroOpKind.Text) { Text = text };
    public static MacroOp Wait(int ms) => new(MacroOpKind.Wait) { Ms = ms };
    public static MacroOp Run(ActionSpec action) => new(MacroOpKind.Action) { Action = action };

    public override string ToString() => Kind.ToString();
}

/// <summary>Turns one step into primitive operations, with the format's clamping applied. A step that cannot play gives none.</summary>
public static class MacroPlanner
{
    public static MacroMouseButton? ParseButton(string? button) => button?.ToLowerInvariant() switch
    {
        null or "" => MacroMouseButton.Left,
        MouseButtons.Left => MacroMouseButton.Left,
        MouseButtons.Right => MacroMouseButton.Right,
        MouseButtons.Middle => MacroMouseButton.Middle,
        MouseButtons.Back => MacroMouseButton.Back,
        MouseButtons.Forward => MacroMouseButton.Forward,
        _ => null,
    };

    /// <summary>The operations for one step, in order. Empty for an unknown or unplayable step (it is skipped).</summary>
    public static List<MacroOp> StepOps(MacroStep step)
    {
        var ops = new List<MacroOp>();
        switch (step.Type)
        {
            case StepTypes.Key:
            {
                if (step.Usage is not { } usage || !UsageKeys.IsKeyboardUsage(usage) || !UsageKeys.IsSupported(usage)) break;
                switch ((step.Action == null ? KeyActions.Tap : step.GetActionName())?.ToLowerInvariant())
                {
                    case KeyActions.Tap: ops.Add(MacroOp.KeyDown(usage)); ops.Add(MacroOp.KeyUp(usage)); break;
                    case KeyActions.Down: ops.Add(MacroOp.KeyDown(usage)); break;
                    case KeyActions.Up: ops.Add(MacroOp.KeyUp(usage)); break;
                }
                break;
            }
            case StepTypes.Text:
                if (!string.IsNullOrEmpty(step.Text)) ops.Add(MacroOp.TypeText(step.Text));
                break;
            case StepTypes.Wait:
                ops.Add(MacroOp.Wait(Math.Clamp(step.Ms ?? MacroLimits.MinWaitMs, MacroLimits.MinWaitMs, MacroLimits.MaxWaitMs)));
                break;
            case StepTypes.Mouse:
            {
                if (ParseButton(step.Button) is not { } button) break;
                switch ((step.Action == null ? MouseActions.Click : step.GetActionName())?.ToLowerInvariant())
                {
                    case MouseActions.Click:
                        for (var i = Math.Clamp(step.Count ?? 1, MacroLimits.MinClickCount, MacroLimits.MaxClickCount); i > 0; i--)
                        {
                            ops.Add(MacroOp.MouseDown(button));
                            ops.Add(MacroOp.MouseUp(button));
                        }
                        break;
                    case MouseActions.Down: ops.Add(MacroOp.MouseDown(button)); break;
                    case MouseActions.Up: ops.Add(MacroOp.MouseUp(button)); break;
                }
                break;
            }
            case StepTypes.Scroll:
            {
                var x = ClampLines(step.X ?? 0);
                var y = ClampLines(step.Y ?? 0);
                if (x != 0 || y != 0) ops.Add(MacroOp.Wheel(x, y));
                break;
            }
            case StepTypes.Action:
            {
                var spec = step.GetActionSpec();
                if (spec == null || !MacroKinds.IsAllowedStepAction(spec.Kind)) break;
                if (ActionPlanner.Plan(spec) is UnavailablePlan or NothingPlan) break;     // nothing to run on Windows
                ops.Add(MacroOp.Run(spec));
                break;
            }
        }
        return ops;
    }

    /// <summary>The operations for one pass through the whole macro (at most 500 steps are read).</summary>
    public static List<MacroOp> PassOps(Macro macro)
    {
        var ops = new List<MacroOp>();
        foreach (var step in macro.Steps.Take(MacroLimits.MaxSteps)) ops.AddRange(StepOps(step));
        return ops;
    }

    /// <summary>The same operations as <see cref="PassOps"/>, each with the (zero-based) number of the step it came from, so a caller can say which step is playing.</summary>
    public static List<(int Step, MacroOp Op)> PassSteps(Macro macro)
    {
        var ops = new List<(int, MacroOp)>();
        var i = 0;
        foreach (var step in macro.Steps.Take(MacroLimits.MaxSteps)) { foreach (var op in StepOps(step)) ops.Add((i, op)); i++; }
        return ops;
    }

    private static double ClampLines(double v) =>
        double.IsNaN(v) ? 0 : Math.Clamp(v, -MacroLimits.MaxScrollLines, MacroLimits.MaxScrollLines);
}
