using System.Text;

namespace Perch.Pointer.Core;

/// <summary>The text of <c>Perch.exe --desktop-check</c>: what the desktop's window tree looks like on this PC and what Hide Desktop found. Pure, so the layout is tested.</summary>
public static class DesktopReport
{
    public static string Build(string version, DateTime when, string windowsBuild, DesktopObservation observation, IReadOnlyList<(string Title, DesktopIconResult? Result, DesktopView After)> tried, string markerState)
    {
        var sb = new StringBuilder();
        void L(string s = "") => sb.AppendLine(s);
        var view = DesktopTree.Analyse(observation);
        L($"Perch for Windows {version}   Hide Desktop check   {when:yyyy-MM-dd HH:mm:ss}");
        L($"Windows: {windowsBuild}");
        L($"HideIcons (HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Advanced): {(observation.HideIcons?.ToString() ?? "not set")}");
        L($"Perch's note that it hid the icons: {markerState}");
        L();
        L("== Desktop window tree (class, handle, visible = IsWindowVisible / own style)");
        foreach (var root in observation.Roots) Tree(sb, root, 0);
        if (observation.Roots.Count == 0) L("  (no Progman or WorkerW windows found)");
        L();
        L("== What Hide Desktop found");
        L($"SHELLDLL_DefView windows: {view.DefViewCount}");
        L($"Window holding the one in use: {(view.Host == null ? "none" : $"{view.Host.Class} {view.Host.Handle} (visible {YesNo(view.Host.Visible)})")}");
        L($"SHELLDLL_DefView: {(view.DefView == null ? "NOT FOUND" : $"{view.DefView.Handle} (visible {YesNo(view.DefView.Visible)})")}");
        L($"SysListView32 (the icon layer): {(view.ListView == null ? "NOT FOUND" : $"{view.ListView.Handle} (IsWindowVisible {YesNo(view.ListView.Visible)}, own style visible {YesNo(view.ListView.StyleVisible)})")}");
        L($"Icons hidden right now: {(view.IconsHidden is { } h ? YesNo(h) : "cannot tell")}");
        L($"What Perch would try first to hide them: {DesktopIconPlanner.First(view, true)}");
        if (tried.Count > 0)
        {
            L();
            L("== Trying it once (hide, then show)");
            foreach (var (title, result, after) in tried)
            {
                L($"-- {title}");
                if (result == null) { L("   not tried"); continue; }
                foreach (var s in result.Steps) L("   " + s);
                L($"   result: {(result.Ok ? "OK" : "FAILED")}{(result.Method != DesktopMethod.None ? ", by " + result.Method : "")}{(result.Reason.Length > 0 ? ": " + result.Reason : "")}");
                L($"   afterwards: {DesktopIconController.Describe(after)}");
            }
        }
        L();
        L(tried.Count == 0 ? "Nothing was changed (run with --try to hide and show the icons once)." : "The icons were shown again at the end (unless they were already hidden when this started).");
        return sb.ToString();
    }

    private static string YesNo(bool b) => b ? "yes" : "no";

    private static void Tree(StringBuilder sb, DesktopWindow w, int depth)
    {
        sb.AppendLine($"{new string(' ', 2 + depth * 2)}{w.Class}  {w.Handle}  {(w.Visible ? "visible" : "not visible")} / {(w.StyleVisible ? "style visible" : "style hidden")}");
        foreach (var c in w.Children) Tree(sb, c, depth + 1);
    }
}
