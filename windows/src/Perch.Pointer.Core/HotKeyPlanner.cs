namespace Perch.Pointer.Core;

/// <summary>What to do about a global hotkey when its setting may have changed.</summary>
public enum HotKeyAction { Nothing, Register, Unregister }

/// <summary>
/// The decision behind a feature's global shortcut, kept apart from the Windows call so it is tested: register the new combination when it
/// changed (including when a sync from another machine changed it), give it back when it was cleared, leave it alone when it has not
/// changed, and do not ask again for a combination Windows has already refused until the setting changes.
/// </summary>
public static class HotKeyPlanner
{
    public static HotKeyAction Plan(HotKeySpec? wanted, HotKeySpec? registered, HotKeySpec? refused)
    {
        if (wanted == null) return registered != null ? HotKeyAction.Unregister : HotKeyAction.Nothing;
        if (registered == wanted) return HotKeyAction.Nothing;
        if (registered == null && refused == wanted) return HotKeyAction.Nothing;
        return HotKeyAction.Register;
    }

    /// <summary>What to tell the person when Windows would not register a shortcut (1409 is "already registered by another program").</summary>
    public static string ProblemText(int lastError) => lastError == 1409
        ? "Another program already uses that shortcut. Choose a different one."
        : "Windows would not let Perch use that shortcut. Choose a different one.";
}
