using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Engine;
using Perch.Windows.Pages;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;

namespace Perch.Windows.Shell;

/// <summary>
/// The Perch window: a Mica backdrop, a sidebar (Home, then the pages of the device you picked, then the global pages) and the
/// page itself. The same shape as the Mac app's window: pick a device on Home and the sidebar fills with that device's pages.
/// </summary>
internal sealed class MainWindow : FluentWindow
{
    private readonly PerchEngine engine;
    private readonly FeatureHost features;
    private readonly StackPanel sidebar = new() { Margin = new Thickness(10, 6, 10, 12) };
    private readonly ContentPresenter host = new();
    private readonly Dictionary<string, PerchPage> pages = new();
    private PerchPage? current;
    private readonly HashSet<PerchPage> built = new();
    private DeviceInfo? device;
    private string currentId = "home";
    private readonly Action refreshHandler;

    public MainWindow(PerchEngine engine, FeatureHost features)
    {
        this.engine = engine;
        this.features = features;
        Title = "Perch";
        Width = 1120; Height = 740; MinWidth = 880; MinHeight = 540;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        WindowBackdropType = WindowBackdropType.Mica;
        ExtendsContentIntoTitleBar = true;

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var title = new TitleBar { Title = "Perch" };
        Grid.SetRow(title, 0);
        root.Children.Add(title);

        var body = new Grid();
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(280) });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(body, 1);
        root.Children.Add(body);

        var side = new ScrollViewer { Content = sidebar, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetColumn(side, 0);
        body.Children.Add(side);

        // The page sits on a slightly raised surface with a rounded top-left corner, like a WinUI navigation view's content area.
        var surface = new Border { CornerRadius = new CornerRadius(8, 0, 0, 0), BorderThickness = new Thickness(1, 1, 0, 0), Child = host };
        surface.SetResourceReference(Border.BackgroundProperty, "LayerFillColorDefaultBrush");
        surface.SetResourceReference(Border.BorderBrushProperty, "CardStrokeColorDefaultBrush");
        Grid.SetColumn(surface, 1);
        body.Children.Add(surface);

        Content = root;

        refreshHandler = OnDevicesChanged;
        features.DevicesChanged += refreshHandler;
        Closed += (_, _) => { features.DevicesChanged -= refreshHandler; current?.Closed(); };

        deviceSignature = string.Join("|", features.Devices().Select(d => d.Kind + "/" + d.Title)) + "#";
        statusSignature = string.Join("|", features.Devices().Select(d => d.Kind + "/" + d.Status + "/" + d.Tone));
        RebuildSidebar();
        Navigate("home");

        // "System" appearance follows Windows switching between light and dark while Perch is open.
        Loaded += (_, _) => { if (AppearanceSettings.Mode == AppearanceMode.System) { try { Wpf.Ui.Appearance.SystemThemeWatcher.Watch(this); } catch (Exception e) { Log.Warn("Theme watcher: " + e.Message); } } };
    }

    // ---------------------------------------------------------------- pages

    private string deviceSignature = "";
    private string statusSignature = "";

    /// <summary>
    /// Devices or their status changed (this also fires for every app switch and config save, so it must be cheap and must not
    /// disturb what the person is doing). The sidebar is rebuilt only when the set of devices changes; Home also refreshes when a status changes.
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
                if (!IsHomeOrHub(currentId) && !IsGlobal(currentId)) currentId = "home";
            }
            else device = now;
        }

        var devicesChanged = devSig != deviceSignature;
        if (devicesChanged || statSig != statusSignature)
        {
            deviceSignature = devSig;
            RebuildSidebar();
            if (!pages.ContainsKey(currentId)) currentId = "home";
        }
        if (statSig != statusSignature)
        {
            statusSignature = statSig;
            if (IsHomeOrHub(currentId)) Navigate(currentId);
        }
        else if (devicesChanged && IsHomeOrHub(currentId)) Navigate(currentId);
    }

    private static bool IsHomeOrHub(string id) => id == "home" || id.StartsWith("hub.", StringComparison.Ordinal);

    private bool IsGlobal(string id) => features.GlobalPages().Any(p => p.Id == id) || id == "general";

    private PerchPage? Find(string id)
    {
        if (pages.TryGetValue(id, out var p)) return p;
        return null;
    }

    private void Register(PerchPage p) => pages[p.Id] = p;

    private void RebuildSidebar()
    {
        pages.Clear();
        built.Clear();
        devicePageIds.Clear();
        pageDevice.Clear();
        sidebar.Children.Clear();

        Register(new HomePage(features, SelectDevice));
        foreach (var hub in HubPage.All(features, SelectDevice)) Register(hub);        // the three hubs open from Home cards; they are not in the rail
        sidebar.Children.Add(Item("home", "Home", SymbolRegular.Home24));

        // Every device gets its own entry (with its picture and status); the one you picked opens to show its pages beneath it.
        var devices = features.Devices().OrderBy(d => d.Class).ThenBy(d => d.Title).ToList();
        sidebar.Children.Add(Header("Devices"));
        if (devices.Count == 0)
            sidebar.Children.Add(Ui.Text("Nothing found yet. Plug in or wake a supported mouse or keyboard.", 12, null, secondary: true).WithMargin(14, 2, 8, 6));
        foreach (var d in devices)
        {
            var selected = device != null && device.Kind == d.Kind;
            sidebar.Children.Add(DeviceItem(d, selected));
            if (!selected) continue;
            var devicePages = new List<PerchPage>();
            if (d.Class == DeviceClass.Mouse) devicePages.Add(new ButtonsPage());
            devicePages.AddRange(features.PagesFor(d));
            foreach (var p in devicePages.OrderBy(p => p.Order).ThenBy(p => p.Title))
            {
                Register(p);
                devicePageIds.Add(p.Id);
                sidebar.Children.Add(Item(p.Id, p.Title, p.Icon, indent: 22));
            }

            // A keyboard with a pointing device built in (a Keyball's trackball) is one device: its mouse pages follow, under a small heading.
            if (d.PointerKind != null)
            {
                var pointer = features.AllDevices().FirstOrDefault(x => x.Kind == d.PointerKind)
                              ?? new DeviceInfo { Kind = d.PointerKind, Title = d.Title + " trackball", Class = DeviceClass.Mouse, Status = d.Status, Tone = d.Tone };
                var pointerPages = new List<PerchPage> { new ButtonsPage() };
                // History and Health are about the whole device and already listed above.
                pointerPages.AddRange(features.PagesFor(pointer).Where(p => !p.Id.StartsWith("sync.", StringComparison.Ordinal)));
                sidebar.Children.Add(SubHeader("Trackball"));
                foreach (var p in pointerPages.OrderBy(p => p.Order).ThenBy(p => p.Title))
                {
                    Register(p);
                    pageDevice[p.Id] = pointer;
                    sidebar.Children.Add(Item(p.Id, p.Title, p.Icon, indent: 22));
                }
            }
        }

        // Pages that are not about one device: device management first, then Perch itself.
        var globals = features.GlobalPages().OrderBy(p => p.Order).ThenBy(p => p.Title).ToList();
        var manage = globals.Where(p => p.Id.StartsWith("devices.", StringComparison.Ordinal) || p.Id.StartsWith("logitech.", StringComparison.Ordinal)).ToList();
        var perch = globals.Except(manage).ToList();
        perch.Add(new AutomationPage());
        perch.Add(new GeneralPage());
        if (manage.Count > 0)
        {
            sidebar.Children.Add(Header("Manage"));
            foreach (var p in manage) { Register(p); sidebar.Children.Add(Item(p.Id, p.Title, p.Icon)); }
        }
        sidebar.Children.Add(Header("Perch"));
        foreach (var p in perch.OrderBy(p => p is GeneralPage ? 1 : 0).ThenBy(p => p.Order))
        {
            Register(p);
            sidebar.Children.Add(Item(p.Id, p.Title, p.Icon));
        }
        HighlightCurrent();
    }

    /// <summary>One device in the rail: its picture, its name, and a dot for its status.</summary>
    private FrameworkElement DeviceItem(DeviceInfo d, bool selected)
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(44) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        FrameworkElement? thumb = null;
        try { thumb = d.Art?.Invoke(30); } catch (Exception e) { Log.Warn($"Art for {d.Kind} failed: {e.Message}"); }
        if (thumb == null)
        {
            var photo = DeviceArt.For(d.Kind);
            if (photo != null) thumb = new System.Windows.Controls.Image { Source = photo, Height = 30, Stretch = Stretch.Uniform };
        }
        if (thumb == null)
        {
            var icon = new SymbolIcon(d.Class == DeviceClass.Keyboard ? SymbolRegular.Keyboard24 : SymbolRegular.Cursor24) { FontSize = 20 };
            icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, "TextFillColorSecondaryBrush");
            thumb = icon;
        }
        thumb.HorizontalAlignment = HorizontalAlignment.Left; thumb.VerticalAlignment = VerticalAlignment.Center;
        thumb.MaxWidth = 40;
        Grid.SetColumn(thumb, 0);

        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        var title = Ui.Text(d.Title, 13, selected ? FontWeights.SemiBold : FontWeights.Normal, wrap: false);
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        text.Children.Add(title);
        var sub = Ui.Text(string.IsNullOrEmpty(d.Status) ? "" : d.Status, 11, null, secondary: true, wrap: false);
        sub.TextTrimming = TextTrimming.CharacterEllipsis;
        text.Children.Add(sub);
        Grid.SetColumn(text, 1);

        var dot = new System.Windows.Shapes.Ellipse { Width = 8, Height = 8, Fill = new SolidColorBrush(Ui.ToneColor(d.Tone)), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 2, 0) };
        Grid.SetColumn(dot, 2);

        grid.Children.Add(thumb); grid.Children.Add(text); grid.Children.Add(dot);

        var b = new Button
        {
            Content = grid, Appearance = ControlAppearance.Transparent,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Margin = new Thickness(0, 1, 0, 1), Padding = new Thickness(10, 6, 10, 6),
        };
        System.Windows.Automation.AutomationProperties.SetName(b, d.Title + ", " + d.Status);
        b.Click += (_, _) => SelectDevice(d);
        return b;
    }

    private readonly Dictionary<string, Button> items = new();
    private readonly List<string> devicePageIds = new();
    /// <summary>Pages that belong to a different device than the one picked in the rail (a keyboard's trackball), so they are built for that device.</summary>
    private readonly Dictionary<string, DeviceInfo> pageDevice = new();

    private FrameworkElement Item(string id, string title, SymbolRegular icon, double indent = 0)
    {
        var b = new Button
        {
            Content = title, Icon = new SymbolIcon(icon), Appearance = ControlAppearance.Transparent,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(indent, 1, 0, 1), Padding = new Thickness(12, indent > 0 ? 6 : 8, 12, indent > 0 ? 6 : 8),
        };
        b.Click += (_, _) => Navigate(id);
        items[id] = b;
        return b;
    }

    private static FrameworkElement SubHeader(string text)
    {
        var t = Ui.Text(text, 11, FontWeights.SemiBold, secondary: true, wrap: false);
        t.Margin = new Thickness(34, 8, 0, 2);
        return t;
    }

    private static FrameworkElement Header(string text)
    {
        var t = Ui.Text(text.ToUpperInvariant(), 11, FontWeights.SemiBold, secondary: true, wrap: false);
        t.Margin = new Thickness(12, 16, 0, 4);
        return t;
    }

    private void HighlightCurrent()
    {
        foreach (var (id, b) in items.ToList())
        {
            if (!sidebar.Children.Contains(b)) { items.Remove(id); continue; }
            var here = id == currentId || (id == "home" && currentId.StartsWith("hub.", StringComparison.Ordinal));
            b.Appearance = here ? ControlAppearance.Secondary : ControlAppearance.Transparent;
        }
    }

    private void SelectDevice(DeviceInfo d)
    {
        device = d;
        RebuildSidebar();
        Navigate(devicePageIds.FirstOrDefault() ?? "home");
    }

    /// <summary>
    /// Build every page once, for every device, and report which ones throw. Used by <c>Perch.exe --selftest-ui</c> to catch
    /// problems that only show when a page is built on a real Windows desktop (a missing theme resource, a bad binding).
    /// </summary>
    public string SelfTest()
    {
        var sb = new System.Text.StringBuilder();
        var bad = 0;
        void Try(PerchPage p, DeviceInfo? d)
        {
            try { p.Build(new PageContext { Host = engine, Device = d, Navigate = _ => { } }); sb.AppendLine($"ok    {p.Id}{(d != null ? "  [" + d.Title + "]" : "")}"); p.Closed(); }
            catch (Exception e) { bad++; sb.AppendLine($"FAIL  {p.Id}{(d != null ? "  [" + d.Title + "]" : "")}: {e}"); Log.Error("Self-test: page failed: " + p.Id, e); }
        }
        foreach (var p in features.GlobalPages().Append(new AutomationPage()).Append(new GeneralPage())) Try(p, null);
        Try(new HomePage(features, _ => { }), null);
        foreach (var hub in HubPage.All(features, _ => { })) Try(hub, null);
        foreach (var d in features.Devices())
        {
            if (d.Class == DeviceClass.Mouse) Try(new ButtonsPage(), d);
            foreach (var p in features.PagesFor(d)) Try(p, d);
            if (d.PointerKind != null)
            {
                var pointer = features.AllDevices().FirstOrDefault(x => x.Kind == d.PointerKind)
                              ?? new DeviceInfo { Kind = d.PointerKind, Title = d.Title + " trackball", Class = DeviceClass.Mouse, Status = d.Status, Tone = d.Tone };
                Try(new ButtonsPage(), pointer);
                foreach (var p in features.PagesFor(pointer).Where(p => !p.Id.StartsWith("sync.", StringComparison.Ordinal))) Try(p, pointer);
            }
        }
        sb.Insert(0, bad == 0 ? "UI self-test: all pages built.\n" : $"UI self-test: {bad} page(s) failed.\n");
        return sb.ToString();
    }

    /// <summary>The hub the current tool page was opened from (its way-back button returns there), or null.</summary>
    private string? originHub;

    public void Navigate(string id) => Navigate(id, null);

    /// <summary>
    /// Show a page. <paramref name="fromHub"/> is set when the page was opened from one of the three hubs, so it gets a way-back button that says
    /// where it came from (Presenting, Shared settings, Your devices) and returns there.
    /// </summary>
    private void Navigate(string id, string? fromHub)
    {
        var page = Find(id);
        if (page == null) { Log.Warn("No page with id " + id); return; }
        current?.Closed();
        current = page;
        currentId = id;
        originHub = IsHomeOrHub(id) || devicePageIds.Contains(id) || pageDevice.ContainsKey(id) ? null : fromHub;
        FrameworkElement content;
        try
        {
            var pageFor = pageDevice.TryGetValue(page.Id, out var linked) ? linked : device;
            // A hub's tiles open pages "from" that hub; every other page navigates plainly.
            Action<string> go = page.Id.StartsWith("hub.", StringComparison.Ordinal) ? target => Navigate(target, page.Id) : target => Navigate(target, null);
            try { content = page.Build(new PageContext { Host = engine, Device = pageFor, Navigate = go }); }
            catch (InvalidOperationException) when (built.Contains(page))
            {
                // A page that keeps an element between builds cannot be built twice. Ask for fresh page objects and build once more.
                RebuildSidebar();
                page = Find(id) ?? page;
                current = page;
                pageFor = pageDevice.TryGetValue(page.Id, out var linked2) ? linked2 : device;
                content = page.Build(new PageContext { Host = engine, Device = pageFor, Navigate = go });
            }
            built.Add(page);
        }
        catch (Exception e)
        {
            // A page that fails must never take the window down. Show what went wrong, and log it for the report.
            Log.Error($"Page '{id}' failed to build", e);
            content = Ui.ScrollPage(Ui.PageHeader(page.Title), Ui.Notice($"This page could not be shown: {e.Message}", StatusTone.Bad));
        }
        host.Content = originHub == null ? content : WithWayBack(content, originHub);
        HighlightCurrent();
    }

    /// <summary>A page opened from a hub, with a small bar above it that says which hub and goes back to it.</summary>
    private FrameworkElement WithWayBack(FrameworkElement content, string hubId)
    {
        var back = new Button
        {
            Content = HubPage.NameOf(hubId), Icon = new SymbolIcon(SymbolRegular.ChevronLeft24) { FontSize = 14 }, Appearance = ControlAppearance.Transparent,
            HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(18, 8, 0, 0), Padding = new Thickness(8, 4, 10, 4),
        };
        System.Windows.Automation.AutomationProperties.SetName(back, "Back to " + HubPage.NameOf(hubId));
        back.Click += (_, _) => Navigate(hubId);
        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(back, 0); Grid.SetRow(content, 1);
        grid.Children.Add(back); grid.Children.Add(content);
        return grid;
    }
}
