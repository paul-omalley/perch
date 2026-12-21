using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using Perch.Core.Design;
using Perch.Core.Search;
using Perch.Platform;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using Button = System.Windows.Controls.Button;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = System.Windows.Controls.TextBox;
using TextRange = Perch.Core.Search.TextRange;

namespace Perch.Windows.Shell;

/// <summary>
/// Ctrl+K: a panel over the window to find any page, setting, command, workspace or device (docs/design-system.md, Search). Type to narrow it; Up and
/// Down move through the results, Enter goes, Esc closes. The matching and ranking are <see cref="SearchEngine"/>, which the Mac shares; this is the look and
/// the keys. 600 wide (never wider than the window less 32), 72 from the top, over a 24 percent scrim that closes it when clicked. Empty: the recent
/// choices, then the pages. No match: "Nothing found for ..." and a hint. The selected row is the accent at 14 percent; the pointer takes the selection only
/// when it really moves, so a list scrolling under a resting pointer does not.
/// </summary>
internal sealed class SearchPalette : Grid
{
    private readonly IReadOnlyList<SearchEntry> entries;
    private readonly SearchRecents recents;
    private readonly Action<SearchEntry> choose;
    private readonly Action close;
    private readonly string initial;

    private readonly TextBox field = new();
    private readonly StackPanel list = new();
    private readonly ScrollViewer scroller = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, MaxHeight = 352 };
    private readonly StackPanel emptyState = new() { Visibility = Visibility.Collapsed };
    private readonly Border panel = new();
    private readonly Border scrim = new();
    private readonly Button clear = new();
    private readonly List<(SearchResult Result, Border Row)> rows = new();
    private int selected;
    private IReadOnlyList<SearchResult> results = Array.Empty<SearchResult>();
    private Point lastMouse;

    public SearchPalette(IReadOnlyList<SearchEntry> entries, string initial, SearchRecents recents, Action<SearchEntry> choose, Action close)
    {
        this.entries = entries; this.initial = initial; this.recents = recents; this.choose = choose; this.close = close;
        AutomationProperties.SetName(this, "Search");
        Focusable = false;

        scrim.SetResourceReference(Border.BackgroundProperty, PerchTheme.Scrim);
        scrim.MouseDown += (_, e) => { close(); e.Handled = true; };
        Children.Add(scrim);

        panel.CornerRadius = new CornerRadius(16);
        panel.BorderThickness = new Thickness(1);
        panel.VerticalAlignment = VerticalAlignment.Top;
        panel.HorizontalAlignment = HorizontalAlignment.Center;
        panel.SetResourceReference(Border.BackgroundProperty, PerchTheme.SolidSurface);
        panel.SetResourceReference(Border.BorderBrushProperty, PerchTheme.Hairline);
        panel.Effect = new DropShadowEffect { BlurRadius = 32, ShadowDepth = 10, Direction = 270, Opacity = 0.3, Color = Colors.Black };
        panel.RenderTransform = new TranslateTransform();
        panel.Child = BuildPanel();
        Children.Add(panel);

        SizeChanged += (_, e) =>
        {
            panel.Width = Math.Max(320, Math.Min(600, e.NewSize.Width - 32));
            panel.Margin = new Thickness(0, Math.Min(72, Math.Max(16, e.NewSize.Height * 0.1)), 0, 0);
        };
        Refresh();
    }

    private FrameworkElement BuildPanel()
    {
        var stack = new StackPanel();

        var top = new Grid { Margin = new Thickness(16, 12, 12, 12) };
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var glass = new SymbolIcon(SymbolRegular.Search24) { FontSize = 18, Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
        glass.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Secondary);
        field.FontSize = 17; field.BorderThickness = new Thickness(0); field.Background = Brushes.Transparent; field.VerticalAlignment = VerticalAlignment.Center;
        field.Padding = new Thickness(0, 2, 0, 2);
        field.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Primary);
        field.FocusVisualStyle = null;
        AutomationProperties.SetName(field, "Search");
        AutomationProperties.SetHelpText(field, "Type to find a page, setting, command or device. Up and Down choose, Enter opens, Escape closes.");
        field.Text = initial;
        field.TextChanged += (_, _) => { selected = 0; Refresh(); };
        field.PreviewKeyDown += OnFieldKey;
        clear.Content = new SymbolIcon(SymbolRegular.DismissCircle24) { FontSize = 16 };
        clear.Background = Brushes.Transparent; clear.BorderThickness = new Thickness(0); clear.Padding = new Thickness(6); clear.Cursor = Cursors.Hand; clear.Visibility = Visibility.Collapsed;
        clear.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Tertiary);
        AutomationProperties.SetName(clear, "Clear the search");
        clear.Click += (_, _) => { field.Text = ""; field.Focus(); };
        Grid.SetColumn(glass, 0); Grid.SetColumn(field, 1); Grid.SetColumn(clear, 2);
        top.Children.Add(glass); top.Children.Add(field); top.Children.Add(clear);
        stack.Children.Add(top);
        stack.Children.Add(Rule());

        list.Margin = new Thickness(8);
        scroller.Content = list;
        stack.Children.Add(scroller);

        var title = new TextBlock { FontSize = PerchTypeScale.Headline.Size, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 28, 0, 4) };
        title.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Primary);
        var hint = Ui.Text("Try a different word, such as zoom, dpi, camera or sleep.", PerchTypeScale.Callout.Size, null, secondary: true);
        hint.HorizontalAlignment = HorizontalAlignment.Center; hint.Margin = new Thickness(0, 0, 0, 30);
        emptyState.Children.Add(title); emptyState.Children.Add(hint);
        emptyState.Tag = title;
        stack.Children.Add(emptyState);

        stack.Children.Add(Rule());
        stack.Children.Add(Footer());
        return stack;
    }

    private static Border Rule()
    {
        var r = new Border { Height = 1 };
        r.SetResourceReference(Border.BackgroundProperty, PerchTheme.Hairline);
        return r;
    }

    private FrameworkElement Footer()
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(16, 8, 16, 8) };
        row.Children.Add(Hint("↑↓", "to move"));
        row.Children.Add(Hint("Enter", "to open"));
        row.Children.Add(Hint("Esc", "to close"));
        AutomationProperties.SetName(row, "Up and Down to move, Enter to open, Escape to close");
        return row;
    }

    private static FrameworkElement Hint(string key, string words)
    {
        var cap = new Border { CornerRadius = new CornerRadius(4), Padding = new Thickness(5, 1, 5, 1), Margin = new Thickness(0, 0, 5, 0), Child = new TextBlock { Text = key, FontSize = PerchTypeScale.Caption.Size, FontWeight = FontWeights.SemiBold } };
        cap.SetResourceReference(Border.BackgroundProperty, PerchTheme.Chip);
        ((TextBlock)cap.Child).SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Secondary);
        var label = Ui.Text(words, PerchTypeScale.Caption.Size, null, secondary: true, wrap: false);
        var pair = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 14, 0) };
        pair.Children.Add(cap); pair.Children.Add(label);
        return pair;
    }

    // ---------------------------------------------------------------- showing and hiding

    public void Open()
    {
        var move = (TranslateTransform)panel.RenderTransform;
        panel.Opacity = 0; scrim.Opacity = 0;
        if (!PerchMotion.Reduced) { move.Y = -8; PerchMotion.To(move, TranslateTransform.YProperty, 0, PerchMotion.State); }
        PerchMotion.Fade(panel, 1, PerchMotion.State);
        PerchMotion.Fade(scrim, 1, PerchMotion.State);
        Dispatcher.BeginInvoke(new Action(FocusField), System.Windows.Threading.DispatcherPriority.Input);
    }

    public void Close(Action removed)
    {
        IsHitTestVisible = false;
        PerchMotion.Fade(panel, 0, PerchMotion.Quick);
        PerchMotion.Fade(scrim, 0, PerchMotion.Quick, removed);
    }

    public void FocusField()
    {
        field.Focus();
        Keyboard.Focus(field);
        field.CaretIndex = field.Text.Length;
    }

    // ---------------------------------------------------------------- the results

    private bool Searching => SearchText.Words(this.field.Text).Count > 0;

    private void Refresh()
    {
        var existing = recents.Existing(entries);
        results = SearchEngine.Search(field.Text, entries, existing, 40);
        clear.Visibility = field.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        list.Children.Clear();
        rows.Clear();
        if (results.Count == 0)
        {
            ((TextBlock)emptyState.Tag!).Text = $"Nothing found for “{field.Text}”";
            emptyState.Visibility = Visibility.Visible; scroller.Visibility = Visibility.Collapsed;
            return;
        }
        emptyState.Visibility = Visibility.Collapsed; scroller.Visibility = Visibility.Visible;
        selected = Math.Clamp(selected, 0, results.Count - 1);
        if (Searching)
        {
            foreach (var r in results) AddRow(r);
        }
        else
        {
            var recent = existing.ToHashSet();
            var recentOnes = results.Where(r => recent.Contains(r.Entry.Id)).ToList();
            var rest = results.Where(r => !recent.Contains(r.Entry.Id)).ToList();
            // The rows are drawn in this order, which the arrow keys follow.
            var ordered = new List<SearchResult>();
            if (recentOnes.Count > 0) { AddHeader("Recent"); foreach (var r in recentOnes) { AddRow(r); ordered.Add(r); } }
            if (rest.Count > 0) { AddHeader("Pages"); foreach (var r in rest) { AddRow(r); ordered.Add(r); } }
            results = ordered;
        }
        UpdateSelection(scroll: false);
    }

    private void AddHeader(string title)
    {
        var t = Ui.Text(title, PerchTypeScale.Caption.Size, FontWeights.SemiBold, secondary: true, wrap: false);
        t.Margin = new Thickness(10, 8, 0, 2);
        AutomationProperties.SetHeadingLevel(t, System.Windows.Automation.AutomationHeadingLevel.Level2);
        list.Children.Add(t);
    }

    private void AddRow(SearchResult result)
    {
        var index = rows.Count;
        var entry = result.Entry;
        var symbolName = Enum.TryParse<SymbolRegular>(PerchSymbols.Fluent(entry.Symbol), out var parsed) ? parsed : SymbolRegular.Circle24;

        var tileIcon = new SymbolIcon(symbolName) { FontSize = 15, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var tile = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(7), Child = tileIcon, Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
        tile.Tag = tileIcon;

        var title = new TextBlock { FontSize = PerchTypeScale.Body.Size, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 0, 8, 0) };
        title.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Primary);
        AddHighlighted(title, entry.Title, result.TitleHighlights);

        var crumb = entry.BreadcrumbText;
        var place = crumb.Length == 0 ? entry.Detail ?? "" : "in " + crumb;
        var placeText = new TextBlock { Text = place, FontSize = PerchTypeScale.Callout.Size, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        placeText.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Secondary);

        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(tile, 0); Grid.SetColumn(title, 1); Grid.SetColumn(placeText, 2);
        row.Children.Add(tile); row.Children.Add(title); row.Children.Add(placeText);
        if (entry.Kind == SearchEntryKind.Command)
        {
            var runs = new Border { CornerRadius = new CornerRadius(10), Padding = new Thickness(7, 2, 7, 2), Margin = new Thickness(8, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
            runs.SetResourceReference(Border.BackgroundProperty, PerchTheme.Chip);
            var rt = new TextBlock { Text = "Runs", FontSize = PerchTypeScale.Caption.Size };
            rt.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Secondary);
            runs.Child = rt;
            Grid.SetColumn(runs, 3); row.Children.Add(runs);
        }
        var enter = new SymbolIcon(SymbolRegular.ArrowEnterLeft24) { FontSize = 14, Margin = new Thickness(8, 0, 2, 0), Visibility = Visibility.Hidden, VerticalAlignment = VerticalAlignment.Center };
        enter.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Secondary);
        Grid.SetColumn(enter, 4); row.Children.Add(enter);

        var border = new Border { CornerRadius = new CornerRadius(10), Padding = new Thickness(8, 6, 8, 6), Child = row, Cursor = Cursors.Hand, Background = Brushes.Transparent, Margin = new Thickness(0, 1, 0, 1) };
        border.Tag = (tile, tileIcon, enter);
        AutomationProperties.SetName(border, $"{entry.Title}{(place.Length > 0 ? ", " + place : "")}{(entry.Kind == SearchEntryKind.Command ? ", runs a command" : "")}");
        border.MouseMove += (_, e) =>
        {
            // Only a real movement of the pointer takes the selection.
            var p = e.GetPosition(this);
            if ((p - lastMouse).Length < 1) return;
            lastMouse = p;
            if (selected != index) { selected = index; UpdateSelection(scroll: false); }
        };
        border.MouseLeftButtonUp += (_, e) => { selected = index; Activate(); e.Handled = true; };
        rows.Add((result, border));
        list.Children.Add(border);
    }

    /// <summary>Sets the matched letters of a title in bold.</summary>
    private static void AddHighlighted(TextBlock block, string text, IReadOnlyList<TextRange> ranges)
    {
        var at = 0;
        foreach (var r in ranges.OrderBy(r => r.Start))
        {
            if (r.Start < at || r.End > text.Length || r.Start >= r.End) continue;
            if (r.Start > at) block.Inlines.Add(new Run(text[at..r.Start]));
            block.Inlines.Add(new Run(text[r.Start..r.End]) { FontWeight = FontWeights.Bold });
            at = r.End;
        }
        if (at < text.Length) block.Inlines.Add(new Run(text[at..]));
    }

    private void UpdateSelection(bool scroll)
    {
        for (var i = 0; i < rows.Count; i++)
        {
            var (_, row) = rows[i];
            var on = i == selected;
            var (tile, icon, enter) = ((Border, SymbolIcon, SymbolIcon))row.Tag!;
            if (on) row.SetResourceReference(Border.BackgroundProperty, PerchTheme.AccentHighlight); else row.Background = Brushes.Transparent;
            tile.SetResourceReference(Border.BackgroundProperty, on ? PerchTheme.AccentHighlight : PerchTheme.AccentSoft);
            icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, on ? PerchTheme.Accent : PerchTheme.Secondary);
            enter.Visibility = on ? Visibility.Visible : Visibility.Hidden;
            AutomationProperties.SetItemStatus(row, on ? "Selected" : "");
        }
        if (scroll && selected >= 0 && selected < rows.Count) rows[selected].Row.BringIntoView();
    }

    // ---------------------------------------------------------------- keys

    private void OnFieldKey(object sender, KeyEventArgs e)
    {
        switch (e.Key)
        {
            case Key.Down: Move(1); e.Handled = true; break;
            case Key.Up: Move(-1); e.Handled = true; break;
            case Key.Enter: Activate(); e.Handled = true; break;
            case Key.Escape: close(); e.Handled = true; break;
            case Key.Tab: Move(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift) ? -1 : 1); e.Handled = true; break;
        }
    }

    private void Move(int delta)
    {
        if (rows.Count == 0) return;
        selected = (selected + delta + rows.Count) % rows.Count;
        UpdateSelection(scroll: true);
    }

    private void Activate()
    {
        if (selected < 0 || selected >= rows.Count) return;
        choose(rows[selected].Result.Entry);
    }
}
