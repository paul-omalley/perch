namespace Perch.Pointer.Core;

// Workspaces, capture: which open windows are worth saving, how they become items, and 'Update from open windows'. Pure: the Windows app lists the
// windows and measures them (in physical pixels, from the visible frame without the invisible resize borders) and this decides.

/// <summary>An open window with where it is (its visible frame, physical pixels on the virtual desktop).</summary>
public sealed record OpenWindow(WindowFacts Facts, RectD Frame);

/// <summary>A window the person may choose to save, with the display it is on and where on it.</summary>
public sealed record CaptureCandidate(OpenWindow Window, string AppName, WorkDisplay Display, FrameFraction Fraction, bool Launchable)
{
    public string Title => Window.Facts.Title.Trim();
    /// <summary>"Left half of DELL U2720Q" for the checkbox line.</summary>
    public string Where => $"{Capital(WorkspaceLayout.FrameWords(Fraction))} of {Display.Title}";
    private static string Capital(string s) => s.Length == 0 ? s : char.ToUpperInvariant(s[0]) + s[1..];
}

public sealed record UpdateOutcome(int Updated, IReadOnlyList<string> NotOpen);

public static class WorkspaceCapture
{
    /// <summary>Programs that own windows people never want in a workspace (the shell's own surfaces and input panels).</summary>
    public static readonly string[] HelperPrograms =
    {
        "TextInputHost", "ShellExperienceHost", "SearchHost", "SearchApp", "StartMenuExperienceHost", "LockApp", "SecurityHealthSystray",
        "Widgets", "WidgetService", "PhoneExperienceHost", "dwm", "ctfmon", "RuntimeBroker",
    };

    public const int MinWidth = 100, MinHeight = 60;

    /// <summary>Why a window is left out of the capture list, or null when it is offered. The rules: visible, ordinary, titled, not minimised or cloaked, a program Perch can name, and not Perch itself, the shell or a helper.</summary>
    public static string? Exclusion(WindowFacts w, RectD frame)
    {
        if (w.IsOwnProcess) return "Perch's own window";
        if (PinRules.IsShell(w.ClassName)) return "the desktop or taskbar";
        if (!w.IsVisible) return "hidden";
        if (w.IsCloaked) return "on another desktop or suspended";
        if (w.IsMinimised) return "minimised";
        if (w.IsToolWindow && !w.IsAppWindow) return "a tool window";
        if (w.HasOwner && !w.IsAppWindow) return "a dialog or helper window";
        if (string.IsNullOrWhiteSpace(w.Title)) return "no title";
        if (string.IsNullOrWhiteSpace(w.ExePath)) return "its program is not known";
        if (w.ExeName is { } exe && HelperPrograms.Contains(exe, StringComparer.OrdinalIgnoreCase)) return "a system helper";
        if (frame.Width < MinWidth || frame.Height < MinHeight) return "too small";
        return null;
    }

    /// <summary>Whether a run may take this window as an item's window: the capture rules, except that a minimised window still counts (a run un-minimises it).</summary>
    public static bool Matchable(WindowFacts w, RectD frame)
    {
        var why = Exclusion(w, frame);
        return why == null || why == "minimised";
    }

    /// <summary>Whether Perch can start the program again. A Store app's windows belong to ApplicationFrameHost, which does nothing when started.</summary>
    public static bool Launchable(string? exePath) =>
        !string.IsNullOrWhiteSpace(exePath) && !string.Equals(Path.GetFileNameWithoutExtension(exePath.Replace('\\', '/')), "ApplicationFrameHost", StringComparison.OrdinalIgnoreCase);

    /// <summary>A readable name from a program's path when the program has no description of its own: "msedge.exe" becomes "Msedge".</summary>
    public static string NameFromExe(string? exePath)
    {
        var name = string.IsNullOrWhiteSpace(exePath) ? "" : Path.GetFileNameWithoutExtension(exePath.Replace('\\', '/'));
        return name.Length == 0 ? "App" : char.ToUpperInvariant(name[0]) + name[1..];
    }

    /// <summary>The windows to offer, in the order they are stacked (front first), each with its display and place. <paramref name="appName"/> gives a program's own name (its description); null names come from the file name.</summary>
    public static List<CaptureCandidate> Candidates(IEnumerable<OpenWindow> windows, IReadOnlyList<WorkDisplay> displays, Func<string, string?>? appName = null)
    {
        var list = new List<CaptureCandidate>();
        foreach (var w in windows)
        {
            if (Exclusion(w.Facts, w.Frame) != null) continue;
            var display = WorkspaceLayout.DisplayFor(w.Frame, displays);
            if (display == null) continue;
            var name = (appName?.Invoke(w.Facts.ExePath!) ?? "").Trim();
            if (name.Length == 0) name = NameFromExe(w.Facts.ExePath);
            list.Add(new CaptureCandidate(w, name, display, WorkspaceLayout.FractionOf(w.Frame, display), Launchable(w.Facts.ExePath)));
        }
        return list;
    }

    /// <summary>The item a chosen window becomes. A Store app is saved without launch-if-closed (it cannot be started from here).</summary>
    public static WorkspaceItem ItemFor(CaptureCandidate c, string? titleContains = null) => new()
    {
        Id = WorkspaceStore.NewId(),
        AppName = c.AppName,
        Windows = new WindowsTarget { Exe = c.Window.Facts.ExePath },
        TitleContains = string.IsNullOrWhiteSpace(titleContains) ? null : titleContains.Trim(),
        Display = new DisplayRef(c.Display.Index, c.Display.Title),
        Frame = c.Fraction.Clone(),
        LaunchIfClosed = c.Launchable,
        LaunchTimeoutSeconds = WorkspaceItem.DefaultTimeoutSeconds,
        Minimised = false,
    };

    /// <summary>The chosen windows as items, in the order given.</summary>
    public static List<WorkspaceItem> ItemsFor(IEnumerable<CaptureCandidate> chosen) => chosen.Select(c => ItemFor(c)).ToList();

    /// <summary>
    /// 'Update from open windows': for each item whose app is open, take the window's display and place now. Items whose app is not open are left as
    /// they are and their names returned. Items with no Windows entry are left alone and not reported (they are for the other platform).
    /// </summary>
    public static UpdateOutcome Update(Workspace workspace, IReadOnlyList<CaptureCandidate> open)
    {
        var facts = open.Select(c => c.Window.Facts).ToList();
        var assigned = WorkspaceMatch.Assign(workspace.Items, facts);
        var updated = 0; var missing = new List<string>();
        for (var i = 0; i < workspace.Items.Count; i++)
        {
            var item = workspace.Items[i];
            if (string.IsNullOrWhiteSpace(item.Windows?.Exe)) continue;
            if (assigned[i] is not { } w) { missing.Add(item.DisplayName); continue; }
            var c = open.First(x => x.Window.Facts.Handle == w.Handle);
            var display = item.Display ??= new DisplayRef();          // keep any keys of the Mac's that this version does not know
            display.Index = c.Display.Index; display.Name = c.Display.Title;
            var frame = item.Frame ??= new FrameFraction();
            frame.X = c.Fraction.X; frame.Y = c.Fraction.Y; frame.W = c.Fraction.W; frame.H = c.Fraction.H;
            updated++;
        }
        return new UpdateOutcome(updated, missing);
    }
}
