using System.Globalization;

namespace Perch.Pointer.Core;

// Workspaces, the pure middle: which display an item means, where its window goes in physical pixels, which running window is the item's, what a
// run will do (launch, move, skip) and how the result reads. Nothing here touches Windows, so it is all tested on any machine.

/// <summary>A display as the layout sees it. <see cref="Work"/> is the usable area (without the taskbar) in physical pixels on the virtual desktop; <see cref="Bounds"/> is the whole display.</summary>
public sealed record WorkDisplay(int Index, string Name, RectD Work, RectD Bounds, bool IsMain = false, double Scale = 1)
{
    public string Title => string.IsNullOrWhiteSpace(Name) ? $"Display {Index + 1}" : Name;
}

public sealed record ResolvedPlacement(WorkDisplay Display, RectD Frame);

public static class WorkspaceLayout
{
    /// <summary>The smallest a window may be asked to be, as a share of the display, so a broken frame never makes an invisible window.</summary>
    public const double MinFraction = 0.05;

    /// <summary>The display an item means: by name first (two displays with the same name are told apart by their index), then by index, then the main display, then the first one. Null when there are no displays.</summary>
    public static WorkDisplay? ChooseDisplay(DisplayRef? wanted, IReadOnlyList<WorkDisplay> displays)
    {
        if (displays.Count == 0) return null;
        if (wanted != null)
        {
            var name = wanted.Name.Trim();
            if (name.Length > 0)
            {
                var named = displays.Where(d => string.Equals(d.Name.Trim(), name, StringComparison.OrdinalIgnoreCase)).ToList();
                if (named.Count == 1) return named[0];
                if (named.Count > 1) return named.FirstOrDefault(d => d.Index == wanted.Index) ?? named[0];
            }
            var byIndex = displays.FirstOrDefault(d => d.Index == wanted.Index);
            if (byIndex != null) return byIndex;
        }
        return displays.FirstOrDefault(d => d.IsMain) ?? displays[0];
    }

    private static double Finite(double v, double fallback) => double.IsNaN(v) || double.IsInfinity(v) ? fallback : v;

    /// <summary>A frame held inside 0 to 1 on both axes: never smaller than <see cref="MinFraction"/>, moved (not squashed) to fit when it hangs over an edge.</summary>
    public static FrameFraction Clamp(FrameFraction f)
    {
        var w = Math.Min(Math.Max(Finite(f.W, 1), MinFraction), 1);
        var h = Math.Min(Math.Max(Finite(f.H, 1), MinFraction), 1);
        var x = Math.Min(Math.Max(Finite(f.X, 0), 0), 1 - w);
        var y = Math.Min(Math.Max(Finite(f.Y, 0), 0), 1 - h);
        return new FrameFraction(x, y, w, h);
    }

    /// <summary>The frame in physical pixels on a display. Each edge is rounded on its own so two windows side by side meet with no gap and no overlap.</summary>
    public static RectD ToPixels(FrameFraction fraction, RectD work)
    {
        var f = Clamp(fraction);
        var left = Math.Round(work.X + f.X * work.Width);
        var top = Math.Round(work.Y + f.Y * work.Height);
        var right = Math.Round(work.X + (f.X + f.W) * work.Width);
        var bottom = Math.Round(work.Y + (f.Y + f.H) * work.Height);
        return new RectD(left, top, Math.Max(right - left, 1), Math.Max(bottom - top, 1));
    }

    /// <summary>Where an item's window goes: its display and its frame in physical pixels, clamped inside that display's usable area. Null when there are no displays or the item has no frame.</summary>
    public static ResolvedPlacement? Resolve(WorkspaceItem item, IReadOnlyList<WorkDisplay> displays)
    {
        var d = ChooseDisplay(item.Display, displays);
        return d == null || item.Frame == null ? null : new ResolvedPlacement(d, ToPixels(item.Frame, d.Work));
    }

    // ---- capture: from a window's frame back to display and fractions

    private static double Overlap(RectD a, RectD b)
    {
        var w = Math.Min(a.MaxX, b.MaxX) - Math.Max(a.MinX, b.MinX);
        var h = Math.Min(a.MaxY, b.MaxY) - Math.Max(a.MinY, b.MinY);
        return w > 0 && h > 0 ? w * h : 0;
    }

    /// <summary>The display a window is mostly on (the largest overlap), else the nearest one. Null when there are no displays.</summary>
    public static WorkDisplay? DisplayFor(RectD frame, IReadOnlyList<WorkDisplay> displays)
    {
        if (displays.Count == 0) return null;
        WorkDisplay? best = null; var bestOverlap = 0.0;
        foreach (var d in displays)
        {
            var o = Overlap(frame, d.Bounds);
            if (o > bestOverlap) { bestOverlap = o; best = d; }
        }
        if (best != null) return best;
        var centre = frame.Centre;
        return displays.OrderBy(d => centre.Distance(d.Bounds.Centre)).First();
    }

    /// <summary>A window's frame as fractions of a display's usable area, rounded to four places and held inside the display.</summary>
    public static FrameFraction FractionOf(RectD frame, WorkDisplay display)
    {
        var w = Math.Max(display.Work.Width, 1); var h = Math.Max(display.Work.Height, 1);
        var raw = new FrameFraction((frame.X - display.Work.X) / w, (frame.Y - display.Work.Y) / h, frame.Width / w, frame.Height / h);
        var c = Clamp(raw);
        return new FrameFraction(Math.Round(c.X, 4), Math.Round(c.Y, 4), Math.Round(c.W, 4), Math.Round(c.H, 4));
    }

    // ---- words for a frame

    private static bool Near(double a, double b) => Math.Abs(a - b) <= 0.02;

    /// <summary>A frame in words: "left half", "top right quarter", "full screen", or its size and place.</summary>
    public static string FrameWords(FrameFraction f)
    {
        if (Near(f.W, 1) && Near(f.H, 1)) return "full screen";
        if (Near(f.H, 1))
        {
            if (Near(f.W, 0.5)) return Near(f.X, 0) ? "left half" : Near(f.X, 0.5) ? "right half" : Percent(f);
            if (Near(f.W, 1.0 / 3)) return Near(f.X, 0) ? "left third" : Near(f.X, 1.0 / 3) ? "middle third" : Near(f.X, 2.0 / 3) ? "right third" : Percent(f);
            if (Near(f.W, 2.0 / 3)) return Near(f.X, 0) ? "left two thirds" : Near(f.X, 1.0 / 3) ? "right two thirds" : Percent(f);
        }
        if (Near(f.W, 1) && Near(f.H, 0.5)) return Near(f.Y, 0) ? "top half" : Near(f.Y, 0.5) ? "bottom half" : Percent(f);
        if (Near(f.W, 0.5) && Near(f.H, 0.5))
        {
            var left = Near(f.X, 0); var right = Near(f.X, 0.5); var top = Near(f.Y, 0); var bottom = Near(f.Y, 0.5);
            if (left && top) return "top left quarter";
            if (right && top) return "top right quarter";
            if (left && bottom) return "bottom left quarter";
            if (right && bottom) return "bottom right quarter";
        }
        return Percent(f);
    }

    private static string Percent(FrameFraction f) =>
        string.Create(CultureInfo.InvariantCulture, $"{Math.Round(f.W * 100):0}% by {Math.Round(f.H * 100):0}% at {Math.Round(f.X * 100):0}%, {Math.Round(f.Y * 100):0}%");

    /// <summary>One line for an item in a list: "Safari: left half of Display 1".</summary>
    public static string ItemLine(WorkspaceItem item)
    {
        var where = item.Display is { } d ? (string.IsNullOrWhiteSpace(d.Name) ? $"display {d.Index + 1}" : d.Name) : "the main display";
        return item.Frame == null ? $"{item.DisplayName}: opened, not placed" : $"{item.DisplayName}: {FrameWords(item.Frame)} of {where}";
    }

    /// <summary>"3 apps on 2 displays", "1 app on 1 display", or "No apps yet".</summary>
    public static string Summary(Workspace w)
    {
        if (w.Items.Count == 0) return "No apps yet";
        var displays = w.Items.Select(i => i.Display == null ? "main" : (string.IsNullOrWhiteSpace(i.Display.Name) ? "#" + i.Display.Index : i.Display.Name.Trim().ToLowerInvariant())).Distinct().Count();
        return $"{w.Items.Count} app{(w.Items.Count == 1 ? "" : "s")} on {displays} display{(displays == 1 ? "" : "s")}";
    }
}

// ---- finding an item's window

public static class WorkspaceMatch
{
    private static string Normal(string path) => path.Trim().Replace('/', '\\').TrimEnd('\\');
    private static string FileOf(string path) { var p = Normal(path); var i = p.LastIndexOf('\\'); return i >= 0 ? p[(i + 1)..] : p; }

    /// <summary>Whether a window belongs to the item: the same program (the full path, else the same file name when the program lives somewhere else on this PC) and, when the item says so, a title with the given text in it.</summary>
    public static bool Matches(WorkspaceItem item, WindowFacts w)
    {
        var exe = item.Windows?.Exe;
        if (string.IsNullOrWhiteSpace(exe) || string.IsNullOrWhiteSpace(w.ExePath)) return false;
        var same = string.Equals(Normal(exe), Normal(w.ExePath), StringComparison.OrdinalIgnoreCase)
                   || string.Equals(FileOf(exe), FileOf(w.ExePath), StringComparison.OrdinalIgnoreCase);
        if (!same) return false;
        if (!string.IsNullOrEmpty(item.TitleContains) && w.Title.IndexOf(item.TitleContains, StringComparison.OrdinalIgnoreCase) < 0) return false;
        return true;
    }

    /// <summary>
    /// The window for each item, in the items' order (null when there is none). Windows come top of the stack first. A window serves one item only, so
    /// two items for the same program get two windows; items with a title filter choose first, so a general item never takes their window.
    /// <paramref name="alreadyUsed"/> are windows to leave alone (claimed earlier in a run).
    /// </summary>
    public static WindowFacts?[] Assign(IReadOnlyList<WorkspaceItem> items, IReadOnlyList<WindowFacts> windows, ISet<long>? alreadyUsed = null)
    {
        var result = new WindowFacts?[items.Count];
        var used = alreadyUsed == null ? new HashSet<long>() : new HashSet<long>(alreadyUsed);
        foreach (var pass in new[] { true, false })
        {
            for (var i = 0; i < items.Count; i++)
            {
                if (result[i] != null || (!string.IsNullOrEmpty(items[i].TitleContains)) != pass) continue;
                var hit = windows.FirstOrDefault(w => !used.Contains(w.Handle) && Matches(items[i], w));
                if (hit == null) continue;
                result[i] = hit; used.Add(hit.Handle);
            }
        }
        return result;
    }
}

// ---- the plan for a run

public enum StepKind { Move, Launch, Skip }

/// <summary>What a run will do for one item. <see cref="Window"/> is the running window to move; <see cref="Target"/> is where it goes in physical pixels.</summary>
public sealed record WorkspaceStep(int ItemIndex, WorkspaceItem Item, StepKind Kind, WindowFacts? Window = null, string? Reason = null, ResolvedPlacement? Placement = null, string? Code = null);

public static class WorkspacePlan
{
    /// <summary>
    /// Which items to move (their app is open), which to launch (closed, and set to launch), and which to skip with the reason. The reasons read as the
    /// end of a sentence after the app name's own words, for example "Foo has no Windows app". <paramref name="exists"/> says whether a program is on this PC
    /// (null skips that check).
    /// </summary>
    public static List<WorkspaceStep> Build(Workspace workspace, IReadOnlyList<WindowFacts> windows, IReadOnlyList<WorkDisplay> displays, Func<string, bool>? exists = null)
    {
        var steps = new List<WorkspaceStep>();
        var candidates = workspace.Items.Select(i => string.IsNullOrWhiteSpace(i.Windows?.Exe) ? new WorkspaceItem() : i).ToList();
        var assigned = WorkspaceMatch.Assign(candidates, windows);
        for (var n = 0; n < workspace.Items.Count; n++)
        {
            var item = workspace.Items[n];
            var name = item.DisplayName;
            if (string.IsNullOrWhiteSpace(item.Windows?.Exe)) { steps.Add(new(n, item, StepKind.Skip, Reason: $"{name} has no Windows app", Code: V2.WorkspaceReason.NoTarget)); continue; }
            if (displays.Count == 0) { steps.Add(new(n, item, StepKind.Skip, Reason: "Windows listed no displays", Code: V2.WorkspaceReason.NoDisplays)); continue; }
            var placement = WorkspaceLayout.Resolve(item, displays);          // null for an item with no place saved: it is only started
            if (assigned[n] is { } window)
            {
                steps.Add(placement == null ? new(n, item, StepKind.Skip, window, $"{name} has no place saved", null, V2.WorkspaceReason.NoPlaceSaved) : new(n, item, StepKind.Move, window, null, placement));
                continue;
            }
            if (!item.LaunchIfClosed) { steps.Add(new(n, item, StepKind.Skip, Reason: $"{name} is not open", Code: V2.WorkspaceReason.NotRunningLaunchOff)); continue; }
            if (exists != null && !exists(item.Windows!.Exe!)) { steps.Add(new(n, item, StepKind.Skip, Reason: $"{name} is not installed here", Code: V2.WorkspaceReason.NotInstalled)); continue; }
            steps.Add(new(n, item, StepKind.Launch, null, null, placement));
        }
        return steps;
    }

    /// <summary>How many of each kind the plan holds, for a line before it runs ("Will launch 2, move 1").</summary>
    public static string Preview(IReadOnlyList<WorkspaceStep> steps)
    {
        var launch = steps.Count(s => s.Kind == StepKind.Launch); var move = steps.Count(s => s.Kind == StepKind.Move); var skip = steps.Count(s => s.Kind == StepKind.Skip);
        var parts = new List<string>();
        if (launch > 0) parts.Add($"launch {launch}");
        if (move > 0) parts.Add($"move {move}");
        if (skip > 0) parts.Add($"skip {skip}");
        return parts.Count == 0 ? "Nothing to do" : "Will " + string.Join(", ", parts);
    }
}

public enum StepOutcome { Launched, Moved, Skipped }

/// <summary>
/// What happened to one step. <see cref="Outcome"/> and <see cref="Note"/> are what the app's own summary reads. The rest is what the automation API adds to a run's per-item result:
/// a code for why it was skipped or failed, an error code when it failed (<see cref="Outcome"/> is still Skipped then, so the summary text is as it always was), the window that was placed,
/// where it went and on which display (0-based).
/// </summary>
public sealed record StepResult(string Name, StepOutcome Outcome, string? Note = null, string? Reason = null, string? ErrorCode = null, long? Handle = null, RectD? Frame = null, int? DisplayIndex = null);

/// <summary>What a run did, and how to say so.</summary>
public sealed class WorkspaceResult
{
    private readonly List<StepResult> results = new();
    public IReadOnlyList<StepResult> Results => results;

    public void Add(StepResult r) => results.Add(r);
    public int Launched => results.Count(r => r.Outcome == StepOutcome.Launched);
    public int Moved => results.Count(r => r.Outcome == StepOutcome.Moved);
    public int Skipped => results.Count(r => r.Outcome == StepOutcome.Skipped);

    /// <summary>"Launched 3, moved 2, skipped 1: Foo has no Windows app". Many reasons are cut to the first three.</summary>
    public string Summary()
    {
        if (results.Count == 0) return "That workspace has no apps.";
        var parts = new List<string>();
        if (Launched > 0) parts.Add($"launched {Launched}");
        if (Moved > 0) parts.Add($"moved {Moved}");
        if (Skipped > 0) parts.Add($"skipped {Skipped}");
        var text = string.Join(", ", parts);
        text = char.ToUpperInvariant(text[0]) + text[1..];
        var notes = results.Where(r => r.Outcome == StepOutcome.Skipped && !string.IsNullOrWhiteSpace(r.Note)).Select(r => r.Note!).ToList();
        if (notes.Count > 0)
        {
            text += ": " + string.Join("; ", notes.Take(3));
            if (notes.Count > 3) text += $"; and {notes.Count - 3} more";
        }
        return text;
    }
}
