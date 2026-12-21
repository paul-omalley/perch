using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using Perch.Core.Design.Material;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using Control = System.Windows.Controls.Control;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Tray;

internal enum TrayPanelRowKind { Info, Toggle, Choice, Action, Page }

internal sealed class TrayPanelRow
{
    public required string Id { get; init; }
    public required string Title { get; init; }
    public TrayPanelRowKind Kind { get; init; }
    public SymbolRegular? Icon { get; init; }
    public string? Detail { get; init; }
    public string? ShortcutHint { get; init; }
    public bool Checked { get; init; }
    public bool Enabled { get; init; } = true;
    public bool Warning { get; init; }
    public bool ClosesPanel { get; init; } = true;
    public bool StartsAfterClosing { get; init; }
    public Action? OnActivate { get; init; }
    public Func<IReadOnlyList<TrayPanelSection>>? Subpage { get; init; }

    public bool IsInteractive => Kind != TrayPanelRowKind.Info && Enabled;
}

internal sealed record TrayPanelSection(string Id, string? Title, IReadOnlyList<TrayPanelRow> Rows);

/// <summary>
/// Borderless transparent topmost Material 3 Expressive popup window anchored near the notification area icon.
/// Renders sections of rows with drill-in subpages, roving keyboard focus, and a pinned Settings/Quit footer.
/// </summary>
internal sealed class TrayPopupWindow : Window
{
    private readonly Border card;
    private readonly StackPanel headerHost = new();
    private readonly ScrollViewer scroller;
    private readonly StackPanel bodyHost = new();
    private readonly StackPanel footerHost = new();

    private readonly List<(string Id, TrayPanelRow Row, PressSurface Surface)> interactiveRows = new();
    private readonly Dictionary<string, PressSurface> rowSurfaces = new();
    private string? focusedId;
    private string? currentPageTitle;

    public event Action? BackRequested;
    public event Action? CloseRequested;
    public event Action<TrayPanelRow>? RowActivated;

    public TrayPopupWindow()
    {
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        Topmost = true;
        ResizeMode = ResizeMode.NoResize;
        SizeToContent = SizeToContent.Height;
        Width = MenuPanelMetrics.Width + 2 * MenuPanelMetrics.ShadowMargin;
        SnapsToDevicePixels = true;
        UseLayoutRounding = true;

        var layout = new Grid();
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        Grid.SetRow(headerHost, 0);
        layout.Children.Add(headerHost);

        scroller = new ScrollViewer
        {
            Content = bodyHost,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Padding = new Thickness(MenuPanelMetrics.Padding, 0, MenuPanelMetrics.Padding, 4),
        };
        Grid.SetRow(scroller, 1);
        layout.Children.Add(scroller);

        var footerWrap = new StackPanel();
        var divider = new Border { Height = 1, Margin = new Thickness(12, 4, 12, 4) };
        divider.SetResourceReference(Border.BackgroundProperty, PerchTheme.MatOutlineVariant);
        footerWrap.Children.Add(divider);
        footerWrap.Children.Add(footerHost);
        footerHost.Margin = new Thickness(MenuPanelMetrics.Padding, 0, MenuPanelMetrics.Padding, MenuPanelMetrics.Padding);
        Grid.SetRow(footerWrap, 2);
        layout.Children.Add(footerWrap);

        card = new Border
        {
            CornerRadius = new CornerRadius(MenuPanelMetrics.Corner),
            BorderThickness = new Thickness(1),
            Margin = new Thickness(MenuPanelMetrics.ShadowMargin),
            Child = layout,
            Effect = new DropShadowEffect
            {
                BlurRadius = 18,
                ShadowDepth = 4,
                Direction = 270,
                Opacity = 0.28,
                Color = Colors.Black,
            },
        };
        card.SetResourceReference(Border.BackgroundProperty, PerchTheme.MatSurfaceContainer);
        card.SetResourceReference(Border.BorderBrushProperty, PerchTheme.MatOutlineVariant);
        card.SetResourceReference(System.Windows.Documents.TextElement.FontFamilyProperty, PerchTheme.FontFamilyKey);

        Content = card;
        PreviewKeyDown += OnPreviewKey;
    }

    public void SetMaxBodyHeight(double maxWindowHeight)
    {
        MaxHeight = Math.Max(220, maxWindowHeight);
        scroller.MaxHeight = Math.Max(120, maxWindowHeight - 170);
    }

    public void Render(string? pageTitle, bool paused, IReadOnlyList<TrayPanelSection> sections, IReadOnlyList<TrayPanelRow> footerRows)
    {
        var previousFocus = focusedId;
        var previousIds = interactiveRows.Select(r => r.Id).ToList();
        var pageChanged = currentPageTitle != pageTitle;
        currentPageTitle = pageTitle;

        headerHost.Children.Clear();
        bodyHost.Children.Clear();
        footerHost.Children.Clear();
        interactiveRows.Clear();
        rowSurfaces.Clear();

        BuildHeader(pageTitle, paused);

        for (var s = 0; s < sections.Count; s++)
        {
            var section = sections[s];
            if (section.Rows.Count == 0) continue;
            if (s > 0)
            {
                var sep = new Border { Height = 1, Margin = new Thickness(12, 6, 12, 6) };
                sep.SetResourceReference(Border.BackgroundProperty, PerchTheme.MatOutlineVariant);
                bodyHost.Children.Add(sep);
            }
            if (!string.IsNullOrEmpty(section.Title))
            {
                var heading = new TextBlock
                {
                    Text = section.Title,
                    FontSize = 12,
                    FontWeight = FontWeights.Medium,
                    Margin = new Thickness(12, 4, 12, 4),
                };
                heading.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
                AutomationProperties.SetHeadingLevel(heading, System.Windows.Automation.AutomationHeadingLevel.Level2);
                bodyHost.Children.Add(heading);
            }
            foreach (var row in section.Rows)
                bodyHost.Children.Add(BuildRow(row));
        }

        foreach (var row in footerRows)
            footerHost.Children.Add(BuildRow(row));

        var newIds = interactiveRows.Select(r => r.Id).ToList();
        focusedId = pageChanged ? newIds.FirstOrDefault() : MenuPanelFocus.Survivor(previousFocus, newIds);
        if (focusedId == null && previousIds.Count > 0 && newIds.Count > 0)
            focusedId = newIds[0];
        HighlightFocused();

        if (pageChanged) scroller.ScrollToTop();
    }

    private void BuildHeader(string? pageTitle, bool paused)
    {
        headerHost.Margin = new Thickness(MenuPanelMetrics.Padding, MenuPanelMetrics.Padding, MenuPanelMetrics.Padding, 4);
        if (pageTitle != null)
        {
            var backRow = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            var chev = new SymbolIcon(SymbolRegular.ChevronLeft24) { FontSize = 16, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
            chev.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.MatPrimary);
            var title = new TextBlock { Text = pageTitle, FontSize = 15, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
            title.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurface);
            backRow.Children.Add(chev);
            backRow.Children.Add(title);
            var backBtn = new PressSurface
            {
                Radius = MenuPanelMetrics.RowCorner,
                Padding = new Thickness(10, 8, 12, 8),
                FillKey = null,
                Content = backRow,
                MorphCornerOnPress = true,
            }.Describe("Back from " + pageTitle, "Returns to the previous page");
            backBtn.Click += (_, _) => BackRequested?.Invoke();
            headerHost.Children.Add(backBtn);
            var sep = new Border { Height = 1, Margin = new Thickness(4, 4, 4, 0) };
            sep.SetResourceReference(Border.BackgroundProperty, PerchTheme.MatOutlineVariant);
            headerHost.Children.Add(sep);
            return;
        }

        var top = new Grid { Margin = new Thickness(12, 6, 8, 4) };
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var brand = new TextBlock { Text = "Perch", FontSize = 16, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
        brand.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurface);
        top.Children.Add(brand);

        if (paused)
        {
            var badge = new Border { CornerRadius = new CornerRadius(10), Padding = new Thickness(8, 2, 8, 2), VerticalAlignment = VerticalAlignment.Center };
            badge.SetResourceReference(Border.BackgroundProperty, PerchTheme.MatTertiaryContainer);
            var badgeText = new TextBlock { Text = "Paused", FontSize = 12, FontWeight = FontWeights.Medium };
            badgeText.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnTertiaryContainer);
            badge.Child = badgeText;
            Grid.SetColumn(badge, 1);
            top.Children.Add(badge);
        }
        headerHost.Children.Add(top);
    }

    private FrameworkElement BuildRow(TrayPanelRow row)
    {
        if (row.Kind == TrayPanelRowKind.Info)
        {
            var grid = new Grid { Margin = new Thickness(MenuPanelMetrics.LeadingSpace, 6, MenuPanelMetrics.TrailingSpace, 6) };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(MenuPanelMetrics.IconSize + MenuPanelMetrics.BetweenSpace) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            if (row.Icon is { } sym)
            {
                var glyph = new SymbolIcon(sym) { FontSize = 16, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
                glyph.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, row.Warning ? PerchTheme.MatTertiary : PerchTheme.MatOnSurfaceVariant);
                Grid.SetColumn(glyph, 0);
                grid.Children.Add(glyph);
            }
            var text = new TextBlock { Text = row.Title, FontSize = 12, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
            text.SetResourceReference(TextBlock.ForegroundProperty, row.Warning ? PerchTheme.MatTertiary : PerchTheme.MatOnSurfaceVariant);
            Grid.SetColumn(text, row.Icon.HasValue ? 1 : 0);
            if (!row.Icon.HasValue) Grid.SetColumnSpan(text, 2);
            grid.Children.Add(text);
            AutomationProperties.SetName(grid, row.Title);
            return grid;
        }

        var content = new Grid { VerticalAlignment = VerticalAlignment.Center };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(MenuPanelMetrics.IconSize + MenuPanelMetrics.BetweenSpace) });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        if (row.Kind == TrayPanelRowKind.Choice)
        {
            if (row.Checked)
            {
                var tick = new SymbolIcon(SymbolRegular.Checkmark24) { FontSize = 16, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
                tick.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.MatPrimary);
                Grid.SetColumn(tick, 0);
                content.Children.Add(tick);
            }
        }
        else if (row.Icon is { } iconSym)
        {
            var icon = new SymbolIcon(iconSym) { FontSize = 18, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center };
            icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, row.Warning ? PerchTheme.MatTertiary : PerchTheme.MatOnSurfaceVariant);
            Grid.SetColumn(icon, 0);
            content.Children.Add(icon);
        }

        var textStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) };
        var titleBlock = new TextBlock
        {
            Text = row.Title,
            FontSize = 13.5,
            FontWeight = row.Kind == TrayPanelRowKind.Choice && row.Checked ? FontWeights.SemiBold : FontWeights.Normal,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        titleBlock.SetResourceReference(TextBlock.ForegroundProperty, row.Warning ? PerchTheme.MatTertiary : PerchTheme.MatOnSurface);
        textStack.Children.Add(titleBlock);
        if (!string.IsNullOrEmpty(row.Detail))
        {
            var detailBlock = new TextBlock { Text = row.Detail, FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis };
            detailBlock.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
            textStack.Children.Add(detailBlock);
        }
        Grid.SetColumn(textStack, 1);
        content.Children.Add(textStack);

        if (row.Kind == TrayPanelRowKind.Toggle)
        {
            var sw = new MaterialSwitch(row.Checked, _ => { }, row.Title, scale: 0.75) { IsHitTestVisible = false, Focusable = false };
            Grid.SetColumn(sw, 2);
            content.Children.Add(sw);
        }
        else if (row.Kind == TrayPanelRowKind.Page)
        {
            var chev = new SymbolIcon(SymbolRegular.ChevronRight24) { FontSize = 14, VerticalAlignment = VerticalAlignment.Center };
            chev.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
            Grid.SetColumn(chev, 2);
            content.Children.Add(chev);
        }
        else if (!string.IsNullOrEmpty(row.ShortcutHint))
        {
            var hint = new TextBlock { Text = row.ShortcutHint, FontSize = 12, VerticalAlignment = VerticalAlignment.Center };
            hint.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
            Grid.SetColumn(hint, 2);
            content.Children.Add(hint);
        }

        var surface = new PressSurface
        {
            Radius = MenuPanelMetrics.RowCorner,
            MinHeight = string.IsNullOrEmpty(row.Detail) ? MenuPanelMetrics.RowHeight : MenuPanelMetrics.RowHeightWithDetail,
            Padding = new Thickness(MenuPanelMetrics.LeadingSpace, 4, MenuPanelMetrics.TrailingSpace, 4),
            FillKey = null,
            EdgeKey = null,
            Content = content,
            IsEnabled = row.Enabled,
            Opacity = row.Enabled ? 1.0 : 0.45,
            MorphCornerOnPress = true,
            PressedRadius = 8,
        }.Describe(string.IsNullOrEmpty(row.Detail) ? row.Title : $"{row.Title}, {row.Detail}");

        surface.Click += (_, _) =>
        {
            if (!row.Enabled) return;
            focusedId = row.Id;
            RowActivated?.Invoke(row);
        };
        surface.MouseEnter += (_, _) =>
        {
            if (!row.Enabled) return;
            focusedId = row.Id;
            HighlightFocused();
        };

        if (row.IsInteractive)
        {
            interactiveRows.Add((row.Id, row, surface));
            rowSurfaces[row.Id] = surface;
        }
        return surface;
    }

    private void HighlightFocused()
    {
        foreach (var (id, _, surface) in interactiveRows)
            surface.FillKey = id == focusedId ? PerchTheme.MatSurfaceContainerHigh : null;
    }

    private void OnPreviewKey(object sender, KeyEventArgs e)
    {
        var count = interactiveRows.Count;
        var currentIndex = focusedId == null ? -1 : interactiveRows.FindIndex(r => r.Id == focusedId);
        switch (e.Key)
        {
            case Key.Down:
                if (count > 0)
                {
                    var next = MenuPanelFocus.Move(currentIndex, 1, count);
                    focusedId = interactiveRows[next].Id;
                    HighlightFocused();
                    interactiveRows[next].Surface.BringIntoView();
                }
                e.Handled = true;
                break;
            case Key.Up:
                if (count > 0)
                {
                    var prev = MenuPanelFocus.Move(currentIndex, -1, count);
                    focusedId = interactiveRows[prev].Id;
                    HighlightFocused();
                    interactiveRows[prev].Surface.BringIntoView();
                }
                e.Handled = true;
                break;
            case Key.Home:
                if (count > 0)
                {
                    focusedId = interactiveRows[0].Id;
                    HighlightFocused();
                    interactiveRows[0].Surface.BringIntoView();
                }
                e.Handled = true;
                break;
            case Key.End:
                if (count > 0)
                {
                    focusedId = interactiveRows[^1].Id;
                    HighlightFocused();
                    interactiveRows[^1].Surface.BringIntoView();
                }
                e.Handled = true;
                break;
            case Key.Enter:
            case Key.Space:
                if (currentIndex >= 0 && currentIndex < count)
                    RowActivated?.Invoke(interactiveRows[currentIndex].Row);
                e.Handled = true;
                break;
            case Key.Right:
                if (currentIndex >= 0 && currentIndex < count && interactiveRows[currentIndex].Row.Kind == TrayPanelRowKind.Page)
                {
                    RowActivated?.Invoke(interactiveRows[currentIndex].Row);
                    e.Handled = true;
                }
                break;
            case Key.Left:
            case Key.Back:
                if (currentPageTitle != null)
                {
                    BackRequested?.Invoke();
                    e.Handled = true;
                }
                break;
            case Key.Escape:
                if (currentPageTitle != null) BackRequested?.Invoke();
                else CloseRequested?.Invoke();
                e.Handled = true;
                break;
        }
    }
}
