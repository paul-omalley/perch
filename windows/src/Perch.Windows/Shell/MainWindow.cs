using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shell;
using Perch.Core.Design;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Engine;
using Perch.Windows.Pages;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Shell;

/// <summary>
/// The Perch window: a Mica backdrop and the page. The same shape as the Mac app's window: Home, the three hubs and every page that is not about one
/// device are full width, with the back button over the page; pick a device and a sidebar comes in with the way back, the device and that device's pages
/// (<see cref="ShellLayout"/> says when). The window can be narrow (it opens 1280 by 800 and shrinks to 640 by 520): under 860 pixels the device sidebar
/// folds into a drawer behind a menu button, and the pages stack what does not fit.
///
/// Navigation follows docs/design-system.md: every page has one title and one way back, named for where it goes (Home, Presenting, Shared settings, or
/// the page you came from), backed by a real history (<see cref="NavigationBackStack{TPlace}"/>); Alt+Left, Backspace (outside a text box) or the
/// mouse's back button go back; Ctrl+K opens Search; Ctrl+Alt+1, 2 and 3 open the three hubs; Alt+Home goes Home. A page change slides, and cross-fades
/// when Windows has animations off. The shell's own parts live in this file and in MainWindow.Navigation.cs.
/// </summary>
internal sealed partial class MainWindow : FluentWindow
{
    /// <summary>The window is narrow below this many pixels: the sidebar becomes a drawer.</summary>
    public const double NarrowWindow = ResponsiveLayout.SidebarFoldsBelow;
    private const double SidebarWidth = 280;

    private readonly PerchEngine engine;
    private readonly FeatureHost features;
    private readonly StackPanel sidebar = new() { Margin = new Thickness(10, 6, 10, 12) };
    private readonly ScrollViewer sideScroller;
    private readonly Grid pageHost = new() { ClipToBounds = true };
    private readonly Grid body = new();
    private readonly Grid overlay = new();
    private readonly Border drawerScrim = new() { Visibility = Visibility.Collapsed };
    private readonly Border drawer = new() { HorizontalAlignment = HorizontalAlignment.Left, Width = SidebarWidth, Visibility = Visibility.Collapsed };
    private readonly Dictionary<string, PerchPage> pages = new();
    private PerchPage? current;
    private readonly HashSet<PerchPage> built = new();
    private DeviceInfo? device;
    private string currentId = "home";
    private readonly Action refreshHandler;
    private bool narrow;
    private bool drawerOpen;

    // The bar over the title bar: menu (narrow only), search, Home.
    private readonly StackPanel toolbar = new() { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 150, 0) };
    private readonly Button menuButton = new() { Appearance = ControlAppearance.Transparent, Icon = new SymbolIcon(SymbolRegular.Navigation24) };
    private readonly Button searchButton = new() { Appearance = ControlAppearance.Transparent };
    private readonly Button homeButton = new() { Appearance = ControlAppearance.Transparent, Icon = new SymbolIcon(SymbolRegular.Home24), ToolTip = "Go to Home (Alt+Home)" };
    private readonly TextBlock searchHint = new() { Text = "Search", VerticalAlignment = VerticalAlignment.Center, FontSize = PerchTypeScale.Callout.Size };
    private readonly TextBlock searchKeys = new() { Text = "Ctrl+K", Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, FontSize = PerchTypeScale.Caption.Size };

    public MainWindow(PerchEngine engine, FeatureHost features)
    {
        this.engine = engine;
        this.features = features;
        Title = "Perch";
        var work = SystemParameters.WorkArea;
        Width = Math.Min(ResponsiveLayout.OpeningWidth, Math.Max(ResponsiveLayout.MinimumWindowWidth, work.Width - 40));
        Height = Math.Min(ResponsiveLayout.OpeningHeight, Math.Max(ResponsiveLayout.MinimumWindowHeight, work.Height - 40));
        MinWidth = ResponsiveLayout.MinimumWindowWidth; MinHeight = ResponsiveLayout.MinimumWindowHeight;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        WindowBackdropType = WindowBackdropType.None;
        ExtendsContentIntoTitleBar = true;

        var root = new Grid();
        root.SetResourceReference(Panel.BackgroundProperty, PerchTheme.Window);
        root.SetResourceReference(System.Windows.Documents.TextElement.FontFamilyProperty, PerchTheme.FontFamilyKey);
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var title = new TitleBar { Title = "Perch" };
        Grid.SetRow(title, 0);
        root.Children.Add(title);

        var titleStrip = new Border { Background = Brushes.Transparent, Margin = new Thickness(0, 0, 146, 0) };
        WindowChrome.SetIsHitTestVisibleInChrome(titleStrip, true);
        titleStrip.PreviewMouseLeftButtonDown += OnTitleStripMouseDown;
        Grid.SetRow(titleStrip, 0);
        Panel.SetZIndex(titleStrip, 2);
        root.Children.Add(titleStrip);

        BuildToolbar();
        Grid.SetRow(toolbar, 0);
        Panel.SetZIndex(toolbar, 5);
        root.Children.Add(toolbar);

        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0) });          // the device sidebar: 0 until a device page is open
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(body, 1);
        root.Children.Add(body);

        sideScroller = new ScrollViewer { Content = sidebar, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        Grid.SetColumn(sideScroller, 0);
        body.Children.Add(sideScroller);

        // The page sits on the Material window surface with a rounded top-left corner. Its first row is the way back.
        var surface = new Border { CornerRadius = new CornerRadius(12, 0, 0, 0), BorderThickness = new Thickness(1, 1, 0, 0), Child = BuildContentArea() };
        surface.SetResourceReference(Border.BackgroundProperty, PerchTheme.Window);
        surface.SetResourceReference(Border.BorderBrushProperty, PerchTheme.MatOutlineVariant);
        Grid.SetColumn(surface, 1);
        body.Children.Add(surface);

        // The layer over the body: the drawer (narrow), and the toasts. Search is added to it while it is open.
        BuildOverlay();
        Grid.SetRow(overlay, 1);
        root.Children.Add(overlay);
        Content = root;

        refreshHandler = OnDevicesChanged;
        features.DevicesChanged += refreshHandler;
        Closed += (_, _) => { features.DevicesChanged -= refreshHandler; current?.Closed(); };
        SizeChanged += (_, _) => ApplyWidth();
        PreviewKeyDown += OnPreviewKey;
        PreviewMouseDown += OnPreviewMouse;

        deviceSignature = string.Join("|", features.Devices().Select(d => d.Kind + "/" + d.Title)) + "#";
        statusSignature = string.Join("|", features.Devices().Select(d => d.Kind + "/" + d.Status + "/" + d.Tone));
        RebuildSidebar();
        Navigate("home");

        // "System" appearance follows Windows switching between light and dark while Perch is open.
        Loaded += (_, _) =>
        {
            ApplyWidth();
            if (AppearanceSettings.Mode == AppearanceMode.System) { try { Wpf.Ui.Appearance.SystemThemeWatcher.Watch(this); } catch (Exception e) { Log.Warn("Theme watcher: " + e.Message); } }
        };
    }

    // ---------------------------------------------------------------- the frame

    private readonly Grid backBar = new() { Visibility = Visibility.Collapsed };
    private PressSurface? backButton;
    private TextBlock? backLabel;
    /// <summary>The way back at the top of the device sidebar (built again with it).</summary>
    private PressSurface? sideBackButton;
    private TextBlock? sideBackLabel;

    /// <summary>The page area: the back bar on top, then the page (or two of them, for the length of a slide).</summary>
    private FrameworkElement BuildContentArea()
    {
        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var chevron = new SymbolIcon(SymbolRegular.ChevronLeft24) { FontSize = 14, Margin = new Thickness(0, 0, 4, 0), VerticalAlignment = VerticalAlignment.Center };
        chevron.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Accent);
        backLabel = new TextBlock { FontSize = PerchTypeScale.Callout.Size, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center };
        backLabel.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Accent);
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(chevron); row.Children.Add(backLabel);
        backButton = new PressSurface { Radius = 8, Content = row, Padding = new Thickness(8, 4, 10, 4), HorizontalAlignment = HorizontalAlignment.Left };
        backButton.Click += (_, _) => GoBack();
        backBar.Children.Add(backButton);
        backBar.Margin = new Thickness(16, 8, 0, 0);
        Grid.SetRow(backBar, 0);
        grid.Children.Add(backBar);

        Grid.SetRow(pageHost, 1);
        grid.Children.Add(pageHost);
        return grid;
    }

    private void OnTitleStripMouseDown(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is DependencyObject src && IsInteractiveAncestor(src)) return;
        if (e.ClickCount == 2)
        {
            var canMax = ResizeMode is ResizeMode.CanResize or ResizeMode.CanResizeWithGrip;
            if (Perch.Core.Design.Material.TitleBarDoubleClick.ToggleMaximize(WindowState == WindowState.Maximized, canMax, out var next))
            {
                WindowState = next ? WindowState.Maximized : WindowState.Normal;
                e.Handled = true;
            }
            return;
        }
        if (e.ClickCount == 1 && e.LeftButton == MouseButtonState.Pressed)
        {
            try { DragMove(); } catch (InvalidOperationException) { }
        }
    }

    private static bool IsInteractiveAncestor(DependencyObject? node)
    {
        while (node != null)
        {
            if (node is System.Windows.Controls.Primitives.ButtonBase
                or System.Windows.Controls.Primitives.TextBoxBase
                or System.Windows.Controls.ComboBox
                or System.Windows.Controls.Slider
                or System.Windows.Controls.Primitives.ToggleButton)
                return true;
            node = VisualTreeHelper.GetParent(node) ?? LogicalTreeHelper.GetParent(node);
        }
        return false;
    }

    private void BuildToolbar()
    {
        System.Windows.Automation.AutomationProperties.SetName(menuButton, "Menu");
        menuButton.ToolTip = "Show the pages";
        menuButton.Click += (_, _) => SetDrawer(!drawerOpen);
        menuButton.Visibility = Visibility.Collapsed;

        var inner = new StackPanel { Orientation = Orientation.Horizontal };
        inner.Children.Add(new SymbolIcon(SymbolRegular.Search24) { FontSize = 16, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center });
        searchHint.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Secondary);
        searchKeys.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Tertiary);
        inner.Children.Add(searchHint); inner.Children.Add(searchKeys);
        searchButton.Content = inner;
        searchButton.ToolTip = "Search settings, actions and devices (Ctrl+K)";
        System.Windows.Automation.AutomationProperties.SetName(searchButton, "Search");
        System.Windows.Automation.AutomationProperties.SetHelpText(searchButton, "Opens search for any page, setting or action. Control K.");
        searchButton.Click += (_, _) => OpenSearch();

        System.Windows.Automation.AutomationProperties.SetName(homeButton, "Go to Home");
        homeButton.Click += (_, _) => Navigate("home");

        foreach (var b in new[] { menuButton, searchButton, homeButton })
        {
            WindowChrome.SetIsHitTestVisibleInChrome(b, true);
            b.Margin = new Thickness(2, 0, 2, 0);
            toolbar.Children.Add(b);
        }
    }

    private void BuildOverlay()
    {
        drawerScrim.SetResourceReference(Border.BackgroundProperty, PerchTheme.Scrim);
        drawerScrim.MouseDown += (_, _) => SetDrawer(false);
        drawer.SetResourceReference(Border.BackgroundProperty, PerchTheme.SolidSurface);
        drawer.Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 24, ShadowDepth = 4, Direction = 0, Opacity = 0.25, Color = Colors.Black };
        overlay.Children.Add(drawerScrim);
        overlay.Children.Add(drawer);
        overlay.Children.Add(new ToastHost());
        // The layer lets clicks through to the page wherever nothing of its own is: a Grid with no background is not hit.
        overlay.Background = null;
    }

    // ---------------------------------------------------------------- responsive

    private void ApplyWidth()
    {
        narrow = ResponsiveLayout.SidebarFolds(ActualWidth);
        searchHint.Visibility = ActualWidth < 760 ? Visibility.Collapsed : Visibility.Visible;
        searchKeys.Visibility = searchHint.Visibility;
        UpdateChrome();                  // places the sidebar, and says which back button is in view
    }

    /// <summary>Whether the page showing is one of a device's (the sidebar's pages, or its keyboard's trackball pages).</summary>
    private bool IsDevicePage(string id) => devicePageIds.Contains(id) || pageDevice.ContainsKey(id);

    /// <summary>The device sidebar shows on a device's pages and nowhere else: Home, the hubs and every shared page are full width.</summary>
    private bool SidebarShown => ShellLayout.ShowsSidebar(IsDevicePage(currentId), device != null);

    /// <summary>Settles the sidebar: its column (or its drawer, when narrow), its menu button, and whether it is there at all.</summary>
    private void ApplySidebar()
    {
        var show = SidebarShown;
        if (narrow != ReferenceEquals(drawer.Child, sideScroller) || sideScroller.Parent == null) PlaceSidebar();
        sideScroller.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
        body.ColumnDefinitions[0].Width = new GridLength(ShellLayout.SidebarColumn(show, narrow, SidebarWidth));
        menuButton.Visibility = ShellLayout.ShowsMenuButton(show, narrow) ? Visibility.Visible : Visibility.Collapsed;
        if (!show || !narrow) SetDrawer(false);
    }

    /// <summary>Wide: the sidebar is the first column. Narrow: it is a drawer over the page, opened by the menu button.</summary>
    private void PlaceSidebar()
    {
        if (sideScroller.Parent is Panel p) p.Children.Remove(sideScroller);
        else if (sideScroller.Parent is Border b) b.Child = null;
        if (narrow) drawer.Child = sideScroller;
        else
        {
            Grid.SetColumn(sideScroller, 0);
            body.Children.Insert(0, sideScroller);
        }
    }

    private void SetDrawer(bool open)
    {
        if (open && !narrow) return;
        drawerOpen = open;
        if (open)
        {
            drawerScrim.Visibility = Visibility.Visible; drawer.Visibility = Visibility.Visible;
            drawerScrim.Opacity = 0;
            PerchMotion.Fade(drawerScrim, 1, PerchMotion.Quick);
            var move = PerchMotion.Translate(drawer);
            if (!PerchMotion.Reduced) { move.X = -SidebarWidth; PerchMotion.To(move, TranslateTransform.XProperty, 0, PerchMotion.Page); }
        }
        else
        {
            if (drawer.Visibility != Visibility.Visible) return;
            PerchMotion.Fade(drawerScrim, 0, PerchMotion.Quick, () => { if (!drawerOpen) drawerScrim.Visibility = Visibility.Collapsed; });
            var move = PerchMotion.Translate(drawer);
            if (PerchMotion.Reduced) drawer.Visibility = Visibility.Collapsed;
            else PerchMotion.To(move, TranslateTransform.XProperty, -SidebarWidth, PerchMotion.Page, completed: () => { if (!drawerOpen) drawer.Visibility = Visibility.Collapsed; });
        }
    }

    // ---------------------------------------------------------------- devices

    private string deviceSignature = "";
    private string statusSignature = "";

    /// <summary>
    /// Devices or their status changed (this also fires for every app switch and config save, so it must be cheap and must not
    /// disturb what the person is doing). The sidebar is rebuilt only when the set of devices changes. Home keeps itself up to date.
    /// </summary>
    private void OnDevicesChanged()
    {
        if (!IsLoaded) return;
        var all = features.Devices();
        var devSig = string.Join("|", all.Select(d => d.Kind + "/" + d.Title)) + "#" + (device?.Kind ?? "");
        var statSig = string.Join("|", all.Select(d => d.Kind + "/" + d.Status + "/" + d.Tone));

        if (device != null)
        {
            var now = all.FirstOrDefault(d => d.Kind == device.Kind);
            if (now == null)
            {
                // The device the sidebar was built for has gone (unplugged, hidden, forgotten): do not leave its pages open.
                device = null;
                devSig += "!gone";
            }
            else device = now;
        }

        var devicesChanged = devSig != deviceSignature;
        if (devicesChanged || statSig != statusSignature)
        {
            deviceSignature = devSig;
            RebuildSidebar();
            if (!pages.ContainsKey(currentId)) Go("home", forward: false);       // a page of the device that has gone: nothing is left to show
        }
        if (statSig != statusSignature)
        {
            statusSignature = statSig;
            if (currentId == HubPage.Devices) Refresh(currentId);
        }
        else if (devicesChanged && currentId == HubPage.Devices) Refresh(currentId);
    }

    private PerchPage? Find(string id)
    {
        if (pages.TryGetValue(id, out var p)) return p;
        return null;
    }

    private void Register(PerchPage p) => pages[p.Id] = p;

    /// <summary>
    /// Registers every page the window can open (so each is reachable by id from a hub, Home, a device card, Search or the tray) and fills the device
    /// sidebar: the way back, the picked device with its picture and status, and that device's pages. The sidebar is only shown on a device's pages.
    /// </summary>
    private void RebuildSidebar()
    {
        pages.Clear();
        built.Clear();
        devicePageIds.Clear();
        pageDevice.Clear();
        sidebar.Children.Clear();

        Register(new HomePage(features, SelectDevice, () => OpenSearch()));
        foreach (var hub in HubPage.All(features, SelectDevice)) Register(hub);        // the three hubs open from Home rows

        // Pages that are not about one device. They are full width and have no sidebar: Presenting, Shared settings and Your devices (Manage) open them.
        foreach (var p in features.GlobalPages().Append(new AutomationPage()).Append(new GeneralPage())) Register(p);

        sidebar.Children.Add(SideBackButton());
        if (device != null)
        {
            sidebar.Children.Add(DeviceCard(device));
            var devicePages = new List<PerchPage>();
            if (device.Class == DeviceClass.Mouse) devicePages.Add(new ButtonsPage());
            devicePages.AddRange(features.PagesFor(device));
            foreach (var p in devicePages.OrderBy(p => p.Order).ThenBy(p => p.Title))
            {
                Register(p);
                devicePageIds.Add(p.Id);
                sidebar.Children.Add(Item(p.Id, p.Title, p.Icon));
            }

            // A keyboard with a pointing device built in (a Keyball's trackball) is one device: its mouse pages follow, under a small heading.
            if (device.PointerKind != null)
            {
                var pointer = features.AllDevices().FirstOrDefault(x => x.Kind == device.PointerKind)
                              ?? new DeviceInfo { Kind = device.PointerKind, Title = device.Title + " trackball", Class = DeviceClass.Mouse, Status = device.Status, Tone = device.Tone };
                var pointerPages = new List<PerchPage> { new ButtonsPage() };
                // History and Health are about the whole device and already listed above.
                pointerPages.AddRange(features.PagesFor(pointer).Where(p => !p.Id.StartsWith("sync.", StringComparison.Ordinal)));
                sidebar.Children.Add(SubHeader("Trackball"));
                foreach (var p in pointerPages.OrderBy(p => p.Order).ThenBy(p => p.Title))
                {
                    Register(p);
                    pageDevice[p.Id] = pointer;
                    sidebar.Children.Add(Item(p.Id, p.Title, p.Icon));
                }
            }
        }
        UpdateChrome();
        HighlightCurrent();
    }

    /// <summary>The same back button every page has, named for where it goes, at the top of the device sidebar.</summary>
    private FrameworkElement SideBackButton()
    {
        var chevron = new SymbolIcon(SymbolRegular.ChevronLeft24) { FontSize = 14, Margin = new Thickness(0, 0, 4, 0), VerticalAlignment = VerticalAlignment.Center };
        chevron.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Accent);
        sideBackLabel = new TextBlock { FontSize = PerchTypeScale.Callout.Size, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        sideBackLabel.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Accent);
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(chevron); row.Children.Add(sideBackLabel);
        sideBackButton = new PressSurface { Radius = 8, Content = row, Padding = new Thickness(8, 4, 10, 4), HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 2, 0, 6) };
        sideBackButton.Click += (_, _) => GoBack();
        return sideBackButton;
    }

    /// <summary>The device whose pages are open: its picture, its name, and whether it is connected.</summary>
    private FrameworkElement DeviceCard(DeviceInfo d)
    {
        FrameworkElement? thumb = null;
        try { thumb = d.Art?.Invoke(88); } catch (Exception e) { Log.Warn($"Art for {d.Kind} failed: {e.Message}"); }
        if (thumb == null)
        {
            var photo = DeviceArt.For(d.Kind);
            if (photo != null) thumb = new System.Windows.Controls.Image { Source = photo, Height = 88, Stretch = Stretch.Uniform };
        }
        if (thumb == null)
        {
            var icon = new SymbolIcon(d.Class == DeviceClass.Keyboard ? SymbolRegular.Keyboard24 : SymbolRegular.Cursor24) { FontSize = 40 };
            icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Secondary);
            thumb = icon;
        }
        thumb.HorizontalAlignment = HorizontalAlignment.Center; thumb.VerticalAlignment = VerticalAlignment.Center;
        thumb.MaxWidth = 220;

        var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 8) };
        stack.Children.Add(thumb);
        var title = Ui.Text(d.Title, PerchTypeScale.Callout.Size, FontWeights.SemiBold, wrap: false);
        title.TextTrimming = TextTrimming.CharacterEllipsis; title.HorizontalAlignment = HorizontalAlignment.Center; title.Margin = new Thickness(0, 8, 0, 0);
        stack.Children.Add(title);
        var dot = new System.Windows.Shapes.Ellipse { Width = 7, Height = 7, Fill = new SolidColorBrush(Ui.ToneColor(d.Tone)), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 5, 0) };
        var status = Ui.Text(string.IsNullOrEmpty(d.Status) ? "" : d.Status, PerchTypeScale.Caption.Size, null, secondary: true, wrap: false);
        status.TextTrimming = TextTrimming.CharacterEllipsis; status.VerticalAlignment = VerticalAlignment.Center;
        var line = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 2, 0, 0) };
        line.Children.Add(dot); line.Children.Add(status);
        stack.Children.Add(line);
        System.Windows.Automation.AutomationProperties.SetName(stack, d.Title + ", " + d.Status);
        return stack;
    }

    private readonly Dictionary<string, Button> items = new();
    private readonly List<string> devicePageIds = new();
    /// <summary>Pages that belong to a different device than the one picked (a keyboard's trackball), so they are built for that device.</summary>
    private readonly Dictionary<string, DeviceInfo> pageDevice = new();

    private FrameworkElement Item(string id, string title, SymbolRegular icon)
    {
        var b = new Button
        {
            Content = title, Icon = new SymbolIcon(icon), Appearance = ControlAppearance.Transparent,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(0, 1, 0, 1), Padding = new Thickness(12, 6, 12, 6),
        };
        b.Click += (_, _) => Navigate(id);
        System.Windows.Automation.AutomationProperties.SetName(b, title);
        items[id] = b;
        return b;
    }

    private static FrameworkElement SubHeader(string text)
    {
        var t = Ui.Text(text, PerchTypeScale.Caption.Size, FontWeights.SemiBold, secondary: true, wrap: false);
        t.Margin = new Thickness(12, 12, 0, 2);
        System.Windows.Automation.AutomationProperties.SetHeadingLevel(t, System.Windows.Automation.AutomationHeadingLevel.Level2);
        return t;
    }

    private void HighlightCurrent()
    {
        foreach (var (id, b) in items.ToList())
        {
            if (!sidebar.Children.Contains(b)) { items.Remove(id); continue; }
            b.Appearance = id == currentId ? ControlAppearance.Secondary : ControlAppearance.Transparent;
        }
    }

    private void SelectDevice(DeviceInfo d)
    {
        Remember();
        device = d;
        RebuildSidebar();
        Go(devicePageIds.FirstOrDefault() ?? "home", record: false, forward: true);
    }
}
