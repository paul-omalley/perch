using Perch.Core.Catalog;
using Perch.Core.Config;

namespace Perch.Core.Actions;

/// <summary>Turns a stored action into a Windows <see cref="ActionPlan"/>.</summary>
public static class ActionPlanner
{
    private static readonly Dictionary<string, Func<ActionSpec, ActionPlan>> extensions = new();
    private static readonly object extGate = new();

    /// <summary>
    /// Let a feature supply the plan for an action kind (for example "scrollMode" or "haptic"). A registered planner is used
    /// instead of the built-in "not available yet" answer. Register at start-up, before any binding is resolved.
    /// </summary>
    public static void RegisterKind(string kind, Func<ActionSpec, ActionPlan> planner)
    {
        lock (extGate) extensions[kind] = planner;
    }

    private static readonly Dictionary<string, Func<ActionSpec, ActionPlan>> systemExtensions = new();

    /// <summary>
    /// Let a feature supply the plan for one named system action (for example "ringLens"), so it can be held as well as pressed. A feature
    /// that registers one is told when the control goes down and up, as for its own action kinds.
    /// </summary>
    public static void RegisterSystemAction(string name, Func<ActionSpec, ActionPlan> planner)
    {
        lock (extGate) systemExtensions[name] = planner;
    }

    public static ActionPlan Plan(ActionSpec a)
    {
        if (a.Kind == ActionKinds.System && a.SystemAction != null)
        {
            Func<ActionSpec, ActionPlan>? sys;
            lock (extGate) systemExtensions.TryGetValue(a.SystemAction, out sys);
            if (sys != null) return sys(a);
        }
        Func<ActionSpec, ActionPlan>? ext;
        lock (extGate) extensions.TryGetValue(a.Kind, out ext);
        if (ext != null) return ext(a);
        switch (a.Kind)
        {
            case ActionKinds.None:
                return new NothingPlan();

            case ActionKinds.Passthrough:
                return new UnavailablePlan("Passthrough is handled before planning");

            case ActionKinds.Shortcut:
                return PlanShortcut(a);

            case ActionKinds.System:
                return PlanTable(a.SystemAction ?? a.Preset);

            case ActionKinds.MouseClick:
                return new ClickPlan(a.Button ?? 0, Math.Max(1, a.ClickCount ?? 1));

            case ActionKinds.Media:
                if (a.MediaKey != null && WindowsTable.MediaKeys.TryGetValue(a.MediaKey, out var vk)) return new MediaPlan(vk);
                return new UnavailablePlan($"Windows has no {a.MediaKey} key");

            case ActionKinds.ScrollStep:
                return a.Direction switch
                {
                    "up" => new WheelPlan(0, 1),
                    "down" => new WheelPlan(0, -1),
                    "left" => new WheelPlan(-1, 0),
                    "right" => new WheelPlan(1, 0),
                    _ => new UnavailablePlan("Unknown scroll direction"),
                };

            case ActionKinds.Launch:
                if (string.IsNullOrWhiteSpace(a.Target)) return new UnavailablePlan("Nothing to open");
                return MacLaunchTargets.ForWindows(a.Target!) is { } target ? new LaunchPlan(target) : new UnavailablePlan("That is a Mac app, which cannot open on Windows");

            case ActionKinds.Shell:
                return string.IsNullOrWhiteSpace(a.Target) ? new UnavailablePlan("No command") : new ShellPlan(a.Target!);

            case ActionKinds.TypeText:
                return string.IsNullOrEmpty(a.Target) ? new UnavailablePlan("No text") : new TypeTextPlan(a.Target!);

            case ActionKinds.Press:
            {
                var p = a.Press;
                if (p == null) return new UnavailablePlan("Press action has no actions");
                return new PressPlan(p.ShortAction == null ? null : Plan(p.ShortAction),
                                     p.LongAction == null ? null : Plan(p.LongAction), p.LongPressSeconds);
            }

            case ActionKinds.Effects: return new UnavailablePlan("The highlighter and magnifier are not on Windows yet");
            case ActionKinds.PointerSpeed: return new UnavailablePlan("Slow pointer is not on Windows yet");
            case ActionKinds.ScrollMode: return new UnavailablePlan("Scroll mode is not on Windows yet");
            case ActionKinds.Gesture: return new UnavailablePlan("Gestures are not on Windows yet");
            case ActionKinds.Haptic: return new UnavailablePlan("Haptics need Logitech support, which is not on Windows yet");
            default: return new UnavailablePlan($"Unknown action kind '{a.Kind}'");
        }
    }

    /// <summary>True if the action will do something on Windows. A binding that is not runnable leaves its control alone.</summary>
    public static bool IsRunnable(ActionSpec a) => !NothingRunnable(Plan(a));

    public static string? WhyNot(ActionSpec a) => Plan(a) is UnavailablePlan u ? u.Reason : null;

    private static bool NothingRunnable(ActionPlan p) => p switch
    {
        UnavailablePlan => true,
        PressPlan pp => (pp.Short == null || NothingRunnable(pp.Short)) && (pp.Long == null || NothingRunnable(pp.Long)),
        _ => false,
    };

    private static ActionPlan PlanShortcut(ActionSpec a)
    {
        // A shortcut typed or recorded on Windows keeps its keys in Target.
        if (!string.IsNullOrWhiteSpace(a.Target))
        {
            var keys = VirtualKeys.ParseChord(a.Target);
            return keys == null ? new UnavailablePlan($"Cannot read the shortcut '{a.Target}'") : new ChordPlan(keys);
        }
        // A catalogue shortcut (copy, paste, undo...) has its own Windows version.
        if (a.Preset != null && a.Preset != Perch.Core.Catalog.ActionCatalog.Shortcut && WindowsTable.Map.ContainsKey(a.Preset)) return PlanTable(a.Preset);
        // A custom shortcut recorded on a Mac: translate the key and modifiers (Command acts as Ctrl, Option as Alt).
        if (a.KeyCode != null)
        {
            var text = MacShortcuts.ToChordText(a.KeyCode, a.Modifiers);
            if (text == null) return new UnavailablePlan("A macOS keyboard shortcut cannot be run here: Windows has no match for its key");
            var keys = VirtualKeys.ParseChord(text);
            return keys == null ? new UnavailablePlan($"Cannot read the shortcut '{text}'") : new ChordPlan(keys);
        }
        if (a.Preset != null) return PlanTable(a.Preset);
        return new UnavailablePlan("A shortcut with no keys does nothing");
    }

    private static ActionPlan PlanTable(string? id)
    {
        if (id == null || !WindowsTable.Map.TryGetValue(id, out var w)) return new UnavailablePlan($"No Windows version of '{id}'");
        switch (w)
        {
            case WinAction.Keys k:
                var keys = VirtualKeys.ParseChord(k.Chord);
                return keys == null ? new UnavailablePlan($"Bad chord '{k.Chord}' for {id}") : new ChordPlan(keys);
            case WinAction.Sequence s:
            {
                var chords = new List<IReadOnlyList<ushort>>();
                foreach (var part in s.Chords.Split(','))
                {
                    var c = VirtualKeys.ParseChord(part);
                    if (c == null) return new UnavailablePlan($"Bad chord '{part}' for {id}");
                    chords.Add(c);
                }
                return new SequencePlan(chords);
            }
            case WinAction.Helper h: return new HelperPlan(h.Name);
            case WinAction.Unavailable u: return new UnavailablePlan(u.Reason);
            default: return new UnavailablePlan("Unknown table entry");
        }
    }
}

/// <summary>
/// Launch targets written on a Mac (the catalogue's Open Finder, Open the Downloads folder, Open the Home folder, and paths typed there) as Windows ones:
/// Finder is File Explorer, ~ is the user's folder (forward slashes become backslashes), and any other .app is a Mac app with no Windows version.
/// Anything else (a Windows path, a web address, an app name) is left as it is.
/// </summary>
public static class MacLaunchTargets
{
    public static string? ForWindows(string target)
    {
        var t = target.Trim();
        if (t.Equals("/System/Library/CoreServices/Finder.app", StringComparison.OrdinalIgnoreCase)) return "explorer.exe";
        if (t == "~") return "%USERPROFILE%";
        if (t.StartsWith("~/", StringComparison.Ordinal)) return "%USERPROFILE%\\" + t[2..].Replace('/', '\\');
        if (t.StartsWith('/') && t.TrimEnd('/').EndsWith(".app", StringComparison.OrdinalIgnoreCase)) return null;
        return target;
    }
}
