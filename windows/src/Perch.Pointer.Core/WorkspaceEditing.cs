namespace Perch.Pointer.Core;

// Workspaces, editing: add apps to a workspace that exists, redesign it from the open windows, add an app that is not open, and change where one item goes without
// capturing. All pure. Every edit changes only what it is about: items keep their order, title filters, launch and minimise settings, and the keys of the Mac's
// (the `mac` entry and anything else this version does not know) are never touched.

/// <summary>Where a window goes on its display, in the words people use. <see cref="JustOpen"/> means start the app and do not place it.</summary>
public enum LayoutPreset
{
    WholeDisplay, LeftHalf, RightHalf, TopHalf, BottomHalf,
    FirstThird, MiddleThird, LastThird, FirstTwoThirds, LastTwoThirds,
    TopLeftQuarter, TopRightQuarter, BottomLeftQuarter, BottomRightQuarter, CentreHalf,
    JustOpen,
}

public static class WorkspacePresets
{
    /// <summary>The presets in the order a menu lists them.</summary>
    public static readonly LayoutPreset[] All =
    {
        LayoutPreset.WholeDisplay, LayoutPreset.LeftHalf, LayoutPreset.RightHalf, LayoutPreset.TopHalf, LayoutPreset.BottomHalf,
        LayoutPreset.FirstThird, LayoutPreset.MiddleThird, LayoutPreset.LastThird, LayoutPreset.FirstTwoThirds, LayoutPreset.LastTwoThirds,
        LayoutPreset.TopLeftQuarter, LayoutPreset.TopRightQuarter, LayoutPreset.BottomLeftQuarter, LayoutPreset.BottomRightQuarter,
        LayoutPreset.CentreHalf, LayoutPreset.JustOpen,
    };

    private const double Third = 1.0 / 3, TwoThirds = 2.0 / 3;

    public static string Title(LayoutPreset p) => p switch
    {
        LayoutPreset.WholeDisplay => "Whole display",
        LayoutPreset.LeftHalf => "Left half",
        LayoutPreset.RightHalf => "Right half",
        LayoutPreset.TopHalf => "Top half",
        LayoutPreset.BottomHalf => "Bottom half",
        LayoutPreset.FirstThird => "First third",
        LayoutPreset.MiddleThird => "Middle third",
        LayoutPreset.LastThird => "Last third",
        LayoutPreset.FirstTwoThirds => "First two thirds",
        LayoutPreset.LastTwoThirds => "Last two thirds",
        LayoutPreset.TopLeftQuarter => "Top left quarter",
        LayoutPreset.TopRightQuarter => "Top right quarter",
        LayoutPreset.BottomLeftQuarter => "Bottom left quarter",
        LayoutPreset.BottomRightQuarter => "Bottom right quarter",
        LayoutPreset.CentreHalf => "Centre half",
        _ => "Just open it, do not place it",
    };

    /// <summary>The place a preset means, as fractions of the display (top left origin). Null for <see cref="LayoutPreset.JustOpen"/>.</summary>
    public static FrameFraction? Fraction(LayoutPreset p) => p switch
    {
        LayoutPreset.WholeDisplay => new FrameFraction(0, 0, 1, 1),
        LayoutPreset.LeftHalf => new FrameFraction(0, 0, 0.5, 1),
        LayoutPreset.RightHalf => new FrameFraction(0.5, 0, 0.5, 1),
        LayoutPreset.TopHalf => new FrameFraction(0, 0, 1, 0.5),
        LayoutPreset.BottomHalf => new FrameFraction(0, 0.5, 1, 0.5),
        LayoutPreset.FirstThird => new FrameFraction(0, 0, Third, 1),
        LayoutPreset.MiddleThird => new FrameFraction(Third, 0, Third, 1),
        LayoutPreset.LastThird => new FrameFraction(TwoThirds, 0, Third, 1),
        LayoutPreset.FirstTwoThirds => new FrameFraction(0, 0, TwoThirds, 1),
        LayoutPreset.LastTwoThirds => new FrameFraction(Third, 0, TwoThirds, 1),
        LayoutPreset.TopLeftQuarter => new FrameFraction(0, 0, 0.5, 0.5),
        LayoutPreset.TopRightQuarter => new FrameFraction(0.5, 0, 0.5, 0.5),
        LayoutPreset.BottomLeftQuarter => new FrameFraction(0, 0.5, 0.5, 0.5),
        LayoutPreset.BottomRightQuarter => new FrameFraction(0.5, 0.5, 0.5, 0.5),
        LayoutPreset.CentreHalf => new FrameFraction(0.25, 0.25, 0.5, 0.5),
        _ => null,
    };

    /// <summary>The preset a frame is (within two percent on each edge), or null for a frame of its own. A missing frame is <see cref="LayoutPreset.JustOpen"/>.</summary>
    public static LayoutPreset? PresetOf(FrameFraction? frame)
    {
        if (frame == null) return LayoutPreset.JustOpen;
        foreach (var p in All)
        {
            if (Fraction(p) is not { } f) continue;
            if (Math.Abs(f.X - frame.X) <= 0.02 && Math.Abs(f.Y - frame.Y) <= 0.02 && Math.Abs(f.W - frame.W) <= 0.02 && Math.Abs(f.H - frame.H) <= 0.02) return p;
        }
        return null;
    }

    /// <summary>A frame from percentages (0 to 100), held inside the display and never smaller than the minimum.</summary>
    public static FrameFraction FromPercent(double x, double y, double w, double h) =>
        WorkspaceLayout.Clamp(new FrameFraction(x / 100, y / 100, w / 100, h / 100));

    /// <summary>The place an app that is not open goes: its program, a display and a preset. It is started if it is closed.</summary>
    public static WorkspaceItem ItemFromExe(string exePath, string? appName, DisplayRef? display, LayoutPreset preset) => new()
    {
        Id = WorkspaceStore.NewId(),
        AppName = string.IsNullOrWhiteSpace(appName) ? WorkspaceCapture.NameFromExe(exePath) : appName.Trim(),
        Windows = new WindowsTarget { Exe = exePath.Trim() },
        TitleContains = null,
        Display = display?.Clone(),
        Frame = Fraction(preset),
        LaunchIfClosed = true,
        LaunchTimeoutSeconds = WorkspaceItem.DefaultTimeoutSeconds,
        Minimised = false,
    };

    /// <summary>Change where one item goes, touching nothing else of it. A null display keeps the one it has. <see cref="LayoutPreset.JustOpen"/> removes the frame.</summary>
    public static void Place(WorkspaceItem item, DisplayRef? display, LayoutPreset preset)
    {
        if (display != null) SetDisplay(item, display);
        SetFrame(item, Fraction(preset));
    }

    /// <summary>Change which display an item goes to. Any keys of the Mac's inside the display entry are kept.</summary>
    public static void SetDisplay(WorkspaceItem item, DisplayRef display)
    {
        var d = item.Display ??= new DisplayRef();
        d.Index = display.Index; d.Name = display.Name;
    }

    /// <summary>Change an item's frame, keeping any keys of the Mac's inside it. Null removes the frame (the item is only started).</summary>
    public static void SetFrame(WorkspaceItem item, FrameFraction? frame)
    {
        if (frame == null) { item.Frame = null; return; }
        var f = item.Frame ??= new FrameFraction();
        f.X = frame.X; f.Y = frame.Y; f.W = frame.W; f.H = frame.H;
    }
}

/// <summary>How a row in the Redesign list relates to the workspace.</summary>
public enum RedesignKind
{
    /// <summary>An open window that is one of the workspace's items ("In this workspace").</summary>
    InWorkspace,
    /// <summary>An item of the workspace whose app has no window open now ("Not open").</summary>
    NotOpen,
    /// <summary>An open window that is not in the workspace.</summary>
    New,
}

/// <summary>One row of the Redesign list. <see cref="ItemIndex"/> is the item's place in the workspace (null for a new window); <see cref="Candidate"/> is the open window (null when not open).</summary>
public sealed record RedesignRow(RedesignKind Kind, int? ItemIndex, WorkspaceItem? Item, CaptureCandidate? Candidate)
{
    /// <summary>Ticked to begin with: everything that is already in the workspace (open or not). New windows begin unticked.</summary>
    public bool TickedAtStart => Kind != RedesignKind.New;
}

public sealed record RedesignOutcome(int Kept, int Updated, int Removed, int Added);

public static class WorkspaceMerge
{
    private static bool ForThisPc(WorkspaceItem i) => !string.IsNullOrWhiteSpace(i.Windows?.Exe);

    /// <summary>For each item, the open window it would take in a run (same program and title rule), or null. A window serves one item only.</summary>
    private static CaptureCandidate?[] Assigned(Workspace w, IReadOnlyList<CaptureCandidate> open)
    {
        var assigned = WorkspaceMatch.Assign(w.Items, open.Select(c => c.Window.Facts).ToList());
        return assigned.Select(a => a == null ? null : open.First(c => c.Window.Facts.Handle == a.Handle)).ToArray();
    }

    /// <summary>The open windows that are not already in the workspace (the list for 'Add apps to this workspace'), in the order given.</summary>
    public static List<CaptureCandidate> NotInWorkspace(Workspace w, IReadOnlyList<CaptureCandidate> open)
    {
        var taken = Assigned(w, open).Where(c => c != null).Select(c => c!.Window.Facts.Handle).ToHashSet();
        return open.Where(c => !taken.Contains(c.Window.Facts.Handle)).ToList();
    }

    /// <summary>Add the chosen windows to the end of the workspace as new items (their display and place now). Nothing else changes. Returns how many were added.</summary>
    public static int AddWindows(Workspace w, IEnumerable<CaptureCandidate> chosen)
    {
        var made = WorkspaceCapture.ItemsFor(chosen);
        w.Items.AddRange(made);
        return made.Count;
    }

    /// <summary>The rows of the Redesign list: the workspace's items in order (an open one with its window, a closed one as "not open"), then the open windows that are not in it. Items with no Windows entry (the Mac's) are not rows and are never touched.</summary>
    public static List<RedesignRow> RedesignRows(Workspace w, IReadOnlyList<CaptureCandidate> open)
    {
        var assigned = Assigned(w, open);
        var rows = new List<RedesignRow>();
        for (var i = 0; i < w.Items.Count; i++)
        {
            if (!ForThisPc(w.Items[i])) continue;
            rows.Add(new RedesignRow(assigned[i] == null ? RedesignKind.NotOpen : RedesignKind.InWorkspace, i, w.Items[i], assigned[i]));
        }
        var taken = assigned.Where(c => c != null).Select(c => c!.Window.Facts.Handle).ToHashSet();
        foreach (var c in open)
            if (!taken.Contains(c.Window.Facts.Handle)) rows.Add(new RedesignRow(RedesignKind.New, null, null, c));
        return rows;
    }

    /// <summary>How many items unticking would remove (for the confirmation).</summary>
    public static int RemovalsOf(IEnumerable<(RedesignRow Row, bool Ticked)> choices) => choices.Count(c => c.Row.ItemIndex != null && !c.Ticked);

    /// <summary>
    /// Apply the choices to the workspace. A ticked item that is open keeps everything but takes its window's display and place now; a ticked item that is not open is
    /// left exactly as it was; an unticked item is removed; a ticked new window is added at the end. Items keep their order, and items of the Mac's are untouched.
    /// <paramref name="w"/> must be the same workspace the rows were made from (checked by the item count); returns null when it is not.
    /// </summary>
    public static RedesignOutcome? ApplyRedesign(Workspace w, IEnumerable<(RedesignRow Row, bool Ticked)> choices, int itemCountAtStart)
    {
        if (w.Items.Count != itemCountAtStart) return null;
        var pick = choices.ToList();
        var drop = new HashSet<int>();
        int kept = 0, updated = 0, added = 0;
        var fresh = new List<CaptureCandidate>();
        foreach (var (row, ticked) in pick)
        {
            if (row.ItemIndex is { } index)
            {
                if (!ticked) { drop.Add(index); continue; }
                kept++;
                if (row.Kind == RedesignKind.InWorkspace && row.Candidate is { } c)
                {
                    WorkspacePresets.SetDisplay(w.Items[index], new DisplayRef(c.Display.Index, c.Display.Title));
                    WorkspacePresets.SetFrame(w.Items[index], c.Fraction);
                    updated++;
                }
            }
            else if (ticked && row.Candidate != null) fresh.Add(row.Candidate);
        }
        var survivors = w.Items.Where((_, i) => !drop.Contains(i)).ToList();
        w.Items.Clear();
        w.Items.AddRange(survivors);
        foreach (var item in WorkspaceCapture.ItemsFor(fresh)) { w.Items.Add(item); added++; }
        return new RedesignOutcome(kept, updated, drop.Count, added);
    }

    /// <summary>Add an app that is not open: its program, a display and a preset. Appended with launch-if-closed on.</summary>
    public static WorkspaceItem AddExe(Workspace w, string exePath, string? appName, DisplayRef? display, LayoutPreset preset)
    {
        var item = WorkspacePresets.ItemFromExe(exePath, appName, display, preset);
        w.Items.Add(item);
        return item;
    }
}
