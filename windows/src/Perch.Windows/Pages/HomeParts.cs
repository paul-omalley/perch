using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Perch.Core.Design;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

// The small pieces Home is built from: a chip, a quick action tile, a hub row's frame, a card for something that needs a look. Sizes and tones are
// the Mac's (docs/home-design.md): tile at least 66 tall (it grows with its text, never clips it; a title wraps to up to three lines) with one modest 14 radius whether on or off (never the old pill), hub row and attention card 16, symbol square 44 with a 12 radius, chip 12.

internal static class HomeUi
{
    /// <summary>The Windows icon for an icon name the shared catalogues carry (the Mac's SF Symbol name).</summary>
    public static SymbolRegular Symbol(string macName) =>
        Enum.TryParse<SymbolRegular>(PerchSymbols.Fluent(macName), out var s) ? s : SymbolRegular.Circle24;

    /// <summary>A symbol by its Fluent name, with a fallback when this version of the icon set does not have it.</summary>
    public static SymbolRegular Named(string fluentName, SymbolRegular fallback) => Enum.TryParse<SymbolRegular>(fluentName, out var s) ? s : fallback;

    private static readonly Brush WhiteEighty = Frozen(Color.FromArgb(0xCC, 0xFF, 0xFF, 0xFF));
    private static readonly Brush WhiteNinety = Frozen(Color.FromArgb(0xE6, 0xFF, 0xFF, 0xFF));
    private static Brush Frozen(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }

    // ---- a chip

    /// <summary>A small neutral pill on a hub row. A device's chip has a green dot for "connected" and its battery where it is known.</summary>
    public static FrameworkElement Chip(HomeHubs.Chip chip, Action? action)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        if (chip.Tone == HomeHubs.ChipTone.Connected)
        {
            var dot = new System.Windows.Shapes.Ellipse { Width = 6, Height = 6, Margin = new Thickness(0, 0, 5, 0), VerticalAlignment = VerticalAlignment.Center };
            dot.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, PerchTheme.Good);
            row.Children.Add(dot);
        }
        var text = new TextBlock { Text = chip.Text, FontSize = PerchTypeScale.Caption.Size, VerticalAlignment = VerticalAlignment.Center, Opacity = 0.8, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 220 };
        text.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Primary);
        row.Children.Add(text);
        if (chip.Battery is { } pct)
        {
            var low = pct < 20;
            var dotSep = new TextBlock { Text = "·", Margin = new Thickness(5, 0, 5, 0), FontSize = PerchTypeScale.Caption.Size, VerticalAlignment = VerticalAlignment.Center };
            dotSep.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Tertiary);
            var battery = new SymbolIcon(chip.Charging ? Named("BatteryCharge24", SymbolRegular.Flash24) : Named("Battery624", SymbolRegular.Circle24)) { FontSize = 14, Margin = new Thickness(0, 0, 3, 0), VerticalAlignment = VerticalAlignment.Center };
            var number = new TextBlock { Text = pct + "%", FontSize = PerchTypeScale.Caption.Size, VerticalAlignment = VerticalAlignment.Center };
            battery.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, low ? PerchTheme.Bad : PerchTheme.Secondary);
            number.SetResourceReference(TextBlock.ForegroundProperty, low ? PerchTheme.Bad : PerchTheme.Secondary);
            row.Children.Add(dotSep); row.Children.Add(battery); row.Children.Add(number);
        }
        var spoken = chip.Text;
        if (chip.Tone == HomeHubs.ChipTone.Connected) spoken += ", connected";
        if (chip.Battery is { } p) spoken += $", battery {p} percent" + (chip.Charging ? ", charging" : "");

        if (action == null)
        {
            var plain = new Border { CornerRadius = new CornerRadius(12), Padding = new Thickness(9, 4, 9, 4), Child = row };
            plain.SetResourceReference(Border.BackgroundProperty, PerchTheme.Chip);
            AutomationProperties.SetName(plain, spoken);
            return plain;
        }
        var button = new PressSurface { Radius = 12, FillKey = PerchTheme.Chip, Content = row, Padding = new Thickness(9, 4, 9, 4), VerticalAlignment = VerticalAlignment.Top }.Describe(spoken, "Opens it");
        button.Click += (_, _) => action();
        return button;
    }

    // ---- a hub row

    /// <summary>
    /// One of the three full-width rows under "Your Perch": a 44 square with the hub's symbol, its title and one live line, chips that wrap, and a chevron.
    /// The whole row is one button (an underlay); the chips sit above it as buttons of their own, so a click on a chip opens that tool and a click anywhere
    /// else opens the hub.
    /// </summary>
    public static FrameworkElement HubRow(string title, SymbolRegular symbol, string status, IReadOnlyList<HomeHubs.Chip> chips, string? more, Action open, Func<HomeHubs.Chip, Action?> chipAction)
    {
        var grid = new Grid();
        var underlay = new PressSurface { Radius = Ui.CardRadius, FillKey = PerchTheme.Card, EdgeKey = PerchTheme.Hairline, ScaleOnPress = false }.Describe($"{title}. {status}", $"Opens {title}");
        underlay.Click += (_, _) => open();
        grid.Children.Add(underlay);

        var content = new Grid { Margin = new Thickness(16) };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var icon = new SymbolIcon(symbol) { FontSize = 22, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Accent);
        var square = new Border { Width = 44, Height = 44, CornerRadius = new CornerRadius(12), Child = icon, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 0, 14, 0), IsHitTestVisible = false };
        square.SetResourceReference(Border.BackgroundProperty, PerchTheme.AccentSoft);
        Grid.SetColumn(square, 0);

        var middle = new StackPanel();
        var head = new StackPanel { IsHitTestVisible = false };
        head.Children.Add(PerchText.Line(PerchTypeScale.Title3, title, FontWeights.SemiBold));
        var statusText = Ui.Text(status, PerchTypeScale.Callout.Size, null, secondary: true);
        statusText.Margin = new Thickness(0, 2, 0, 0);
        head.Children.Add(statusText);
        AutomationProperties.SetName(head, "");
        middle.Children.Add(head);
        if (chips.Count > 0 || more != null)
        {
            var flow = new ChipFlow { Margin = new Thickness(0, 8, 0, 0) };
            foreach (var chip in chips) flow.Children.Add(Chip(chip, chipAction(chip)));
            if (more != null)
            {
                var m = Ui.Text(more, PerchTypeScale.Caption.Size, null, secondary: true, wrap: false);
                m.Margin = new Thickness(4, 4, 4, 4); m.IsHitTestVisible = false;
                flow.Children.Add(m);
            }
            middle.Children.Add(flow);
        }
        Grid.SetColumn(middle, 1);

        var chevron = new SymbolIcon(SymbolRegular.ChevronRight24) { FontSize = 14, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0), IsHitTestVisible = false };
        chevron.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Tertiary);
        Grid.SetColumn(chevron, 2);

        content.Children.Add(square); content.Children.Add(middle); content.Children.Add(chevron);
        grid.Children.Add(content);
        return grid;
    }

    // ---- a card that asks for a look

    /// <summary>An icon, one or two lines and (when there is one) the button that sorts it out. Orange, because it needs a look.</summary>
    public static FrameworkElement Attention(SymbolRegular symbol, string text, string? actionTitle = null, Action? action = null)
    {
        var tint = Ui.ToneColor(StatusTone.Warning);
        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(30) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var icon = new SymbolIcon(symbol) { FontSize = 18, Foreground = new SolidColorBrush(tint), VerticalAlignment = VerticalAlignment.Center };
        var label = Ui.Text(text, PerchTypeScale.Callout.Size);
        label.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(icon, 0); Grid.SetColumn(label, 1);
        row.Children.Add(icon); row.Children.Add(label);
        if (actionTitle != null && action != null)
        {
            var b = Ui.ButtonFor(actionTitle, action);
            b.Margin = new Thickness(12, 0, 0, 0); b.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(b, 2); row.Children.Add(b);
        }
        var card = new Border
        {
            Child = row, CornerRadius = new CornerRadius(Ui.CardRadius), Padding = new Thickness(14, 10, 14, 10), Margin = new Thickness(0, 0, 0, 10), BorderThickness = new Thickness(1),
            Background = new SolidColorBrush(Color.FromArgb(0x1A, tint.R, tint.G, tint.B)), BorderBrush = new SolidColorBrush(Color.FromArgb(0x40, tint.R, tint.G, tint.B)),
        };
        AutomationProperties.SetName(card, text);
        return card;
    }

    // ---- a quick action tile

    /// <summary>
    /// One quick action: at least 66 tall and as tall as its text needs (the grid sizes it; nothing here has a fixed height), a symbol with the tick or play mark
    /// at the right, a name and what it is doing under it. On is filled with the accent colour (white text, a tick, and the word On or the
    /// time, so it never relies on colour alone); an action that only does something (Zoom, a workspace) is plain, with a small play mark, and never lit.
    /// A spinner takes the symbol's place from the press until the state has changed.
    /// </summary>
    public sealed class Tile
    {
        /// <summary>The least a tile is tall. A tile is as tall as its content needs when that is more.</summary>
        public const double MinHeight = 66;
        public HomeAction Action { get; }
        public PressSurface Surface { get; }
        private readonly ContentControl slot = new() { Width = 22, Height = 22, Focusable = false, HorizontalAlignment = HorizontalAlignment.Left };
        private readonly SymbolIcon icon;
        private readonly SymbolIcon tick = new(SymbolRegular.CheckmarkCircle24) { FontSize = 15, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        private readonly SymbolIcon play = new(SymbolRegular.Play24) { FontSize = 11, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        // The title wraps rather than being cut, as on the Mac (2.13): two lines at the usual text size, and a third for the largest, before an ellipsis.
        private readonly TextBlock title = new()
        {
            FontSize = PerchTypeScale.Callout.Size, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, TextTrimming = TextTrimming.CharacterEllipsis,
            LineStackingStrategy = LineStackingStrategy.BlockLineHeight, LineHeight = Math.Round(PerchTypeScale.Callout.Size * 1.3), MaxHeight = 3 * Math.Round(PerchTypeScale.Callout.Size * 1.3),
            Margin = new Thickness(0, 6, 0, 0),
        };
        // The state line gets the tile's whole width and wraps onto a second line before it is ever cut: "Until Sun 17:00" must always be readable.
        private readonly TextBlock line = new() { FontSize = PerchTypeScale.Caption.Size, TextWrapping = TextWrapping.Wrap, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 1, 0, 0) };
        private bool? shownOn;
        private bool shownWorking;
        private string shownLine = "\0";

        public Tile(HomeAction action, Action<Tile> click)
        {
            Action = action;
            icon = new SymbolIcon(Symbol(action.Symbol)) { FontSize = 18 };
            slot.Content = icon;
            title.Text = action.Title;
            tick.Visibility = Visibility.Collapsed;
            play.Visibility = action.Kind == HomeActionKind.Act ? Visibility.Visible : Visibility.Collapsed;
            play.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Tertiary);

            var top = new Grid { MinHeight = 22 };
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            slot.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(slot, 0); Grid.SetColumn(tick, 1); Grid.SetColumn(play, 1);
            top.Children.Add(slot); top.Children.Add(tick); top.Children.Add(play);
            var stack = new StackPanel();
            stack.Children.Add(top); stack.Children.Add(title); stack.Children.Add(line);

            Surface = new PressSurface { Radius = 14, FillKey = PerchTheme.Card, EdgeKey = PerchTheme.Hairline, Content = stack, Padding = new Thickness(12, 9, 12, 10), MinHeight = MinHeight };
            Surface.VerticalContentAlignment = VerticalAlignment.Center;
            Surface.Click += (_, _) => click(this);
        }

        /// <summary>Shows what the tile is doing now. Changing nothing does nothing, so calling it every second costs nothing.</summary>
        public void Apply(bool on, string stateLine, bool working)
        {
            var lit = on && Action.Kind == HomeActionKind.Toggle;
            if (shownOn != lit)
            {
                var first = shownOn == null;
                shownOn = lit;
                Surface.SetLit(lit, animate: !first);
                Surface.EdgeKey = lit ? null : PerchTheme.Hairline;
                Surface.FillKey = lit ? null : PerchTheme.Card;
                // White on the accent, ordinary text on a card. A lit tile also carries a tick, so on is never only a colour.
                SetBrush(title, lit ? PerchTheme.OnAccent : PerchTheme.Primary);
                tick.Visibility = lit ? Visibility.Visible : Visibility.Collapsed;
                if (lit) tick.Foreground = WhiteNinety; else tick.ClearValue(System.Windows.Controls.Control.ForegroundProperty);
                icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, lit ? PerchTheme.OnAccent : PerchTheme.Primary);
                if (lit) line.Foreground = WhiteEighty; else line.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Secondary);
            }
            if (shownLine != stateLine) { shownLine = stateLine; line.Text = stateLine; }
            if (shownWorking != working)
            {
                shownWorking = working;
                if (working)
                {
                    var ring = Working.Ring(18);
                    ring.HorizontalAlignment = HorizontalAlignment.Left;
                    slot.Content = ring;
                }
                else slot.Content = icon;
                AutomationProperties.SetItemStatus(Surface, working ? "Working" : "");
            }
            var name = Action.Kind == HomeActionKind.Toggle ? $"{Action.Title}, {(lit ? "on" : "off")}, {stateLine}" : $"{Action.Title}, {stateLine}";
            AutomationProperties.SetName(Surface, name);
            AutomationProperties.SetHelpText(Surface, Action.Kind == HomeActionKind.Toggle ? $"Switches it {(lit ? "off" : "on")}" : "Runs it");
        }

        private static void SetBrush(TextBlock t, string key) => t.SetResourceReference(TextBlock.ForegroundProperty, key);
    }
}
