namespace Perch.Pointer.Core;

/// <summary>The presenting tools that have a global shortcut of their own (the same one the Mac keeps for each).</summary>
public enum PresentingTool { KeepAwake, HideDesktop, FocusDim, Mirror, Keystrokes }

/// <summary>Which shortcut each presenting tool wants, read from its settings. No tool has a default: a shortcut is only registered once one is chosen. Pure, so it is tested.</summary>
public static class PresentingShortcuts
{
    public static readonly PresentingTool[] All = { PresentingTool.KeepAwake, PresentingTool.HideDesktop, PresentingTool.FocusDim, PresentingTool.Mirror, PresentingTool.Keystrokes };

    public static string Title(PresentingTool tool) => tool switch
    {
        PresentingTool.KeepAwake => "Keep Awake",
        PresentingTool.HideDesktop => "Hide Desktop",
        PresentingTool.FocusDim => "Focus Dim",
        PresentingTool.Mirror => "Mirror",
        _ => "Keystrokes",
    };

    /// <summary>The Windows hotkey each tool wants, or null for a tool with no shortcut set (or a Mac key Windows has no match for).</summary>
    public static Dictionary<PresentingTool, HotKeySpec?> Wanted(KeepAwakeSettings keepAwake, DesktopSettings desktop, MirrorSettings mirror, KeystrokeSettings keystrokes) => new()
    {
        [PresentingTool.KeepAwake] = HotKeySpec.From(keepAwake.ToggleKeyCode, keepAwake.ToggleModifiers),
        [PresentingTool.HideDesktop] = HotKeySpec.From(desktop.HideDesktopKeyCode, desktop.HideDesktopModifiers),
        [PresentingTool.FocusDim] = HotKeySpec.From(desktop.DimKeyCode, desktop.DimModifiers),
        [PresentingTool.Mirror] = HotKeySpec.From(mirror.ToggleKeyCode, mirror.ToggleModifiers),
        [PresentingTool.Keystrokes] = HotKeySpec.From(keystrokes.ToggleKeyCode, keystrokes.ToggleModifiers),
    };

    /// <summary>A plain sentence for a tool whose shortcut is the same as another tool's (Windows gives it to only one of them), or null.</summary>
    public static string? ClashText(PresentingTool tool, IReadOnlyDictionary<PresentingTool, HotKeySpec?> wanted)
    {
        if (wanted.GetValueOrDefault(tool) is not { } mine) return null;
        foreach (var other in All)
            if (other != tool && wanted.GetValueOrDefault(other) == mine && other < tool)
                return $"{Title(other)} already uses that shortcut. Choose a different one.";
        return null;
    }
}

/// <summary>One global shortcut and what has become of it: the planner's decision applied through a registrar, so the sequence (register, a sync changing it, clearing it, another program refusing it) is tested without Windows.</summary>
public sealed class HotKeySlot
{
    private HotKeySpec? registered, refused;

    /// <summary>Why the shortcut did not take, or null.</summary>
    public string? Problem { get; private set; }
    public HotKeySpec? Registered => registered;

    /// <summary>Apply the wanted shortcut. <paramref name="register"/> returns whether Windows took it and the Windows error number if not.
    /// <paramref name="clash"/> is the words for another Perch tool already holding this combination: the shortcut is then not asked for (and is asked for again as soon as the clash is gone).</summary>
    public void Apply(HotKeySpec? wanted, Func<HotKeySpec, (bool Ok, int Error)> register, Action unregister, string? clash = null)
    {
        if (wanted != null && clash != null)
        {
            if (registered != null) { unregister(); registered = null; }
            refused = null; Problem = clash;
            return;
        }
        switch (HotKeyPlanner.Plan(wanted, registered, refused))
        {
            case HotKeyAction.Unregister:
                unregister(); registered = null; refused = null; Problem = null;
                break;
            case HotKeyAction.Register:
                var (ok, error) = register(wanted!.Value);
                if (ok) { registered = wanted; refused = null; Problem = null; }
                else { registered = null; refused = wanted; Problem = HotKeyPlanner.ProblemText(error); }
                break;
            default:
                if (wanted == null) { refused = null; Problem = null; }
                break;
        }
    }
}
