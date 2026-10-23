using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;

namespace Perch.Windows.Pages;

/// <summary>
/// Home: three hubs (Presenting, Shared settings, Your devices) with a line on what each is doing, a row of quick switches for the things you flip
/// all day, and a small Pause control. Choosing a hub opens its page; a connected device can be opened straight from its line on the card.
/// </summary>
internal sealed class HomePage : PerchPage
{
    private readonly FeatureHost features;
    private readonly Action<DeviceInfo> select;
    private DispatcherTimer? timer;
    private Action? refresh;
    private DeviceNoticePanel? notices;

    public HomePage(FeatureHost features, Action<DeviceInfo> select) { this.features = features; this.select = select; }

    public override string Id => "home";
    public override string Title => "Home";
    public override SymbolRegular Icon => SymbolRegular.Home24;

    public override FrameworkElement Build(PageContext ctx)
    {
        var host = ctx.Host;
        var content = new List<UIElement>();

        // Pause sits at the top right of the title, small and apart from the switches.
        var pause = new Wpf.Ui.Controls.Button { Appearance = ControlAppearance.Transparent, Padding = new Thickness(8, 4, 8, 4), VerticalAlignment = VerticalAlignment.Top, HorizontalAlignment = HorizontalAlignment.Right };
        pause.Click += (_, _) => { host.SetPaused(!host.IsPaused); refresh?.Invoke(); };
        var header = new Grid();
        header.Children.Add(Ui.PageHeader("Perch", "Your devices, your presenting tools and the settings they share."));
        header.Children.Add(pause);
        content.Add(header);

        var elecom = ((Engine.PerchEngine)host).ElecomStatus;
        if (elecom.Contains("Mouse Assistant is running"))
            content.Add(Ui.Notice(elecom, StatusTone.Warning));

        // A new mouse or keyboard that wants a decision: shown here so it is not missed, and gone when there is none.
        notices = new DeviceNoticePanel(select);
        content.Add(notices.Root);

        // Quick switches: one click, no page.
        var switches = new WrapPanel { Margin = new Thickness(0, 0, 0, 14) };
        var pills = new List<(Border Pill, System.Windows.Controls.TextBlock Label, Func<bool> On)>();
        void Switch(string title, SymbolRegular symbol, Func<bool> on, Action toggle)
        {
            var label = new System.Windows.Controls.TextBlock { Text = title, FontSize = 13, VerticalAlignment = VerticalAlignment.Center };
            var icon = new SymbolIcon(symbol) { FontSize = 15, Margin = new Thickness(0, 0, 7, 0), VerticalAlignment = VerticalAlignment.Center };
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            row.Children.Add(icon); row.Children.Add(label);
            var pill = new Border { CornerRadius = new CornerRadius(18), Padding = new Thickness(13, 7, 13, 7), Margin = new Thickness(0, 0, 8, 8), Child = row, Cursor = System.Windows.Input.Cursors.Hand, Focusable = true, FocusVisualStyle = null };
            pill.MouseLeftButtonUp += (_, _) => { toggle(); refresh?.Invoke(); };
            pill.KeyDown += (_, e) => { if (e.Key is System.Windows.Input.Key.Enter or System.Windows.Input.Key.Space) { e.Handled = true; toggle(); refresh?.Invoke(); } };
            switches.Children.Add(pill);
            pills.Add((pill, label, on));
            System.Windows.Automation.AutomationProperties.SetName(pill, title);
        }
        Switch("Keep Awake", SymbolRegular.WeatherSunny24, () => PointerFeature.KeepAwakeOn, PointerFeature.ToggleKeepAwake);
        Switch("Focus Dim", SymbolRegular.WeatherMoon24, () => PointerFeature.FocusDimOn, PointerFeature.ToggleFocusDim);
        Switch("Hide Desktop", SymbolRegular.Desktop24, () => PointerFeature.DesktopHidden, PointerFeature.ToggleHideDesktop);
        Switch("Mirror", SymbolRegular.Video24, () => PointerFeature.MirrorOn, PointerFeature.ToggleMirror);
        Switch("Keystrokes", SymbolRegular.Keyboard24, () => PointerFeature.KeystrokesOn, PointerFeature.ToggleKeystrokes);
        Switch("Cursor Ring", SymbolRegular.Circle24, () => PointerFeature.CursorRingOn, PointerFeature.ToggleCursorRing);
        Switch("Cursor Wrap", SymbolRegular.ArrowRepeatAll24, () => PointerFeature.CursorWrapOn, PointerFeature.ToggleCursorWrap);
        Switch("Auto Hide", SymbolRegular.EyeOff24, () => PointerFeature.AutoHideCursorOn, PointerFeature.ToggleAutoHideCursor);
        // On means a window is pinned: clicking lets them all go, or pins the window you were using (the last one in front before Perch).
        Switch("Always On Top", SymbolRegular.Pin24, () => PointerFeature.AlwaysOnTopOn, () => { if (PointerFeature.AlwaysOnTopOn) PointerFeature.UnpinAll(); else PointerFeature.ToggleAlwaysOnTop(); });
        content.Add(switches);

        // The three hubs.
        var presentingStatus = Ui.Text("", 13);
        var sharedStatus = Ui.Text("", 13);
        var devicesStatus = Ui.Text("", 13);
        var devicesList = new StackPanel();
        var cards = new WrapPanel();
        cards.Children.Add(HubCard("Presenting", SymbolRegular.Sparkle24, presentingStatus, () => ctx.Navigate(HubPage.Presenting),
            Ui.Text("Effects, Keystrokes, Keep Awake, Desktop, Mirror, Pointer tools, Always On Top, Workspaces, Zoom and Draw", 12, null, secondary: true)));
        cards.Children.Add(HubCard("Shared settings", SymbolRegular.Options24, sharedStatus, () => ctx.Navigate(HubPage.Shared),
            Ui.Text("Pointer, wheel, macros, automation, backup", 12, null, secondary: true)));
        cards.Children.Add(HubCard("Your devices", SymbolRegular.Cursor24, devicesStatus, () => ctx.Navigate(HubPage.Devices), devicesList));
        content.Add(cards);

        void Refresh()
        {
            foreach (var (pill, label, on) in pills)
            {
                var isOn = on();
                pill.SetResourceReference(Border.BackgroundProperty, isOn ? "AccentFillColorDefaultBrush" : "ControlFillColorSecondaryBrush");
                label.SetResourceReference(System.Windows.Controls.TextBlock.ForegroundProperty, isOn ? "TextOnAccentFillColorPrimaryBrush" : "TextFillColorPrimaryBrush");
                label.FontWeight = isOn ? FontWeights.SemiBold : FontWeights.Normal;
                System.Windows.Automation.AutomationProperties.SetHelpText(pill, isOn ? "On. Click to switch off." : "Off. Click to switch on.");
            }
            var paused = host.IsPaused;
            pause.Content = paused ? "Resume Perch" : "Pause";
            pause.Icon = new SymbolIcon(paused ? SymbolRegular.Play24 : SymbolRegular.Pause24) { FontSize = 14 };
            pause.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, paused ? "SystemFillColorCautionBrush" : "TextFillColorSecondaryBrush");
            pause.ToolTip = paused ? "Perch is paused: no button remaps or effects. Click to resume." : "Pause every button remap and effect for a moment.";

            presentingStatus.Text = PresentingStatus();
            var macros = Perch.Macros.Core.MacroStore.Read(host.Config).Count;
            sharedStatus.Text = $"{macros} macro{(macros == 1 ? "" : "s")} · Automation {(AppearanceSettings.AutomationEnabled ? "on" : "off")}";

            var devices = features.Devices();
            notices?.Update(devices);
            var connected = devices.Where(Connected).OrderBy(d => d.Class).ThenBy(d => d.Title).ToList();
            var away = devices.Count - connected.Count;
            devicesStatus.Text = devices.Count == 0 ? "No devices yet" : $"{connected.Count} connected" + (away > 0 ? $", {away} not connected" : "");
            devicesList.Children.Clear();
            if (connected.Count == 0) devicesList.Children.Add(Ui.Text("Mice, keyboards and the touchpad", 12, null, secondary: true));
            foreach (var d in connected.Take(4))
            {
                var open = new Wpf.Ui.Controls.Button
                {
                    Content = d.Title, Appearance = ControlAppearance.Transparent, Padding = new Thickness(0, 2, 0, 2), HorizontalAlignment = HorizontalAlignment.Left,
                    Icon = new SymbolIcon(d.Class == DeviceClass.Keyboard ? SymbolRegular.Keyboard24 : SymbolRegular.Cursor24) { FontSize = 14 },
                };
                System.Windows.Automation.AutomationProperties.SetName(open, "Open " + d.Title);
                var device = d;
                open.Click += (_, _) => select(device);
                devicesList.Children.Add(open);
            }
            if (connected.Count > 4) devicesList.Children.Add(Ui.Text($"and {connected.Count - 4} more", 12, null, secondary: true));
        }

        refresh = Refresh;
        Refresh();
        timer?.Stop();
        timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        timer.Tick += (_, _) => { try { Refresh(); } catch (Exception e) { Log.Warn("Home refresh: " + e.Message); } };
        timer.Start();

        return Ui.ScrollPage(new Border(), content.ToArray());
    }

    public override void Closed()
    {
        timer?.Stop(); timer = null; refresh = null; notices = null;
    }

    /// <summary>Whether a device is connected now (its status chip is green).</summary>
    internal static bool Connected(DeviceInfo d) => d.Tone == StatusTone.Good;

    internal static string PresentingStatus()
    {
        var on = new[]
        {
            ("Keep Awake", PointerFeature.KeepAwakeOn), ("Focus Dim", PointerFeature.FocusDimOn), ("Hide Desktop", PointerFeature.DesktopHidden),
            ("Mirror", PointerFeature.MirrorOn), ("Keystrokes", PointerFeature.KeystrokesOn), ("Cursor ring", PointerFeature.CursorRingOn),
            ("Cursor Wrap", PointerFeature.CursorWrapOn), ("Auto Hide Cursor", PointerFeature.AutoHideCursorOn), ("Spotlight", PointerFeature.SpotlightOn),
            ("Always On Top", PointerFeature.AlwaysOnTopOn), ("Break timer", PointerFeature.BreakRunning),
        }.Where(x => x.Item2).Select(x => x.Item1).ToList();
        return on.Count == 0 ? "Nothing on right now" : string.Join(", ", on) + (on.Count == 1 ? " is on" : " are on");
    }

    /// <summary>One of the three big cards: what it holds and what it is doing right now.</summary>
    private static FrameworkElement HubCard(string title, SymbolRegular symbol, System.Windows.Controls.TextBlock status, Action open, UIElement extra)
    {
        var head = new Grid();
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var icon = new SymbolIcon(symbol) { FontSize = 26, Margin = new Thickness(0, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
        var name = Ui.Text(title, 18, FontWeights.SemiBold, wrap: false);
        name.VerticalAlignment = VerticalAlignment.Center;
        var chevron = new SymbolIcon(SymbolRegular.ChevronRight24) { FontSize = 14, VerticalAlignment = VerticalAlignment.Center };
        chevron.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, "TextFillColorTertiaryBrush");
        Grid.SetColumn(icon, 0); Grid.SetColumn(name, 1); Grid.SetColumn(chevron, 2);
        head.Children.Add(icon); head.Children.Add(name); head.Children.Add(chevron);

        status.Margin = new Thickness(0, 12, 0, 6);
        var stack = new StackPanel();
        stack.Children.Add(head); stack.Children.Add(status); stack.Children.Add(extra);
        var card = Ui.Card(stack, 18);
        card.Width = 310; card.MinHeight = 150;
        card.Margin = new Thickness(0, 0, 16, 16);
        card.Cursor = System.Windows.Input.Cursors.Hand;
        card.MouseLeftButtonUp += (_, _) => open();
        card.Focusable = true;
        card.FocusVisualStyle = null;
        System.Windows.Automation.AutomationProperties.SetName(card, title);
        card.KeyDown += (_, e) => { if (e.Key is System.Windows.Input.Key.Enter or System.Windows.Input.Key.Space) { e.Handled = true; open(); } };
        card.GotKeyboardFocus += (_, _) => card.BorderThickness = new Thickness(2);
        card.LostKeyboardFocus += (_, _) => card.BorderThickness = new Thickness(1);
        return card;
    }
}

/// <summary>A hub's page: its title, a way back to Home, and a grid of tiles (or, for Your devices, the device cards).</summary>
internal sealed class HubPage : PerchPage
{
    public const string Presenting = "hub.presenting", Shared = "hub.shared", Devices = "hub.devices";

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
        if (hidden > 0) ignoredLink.Content = Perch.Core.Devices.DeviceNoticeText.IgnoredLink(hidden);
    }

    public override void Closed() { topTimer?.Stop(); topTimer = null; notices = null; devicesTop = null; ignoredLink = null; }

    /// <summary>The name a tool page's way-back button shows for a hub.</summary>
    public static string NameOf(string hubId) => hubId switch { Presenting => "Presenting", Shared => "Shared settings", Devices => "Your devices", _ => "Home" };

    /// <summary>The three hub pages.</summary>
    public static IEnumerable<HubPage> All(FeatureHost features, Action<DeviceInfo> select)
    {
        yield return new HubPage(Presenting, "Presenting", "Effects and tools for showing your screen: the cursor ring, key caps, Keep Awake, Hide Desktop, Focus Dim, Mirror, the pointer tools (Cursor Wrap, Auto Hide Cursor, spotlight and Mouse Jump), Always On Top, Workspaces, and Zoom and Draw.", features, select);
        yield return new HubPage(Shared, "Shared settings", "Change things here once, then adjust any device on its own pages.", features, select);
        yield return new HubPage(Devices, "Your devices", "Choose a device to change its settings, buttons and effects.", features, select);
    }

    public override FrameworkElement Build(PageContext ctx)
    {
        var header = new Grid();
        header.Children.Add(Ui.PageHeader(title, detail));
        var home = Ui.ButtonFor("Home", () => ctx.Navigate("home"), SymbolRegular.Home24);
        home.HorizontalAlignment = HorizontalAlignment.Right; home.VerticalAlignment = VerticalAlignment.Top;
        header.Children.Add(home);

        var content = new List<UIElement> { header };
        switch (id)
        {
            case Presenting:
                content.Add(Tiles(ctx,
                    ("Effects", "Spotlight, magnifier and the cursor ring", SymbolRegular.Sparkle24, "pointer.shared.effects"),
                    ("Keystrokes", "Key caps on screen and keyboard sounds", SymbolRegular.Keyboard24, "pointer.shared.keystrokes"),
                    ("Keep Awake", "Stop the PC sleeping, for a time or until you say", SymbolRegular.WeatherSunny24, "pointer.shared.keepawake"),
                    ("Desktop", "Hide the icons, and dim all but the active window", SymbolRegular.Desktop24, "pointer.shared.desktop"),
                    ("Mirror", "Your camera in a small window over everything", SymbolRegular.Video24, "pointer.shared.mirror"),
                    ("Pointer tools", "Wrap the pointer, hide it, spotlight it, jump between displays", SymbolRegular.CursorClick24, "pointer.shared.tools"),
                    ("Always On Top", "Keep a window above all the others", SymbolRegular.Pin24, "pointer.shared.alwaysontop"),
                    ("Workspaces", "Open a set of apps and put their windows in place with one click", SymbolRegular.AppsListDetail24, "pointer.shared.workspaces"),
                    ("Zoom and Draw", "Freeze and zoom the screen, draw on it, and a break timer", SymbolRegular.ZoomIn24, "pointer.shared.zoomdraw")));
                break;
            case Shared:
                content.Add(Tiles(ctx,
                    ("Pointer speed", "How fast the pointer goes when slowed", SymbolRegular.CursorHover24, "pointer.shared.speed"),
                    ("Wheel and scrolling", "Direction, smooth scrolling and ball scroll", SymbolRegular.ArrowSort24, "pointer.shared.wheel"),
                    ("Macros", "Lists of keys, text and clicks a button can play", SymbolRegular.RecordStop24, "macros"),
                    ("Key Tester", "See every key you press, held keys, repeat and chatter", SymbolRegular.KeyboardLayoutFloat24, "keyboards.keytester"),
                    ("Typing Test", "Speed, accuracy and the keys you miss", SymbolRegular.TextFont24, "keyboards.typing"),
                    ("Automation", "Stream Deck, Power Automate, scripts and links", SymbolRegular.Flash24, "automation"),
                    ("Backup and sync", "Back up, and keep your PCs and Macs in step", SymbolRegular.ArrowSync24, "sync.backup"),
                    ("Perch settings", "Startup, appearance and permissions", SymbolRegular.Settings24, "general")));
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
                break;
        }
        return Ui.ScrollPage(new Border(), content.ToArray());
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
        if (connected.Count > 0) { yield return Ui.Text("Connected", 16, FontWeights.SemiBold).WithMargin(2, 4, 0, 8); yield return Cards(connected); }
        if (away.Count > 0) { yield return Ui.Text("Not connected", 16, FontWeights.SemiBold).WithMargin(2, 8, 0, 8); yield return Cards(away); }
    }

    private FrameworkElement Cards(IEnumerable<DeviceInfo> devices)
    {
        var wrap = new WrapPanel();
        foreach (var d in devices) wrap.Children.Add(DeviceCard(d));
        return wrap;
    }

    private FrameworkElement Tiles(PageContext ctx, params (string Title, string Detail, SymbolRegular Symbol, string Page)[] tiles)
    {
        var wrap = new WrapPanel();
        foreach (var (t, d, s, page) in tiles)
        {
            if (!Known(page)) continue;
            wrap.Children.Add(Tile(t, d, s, () => ctx.Navigate(page)));
        }
        return wrap;
    }

    /// <summary>Whether a page exists in this build (a feature can fail to start).</summary>
    private bool Known(string page) => page is "general" or "automation" || features.GlobalPages().Any(p => p.Id == page);

    private static FrameworkElement Tile(string title, string detail, SymbolRegular symbol, Action open)
    {
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Ui.Text(title, 14, FontWeights.SemiBold, wrap: false));
        text.Children.Add(Ui.Text(detail, 12, null, secondary: true).WithMargin(0, 2, 0, 0));
        var icon = new SymbolIcon(symbol) { FontSize = 22, Margin = new Thickness(0, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(icon); row.Children.Add(text);
        var card = Ui.Card(row, 14);
        card.Width = 330; card.Height = 80;
        card.Margin = new Thickness(0, 0, 14, 14);
        card.Cursor = System.Windows.Input.Cursors.Hand;
        card.MouseLeftButtonUp += (_, _) => open();
        card.Focusable = true;
        card.FocusVisualStyle = null;
        System.Windows.Automation.AutomationProperties.SetName(card, title + ". " + detail);
        card.KeyDown += (_, e) => { if (e.Key is System.Windows.Input.Key.Enter or System.Windows.Input.Key.Space) { e.Handled = true; open(); } };
        return card;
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
            stack.Children.Add(new System.Windows.Controls.Image { Source = photo, Height = 110, HorizontalAlignment = HorizontalAlignment.Left, Stretch = Stretch.Uniform });
        }
        else
        {
            var icon = new SymbolIcon(d.Class == DeviceClass.Keyboard ? SymbolRegular.Keyboard24 : SymbolRegular.Cursor24) { FontSize = 30 };
            icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, "TextFillColorSecondaryBrush");
            stack.Children.Add(icon);
        }
        stack.Children.Add(Ui.Text(d.Title, 16, FontWeights.SemiBold).WithMargin(0, 10, 0, 0));
        if (!string.IsNullOrEmpty(d.Subtitle)) stack.Children.Add(Ui.Text(d.Subtitle!, 12, null, secondary: true).WithMargin(0, 2, 0, 0));
        stack.Children.Add(Ui.Chip(d.Status, d.Tone).WithMargin(0, 10, 0, 0));
        var card = Ui.Card(stack, 18);
        card.Margin = new Thickness(0, 0, 14, 14);
        card.Cursor = System.Windows.Input.Cursors.Hand;
        card.MouseLeftButtonUp += (_, _) => select(d);
        card.Focusable = true;
        card.FocusVisualStyle = null;
        System.Windows.Automation.AutomationProperties.SetName(card, d.Title + ", " + d.Status);
        card.KeyDown += (_, e) =>
        {
            if (e.Key is System.Windows.Input.Key.Enter or System.Windows.Input.Key.Space) { e.Handled = true; select(d); }
        };
        card.GotKeyboardFocus += (_, _) => card.BorderThickness = new Thickness(2);
        card.LostKeyboardFocus += (_, _) => card.BorderThickness = new Thickness(1);
        return card;
    }
}
