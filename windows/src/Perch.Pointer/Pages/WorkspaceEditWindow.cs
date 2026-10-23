using System.Windows;
using System.Windows.Controls;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.WindowTools;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Pointer.Pages;

/// <summary>
/// Edits a workspace that exists from the windows that are open now. Two uses:
/// Add apps (<see cref="Redesign"/> false): lists only the open windows that are not already in the workspace, none ticked; the ticked ones are added.
/// Redesign (true): every open window, plus the workspace's apps that are not open ("Not open", ticked); items already in the workspace are ticked and marked, a tick keeps the item
/// and takes the window's place now, unticking removes it, and the name can be changed. Cancel changes nothing. Looking moves or closes nothing.
/// </summary>
internal sealed class WorkspaceEditWindow : FluentWindow
{
    private readonly WorkspaceService service;
    private readonly Workspace workspace;
    private readonly StackPanel list = new();
    private readonly TextBox nameBox = new() { PlaceholderText = "Name this workspace" };
    private readonly TextBlock note = new() { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0), Visibility = Visibility.Collapsed };
    private readonly List<(CheckBox Box, RedesignRow Row)> boxes = new();
    private readonly int itemCountAtStart;

    public bool Redesign { get; }
    /// <summary>The choices made, one per row, when the window was closed with Save.</summary>
    public IReadOnlyList<(RedesignRow Row, bool Ticked)> Choices { get; private set; } = Array.Empty<(RedesignRow, bool)>();
    public int ItemCountAtStart => itemCountAtStart;
    public string? NewName { get; private set; }

    /// <summary>The windows ticked to add (new rows only).</summary>
    public IReadOnlyList<CaptureCandidate> AddedWindows => Choices.Where(c => c.Ticked && c.Row.ItemIndex == null && c.Row.Candidate != null).Select(c => c.Row.Candidate!).ToList();

    public WorkspaceEditWindow(WorkspaceService service, Workspace workspace, bool redesign)
    {
        this.service = service; this.workspace = workspace; Redesign = redesign;
        itemCountAtStart = workspace.Items.Count;
        Title = redesign ? "Redesign " + workspace.Name : "Add apps to " + workspace.Name;
        Width = 660; Height = 660; MinHeight = 420;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        WindowBackdropType = WindowBackdropType.Mica;
        ExtendsContentIntoTitleBar = true;
        ShowInTaskbar = false;
        nameBox.Text = workspace.Name;

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var bar = new TitleBar { Title = Title, ShowMinimize = false, ShowMaximize = false };
        Grid.SetRow(bar, 0);
        root.Children.Add(bar);

        var body = new Grid { Margin = new Thickness(24, 8, 24, 20) };
        body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var head = new StackPanel();
        head.Children.Add(Ui.Text(redesign ? "Which apps should the workspace keep?" : "Which open windows should be added?", 20, FontWeights.SemiBold).WithMargin(0, 0, 0, 4));
        head.Children.Add(Ui.Caption(redesign
            ? "Ticked apps stay in the workspace; the ones that are open take their window's screen and place as it is now. Untick an app to take it out. Apps that are not open are listed too and stay as they are unless you untick them. Nothing is closed or moved."
            : "Only windows that are not already in this workspace are listed. The ones you tick are added at the end, with the screen and place they have now. The apps already in the workspace are not changed."));
        Grid.SetRow(head, 0);
        body.Children.Add(head);

        var nameRow = new StackPanel { Margin = new Thickness(0, 14, 0, 10), Visibility = redesign ? Visibility.Visible : Visibility.Collapsed };
        nameRow.Children.Add(Ui.Text("Name", 13, FontWeights.SemiBold).WithMargin(0, 0, 0, 4));
        nameRow.Children.Add(nameBox);
        Grid.SetRow(nameRow, 1);
        body.Children.Add(nameRow);

        var scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = list };
        var card = Ui.Card(scroll, 8);
        Grid.SetRow(card, 2);
        body.Children.Add(card);

        var foot = new StackPanel();
        foot.Children.Add(note);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 14, 0, 0) };
        buttons.Children.Add(Ui.ButtonFor("Look again", Fill, SymbolRegular.ArrowClockwise24));
        var cancel = Ui.ButtonFor("Cancel", () => { DialogResult = false; });
        cancel.IsCancel = true;
        buttons.Children.Add(cancel);
        var save = Ui.ButtonFor(redesign ? "Save changes" : "Add to workspace", Commit, null, accent: true);
        save.IsDefault = true;
        buttons.Children.Add(save);
        foot.Children.Add(buttons);
        Grid.SetRow(foot, 3);
        body.Children.Add(foot);

        Grid.SetRow(body, 1);
        root.Children.Add(body);
        Content = root;
        Fill();
    }

    private void Fill()
    {
        // A second look keeps what was ticked for the same windows and apps, so looking again after opening something does not undo the choices made.
        var before = boxes.ToDictionary(b => Key(b.Row), b => b.Box.IsChecked == true, StringComparer.Ordinal);
        list.Children.Clear();
        boxes.Clear();
        List<CaptureCandidate> open;
        try { open = service.CaptureCandidates(); }
        catch (Exception e) { Say("Perch could not list the open windows: " + e.Message); return; }

        var rows = Redesign
            ? WorkspaceMerge.RedesignRows(workspace, open)
            : WorkspaceMerge.NotInWorkspace(workspace, open).Select(c => new RedesignRow(RedesignKind.New, null, null, c)).ToList();
        if (rows.Count == 0)
        {
            list.Children.Add(Ui.Text(Redesign ? "There is nothing to list. Open the apps you want, then press Look again." : "Every open window is already in this workspace. Open another app, then press Look again.", 13, null, secondary: true).WithMargin(8));
            return;
        }
        foreach (var row in rows)
        {
            var name = row.Item?.DisplayName ?? row.Candidate!.AppName;
            var title = new TextBlock { Text = name, FontSize = 14, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis };
            string detail;
            switch (row.Kind)
            {
                case RedesignKind.NotOpen:
                    detail = "Not open  |  " + WorkspaceLayout.ItemLine(row.Item!).Replace(row.Item!.DisplayName + ": ", "") + "  |  kept as it is";
                    break;
                case RedesignKind.InWorkspace:
                {
                    var c = row.Candidate!;
                    detail = "In this workspace  |  " + (c.Title.Length > 0 ? c.Title + "  |  " : "") + "now " + c.Where;
                    break;
                }
                default:
                {
                    var c = row.Candidate!;
                    detail = (c.Title.Length > 0 && !string.Equals(c.Title, c.AppName, StringComparison.OrdinalIgnoreCase) ? c.Title + "  |  " : "") + c.Where
                        + (c.Launchable ? "" : "  |  a Store app: it can be moved but not opened by Perch");
                    break;
                }
            }
            var sub = Ui.Caption(detail);
            sub.TextTrimming = TextTrimming.CharacterEllipsis;
            var text = new StackPanel();
            text.Children.Add(title); text.Children.Add(sub);
            var ticked = before.TryGetValue(Key(row), out var was) ? was : row.TickedAtStart;
            var box = new CheckBox { Content = text, IsChecked = ticked, Margin = new Thickness(8, 4, 8, 4), HorizontalAlignment = HorizontalAlignment.Stretch };
            System.Windows.Automation.AutomationProperties.SetName(box, $"{name}, {detail}");
            list.Children.Add(box);
            boxes.Add((box, row));
        }
    }

    private static string Key(RedesignRow r) => r.ItemIndex is { } i ? "item:" + i : "window:" + r.Candidate!.Window.Facts.Handle;

    private void Say(string text) { note.Text = text; note.Visibility = Visibility.Visible; }

    private void Commit()
    {
        var choices = boxes.Select(b => (b.Row, b.Box.IsChecked == true)).ToList();
        if (Redesign)
        {
            var removing = WorkspaceMerge.RemovalsOf(choices);
            if (removing > 0)
            {
                var answer = System.Windows.MessageBox.Show(this, $"Take {removing} app{(removing == 1 ? "" : "s")} out of \"{workspace.Name}\"? This only removes {(removing == 1 ? "it" : "them")} from the saved layout. No app or window is closed.",
                    "Remove from workspace", System.Windows.MessageBoxButton.YesNo, System.Windows.MessageBoxImage.Question);
                if (answer != System.Windows.MessageBoxResult.Yes) return;
            }
            NewName = nameBox.Text;
        }
        else if (!choices.Any(c => c.Item2)) { Say("Tick at least one window to add."); return; }
        Choices = choices;
        DialogResult = true;
    }
}
