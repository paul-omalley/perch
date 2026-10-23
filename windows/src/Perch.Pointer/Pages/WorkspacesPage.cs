using System.Windows;
using System.Windows.Controls;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.WindowTools;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Workspaces: named sets of apps and where their windows go, opened with one click. Capture the windows that are open, tidy the list, and press Run: Perch
/// starts what is not open, waits for its window and puts every window in its place. It never closes anything. Shared with the Mac, which ignores the
/// Windows half of a workspace (and this PC the Mac half).
/// </summary>
internal sealed class WorkspacesPage : PresentingPageBase
{
    private string? message;
    private StatusTone messageTone = StatusTone.Info;

    public override string Id => "pointer.shared.workspaces";
    public override string Title => "Workspaces";
    public override SymbolRegular Icon => SymbolRegular.AppsListDetail24;
    public override int Order => 39;
    protected override string Detail => "Open a set of apps and put their windows where you like with one click. Perch only opens apps and moves windows; it never closes anything.";

    private static WorkspaceService? Service => PointerFeature.Current?.Workspaces;

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        if (s == null) { stop = () => { }; return; }
        s.Changed += changed;
        Host.ConfigChanged += changed;                     // a sync or an edit from elsewhere
        stop = () => { s.Changed -= changed; Host.ConfigChanged -= changed; };
    }

    private void Tell(string text, StatusTone tone = StatusTone.Info) { message = text; messageTone = tone; Rebuild(); }

    protected override IEnumerable<UIElement> Sections()
    {
        var service = Service;
        if (service == null) { yield return Ui.Notice("Workspaces are not ready yet.", StatusTone.Warning); yield break; }
        var all = service.List();

        var top = new List<UIElement>();
        if (service.IsRunning) top.Add(Ui.Notice($"Running {service.RunningName}. It is opening apps and moving windows; the result shows on screen when it is done.", StatusTone.Info));
        if (message != null) top.Add(Ui.Notice(message, messageTone));
        top.Add(Ui.Row("Capture open windows", "Lists the windows you have open, so you can pick the ones to keep and where each sits on its screen.",
            Ui.ButtonFor("Capture open windows", () => Capture(service, all), SymbolRegular.Camera24, accent: true)));
        yield return Ui.Section("Workspaces", "Run one here, from the tray menu, from a button or from automation (perch workspace run \"Name\"). A workspace saved on a Mac shows here too; the apps it has no Windows version of are skipped.", top.ToArray());

        if (all.Count == 0)
        {
            yield return Ui.Notice("You have no workspaces yet. Open the apps you want where you want them, then press Capture open windows.", StatusTone.Info);
            yield break;
        }

        foreach (var w in all)
            yield return WorkspaceCard(service, w);
    }

    private FrameworkElement WorkspaceCard(WorkspaceService service, Workspace w)
    {
        var id = w.Id;
        var rows = new List<UIElement>();

        var actions = new WrapPanel();
        var run = Ui.ButtonFor("Run", () =>
        {
            var error = service.Start(w);
            if (error != null) Tell(error, StatusTone.Warning); else Rebuild();
        }, SymbolRegular.Play24, accent: true);
        run.IsEnabled = !service.IsRunning;
        actions.Children.Add(run);
        actions.Children.Add(Ui.ButtonFor("Update from open windows", () => UpdateFrom(service, w), SymbolRegular.ArrowSync24));
        actions.Children.Add(Ui.ButtonFor("Duplicate", () => { service.EditAll(list => list.Add(WorkspaceEdit.Duplicate(w, list.Select(x => x.Name)))); Rebuild(); }, SymbolRegular.Copy24));
        actions.Children.Add(Ui.ButtonFor("Delete", () => Delete(service, w), SymbolRegular.Delete24));
        rows.Add(Ui.Row(WorkspaceLayout.Summary(w), CreatedLine(w), actions));
        rows.Add(Ui.TextRow("Name", null, w.Name, text =>
        {
            if (string.Equals(text.Trim(), w.Name.Trim(), StringComparison.Ordinal)) return;
            var final = service.Rename(id, text);
            Tell(final == text.Trim() ? $"Renamed to {final}." : $"That name was taken, so it is now {final}.");
        }, 280));

        for (var i = 0; i < w.Items.Count; i++)
        {
            var index = i; var item = w.Items[i];
            rows.Add(ItemRow(service, w, index, item));
        }
        if (w.Items.Count == 0) rows.Add(Ui.Row("No apps in this workspace", "Use Update from open windows after you open some, or capture again as a new workspace.", new Grid()));

        return Ui.Section(w.Name, null, rows.ToArray());
    }

    private UIElement ItemRow(WorkspaceService service, Workspace w, int index, WorkspaceItem item)
    {
        var id = w.Id;
        var forThisPc = !string.IsNullOrWhiteSpace(item.Windows?.Exe);
        var detail = forThisPc
            ? System.IO.Path.GetFileName(item.Windows!.Exe!.Replace('\\', '/')) + (string.IsNullOrEmpty(item.TitleContains) ? "" : $", only windows with \"{item.TitleContains}\" in the title")
            : "Saved for a Mac: it is skipped on this PC";
        var controls = new StackPanel { Orientation = Orientation.Horizontal };
        if (forThisPc)
        {
            var open = new ToggleSwitch { IsChecked = item.LaunchIfClosed, Content = "Open it if it is closed", Margin = new Thickness(0, 0, 14, 0), VerticalAlignment = VerticalAlignment.Center };
            open.Checked += (_, _) => service.Edit(id, x => WorkspaceEdit.SetLaunch(x, index, true));
            open.Unchecked += (_, _) => service.Edit(id, x => WorkspaceEdit.SetLaunch(x, index, false));
            controls.Children.Add(open);
        }
        controls.Children.Add(SmallButton("Move up", SymbolRegular.ArrowUp24, index > 0, () => { service.Edit(id, x => WorkspaceEdit.MoveItem(x, index, -1)); Rebuild(); }));
        controls.Children.Add(SmallButton("Move down", SymbolRegular.ArrowDown24, index < w.Items.Count - 1, () => { service.Edit(id, x => WorkspaceEdit.MoveItem(x, index, 1)); Rebuild(); }));
        controls.Children.Add(SmallButton("Remove from the workspace", SymbolRegular.Dismiss24, true, () => { service.Edit(id, x => WorkspaceEdit.RemoveItem(x, index)); Rebuild(); }));
        return Ui.Row(WorkspaceLayout.ItemLine(item), detail, controls);
    }

    private static Wpf.Ui.Controls.Button SmallButton(string tip, SymbolRegular icon, bool enabled, Action click)
    {
        var b = new Wpf.Ui.Controls.Button { Icon = new SymbolIcon(icon), Appearance = ControlAppearance.Transparent, ToolTip = tip, IsEnabled = enabled, Padding = new Thickness(8, 6, 8, 6) };
        System.Windows.Automation.AutomationProperties.SetName(b, tip);
        b.Click += (_, _) => { try { click(); } catch (Exception e) { Log.Error("Workspace button failed", e); } };
        return b;
    }

    private static string? CreatedLine(Workspace w) =>
        w.CreatedText is { Length: >= 10 } t ? "Saved " + t[..10] : null;

    private void Capture(WorkspaceService service, List<Workspace> all)
    {
        var dialog = new WorkspaceCaptureWindow(service, WorkspaceEdit.UniqueName(null, all.Select(x => x.Name)));
        if (System.Windows.Application.Current?.MainWindow is { IsVisible: true } owner) dialog.Owner = owner;
        if (dialog.ShowDialog() != true) return;
        var made = service.Create(dialog.ChosenName, dialog.Chosen);
        var skipped = dialog.Chosen.Count(c => !c.Launchable);
        Tell($"Saved {made.Name} with {made.Items.Count} app{(made.Items.Count == 1 ? "" : "s")}." + (skipped > 0 ? $" {skipped} Store app{(skipped == 1 ? " is" : "s are")} kept but will not be opened by Perch." : ""), StatusTone.Good);
    }

    private void UpdateFrom(WorkspaceService service, Workspace w)
    {
        var outcome = service.UpdateFromOpen(w.Id);
        if (outcome.Updated == 0 && outcome.NotOpen.Count == 0) { Tell($"{w.Name} has no apps for this PC to update.", StatusTone.Warning); return; }
        var text = $"Updated {outcome.Updated} app{(outcome.Updated == 1 ? "" : "s")} from the open windows.";
        if (outcome.NotOpen.Count > 0) text += " Not open, so left as they were: " + string.Join(", ", outcome.NotOpen) + ".";
        Tell(text, outcome.Updated > 0 ? StatusTone.Good : StatusTone.Warning);
    }

    private void Delete(WorkspaceService service, Workspace w)
    {
        var answer = System.Windows.MessageBox.Show($"Delete the workspace \"{w.Name}\"? This only removes the saved layout. No app or window is closed.", "Delete workspace",
            System.Windows.MessageBoxButton.YesNo, System.Windows.MessageBoxImage.Question);
        if (answer != System.Windows.MessageBoxResult.Yes) return;
        service.Delete(w.Id);
        Tell($"Deleted {w.Name}.");
    }
}
