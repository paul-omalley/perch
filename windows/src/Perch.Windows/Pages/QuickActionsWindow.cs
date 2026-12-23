using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Perch.Core.Design;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using CheckBox = System.Windows.Controls.CheckBox;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

/// <summary>
/// Choose which quick actions Home shows and in what order (the Mac's Edit sheet): a list of everything that can go there, ticked ones first with a handle
/// to drag them into order, "Reset to the usual set" (which can be undone) and Done. Everything saves as it changes; Done just closes it. 440 by 560.
/// </summary>
internal sealed class QuickActionsWindow : FluentWindow
{
    private readonly IPerchHost host;
    private readonly StackPanel content = new() { Margin = new Thickness(0, 0, 0, 12) };
    private readonly Button reset;

    public QuickActionsWindow(IPerchHost host)
    {
        this.host = host;
        Title = "Quick actions";
        Width = 440; Height = 560; MinWidth = 400; MinHeight = 420;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        WindowBackdropType = WindowBackdropType.Mica;
        ExtendsContentIntoTitleBar = true;
        ShowInTaskbar = false;

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var bar = new TitleBar { Title = Title, ShowMinimize = false, ShowMaximize = false };
        Grid.SetRow(bar, 0);
        root.Children.Add(bar);

        var body = new Grid();
        body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Grid.SetRow(body, 1);
        root.Children.Add(body);

        var head = new StackPanel { Margin = new Thickness(20, 8, 20, 10) };
        head.Children.Add(PerchText.Line(PerchTypeScale.Title3, "Quick actions", FontWeights.SemiBold, heading: true));
        head.Children.Add(Ui.Text("Tick what you want on Home. Drag the handle on a ticked one to put them in order.", PerchTypeScale.Callout.Size, null, secondary: true).WithMargin(0, 2, 0, 0));
        Grid.SetRow(head, 0); body.Children.Add(head);

        var scroller = new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroller, 1); body.Children.Add(scroller);

        reset = Ui.ButtonFor("Reset to the usual set", ResetNow);
        var done = Ui.ButtonFor("Done", Close, accent: true);
        done.IsDefault = true; done.Margin = new Thickness(0);
        var foot = new Grid { Margin = new Thickness(20, 12, 20, 14) };
        foot.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        foot.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(reset, 0); Grid.SetColumn(done, 1);
        reset.HorizontalAlignment = HorizontalAlignment.Left;
        foot.Children.Add(reset); foot.Children.Add(done);
        var rule = new Border { Height = 1, VerticalAlignment = VerticalAlignment.Top };
        rule.SetResourceReference(Border.BackgroundProperty, PerchTheme.Hairline);
        var footHost = new Grid();
        footHost.Children.Add(foot); footHost.Children.Add(rule);
        Grid.SetRow(footHost, 2); body.Children.Add(footHost);

        // The sheet covers the window's own toasts, so Undo has to be reachable here too.
        var overlay = new Grid { IsHitTestVisible = true };
        Grid.SetRow(overlay, 1);
        overlay.Children.Add(new ToastHost());
        root.Children.Add(overlay);

        Content = root;
        PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) { Close(); e.Handled = true; } };
        Rebuild();
    }

    private IReadOnlyList<Workspace> Workspaces => WorkspaceStore.Read(host.Config);
    private HomeSettings Home => PointerConfig.Home(host.Config);

    private void Edit(Action<HomeSettings> change)
    {
        var copy = UndoableEdit.Copy(host.Config);
        PointerConfig.UpdateHome(copy, change);
        host.UpdateConfig(copy);
    }

    private void ResetNow()
    {
        UndoableEdit.Do(host, "Quick actions put back to the usual set", cfg => ConfigEdits.ResetQuickActions(cfg) is { } undo ? undo.Restore : null,
                        SymbolRegular.ArrowCounterclockwise24, afterUndo: () => Dispatcher.BeginInvoke(new Action(Rebuild)));
        Rebuild();
    }

    private void Rebuild()
    {
        var workspaces = Workspaces;
        var scenes = SceneStore.Read(host.Config);
        var deskKvmPresets = PointerConfig.DeskKvm(host.Config).Presets;
        var home = Home;
        var chosen = HomeCatalog.Tiles(home, workspaces, scenes, deskKvmPresets);
        var chosenIds = chosen.Select(a => a.Id).ToHashSet();
        var available = HomeCatalog.Candidates(workspaces, scenes, deskKvmPresets).Where(a => !chosenIds.Contains(a.Id)).ToList();
        reset.IsEnabled = !home.QuickActions.SequenceEqual(HomeSettings.DefaultQuickActions);

        content.Children.Clear();
        content.Children.Add(SectionHeader("On Home"));
        if (chosen.Count == 0)
        {
            content.Children.Add(Ui.Text("Nothing yet. Tick an action below.", PerchTypeScale.Callout.Size, null, secondary: true).WithMargin(20, 6, 20, 6));
        }
        else
        {
            // Drag the handle to put them in order. The settings move once, when the row is let go.
            var shown = chosen.Select(a => a.Id).ToList();
            var column = new ReorderableColumn<HomeAction>(chosen, a => Row(a, on: true), a => a.Title, (from, to) => Edit(h => h.Move(shown, from, to)));
            content.Children.Add(Ui.Card(column, 0).WithMargin(16, 0, 16, 0));
        }
        content.Children.Add(SectionHeader("More actions").WithMargin(0, 10, 0, 0));
        var more = new StackPanel();
        for (var i = 0; i < available.Count; i++)
        {
            var row = Row(available[i], on: false);
            if (i < available.Count - 1)
            {
                var edge = new Border { Child = row, BorderThickness = new Thickness(0, 0, 0, 1) };
                edge.SetResourceReference(Border.BorderBrushProperty, PerchTheme.Hairline);
                more.Children.Add(edge);
            }
            else more.Children.Add(row);
        }
        content.Children.Add(Ui.Card(more, 0).WithMargin(16, 0, 16, 0));
    }

    private static FrameworkElement SectionHeader(string text)
    {
        var t = Ui.Text(text, PerchTypeScale.Caption.Size, FontWeights.SemiBold, secondary: true, wrap: false);
        t.Margin = new Thickness(20, 4, 20, 6);
        AutomationProperties.SetHeadingLevel(t, System.Windows.Automation.AutomationHeadingLevel.Level2);
        return t;
    }

    private FrameworkElement Row(HomeAction action, bool on)
    {
        var box = new CheckBox { IsChecked = on, VerticalAlignment = VerticalAlignment.Center, MinWidth = 0, Margin = new Thickness(6, 0, 6, 0) };
        AutomationProperties.SetName(box, $"{action.Title}, {(on ? "on Home" : "not on Home")}");
        box.Click += (_, _) =>
        {
            var want = box.IsChecked == true;
            Dispatcher.BeginInvoke(new Action(() => { Edit(h => h.Set(action.Id, want)); Rebuild(); }));
        };
        var icon = new SymbolIcon(HomeUi.Symbol(action.Symbol)) { FontSize = 18, Width = 22, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0) };
        icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, on ? PerchTheme.Accent : PerchTheme.Secondary);
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        var name = new TextBlock { Text = action.Title, FontSize = PerchTypeScale.Callout.Size, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis };
        name.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Primary);
        var summary = new TextBlock { Text = action.Summary, FontSize = PerchTypeScale.Caption.Size, TextTrimming = TextTrimming.CharacterEllipsis };
        summary.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Secondary);
        text.Children.Add(name); text.Children.Add(summary);
        var row = new Grid { Margin = new Thickness(on ? 0 : 10, 6, 10, 6) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(box, 0); Grid.SetColumn(icon, 1); Grid.SetColumn(text, 2);
        row.Children.Add(box); row.Children.Add(icon); row.Children.Add(text);
        if (action.Kind == HomeActionKind.Act)
        {
            var runs = Ui.Text("Runs", PerchTypeScale.Caption.Size, null, secondary: true, wrap: false);
            runs.VerticalAlignment = VerticalAlignment.Center;
            runs.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Tertiary);
            Grid.SetColumn(runs, 3); row.Children.Add(runs);
        }
        return row;
    }
}
