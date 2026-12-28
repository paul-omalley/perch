using System.Diagnostics;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Core.Design;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Windows.Control;
using Perch.Windows.Engine;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

/// <summary>
/// Home: a header with one title and one live line, anything that needs a look, the quick actions (which you can choose), and three full-width rows
/// into groups: devices, mouse and keyboard, presenting, desktop, sound and displays, Perch. The Mac's Home, rule for rule (docs/home-design.md): the numbers it builds from are in
/// <see cref="HomeCatalog"/>, <see cref="HomeStatus"/> and <see cref="HomeHubs"/> (Perch.Pointer.Core), so the words are the same on both.
/// </summary>
internal sealed class HomePage : PerchPage
{
    private readonly FeatureHost features;
    private readonly Action<DeviceInfo> select;
    private readonly Action openSearch;

    private DispatcherTimer? timer;
    private Action? refresh;
    private DeviceNoticePanel? notices;
    private readonly HashSet<string> working = new();

    public HomePage(FeatureHost features, Action<DeviceInfo> select, Action openSearch) { this.features = features; this.select = select; this.openSearch = openSearch; }

    public override string Id => "home";
    public override string Title => "Home";
    public override SymbolRegular Icon => SymbolRegular.Home24;

    // ---------------------------------------------------------------- the page

    public override FrameworkElement Build(PageContext ctx)
    {
        var engine = (PerchEngine)ctx.Host;
        var host = ctx.Host;
        var automation = new WindowsAutomationHost(engine);
        working.Clear();

        // ---- header: time-of-day greeting, live line, and Pause pill
        var status = new TextBlock { TextWrapping = TextWrapping.Wrap, FontSize = 16 };
        var pause = new PressSurface { Radius = 18, Padding = new Thickness(14, 7, 14, 7), VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Right, FillKey = PerchTheme.MatSurfaceContainerHigh };
        pause.Click += (_, _) => { host.SetPaused(!host.IsPaused); refresh?.Invoke(); };
        var pauseIcon = new SymbolIcon(SymbolRegular.Pause24) { FontSize = 14, Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
        var pauseText = new TextBlock { FontSize = PerchTypeScale.Caption.Size, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center };
        var pauseRow = new StackPanel { Orientation = Orientation.Horizontal };
        pauseRow.Children.Add(pauseIcon); pauseRow.Children.Add(pauseText);
        pause.Content = pauseRow;

        var header = new Grid();
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var mark = AppMark(36);
        mark.Margin = new Thickness(0, 6, 14, 0); mark.VerticalAlignment = VerticalAlignment.Top;
        var greetingBlock = new TextBlock { Text = Perch.Core.Design.Material.HomeGreeting.Text(DateTime.Now.Hour), FontSize = 36, FontWeight = FontWeights.SemiBold };
        greetingBlock.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurface);
        AutomationProperties.SetHeadingLevel(greetingBlock, System.Windows.Automation.AutomationHeadingLevel.Level1);
        var titleBlock = new StackPanel();
        titleBlock.Children.Add(greetingBlock);
        status.Margin = new Thickness(0, 2, 0, 0);
        titleBlock.Children.Add(status);
        Grid.SetColumn(mark, 0); Grid.SetColumn(titleBlock, 1); Grid.SetColumn(pause, 2);
        header.Children.Add(mark); header.Children.Add(titleBlock); header.Children.Add(pause);

        // ---- the search field: Material pill that opens the palette
        var search = SearchField();

        // ---- needs attention: new devices and the like, nothing shown when all is well
        var attentionHost = new StackPanel { Visibility = Visibility.Collapsed };
        notices = new DeviceNoticePanel(select);
        var attentionCards = new StackPanel();
        var attentionHeading = Ui.Text("Needs attention", PerchTypeScale.Headline.Size, FontWeights.SemiBold, wrap: false);
        attentionHeading.Margin = new Thickness(0, 0, 0, 10);
        AutomationProperties.SetHeadingLevel(attentionHeading, System.Windows.Automation.AutomationHeadingLevel.Level2);
        attentionHost.Children.Add(attentionHeading);
        attentionHost.Children.Add(attentionCards);
        attentionHost.Children.Add(notices.Root);

        // ---- quick actions
        var quickHost = new StackPanel();
        var tilesHost = new StackPanel();
        quickHost.Children.Add(QuickHeader(host));
        quickHost.Children.Add(tilesHost);
        var tiles = new Dictionary<string, HomeUi.Tile>();
        var tileSignature = "\0";
        void RebuildTiles(IReadOnlyList<HomeAction> actions)
        {
            tilesHost.Children.Clear();
            tiles.Clear();
            if (actions.Count == 0)
            {
                var empty = new Border
                {
                    Padding = new Thickness(16), MinHeight = HomeUi.Tile.MinHeight, CornerRadius = new CornerRadius(16),
                    Child = Ui.Text("No quick actions. Choose Edit to add some.", PerchTypeScale.Callout.Size, null, secondary: true),
                };
                empty.SetResourceReference(Border.BackgroundProperty, PerchTheme.MatSurfaceContainer);
                tilesHost.Children.Add(empty);
                return;
            }
            var grid = new AdaptiveGrid
            {
                MinTileWidth = Perch.Core.Design.Material.HomeTileMetrics.MinWidth,
                MaxTileWidth = 260,
                MinTileHeight = HomeUi.Tile.MinHeight,
                Spacing = Perch.Core.Design.Material.HomeTileMetrics.Spacing,
                HorizontalAlignment = HorizontalAlignment.Left,
            };
            foreach (var action in actions)
            {
                var tile = new HomeUi.Tile(action, t => RunTile(t, automation));
                tiles[action.Id] = tile;
                grid.Children.Add(tile.Surface);
            }
            tilesHost.Children.Add(grid);
        }

        // ---- your Perch: three segmented rows
        var rowsHost = new StackPanel();
        var yourPerch = new StackPanel();
        var yourHeading = Ui.Text("Your Perch", PerchTypeScale.Headline.Size, FontWeights.SemiBold, wrap: false);
        yourHeading.Margin = new Thickness(0, 0, 0, 12);
        AutomationProperties.SetHeadingLevel(yourHeading, System.Windows.Automation.AutomationHeadingLevel.Level2);
        yourPerch.Children.Add(yourHeading);
        yourPerch.Children.Add(rowsHost);
        var rowSignature = "\0";

        var column = new StackPanel();
        void Section(FrameworkElement e) { e.Margin = new Thickness(e.Margin.Left, e.Margin.Top, e.Margin.Right, 24); column.Children.Add(e); }
        Section(header); Section(search); Section(attentionHost); Section(quickHost); Section(yourPerch);
        column.Children.Add(Footer());

        void Refresh()
        {
            var state = SafeSnapshot(automation);
            var devices = features.Devices();
            notices?.Update(devices);
            var homeDevices = devices.Select(HomeDevice).ToList();
            var connectedCount = homeDevices.Count(d => d.Connected);

            // header
            greetingBlock.Text = Perch.Core.Design.Material.HomeGreeting.Text(DateTime.Now.Hour);
            var line = HomeStatus.BuildLine(connectedCount, state);
            FillStatus(status, line);
            var paused = host.IsPaused;
            pauseText.Text = paused ? "Resume Perch" : "Pause";
            pauseIcon.Symbol = paused ? SymbolRegular.Play24 : SymbolRegular.Pause24;
            pause.FillKey = paused ? PerchTheme.MatTertiaryContainer : PerchTheme.MatSurfaceContainerHigh;
            var tone = paused ? PerchTheme.MatOnTertiaryContainer : PerchTheme.MatOnSurfaceVariant;
            pauseText.SetResourceReference(TextBlock.ForegroundProperty, tone);
            pauseIcon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, tone);
            pause.Describe(paused ? "Resume Perch" : "Pause Perch", paused ? "Perch is paused: no button remaps or effects. Resumes them." : "Pauses every button remap and effect for a moment.");
            pause.ToolTip = paused ? "Perch is paused: no button remaps or effects. Click to resume." : "Pause every button remap and effect for a moment.";

            // attention
            var elecom = engine.ElecomStatus;
            var wanted = new List<(SymbolRegular Symbol, string Text, string? ActionTitle, Action? Action)>();
            if (elecom.Contains("Mouse Assistant is running")) wanted.Add((SymbolRegular.Warning24, elecom, "Quit Mouse Assistant", Perch.Windows.Elecom.MouseAssistantControl.Quit));
            var attentionSignature = string.Join("\n", wanted.Select(w => w.Text));
            if (attentionCards.Tag as string != attentionSignature)
            {
                attentionCards.Tag = attentionSignature;
                attentionCards.Children.Clear();
                foreach (var (symbol, text, actionTitle, action) in wanted)
                    attentionCards.Children.Add(HomeUi.Attention(symbol, text, actionTitle, action, Perch.Core.Design.Material.HomeAttentionTone.Conflict));
            }
            var anyAttention = wanted.Count > 0 || notices!.Root.Visibility == Visibility.Visible;
            attentionHost.Visibility = anyAttention ? Visibility.Visible : Visibility.Collapsed;

            // quick actions
            var workspaces = WorkspaceStore.Read(host.Config);
            var scenes = SceneStore.Read(host.Config);
            var deskKvmPresets = PointerConfig.DeskKvm(host.Config).Presets;
            var actions = HomeCatalog.Tiles(PointerConfig.Home(host.Config), workspaces, scenes, deskKvmPresets);
            var signature = string.Join("|", actions.Select(a => a.Id + ":" + a.Title));
            if (signature != tileSignature) { tileSignature = signature; RebuildTiles(actions); }
            foreach (var action in actions)
            {
                if (!tiles.TryGetValue(action.Id, out var tile)) continue;
                var s = HomeCatalog.State(action, state);
                tile.Apply(s.On, s.Line, working.Contains(action.Id));
            }

            // the three rows (segmented stack: 2px gap, outer 16 / inner 4)
            var presenting = HomeHubs.Presenting(state);
            var input = HomeHubs.Input(state, Perch.Macros.Core.MacroStore.Read(host.Config).Count);
            var desktop = HomeHubs.Desktop(state);
            var media = HomeHubs.Media();
            var perch = HomeHubs.Perch(AppearanceSettings.AutomationEnabled);
            var people = HomeHubs.Devices(homeDevices, DeviceChipLimit());
            var rowsNow = string.Join("\n", new[] { Describe(people), Describe(input), Describe(presenting), Describe(desktop), Describe(media), Describe(perch) });
            if (rowsNow != rowSignature)
            {
                rowSignature = rowsNow;
                rowsHost.Children.Clear();
                // Side by side when the window is wide.
                var grid = new AdaptiveGrid { MinTileWidth = 480, MaxTileWidth = Ui.CanvasColumn, Spacing = Perch.Core.Design.Material.HomeHubMetrics.SegmentedGap * 4, HorizontalAlignment = HorizontalAlignment.Stretch };
                void Hub(string title, SymbolRegular symbol, HomeHubs.Row row, string page, Func<HomeHubs.Chip, Action?> chip) =>
                    grid.Children.Add(HomeUi.HubRow(title, symbol, row.Status, row.Chips, row.More, () => ctx.Navigate(page), chip));
                Hub("Your devices", SymbolRegular.Cursor24, people, HubPage.Devices, chip => DeviceAction(devices, chip));
                Hub("Mouse & keyboard", SymbolRegular.Keyboard24, input, HubPage.Input, chip => ToolAction(ctx, chip));
                Hub("Presenting", SymbolRegular.Sparkle24, presenting, HubPage.Presenting, chip => ToolAction(ctx, chip));
                Hub("Desktop & windows", SymbolRegular.Desktop24, desktop, HubPage.Desktop, chip => ToolAction(ctx, chip));
                Hub("Sound & displays", SymbolRegular.DualScreen24, media, HubPage.Media, chip => ToolAction(ctx, chip));
                Hub("Perch", SymbolRegular.Settings24, perch, HubPage.Perch, chip => ToolAction(ctx, chip));
                rowsHost.Children.Add(grid);
            }
        }

        refresh = Refresh;
        Refresh();
        timer?.Stop();
        timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        timer.Tick += (_, _) => { try { Refresh(); } catch (Exception e) { Log.Warn("Home refresh: " + e.Message); } };
        timer.Start();

        return Ui.ScrollPage(1000, new Border(), column);
    }

    public override void Closed()
    {
        timer?.Stop(); timer = null; refresh = null; notices = null;
    }

    // ---------------------------------------------------------------- pieces

    private static string Describe(HomeHubs.Row r) =>
        r.Status + "|" + string.Join(",", r.Chips.Select(c => $"{c.Id}/{c.Text}/{c.Battery}/{c.Charging}")) + "|" + r.More;

    /// <summary>How many device chips to show: a few fewer in a narrow window.</summary>
    private static int DeviceChipLimit() => ResponsiveLayout.DeviceChipLimit(System.Windows.Application.Current?.MainWindow?.ActualWidth ?? 0);

    private FrameworkElement QuickHeader(IPerchHost host)
    {
        var grid = new Grid { Margin = new Thickness(0, 0, 0, 12) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = new StackPanel();
        var heading = Ui.Text("Quick actions", PerchTypeScale.Headline.Size, FontWeights.SemiBold, wrap: false);
        AutomationProperties.SetHeadingLevel(heading, System.Windows.Automation.AutomationHeadingLevel.Level2);
        left.Children.Add(heading);
        left.Children.Add(Ui.Text("One click to switch things on or off", PerchTypeScale.Caption.Size, null, secondary: true));
        var edit = new PressSurface { Radius = 16, Padding = new Thickness(12, 6, 14, 6), VerticalAlignment = VerticalAlignment.Top }.Describe("Edit quick actions", "Choose which quick actions show here, and their order");
        edit.ToolTip = "Choose which quick actions show here, and their order";
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        var icon = new SymbolIcon(SymbolRegular.Options24) { FontSize = 14, Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
        icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
        var label = Ui.Text("Edit", PerchTypeScale.Caption.Size, FontWeights.Medium, wrap: false);
        label.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(icon); row.Children.Add(label);
        edit.Content = row;
        edit.FillKey = PerchTheme.MatSurfaceContainerHigh;
        edit.Click += (_, _) =>
        {
            var window = new QuickActionsWindow(host);
            if (System.Windows.Application.Current?.MainWindow is { IsVisible: true } owner) window.Owner = owner;
            window.ShowDialog();
        };
        Grid.SetColumn(left, 0); Grid.SetColumn(edit, 1);
        grid.Children.Add(left); grid.Children.Add(edit);
        return grid;
    }

    private PressSurface SearchField()
    {
        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var glass = new SymbolIcon(SymbolRegular.Search24) { FontSize = 18, Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center };
        glass.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
        var hint = Ui.Text("Search settings, actions and devices", PerchTypeScale.Callout.Size, null, secondary: true, wrap: false);
        hint.VerticalAlignment = VerticalAlignment.Center; hint.TextTrimming = TextTrimming.CharacterEllipsis;
        var keys = Ui.Text("Ctrl+K", PerchTypeScale.Caption.Size, null, wrap: false);
        keys.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.MatOnSurfaceVariant);
        keys.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(glass, 0); Grid.SetColumn(hint, 1); Grid.SetColumn(keys, 2);
        row.Children.Add(glass); row.Children.Add(hint); row.Children.Add(keys);
        var field = new PressSurface { Radius = 22, FillKey = PerchTheme.MatSurfaceContainerHigh, EdgeKey = null, Content = row, Padding = new Thickness(16, 0, 16, 0), MinHeight = 44, ScaleOnPress = false, MorphCornerOnPress = false }
            .Describe("Search", "Opens search for any page, setting or action. Control K.");
        field.VerticalContentAlignment = VerticalAlignment.Center;
        field.Click += (_, _) => openSearch();
        return field;
    }

    private static FrameworkElement Footer()
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 8) };
        var version = Ui.Text("Perch " + Diagnose.Version, PerchTypeScale.Caption.Size, null, wrap: false);
        version.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Tertiary);
        var dot = Ui.Text("·", PerchTypeScale.Caption.Size, null, wrap: false);
        dot.Margin = new Thickness(8, 0, 8, 0);
        dot.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Tertiary);
        var link = new System.Windows.Controls.Button { Content = "What is new", Cursor = System.Windows.Input.Cursors.Hand, Background = Brushes.Transparent, BorderThickness = new Thickness(0), Padding = new Thickness(0), FontSize = PerchTypeScale.Caption.Size, Template = LinkTemplate() };
        link.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Secondary);
        AutomationProperties.SetName(link, "What is new, opens the releases page");
        link.Click += (_, _) =>
        {
            try { Process.Start(new ProcessStartInfo("https://github.com/paul-omalley/perch/releases") { UseShellExecute = true })?.Dispose(); }
            catch (Exception e) { Log.Warn("Could not open the releases page: " + e.Message); }
        };
        row.Children.Add(version); row.Children.Add(dot); row.Children.Add(link);
        return row;
    }

    /// <summary>A button that is only underlined text.</summary>
    private static ControlTemplate LinkTemplate()
    {
        var holder = new FrameworkElementFactory(typeof(TextBlock));
        holder.SetValue(TextBlock.TextDecorationsProperty, TextDecorations.Underline);
        holder.SetBinding(TextBlock.TextProperty, new System.Windows.Data.Binding("Content") { RelativeSource = new System.Windows.Data.RelativeSource(System.Windows.Data.RelativeSourceMode.TemplatedParent) });
        holder.SetBinding(TextBlock.ForegroundProperty, new System.Windows.Data.Binding("Foreground") { RelativeSource = new System.Windows.Data.RelativeSource(System.Windows.Data.RelativeSourceMode.TemplatedParent) });
        return new ControlTemplate(typeof(System.Windows.Controls.Button)) { VisualTree = holder };
    }

    /// <summary>"3 devices connected  ·  Keep Awake until 5:00 pm", with Paused in orange.</summary>
    private static void FillStatus(TextBlock block, HomeStatus.Line line)
    {
        block.Inlines.Clear();
        block.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Secondary);
        if (line.Parts.Count == 0)
        {
            block.Inlines.Add(new System.Windows.Documents.Run("Nothing on yet"));
            return;
        }
        for (var i = 0; i < line.Parts.Count; i++)
        {
            if (i > 0)
            {
                var sep = new System.Windows.Documents.Run("  ·  ");
                sep.SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty, PerchTheme.Tertiary);
                block.Inlines.Add(sep);
            }
            var run = new System.Windows.Documents.Run(line.Parts[i]);
            if (i == 0 && line.Paused) run.SetResourceReference(System.Windows.Documents.TextElement.ForegroundProperty, PerchTheme.Warning);
            block.Inlines.Add(run);
        }
    }

    /// <summary>The app's own icon at a size, or a plain symbol if it cannot be read.</summary>
    private static FrameworkElement AppMark(double size)
    {
        try
        {
            var path = Environment.ProcessPath;
            if (path != null)
            {
                using var icon = System.Drawing.Icon.ExtractAssociatedIcon(path);
                if (icon != null)
                {
                    var source = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(icon.Handle, Int32Rect.Empty, System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
                    source.Freeze();
                    var image = new System.Windows.Controls.Image { Source = source, Width = size, Height = size, Stretch = Stretch.Uniform };
                    RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
                    return image;
                }
            }
        }
        catch (Exception e) { Log.Warn("Home: the app icon could not be read: " + e.Message); }
        var fallback = new SymbolIcon(SymbolRegular.Sparkle24) { FontSize = size * 0.7, Width = size, Height = size };
        fallback.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Accent);
        return fallback;
    }

    // ---------------------------------------------------------------- state

    private static AutomationState? SafeSnapshot(WindowsAutomationHost host)
    {
        try { return host.SnapshotNow(); }
        catch (Exception e) { Log.Warn("Home: could not read the state: " + e.Message); return null; }
    }

    /// <summary>Whether a device is connected now (its status chip is green).</summary>
    internal static bool Connected(DeviceInfo d) => d.Tone == StatusTone.Good;

    private static readonly Regex Battery = new(@"(\d{1,3})\s*%\s*(charging|battery)?", RegexOptions.Compiled | RegexOptions.IgnoreCase);

    /// <summary>A device as Home sees it. A Logitech device says its battery in its second line ("Bluetooth, 82% battery").</summary>
    internal static HomeHubs.Device HomeDevice(DeviceInfo d)
    {
        int? battery = null; var charging = false;
        if (!string.IsNullOrEmpty(d.Subtitle) && Battery.Match(d.Subtitle) is { Success: true } m && int.TryParse(m.Groups[1].Value, out var pct) && pct is >= 0 and <= 100)
        {
            battery = pct;
            charging = string.Equals(m.Groups[2].Value, "charging", StringComparison.OrdinalIgnoreCase);
        }
        return new HomeHubs.Device(d.Kind, d.Title, Connected(d), battery, charging);
    }

    // ---------------------------------------------------------------- doing things

    /// <summary>
    /// Runs the tile's command, and shows a spinner on it at once. A switch keeps the spinner until the state flips (Keep Awake starting, the camera
    /// starting) or four seconds have passed; an action that only does something keeps it a moment (a workspace, while it runs). Never less than a
    /// quarter of a second, so it does not flicker.
    /// </summary>
    private void RunTile(HomeUi.Tile tile, WindowsAutomationHost automation)
    {
        var action = tile.Action;
        if (!working.Add(action.Id)) return;
        var before = HomeCatalog.State(action, SafeSnapshot(automation));
        tile.Apply(before.On, before.Line, true);
        var result = automation.RunNow(action.ToInvocation());
        if (!result.Ok)
        {
            working.Remove(action.Id);
            ToastCenter.Show(result.Error ?? "That did not work.", SymbolRegular.Warning24);
            refresh?.Invoke();
            return;
        }
        var wasOn = before.On;
        var started = DateTime.UtcNow;
        var poll = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(100) };
        poll.Tick += (_, _) =>
        {
            var elapsed = (DateTime.UtcNow - started).TotalSeconds;
            if (elapsed < PerchMotionTokens.MinimumWorkingSeconds) return;
            var done = elapsed >= 4;
            if (!done)
            {
                if (action.Kind == HomeActionKind.Toggle) done = HomeCatalog.State(action, SafeSnapshot(automation)).On != wasOn;
                else if (HomeCatalog.IsWorkspaceId(action.Id)) done = elapsed > 1.2;
                else done = elapsed > 0.6;
            }
            if (!done) return;
            poll.Stop();
            working.Remove(action.Id);
            refresh?.Invoke();
        };
        poll.Start();
        refresh?.Invoke();
    }

    /// <summary>A chip on the Presenting row opens the page for that tool.</summary>
    private static Action? ToolAction(PageContext ctx, HomeHubs.Chip chip)
    {
        (string Page, string? Anchor)? target = chip.Id switch
        {
            "Cursor Ring" => ("pointer.shared.effects", null),
            "Keystrokes" => ("pointer.shared.keystrokes", null),
            "Keep Awake" => ("pointer.shared.keepawake", null),
            "Desktop" => ("pointer.shared.desktop", null),
            "Focus Dim" => ("pointer.shared.desktop", "dim.toggle"),
            "Hide Desktop" => ("pointer.shared.desktop", "desktop.hide"),
            "Mirror" => ("pointer.shared.mirror", null),
            "Workspaces" => ("pointer.shared.workspaces", null),
            "Effects" => ("pointer.shared.effects", null),
            "Zoom and Draw" => ("pointer.shared.zoomdraw", null),
            "Teleprompter" => ("pointer.shared.teleprompter", null),
            "Talk Timer" => ("pointer.shared.talktimer", null),
            "Scenes" => ("pointer.shared.scenes", null),
            "Audio" => ("pointer.shared.audio", null),
            "Desk KVM" => ("pointer.shared.deskkvm", null),
            "Pointer" => ("pointer.shared.speed", null),
            "Wheel" => ("pointer.shared.wheel", null),
            "Pointer tools" => ("pointer.shared.tools", null),
            "Keyboard" => ("pointer.shared.keyboard", null),
            "Macros" => ("macros", null),
            "Automation" => ("automation", null),
            "Backup" => ("sync.backup", null),
            "Settings" => ("general", null),
            "Cursor Wrap" or "Auto Hide" => ("pointer.shared.tools", null),
            "Find my pointer" => ("pointer.shared.tools", "find.toggle"),
            "Always On Top" => ("pointer.shared.alwaysontop", null),
            _ => null,
        };
        if (target is not { } t) return null;
        return () => { if (t.Anchor != null && ctx.NavigateToAnchor != null) ctx.NavigateToAnchor(t.Page, t.Anchor); else ctx.Navigate(t.Page); };
    }

    private Action? DeviceAction(IReadOnlyList<DeviceInfo> devices, HomeHubs.Chip chip)
    {
        var device = devices.FirstOrDefault(d => d.Kind == chip.Id);
        return device == null ? null : () => select(device);
    }
}
