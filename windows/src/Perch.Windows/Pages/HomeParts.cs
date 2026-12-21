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
// the Mac's (docs/home-design.md): tile at least 66 tall (it grows with its text, never clips it) with a 14 radius, hub row and attention card 16, symbol square 44 with a 12 radius, chip 12.

internal static class HomeUi
{
    /// <summary>The Windows icon for an icon name the shared catalogues carry (the Mac's SF Symbol name).</summary>
    public static SymbolRegular Symbol(string macName) =>
        Enum.TryParse<SymbolRegular>(PerchSymbols.Fluent(macName), out var s) ? s : SymbolRegular.Circle24;

    /// <summary>A symbol by its Fluent name, with a fallback when this version of the icon set does not have it.</summary>
    public static SymbolRegular Named(string fluentName, SymbolRegular fallback) => Enum.TryParse<SymbolRegular>(fluentName, out var s) ? s : fallback;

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
    /// One of the three full-width rows under "Your Perch", rendered as a segmented Material 3 group:
    /// 56x56 primary-container icon square, title and live status, chips, and chevron.
    /// </summary>
    public static FrameworkElement HubRow(string title, SymbolRegular symbol, string status, IReadOnlyList<HomeHubs.Chip> chips, string? more,
        Action open, Func<HomeHubs.Chip, Action?> chipAction, int index = 0, int count = 1)
    {
        var c = Perch.Core.Design.Material.HomeHubMetrics.Corners(index, count);
        var corners = new CornerRadius(c.TopLeft, c.TopRight, c.BottomRight, c.BottomLeft);
        var grid = new Grid();
        var underlay = new PressSurface
        {
            CustomCorners = corners,
            FillKey = PerchTheme.MatSurfaceContainer,
            EdgeKey = null,
            ScaleOnPress = false,
            MorphCornerOnPress = false,
        }.Describe($"{title}. {status}", $"Opens {title}");
        underlay.Click += (_, _) => open();
        grid.Children.Add(underlay);

        var pad = Perch.Core.Design.Material.HomeHubMetrics.Padding;
        var content = new Grid { Margin = new Thickness(pad) };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var icon = new SymbolIcon(symbol)
        {
            FontSize = Perch.Core.Design.Material.HomeHubMetrics.IconSize,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.MatOnPrimaryContainer);
        var squareSize = Perch.Core.Design.Material.HomeHubMetrics.IconContainerSize;
        var square = new Border
        {
            Width = squareSize,
            Height = squareSize,
            CornerRadius = new CornerRadius(16),
            Child = icon,
            VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(0, 0, 16, 0),
            IsHitTestVisible = false,
        };
        square.SetResourceReference(Border.BackgroundProperty, PerchTheme.MatPrimaryContainer);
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
            var flow = new ChipFlow { Margin = new Thickness(0, 10, 0, 0) };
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

        var chevron = new SymbolIcon(SymbolRegular.ChevronRight24) { FontSize = 16, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(12, 0, 0, 0), IsHitTestVisible = false };
        chevron.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
        Grid.SetColumn(chevron, 2);

        content.Children.Add(square); content.Children.Add(middle); content.Children.Add(chevron);
        grid.Children.Add(content);
        return grid;
    }

    // ---- a card that asks for a look

    /// <summary>Tonal ExtraLarge-corner (28px) attention card matching HomeAttentionMetrics.</summary>
    public static FrameworkElement Attention(SymbolRegular symbol, string text, string? actionTitle = null, Action? action = null,
        Perch.Core.Design.Material.HomeAttentionTone tone = Perch.Core.Design.Material.HomeAttentionTone.Conflict)
    {
        var (containerRole, contentRole) = Perch.Core.Design.Material.HomeAttentionMetrics.Roles(tone);
        var containerKey = "Mat" + containerRole + "Brush";
        var contentKey = "Mat" + contentRole + "Brush";
        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(32) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var icon = new SymbolIcon(symbol) { FontSize = 20, VerticalAlignment = VerticalAlignment.Center };
        icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, contentKey);
        var label = new TextBlock { Text = text, FontSize = PerchTypeScale.Callout.Size, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
        label.SetResourceReference(TextBlock.ForegroundProperty, contentKey);
        Grid.SetColumn(icon, 0); Grid.SetColumn(label, 1);
        row.Children.Add(icon); row.Children.Add(label);
        if (actionTitle != null && action != null)
        {
            var b = new MaterialButton(actionTitle, action, MaterialButtonStyle.Filled, MaterialButtonSize.ExtraSmall);
            b.Margin = new Thickness(12, 0, 0, 0); b.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(b, 2); row.Children.Add(b);
        }
        var card = new Border
        {
            Child = row,
            CornerRadius = new CornerRadius(Perch.Core.Design.Material.HomeAttentionMetrics.Corner),
            Padding = new Thickness(18, 12, 16, 12),
            Margin = new Thickness(0, 0, 0, 10),
        };
        card.SetResourceReference(Border.BackgroundProperty, containerKey);
        AutomationProperties.SetName(card, text);
        return card;
    }

    // ---- a quick action tile

    /// <summary>
    /// v2.13.0 calmer, shorter quick action tile: at least 86 tall, resting corner 16 for every state (never pill),
    /// pressing morphs to 12. Inline checkmark next to the icon when lit, primary fill with on-primary ink.
    /// </summary>
    public sealed class Tile
    {
        public const double MinHeight = Perch.Core.Design.Material.HomeTileMetrics.MinHeight;
        public HomeAction Action { get; }
        public PressSurface Surface { get; }
        private readonly ContentControl slot = new() { Width = 22, Height = 22, Focusable = false, HorizontalAlignment = HorizontalAlignment.Left };
        private readonly SymbolIcon icon;
        private readonly SymbolIcon tick = new(SymbolRegular.CheckmarkCircle24) { FontSize = 15, Margin = new Thickness(6, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        private readonly SymbolIcon play = new(SymbolRegular.Play24) { FontSize = 12, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        private readonly TextBlock title = new() { FontSize = PerchTypeScale.Callout.Size, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 6, 0, 0), MaxHeight = 60 };
        private readonly TextBlock line = new() { FontSize = PerchTypeScale.Caption.Size, TextWrapping = TextWrapping.Wrap, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 2, 0, 0) };
        private bool? shownOn;
        private bool shownWorking;
        private string shownLine = "\0";

        public Tile(HomeAction action, Action<Tile> click)
        {
            Action = action;
            icon = new SymbolIcon(Symbol(action.Symbol)) { FontSize = Perch.Core.Design.Material.HomeTileMetrics.IconSize };
            slot.Content = icon;
            title.Text = action.Title;
            tick.Visibility = Visibility.Collapsed;
            play.Visibility = action.Kind == HomeActionKind.Act ? Visibility.Visible : Visibility.Collapsed;
            play.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);

            var leading = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            slot.VerticalAlignment = VerticalAlignment.Center;
            leading.Children.Add(slot);
            leading.Children.Add(tick);

            var top = new Grid { MinHeight = 22 };
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(leading, 0); Grid.SetColumn(play, 1);
            top.Children.Add(leading); top.Children.Add(play);
            var stack = new StackPanel();
            stack.Children.Add(top); stack.Children.Add(title); stack.Children.Add(line);

            Surface = new PressSurface
            {
                Radius = Perch.Core.Design.Material.HomeTileMetrics.Corner(Perch.Core.Design.Material.HomeTileKind.Off, false, PerchMotion.Reduced),
                PressedRadius = Perch.Core.Design.Material.HomeTileMetrics.Corner(Perch.Core.Design.Material.HomeTileKind.Off, true, PerchMotion.Reduced),
                FillKey = PerchTheme.MatSurfaceContainer,
                EdgeKey = null,
                Content = stack,
                Padding = new Thickness(
                    Perch.Core.Design.Material.HomeTileMetrics.PadLeft,
                    Perch.Core.Design.Material.HomeTileMetrics.PadVertical,
                    Perch.Core.Design.Material.HomeTileMetrics.PadRight,
                    Perch.Core.Design.Material.HomeTileMetrics.PadVertical),
                MinHeight = MinHeight,
            };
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
                Surface.EdgeKey = null;
                Surface.FillKey = lit ? null : PerchTheme.MatSurfaceContainer;
                SetBrush(title, lit ? PerchTheme.MatOnPrimary : PerchTheme.MatOnSurface);
                tick.Visibility = lit ? Visibility.Visible : Visibility.Collapsed;
                tick.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, lit ? PerchTheme.MatOnPrimary : PerchTheme.MatOnSurface);
                icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, lit ? PerchTheme.MatOnPrimary : PerchTheme.MatOnSurface);
                line.SetResourceReference(TextBlock.ForegroundProperty, lit ? PerchTheme.MatOnPrimary : PerchTheme.MatOnSurfaceVariant);
                line.Opacity = lit ? 0.85 : 1.0;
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
