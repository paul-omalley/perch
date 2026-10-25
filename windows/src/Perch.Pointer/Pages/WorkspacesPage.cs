using System.Windows;
using System.Windows.Controls;
using Perch.Core.Design;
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

    /// <summary>While a dropped row settles into place the page must not be rebuilt under it: changes in this window are this page's own.</summary>
    private long quietUntil;

    /// <summary>The items whose "only a window whose title contains" box is open for typing (a rule that is set shows its box too).</summary>
    private readonly HashSet<string> titleEditing = new(StringComparer.Ordinal);

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        if (s == null) { stop = () => { }; return; }
        void OnConfig() { if (Environment.TickCount64 >= quietUntil) changed(); }
        s.Changed += changed;
        Host.ConfigChanged += OnConfig;                    // a sync or an edit from elsewhere
        stop = () => { s.Changed -= changed; Host.ConfigChanged -= OnConfig; };
    }

    private System.Windows.Threading.DispatcherTimer? settleTimer;

    /// <summary>Lets the page keep still while a row settles, then rebuilds it once (so what sits below shows the new order).</summary>
    private void RebuildAfterSettle()
    {
        quietUntil = Environment.TickCount64 + 450;
        settleTimer?.Stop();
        settleTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        settleTimer.Tick += (_, _) => { settleTimer?.Stop(); Rebuild(); };
        settleTimer.Start();
    }

    public override void Closed()
    {
        settleTimer?.Stop(); settleTimer = null;
        base.Closed();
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

        // A workspace is a whole section, so the order of the workspaces is changed in a short list of their own.
        if (all.Count >= 2)
        {
            var column = new ReorderableColumn<Workspace>(all, w => OrderRow(w), w => w.Name, (from, to) =>
            {
                quietUntil = Environment.TickCount64 + 450;
                service.EditAll(list => { var moved = ReorderMath.Moved(list, from, to); list.Clear(); list.AddRange(moved); });
                RebuildAfterSettle();
            });
            yield return Ui.Section("Change the order", "Drag the handle on a workspace to move it. The order is the one Home and the tray menu use.", column);
        }

        foreach (var w in all)
            yield return WorkspaceCard(service, w, ReferenceEquals(w, all[0])).Anchor("workspace:" + w.Id);
    }

    private static FrameworkElement OrderRow(Workspace w)
    {
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 6, 0, 6) };
        text.Children.Add(Ui.Text(w.Name, 14, FontWeights.SemiBold, wrap: false));
        text.Children.Add(Ui.Text(WorkspaceLayout.Summary(w), 12, null, secondary: true, wrap: false));
        return text;
    }

    private FrameworkElement WorkspaceCard(WorkspaceService service, Workspace w, bool first)
    {
        var id = w.Id;
        var rows = new List<UIElement>();

        var actions = new WrapPanel();
        // While this workspace runs, its button is a spinner (the page is drawn again when the run starts and ends).
        Wpf.Ui.Controls.Button run;
        if (service.IsRunning && string.Equals(service.RunningName, w.Name, StringComparison.Ordinal)) run = Working.Busy("Running");
        else
        {
            run = Ui.ButtonFor("Run", () =>
            {
                var error = service.Start(w);
                if (error != null) Tell(error, StatusTone.Warning); else Rebuild();
            }, SymbolRegular.Play24, accent: true);
            run.IsEnabled = !service.IsRunning;
        }
        actions.Children.Add(run);
        actions.Children.Add(Ui.ButtonFor("Update from open windows", () => UpdateFrom(service, w), SymbolRegular.ArrowSync24));
        Wpf.Ui.Controls.Button? editButton = null;
        editButton = Ui.ButtonFor("Edit", () => ShowMenu(editButton!,
            Entry("Add apps from open windows...", () => AddOpen(service, w)),
            Entry("Redesign from open windows...", () => RedesignOpen(service, w)),
            Entry("Add an app that is not open...", () => AddClosed(service, w))), SymbolRegular.Edit24);
        actions.Children.Add(editButton);
        actions.Children.Add(Ui.ButtonFor("Duplicate", () => { service.EditAll(list => list.Add(WorkspaceEdit.Duplicate(w, list.Select(x => x.Name)))); Rebuild(); }, SymbolRegular.Copy24));
        actions.Children.Add(Ui.ButtonFor("Delete", () => Delete(service, w), SymbolRegular.Delete24));
        rows.Add(Ui.Row(WorkspaceLayout.Summary(w), CreatedLine(w), actions));
        rows.Add(Ui.TextRow("Name", null, w.Name, text =>
        {
            if (string.Equals(text.Trim(), w.Name.Trim(), StringComparison.Ordinal)) return;
            var final = service.Rename(id, text);
            Tell(final == text.Trim() ? $"Renamed to {final}." : $"That name was taken, so it is now {final}.");
        }, 280));

        if (w.Items.Count == 0) rows.Add(Ui.Row("No apps in this workspace", "Use Edit above to add the apps that are open, or an app that is not open.", new Grid()));
        else
        {
            // Drag the handle on an app to put the apps in order (the same on the Mac: its list is the same list).
            ReorderableColumn<WorkspaceItem>? column = null;
            // The first app that has a More menu here carries the Search anchor for what that menu holds (an anchor can sit on one row only).
            var anchored = first ? w.Items.FirstOrDefault(i => !string.IsNullOrWhiteSpace(i.Windows?.Exe)) : null;
            column = new ReorderableColumn<WorkspaceItem>(w.Items, item =>
                {
                    var row = ItemRow(service, w, item, () => column!.Items.ToList().IndexOf(item));
                    return ReferenceEquals(item, anchored) ? row.Anchor("workspace.window-title") : row;
                }, item => item.DisplayName,
                (from, to) => { quietUntil = Environment.TickCount64 + 450; service.Edit(id, x => x.Items = ReorderMath.Moved(x.Items, from, to)); }, dividers: true);
            rows.Add(column);
        }

        return Ui.Section(w.Name, null, rows.ToArray());
    }

    private FrameworkElement ItemRow(WorkspaceService service, Workspace w, WorkspaceItem item, Func<int> indexOf)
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
            open.Checked += (_, _) => service.Edit(id, x => WorkspaceEdit.SetLaunch(x, indexOf(), true));
            open.Unchecked += (_, _) => service.Edit(id, x => WorkspaceEdit.SetLaunch(x, indexOf(), false));
            controls.Children.Add(open);
        }
        if (forThisPc)
        {
            Wpf.Ui.Controls.Button? place = null;
            place = SmallButton("Change where it goes", SymbolRegular.WindowLocationTarget20, true, () => ShowMenu(place!, PlacementMenu(service, w, indexOf(), item)));
            controls.Children.Add(place);
        }
        if (forThisPc)
        {
            Wpf.Ui.Controls.Button? more = null;
            more = SmallButton("More for " + item.DisplayName, SymbolRegular.MoreHorizontal24, true, () => ShowMenu(more!,
                Entry(string.IsNullOrEmpty(item.TitleContains) ? "Only a window with a title..." : "Change the title it looks for", () => { titleEditing.Add(ItemKey(item, indexOf())); Rebuild(); }),
                Entry("Any window of the app", () => { titleEditing.Remove(ItemKey(item, indexOf())); service.Edit(id, x => WorkspaceEdit.SetTitleContains(x, indexOf(), null)); Rebuild(); }, enabled: !string.IsNullOrEmpty(item.TitleContains)),
                Entry("Minimise it after placing", () => { service.Edit(id, x => WorkspaceEdit.SetMinimised(x, indexOf(), !item.Minimised)); Rebuild(); }, isChecked: item.Minimised)));
            controls.Children.Add(more);
        }
        controls.Children.Add(SmallButton("Remove from the workspace", SymbolRegular.Dismiss24, true, () => RemoveItem(service, w, item, indexOf())));
        if (forThisPc && item.Minimised) detail += ", then minimised";
        var row = Ui.Row(WorkspaceLayout.ItemLine(item), detail, controls);
        row.Margin = new Thickness(0, 4, 0, 4);
        if (!forThisPc) return row;
        var stack = new StackPanel();
        stack.Children.Add(row);
        var key = ItemKey(item, indexOf());
        if (titleEditing.Contains(key) || !string.IsNullOrEmpty(item.TitleContains))
        {
            // The rule: only a window with this text in its title is the item's window. Empty gives it up.
            var box = new Wpf.Ui.Controls.TextBox { Text = item.TitleContains ?? "", PlaceholderText = "Only a window whose title contains", Margin = new Thickness(0, 0, 0, 6), MaxWidth = 360, HorizontalAlignment = HorizontalAlignment.Left };
            System.Windows.Automation.AutomationProperties.SetName(box, "Only a window whose title contains, for " + item.DisplayName);
            void Commit()
            {
                var text = box.Text.Trim();
                titleEditing.Remove(key);
                if (text == (item.TitleContains ?? "")) { if (text.Length == 0) Rebuild(); return; }
                service.Edit(id, x => WorkspaceEdit.SetTitleContains(x, indexOf(), text));
                Rebuild();
            }
            box.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Enter) Commit(); };
            box.LostFocus += (_, _) => Commit();
            stack.Children.Add(box);
            if (titleEditing.Contains(key)) box.Loaded += (_, _) => box.Focus();
        }
        return stack;
    }

    private static string ItemKey(WorkspaceItem item, int index) => item.Id ?? "index:" + index;

    /// <summary>Takes an app out of a workspace at once, and offers Undo (the app and its window are never touched).</summary>
    private void RemoveItem(WorkspaceService service, Workspace w, WorkspaceItem item, int index)
    {
        if (index < 0) return;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Workspaces }, Host.Config);
        service.Edit(w.Id, x => WorkspaceEdit.RemoveItem(x, index));
        UndoableEdit.Offer(Host, $"Removed {item.DisplayName} from {w.Name}", undo.Restore);
    }

    // ---- menus

    private static System.Windows.Controls.MenuItem Entry(string header, Action click, bool isChecked = false, bool enabled = true)
    {
        var m = new System.Windows.Controls.MenuItem { Header = header, IsChecked = isChecked, IsEnabled = enabled };
        m.Click += (_, _) => { try { click(); } catch (Exception e) { Log.Error("Workspace menu failed", e); } };
        return m;
    }

    private static void ShowMenu(FrameworkElement target, params System.Windows.Controls.Control[] entries)
    {
        var menu = new System.Windows.Controls.ContextMenu { PlacementTarget = target, Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom };
        foreach (var e in entries) menu.Items.Add(e);
        menu.IsOpen = true;
    }

    /// <summary>A screen picker and the layout presets for one item, and the exact-percent row for those who want it.</summary>
    private System.Windows.Controls.Control[] PlacementMenu(WorkspaceService service, Workspace w, int index, WorkspaceItem item)
    {
        var id = w.Id;
        var screens = new System.Windows.Controls.MenuItem { Header = "Screen" };
        var displays = service.Displays();
        var current = WorkspaceLayout.ChooseDisplay(item.Display, displays);
        foreach (var d in displays)
        {
            var display = d;
            screens.Items.Add(Entry(d.Title + (d.IsMain ? " (main)" : ""), () => { service.PlaceItem(id, index, new DisplayRef(display.Index, display.Title), null); Rebuild(); }, isChecked: current?.Index == d.Index));
        }
        if (displays.Count == 0) screens.IsEnabled = false;
        var now = WorkspacePresets.PresetOf(item.Frame);
        var places = new System.Windows.Controls.MenuItem { Header = "Place on the screen" };
        foreach (var preset in WorkspacePresets.All)
        {
            var p = preset;
            if (p == LayoutPreset.JustOpen) places.Items.Add(new System.Windows.Controls.Separator());
            places.Items.Add(Entry(WorkspacePresets.Title(p), () => { service.PlaceItem(id, index, null, p); Rebuild(); }, isChecked: now == p));
        }
        return new System.Windows.Controls.Control[]
        {
            screens, places,
            Entry("Exact place (percent)...", () =>
            {
                var dialog = new PercentWindow(item.Frame);
                if (System.Windows.Application.Current?.MainWindow is { IsVisible: true } owner) dialog.Owner = owner;
                if (dialog.ShowDialog() == true && dialog.Result != null) { service.PlaceItem(id, index, null, null, dialog.Result); Rebuild(); }
            }),
        };
    }

    // ---- the edits that start from a dialog

    private void AddOpen(WorkspaceService service, Workspace w)
    {
        var dialog = new WorkspaceEditWindow(service, w, redesign: false);
        if (System.Windows.Application.Current?.MainWindow is { IsVisible: true } owner) dialog.Owner = owner;
        if (dialog.ShowDialog() != true) return;
        var added = service.AddWindows(w.Id, dialog.AddedWindows);
        Tell($"Added {added} app{(added == 1 ? "" : "s")} to {w.Name}.", StatusTone.Good);
    }

    private void RedesignOpen(WorkspaceService service, Workspace w)
    {
        var dialog = new WorkspaceEditWindow(service, w, redesign: true);
        if (System.Windows.Application.Current?.MainWindow is { IsVisible: true } owner) dialog.Owner = owner;
        if (dialog.ShowDialog() != true) return;
        // Taking apps out acts at once; Undo puts the whole workspace back as it was before.
        var before = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Workspaces }, Host.Config);
        var outcome = service.Redesign(w.Id, dialog.Choices, dialog.ItemCountAtStart, dialog.NewName);
        if (outcome == null) { Tell($"{w.Name} changed while you were editing it, so nothing was saved. Open Redesign again.", StatusTone.Warning); return; }
        Tell($"Saved {w.Name}: kept {outcome.Kept}, moved {outcome.Updated} to where they are now, removed {outcome.Removed}, added {outcome.Added}.", StatusTone.Good);
        if (outcome.Removed > 0)
            UndoableEdit.Offer(Host, $"Removed {outcome.Removed} app{(outcome.Removed == 1 ? "" : "s")} from {w.Name}", before.Restore);
    }

    private void AddClosed(WorkspaceService service, Workspace w)
    {
        var dialog = new AddAppWindow(service.Displays());
        if (System.Windows.Application.Current?.MainWindow is { IsVisible: true } owner) dialog.Owner = owner;
        if (dialog.ShowDialog() != true || dialog.Exe == null) return;
        var item = service.AddExe(w.Id, dialog.Exe, dialog.Display, dialog.Preset);
        Tell($"Added {item?.DisplayName ?? "the app"} to {w.Name}: {WorkspacePresets.Title(dialog.Preset).ToLowerInvariant()}.", StatusTone.Good);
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

    /// <summary>Deletes the workspace at once and offers Undo. Only the saved layout goes: no app or window is closed, and the apps stay where they are.</summary>
    private void Delete(WorkspaceService service, Workspace w)
    {
        message = null;
        UndoableEdit.Do(Host, $"Deleted {w.Name}", cfg => ConfigEdits.DeleteWorkspace(w.Id, cfg) is { } undo ? undo.Restore : null);
    }
}
