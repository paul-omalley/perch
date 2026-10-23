namespace Perch.Pointer.Core;

// What Hide Desktop knows about Explorer's desktop windows. The Windows side reads the real window tree into these plain objects; everything that decides
// what to do with them (which window holds the icons, whether the icons are hidden, what to send) is pure, so it is tested with made-up trees.

/// <summary>One window of the desktop's tree, as read from Windows. Handles are opaque numbers.</summary>
public sealed class DesktopWindow
{
    public long Handle { get; init; }
    public string Class { get; init; } = "";
    /// <summary>IsWindowVisible: the window and all its parents are visible.</summary>
    public bool Visible { get; set; }
    /// <summary>The window's own WS_VISIBLE style, whatever its parents are doing.</summary>
    public bool StyleVisible { get; set; }
    public List<DesktopWindow> Children { get; init; } = new();

    public DesktopWindow Add(DesktopWindow child) { Children.Add(child); return this; }

    public IEnumerable<DesktopWindow> Descendants()
    {
        foreach (var c in Children)
        {
            yield return c;
            foreach (var d in c.Descendants()) yield return d;
        }
    }
}

/// <summary>Everything read from Windows in one look: the top-level desktop windows (with what is inside them) and the HideIcons setting.</summary>
public sealed class DesktopObservation
{
    public IReadOnlyList<DesktopWindow> Roots { get; init; } = Array.Empty<DesktopWindow>();
    /// <summary>HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\HideIcons (1 hidden, 0 shown), or null when it is not set or cannot be read.</summary>
    public int? HideIcons { get; init; }
    public int WindowsBuild { get; init; }
}

/// <summary>Where the desktop icons are, worked out from one observation.</summary>
public sealed class DesktopView
{
    public DesktopWindow? Host { get; init; }
    public DesktopWindow? DefView { get; init; }
    public DesktopWindow? ListView { get; init; }
    public int DefViewCount { get; init; }
    public int? HideIcons { get; init; }

    /// <summary>True when a SHELLDLL_DefView was found (the window Explorer's own "Show desktop icons" command goes to).</summary>
    public bool HasDefView => DefView != null;

    /// <summary>Whether the icon layer is showing. When the whole view is hidden (not the one Windows is using) the layer's own style is what counts.</summary>
    public bool? ListViewVisible => ListView == null ? null : (DefView!.Visible ? ListView.Visible : ListView.StyleVisible);

    /// <summary>Are the icons hidden right now? The icon layer is what is really on screen, so it wins; with no layer, Explorer's HideIcons setting is all there is.</summary>
    public bool? IconsHidden => ListViewVisible is { } v ? !v : HideIcons is { } h ? h == 1 : null;

    /// <summary>Does Explorer believe the icons are hidden (its HideIcons setting)? Its own toggle flips this belief, so it decides which way a command goes.</summary>
    public bool ExplorerThinksHidden => HideIcons == 1;
}

public static class DesktopTree
{
    public const string DefViewClass = "SHELLDLL_DefView";
    public const string ListViewClass = "SysListView32";
    /// <summary>The WM_COMMAND id of the "Show desktop icons" item in Explorer's desktop View menu.</summary>
    public const int ToggleIconsCommand = 0x7402;

    /// <summary>Find the icon layer. Windows 10 and 11 keep SHELLDLL_DefView inside Progman, or inside a WorkerW (a wallpaper slideshow, or a live wallpaper program, moves it), and 24H2 can nest windows
    /// differently again, so every window of the tree is searched, and when more than one view exists the one Windows is really using (visible, with an icon layer) is chosen.</summary>
    public static DesktopView Analyse(DesktopObservation o)
    {
        var found = new List<(DesktopWindow Host, DesktopWindow View)>();
        foreach (var root in o.Roots) Collect(root, found);
        (DesktopWindow Host, DesktopWindow View)? best = null;
        var bestScore = -1;
        foreach (var f in found)
        {
            var score = (f.View.Visible ? 4 : 0) + (f.Host.Visible ? 2 : 0) + (ListOf(f.View) != null ? 1 : 0);
            if (score > bestScore) { best = f; bestScore = score; }
        }
        return new DesktopView
        {
            Host = best?.Host, DefView = best?.View, ListView = best == null ? null : ListOf(best.Value.View),
            DefViewCount = found.Count, HideIcons = o.HideIcons,
        };
    }

    private static void Collect(DesktopWindow node, List<(DesktopWindow, DesktopWindow)> into)
    {
        foreach (var c in node.Children)
        {
            if (c.Class == DefViewClass) into.Add((node, c));      // the host is the window that holds the view: Progman, a WorkerW, or whatever 24H2 nests it in
            Collect(c, into);
        }
    }

    private static DesktopWindow? ListOf(DesktopWindow view) => view.Children.FirstOrDefault(c => c.Class == ListViewClass) ?? view.Descendants().FirstOrDefault(c => c.Class == ListViewClass);

    /// <summary>Which classes are worth searching inside when a quick look is wanted: the desktop's own windows. (If nothing is found there, the Windows side looks everywhere.)</summary>
    public static bool IsDesktopHost(string cls) => cls is "Progman" or "WorkerW";
}

/// <summary>How a change was made, for the log and for putting things back the same way.</summary>
public enum DesktopMethod { None, Command, Direct }

/// <summary>The result of asking for the icons to be hidden or shown: verified against what Windows then reported, never assumed.</summary>
public sealed class DesktopIconResult
{
    public bool Ok { get; init; }
    /// <summary>For a failure, plain words naming what was found. Empty on success.</summary>
    public string Reason { get; init; } = "";
    public DesktopMethod Method { get; init; }
    /// <summary>True when the icons were already in the wanted state and nothing was sent.</summary>
    public bool AlreadyThere { get; init; }
    public List<string> Steps { get; init; } = new();

    public static DesktopIconResult Fail(string reason, List<string> steps) => new() { Ok = false, Reason = reason, Steps = steps };
}

/// <summary>The decisions: what to do about the icons given what was seen. Pure.</summary>
public static class DesktopIconPlanner
{
    public enum Step { Nothing, SendCommand, ShowWindowDirect, CannotAct }

    /// <summary>Given the view and the wanted state, what to try first. The toggle command flips Explorer's own belief (HideIcons), so it is only right when that belief is the opposite of what is wanted;
    /// otherwise (the layer and Explorer's setting disagree) the layer itself is shown or hidden.</summary>
    public static Step First(DesktopView view, bool wantHidden)
    {
        if (view.IconsHidden is { } now && now == wantHidden) return Step.Nothing;
        if (view.ListView == null && !view.HasDefView) return Step.CannotAct;
        if (view.HasDefView && view.ExplorerThinksHidden != wantHidden) return Step.SendCommand;
        return view.ListView != null ? Step.ShowWindowDirect : Step.CannotAct;
    }

    /// <summary>When a step did not do it: the next one. Only the command has a fallback (hide or show the layer directly).</summary>
    public static Step Next(Step tried, DesktopView view) => tried == Step.SendCommand && view.ListView != null ? Step.ShowWindowDirect : Step.CannotAct;

    /// <summary>The words for a failure, saying what was found.</summary>
    public static string Describe(DesktopView view, bool wantHidden)
    {
        var verb = wantHidden ? "hide" : "show";
        var found = view.DefView == null ? "no desktop icon view (SHELLDLL_DefView) in Explorer"
            : view.ListView == null ? "a desktop icon view with no icon layer (SysListView32) in it"
            : $"the icon layer still {(view.ListViewVisible == true ? "visible" : "hidden")} and HideIcons {(view.HideIcons?.ToString() ?? "not set")}";
        return $"Explorer did not {verb} the icons: {found}";
    }

    /// <summary>The watcher, once a second while Hide Desktop is on: put the icons back to hidden only when Perch hid them and they have come back (Explorer restarted, or something showed them), and stop trying after a few failures so a stubborn Explorer is not hammered.</summary>
    public static bool ShouldReHide(DesktopView view, bool perchOwnsTheHiding, int failuresInARow)
        => perchOwnsTheHiding && failuresInARow < 5 && view.IconsHidden == false;
}
