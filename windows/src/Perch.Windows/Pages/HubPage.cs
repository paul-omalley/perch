using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Core.Design;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

/// <summary>
/// A hub's page: its title, and a grid of tiles (or, for Your devices, the device cards), under quiet headings where there are many, as on the Mac.
/// Hide Desktop and Focus Dim are two tiles, each opening the one page at its own section. The way back is the shell's: it says where it goes and Alt+Left does the same.
/// </summary>
internal sealed class HubPage : PerchPage
{
    public const string Presenting = ShellLayout.PresentingHub, Devices = ShellLayout.DevicesHub, Input = ShellLayout.InputHub,
        Desktop = ShellLayout.DesktopHub, Media = ShellLayout.MediaHub, Perch = ShellLayout.PerchHub;

    /// <summary>The hubs in the order Home lists them (and Ctrl+1 to Ctrl+6 open them).</summary>
    public static readonly IReadOnlyList<(string Id, string Name, string Detail)> Groups = new[]
    {
        (Devices, "Your devices", "Choose a device to change its settings, buttons and effects."),
        (Input, "Mouse & keyboard", "What every mouse and keyboard starts from, and tools to check them."),
        (Presenting, "Presenting", "Tools for showing your screen."),
        (Desktop, "Desktop & windows", "Arrange windows, tidy the desktop and keep the PC awake."),
        (Media, "Sound & displays", "Speakers, microphones and monitors."),
        (Perch, "Perch", "Automation, backup and Perch's own settings."),
    };

    private readonly string id, title, detail;
    private readonly FeatureHost features;
    private readonly Action<DeviceInfo> select;

    public HubPage(string id, string title, string detail, FeatureHost features, Action<DeviceInfo> select)
    {
        this.id = id; this.title = title; this.detail = detail; this.features = features; this.select = select;
    }

    private DeviceNoticePanel? notices;
    private StackPanel? devicesTop;
    private Wpf.Ui.Controls.Button? ignoredLink;
    private DispatcherTimer? topTimer;

    public override string Id => id;
    public override string Title => title;
    public override SymbolRegular Icon => SymbolRegular.Home24;

    /// <summary>Keep the new-device prompts and the "ignored devices: offer again" link at the top of Your devices up to date.</summary>
    private void RefreshTop()
    {
        notices?.Update(features.Devices());
        if (ignoredLink == null) return;
        var hidden = features.HiddenDeviceCount();
        ignoredLink.Visibility = hidden > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (hidden > 0) ignoredLink.Content = global::Perch.Core.Devices.DeviceNoticeText.IgnoredLink(hidden);
    }

    public override void Closed() { topTimer?.Stop(); topTimer = null; notices = null; devicesTop = null; ignoredLink = null; }

    /// <summary>The name a tool page's way-back button shows for a hub.</summary>
    public static string NameOf(string hubId) => Groups.FirstOrDefault(g => g.Id == hubId).Name ?? "Home";

    /// <summary>The hub pages.</summary>
    public static IEnumerable<HubPage> All(FeatureHost features, Action<DeviceInfo> select) =>
        Groups.Select(g => new HubPage(g.Id, g.Name, g.Detail, features, select));

    private sealed record TileSpec(string Title, string Detail, SymbolRegular Symbol, string Page, string? Anchor = null);

    public override FrameworkElement Build(PageContext ctx)
    {
        var content = new List<UIElement>();
        switch (id)
        {
            case Input:
                content.AddRange(Group(ctx, "Pointer",
                    new TileSpec("Pointer speed", "How fast the pointer goes when slowed", SymbolRegular.CursorHover24, "pointer.shared.speed"),
                    new TileSpec("Wheel and scrolling", "Direction, smooth scrolling and ball scroll", SymbolRegular.ArrowSort24, "pointer.shared.wheel"),
                    new TileSpec("Pointer tools", "Wrap the pointer, hide it when it rests, jump between displays", SymbolRegular.CursorClick24, "pointer.shared.tools"),
                    new TileSpec("Find my pointer", "Double tap a key to light up the pointer", SymbolRegular.Flashlight24, "pointer.shared.tools", "find.toggle")));
                content.AddRange(Group(ctx, "Keys",
                    new TileSpec("Keyboard", "Make a key into Hyper: Ctrl, Alt, Win and Shift held together", SymbolRegular.Keyboard24, "pointer.shared.keyboard"),
                    new TileSpec("Macros", "Lists of keys, text and clicks a button can play", SymbolRegular.RecordStop24, "macros"),
                    new TileSpec("Key Tester", "See every key you press, held keys, repeat and chatter", SymbolRegular.KeyboardLayoutFloat24, "keyboards.keytester"),
                    new TileSpec("Typing Test", "Speed, accuracy and the keys you miss", SymbolRegular.TextFont24, "keyboards.typing")));
                break;
            case Presenting:
                content.AddRange(Group(ctx, "Screen tools",
                    new TileSpec("Effects", "Spotlight, magnifier and the cursor ring", SymbolRegular.Sparkle24, "pointer.shared.effects"),
                    new TileSpec("Zoom and Draw", "Freeze and zoom the screen, draw on it, and a break timer", SymbolRegular.ZoomIn24, "pointer.shared.zoomdraw"),
                    new TileSpec("Teleprompter", "Floating script reader with Pace, Manual and local Voice follow", SymbolRegular.TextAlignJustifyLow24, "pointer.shared.teleprompter"),
                    new TileSpec("Talk Timer", "Countdown timer with haptic pacing cues and a private pill", SymbolRegular.Timer24, "pointer.shared.talktimer")));
                content.AddRange(Group(ctx, "Camera, keys and setups",
                    new TileSpec("Mirror", "Your camera in a small window over everything", SymbolRegular.Video24, "pointer.shared.mirror"),
                    new TileSpec("Keystrokes", "Key caps on screen and keyboard sounds", SymbolRegular.Keyboard24, "pointer.shared.keystrokes"),
                    new TileSpec("Scenes", "Reversible bundles of presenting tools, audio and a workspace", SymbolRegular.Sparkle24, "pointer.shared.scenes")));
                break;
            case Desktop:
                content.AddRange(Group(ctx, "Windows",
                    new TileSpec("Workspaces", "Open a set of apps and put their windows in place with one click", SymbolRegular.AppsListDetail24, "pointer.shared.workspaces"),
                    new TileSpec("Always On Top", "Keep a window above all the others", SymbolRegular.Pin24, "pointer.shared.alwaysontop")));
                content.AddRange(Group(ctx, "Screen and power",
                    new TileSpec("Hide Desktop", "Hide the desktop icons for a clean screen", SymbolRegular.Desktop24, "pointer.shared.desktop", "desktop.hide"),
                    new TileSpec("Focus Dim", "Dim all but the window you are working in", SymbolRegular.WeatherMoon24, "pointer.shared.desktop", "dim.toggle"),
                    new TileSpec("Keep Awake", "Stop the PC sleeping, for a time or until you say", SymbolRegular.WeatherSunny24, "pointer.shared.keepawake")));
                break;
            case Media:
                content.AddRange(Group(ctx, null,
                    new TileSpec("Audio", "Switch speakers and microphones, hide unused devices, and keep muted devices muted", SymbolRegular.Speaker224, "pointer.shared.audio"),
                    new TileSpec("Desk KVM", "Monitor brightness, contrast, input switching and opt-in Easy-Switch", SymbolRegular.DualScreen24, "pointer.shared.deskkvm")));
                break;
            case Perch:
                content.AddRange(Group(ctx, null,
                    new TileSpec("Automation", "Stream Deck, Power Automate, scripts and links", SymbolRegular.Flash24, "automation"),
                    new TileSpec("Backup and sync", "Back up, and keep your PCs and Macs in step", SymbolRegular.ArrowSync24, "sync.backup"),
                    new TileSpec("Perch Settings", "Startup, appearance and the files Perch keeps", SymbolRegular.Settings24, "general")));
                break;
            default:
                devicesTop = new StackPanel();
                notices = new DeviceNoticePanel(select);
                devicesTop.Children.Add(notices.Root);
                ignoredLink = new Wpf.Ui.Controls.Button { Appearance = ControlAppearance.Transparent, Padding = new Thickness(2, 2, 8, 2), HorizontalAlignment = HorizontalAlignment.Left, Visibility = Visibility.Collapsed, Margin = new Thickness(0, 0, 0, 8) };
                ignoredLink.Click += (_, _) => { features.ShowHiddenDevicesAgain(); RefreshTop(); };
                devicesTop.Children.Add(ignoredLink);
                content.Add(devicesTop);
                RefreshTop();
                topTimer?.Stop();
                topTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
                topTimer.Tick += (_, _) => { try { RefreshTop(); } catch (Exception e) { Log.Warn("Devices hub refresh: " + e.Message); } };
                topTimer.Start();
                content.AddRange(DeviceSections());
                // The two pages that are about devices as a whole (they used to be reached only from the old sidebar).
                content.AddRange(Group(ctx, "Manage",
                    new TileSpec("Logitech", "Receivers, devices and what they report", SymbolRegular.PlugConnected24, "logitech.overview"),
                    new TileSpec("Other mice", "Mice Perch has seen on this PC, to hide, show again or forget", SymbolRegular.Cursor24, "devices.mice")));
                break;
        }
        return Ui.ScrollPage(Ui.HubColumn, Ui.PageHeader(title, detail), content.ToArray());
    }

    private IEnumerable<UIElement> DeviceSections()
    {
        var devices = features.Devices().OrderBy(d => d.Class).ThenBy(d => d.Title).ToList();
        if (devices.Count == 0)
        {
            yield return Ui.Notice("No devices found yet. Plug in or wake a mouse or keyboard Perch supports and it will appear here.", StatusTone.Info);
            yield break;
        }
        var connected = devices.Where(HomePage.Connected).ToList();
        var away = devices.Where(d => !HomePage.Connected(d)).ToList();
        if (connected.Count > 0) { yield return Heading("Connected"); yield return Cards(connected); }
        if (away.Count > 0) { yield return Heading("Not connected"); yield return Cards(away); }
    }

    private static FrameworkElement Heading(string text)
    {
        var t = Ui.Text(text, PerchTypeScale.Headline.Size, FontWeights.SemiBold, wrap: false).WithMargin(2, 4, 0, 8);
        AutomationProperties.SetHeadingLevel(t, System.Windows.Automation.AutomationHeadingLevel.Level2);
        return t;
    }

    private FrameworkElement Cards(IEnumerable<DeviceInfo> devices)
    {
        var wrap = new WrapPanel();
        foreach (var d in devices) wrap.Children.Add(DeviceCard(d));
        return wrap;
    }

    /// <summary>A quiet heading and its tiles. Tiles that point at a page this build does not have are left out.</summary>
    private IEnumerable<UIElement> Group(PageContext ctx, string? heading, params TileSpec[] tiles)
    {
        var shown = tiles.Where(t => Known(t.Page)).ToList();
        if (shown.Count == 0) yield break;
        if (heading != null)
        {
            var h = Ui.Text(heading, PerchTypeScale.Caption.Size, FontWeights.SemiBold, secondary: true, wrap: false).WithMargin(2, 6, 0, 8);
            AutomationProperties.SetHeadingLevel(h, System.Windows.Automation.AutomationHeadingLevel.Level2);
            yield return h;
        }
        var grid = new AdaptiveGrid { MinTileWidth = 280, MaxTileWidth = 1000, MinTileHeight = 84, Spacing = 12, HorizontalAlignment = HorizontalAlignment.Stretch, Margin = new Thickness(0, 0, 0, 14) };
        foreach (var t in shown) grid.Children.Add(Tile(t, () => { if (t.Anchor != null && ctx.NavigateToAnchor != null) ctx.NavigateToAnchor(t.Page, t.Anchor); else ctx.Navigate(t.Page); }));
        yield return grid;
    }

    /// <summary>Whether a page exists in this build (a feature can fail to start).</summary>
    private bool Known(string page) => page is "general" or "automation" || features.GlobalPages().Any(p => p.Id == page);

    private static FrameworkElement Tile(TileSpec spec, Action open)
    {
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Ui.Text(spec.Title, PerchTypeScale.Headline.Size, FontWeights.SemiBold, wrap: false));
        var detail = Ui.Text(spec.Detail, PerchTypeScale.Callout.Size, null, secondary: true);
        detail.Margin = new Thickness(0, 2, 0, 0);
        text.Children.Add(detail);
        var icon = new SymbolIcon(spec.Symbol) { FontSize = 22, Margin = new Thickness(0, 0, 14, 0), VerticalAlignment = VerticalAlignment.Center };
        icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Accent);
        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(icon, 0); Grid.SetColumn(text, 1);
        row.Children.Add(icon); row.Children.Add(text);
        var button = new PressSurface { Radius = Ui.CardRadius, FillKey = PerchTheme.Card, EdgeKey = PerchTheme.Hairline, Content = row, Padding = new Thickness(16, 12, 16, 12) }
            .Describe(spec.Title + ". " + spec.Detail, "Opens it");
        button.VerticalContentAlignment = VerticalAlignment.Center;
        button.Click += (_, _) => open();
        return button;
    }

    private FrameworkElement DeviceCard(DeviceInfo d)
    {
        var stack = new StackPanel { Width = 240 };
        FrameworkElement? art = null;
        try { art = d.Art?.Invoke(110); } catch (Exception e) { Log.Warn($"Art for {d.Kind} failed: {e.Message}"); }
        var photo = art == null ? DeviceArt.For(d.Kind) : null;
        if (art != null)
        {
            art.HorizontalAlignment = HorizontalAlignment.Left;
            stack.Children.Add(art);
        }
        else if (photo != null)
        {
            stack.Children.Add(new System.Windows.Controls.Image { Source = photo, Height = 110, HorizontalAlignment = HorizontalAlignment.Left, Stretch = System.Windows.Media.Stretch.Uniform });
        }
        else
        {
            var icon = new SymbolIcon(d.Class == DeviceClass.Keyboard ? SymbolRegular.Keyboard24 : SymbolRegular.Cursor24) { FontSize = 30 };
            icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Secondary);
            stack.Children.Add(icon);
        }
        stack.Children.Add(Ui.Text(d.Title, PerchTypeScale.Title3.Size, FontWeights.SemiBold).WithMargin(0, 10, 0, 0));
        if (!string.IsNullOrEmpty(d.Subtitle)) stack.Children.Add(Ui.Text(d.Subtitle!, PerchTypeScale.Callout.Size, null, secondary: true).WithMargin(0, 2, 0, 0));
        stack.Children.Add(Ui.Chip(d.Status, d.Tone).WithMargin(0, 10, 0, 0));
        var card = new PressSurface { Radius = Ui.CardRadius, FillKey = PerchTheme.Card, EdgeKey = PerchTheme.Hairline, Content = stack, Padding = new Thickness(18), Margin = new Thickness(0, 0, 14, 14) }
            .Describe(d.Title + ", " + d.Status, "Opens this device's pages");
        card.VerticalContentAlignment = VerticalAlignment.Top;
        card.Click += (_, _) => select(d);
        return card;
    }
}
