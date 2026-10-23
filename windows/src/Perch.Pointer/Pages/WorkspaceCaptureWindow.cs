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
/// 'Capture open windows': lists the visible, ordinary, titled windows of regular apps (not Perch, the taskbar, tool or helper windows, or minimised
/// or hidden ones), each with a checkbox and the display it is on. The person ticks the ones to keep, names the workspace and saves. Nothing is moved,
/// closed or changed by looking.
/// </summary>
internal sealed class WorkspaceCaptureWindow : FluentWindow
{
    private readonly WorkspaceService service;
    private readonly StackPanel list = new();
    private readonly TextBox nameBox = new() { PlaceholderText = "Name this workspace" };
    private readonly TextBlock note = new() { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0), Visibility = Visibility.Collapsed };
    private readonly List<(CheckBox Box, CaptureCandidate Candidate)> rows = new();

    /// <summary>The windows that were ticked, in the order they are listed (front first), when the window was closed with Save.</summary>
    public IReadOnlyList<CaptureCandidate> Chosen { get; private set; } = Array.Empty<CaptureCandidate>();
    public string? ChosenName { get; private set; }

    public WorkspaceCaptureWindow(WorkspaceService service, string suggestedName)
    {
        this.service = service;
        Title = "Capture open windows";
        Width = 640; Height = 640; MinHeight = 420;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        WindowBackdropType = WindowBackdropType.Mica;
        ExtendsContentIntoTitleBar = true;
        ShowInTaskbar = false;
        nameBox.Text = suggestedName;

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
        head.Children.Add(Ui.Text("Which windows should the workspace keep?", 20, FontWeights.SemiBold).WithMargin(0, 0, 0, 4));
        head.Children.Add(Ui.Caption("Perch saves the program and where its window is, as a share of its display, so the workspace still fits if your screens change. Nothing is closed or moved."));
        Grid.SetRow(head, 0);
        body.Children.Add(head);

        var nameRow = new StackPanel { Margin = new Thickness(0, 14, 0, 10) };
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
        var save = Ui.ButtonFor("Save workspace", Commit, null, accent: true);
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
        list.Children.Clear();
        rows.Clear();
        List<CaptureCandidate> found;
        try { found = service.CaptureCandidates(); }
        catch (Exception e) { Say("Perch could not list the open windows: " + e.Message); return; }
        if (found.Count == 0)
        {
            list.Children.Add(Ui.Text("No ordinary windows are open. Open the apps you want, then press Look again.", 13, null, secondary: true).WithMargin(8));
            return;
        }
        foreach (var c in found)
        {
            var title = new TextBlock { Text = c.AppName, FontSize = 14, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis };
            var detail = c.Title.Length > 0 && !string.Equals(c.Title, c.AppName, StringComparison.OrdinalIgnoreCase) ? c.Title + "  |  " + c.Where : c.Where;
            if (!c.Launchable) detail += "  |  a Store app: it can be moved but not opened by Perch";
            var sub = Ui.Caption(detail);
            sub.TextTrimming = TextTrimming.CharacterEllipsis;
            var text = new StackPanel();
            text.Children.Add(title); text.Children.Add(sub);
            var box = new CheckBox { Content = text, IsChecked = true, Margin = new Thickness(8, 4, 8, 4), HorizontalAlignment = HorizontalAlignment.Stretch };
            System.Windows.Automation.AutomationProperties.SetName(box, $"{c.AppName}, {c.Where}");
            list.Children.Add(box);
            rows.Add((box, c));
        }
    }

    private void Say(string text) { note.Text = text; note.Visibility = Visibility.Visible; }

    private void Commit()
    {
        var chosen = rows.Where(r => r.Box.IsChecked == true).Select(r => r.Candidate).ToList();
        if (chosen.Count == 0) { Say("Tick at least one window to keep."); return; }
        Chosen = chosen;
        ChosenName = nameBox.Text;
        DialogResult = true;
    }
}
