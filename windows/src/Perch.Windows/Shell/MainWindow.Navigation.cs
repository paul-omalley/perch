using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using Perch.Core.Design;
using Perch.Core.Search;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Windows.Control;
using Perch.Windows.Pages;

namespace Perch.Windows.Shell;

/// <summary>Moving between pages: the history, the way back, the slide, the keyboard commands and Search.</summary>
internal sealed partial class MainWindow
{
    /// <summary>Where you were: a page, and the device whose pages the sidebar was showing when it was a device page.</summary>
    private readonly record struct NavPlace(string PageId, string? DeviceKind);

    private readonly NavigationBackStack<NavPlace> back = new();

    private NavPlace Here() => new(currentId, DeviceKindFor(currentId));

    private string? DeviceKindFor(string id)
    {
        if (pageDevice.TryGetValue(id, out var linked)) return device?.Kind ?? linked.Kind;
        return devicePageIds.Contains(id) ? device?.Kind : null;
    }

    /// <summary>Puts the place you are leaving on the back stack (the same place twice in a row is kept once).</summary>
    private void Remember()
    {
        if (current != null) back.Push(Here());
    }

    public void Navigate(string id)
    {
        if (Find(id) == null) { Log.Warn("No page with id " + id); return; }
        if (id == currentId && current != null) { SetDrawer(false); return; }
        Go(id, record: true, forward: true);
    }

    /// <summary>The way back: the last place on the history, or (with no history) the page's hub or Home.</summary>
    public void GoBack()
    {
        if (back.TryPop(out var place))
        {
            if (place.DeviceKind != null && device?.Kind != place.DeviceKind && !pageDevice.ContainsKey(place.PageId))
            {
                var info = features.Devices().FirstOrDefault(d => d.Kind == place.DeviceKind);
                if (info == null) { Go("home", forward: false); return; }
                device = info;
                RebuildSidebar();
            }
            if (Find(place.PageId) == null) { Go("home", forward: false); return; }
            Go(place.PageId, forward: false);
            return;
        }
        var parent = ParentOf(currentId);
        if (parent != currentId) Go(parent, forward: false);
    }

    /// <summary>Where Back goes from a page that was opened with no history: its hub, or Home.</summary>
    private static string ParentOf(string id) => ShellLayout.ParentOf(id);

    private string TitleOf(NavPlace place)
    {
        if (place.PageId == "home") return "Home";
        if (place.PageId.StartsWith("hub.", StringComparison.Ordinal)) return HubPage.NameOf(place.PageId);
        if (Find(place.PageId) is { } page) return page.Title;
        if (place.DeviceKind != null && features.AllDevices().FirstOrDefault(d => d.Kind == place.DeviceKind) is { } info) return info.Title;
        return "Back";
    }

    /// <summary>The name on the back button: where Back would go.</summary>
    private string BackTitle() => back.IsEmpty ? TitleOf(new NavPlace(ParentOf(currentId), null)) : TitleOf(back.Top);

    private void UpdateChrome()
    {
        var home = currentId == "home";
        homeButton.Visibility = home ? Visibility.Collapsed : Visibility.Visible;
        ApplySidebar();
        backBar.Visibility = ShellLayout.ShowsBackBar(home, SidebarShown, narrow) ? Visibility.Visible : Visibility.Collapsed;
        var title = BackTitle();
        if (backLabel != null) backLabel.Text = title;
        if (sideBackLabel != null) sideBackLabel.Text = title;
        var name = "Back to " + title;
        foreach (var button in new[] { backButton, sideBackButton })
        {
            if (button == null) continue;
            System.Windows.Automation.AutomationProperties.SetName(button, name);
            button.ToolTip = name + "   Alt+Left";
        }
    }

    /// <summary>Builds the page and moves to it. Nothing here blocks input: a second move simply takes over from the first.</summary>
    private void Go(string id, bool record = false, bool forward = true, bool animate = true)
    {
        var page = Find(id);
        if (page == null) { Log.Warn("No page with id " + id); return; }
        if (record) Remember();
        current?.Closed();
        current = page;
        currentId = id;
        var content = BuildContent(page);
        Show(content, animate && IsLoaded, forward);
        UpdateChrome();
        HighlightCurrent();
        SetDrawer(false);
    }

    private FrameworkElement BuildContent(PerchPage page)
    {
        try
        {
            var pageFor = pageDevice.TryGetValue(page.Id, out var linked) ? linked : device;
            try { return page.Build(NewContext(pageFor)); }
            catch (InvalidOperationException) when (built.Contains(page))
            {
                // A page that keeps an element between builds cannot be built twice. Ask for fresh page objects and build once more.
                var id = page.Id;
                RebuildSidebar();
                page = Find(id) ?? page;
                current = page;
                pageFor = pageDevice.TryGetValue(page.Id, out var linked2) ? linked2 : device;
                return page.Build(NewContext(pageFor));
            }
            finally { built.Add(page); }
        }
        catch (Exception e)
        {
            // A page that fails must never take the window down. Show what went wrong, and log it for the report.
            Log.Error($"Page '{page.Id}' failed to build", e);
            return Ui.ScrollPage(Ui.PageHeader(page.Title), Ui.Notice($"This page could not be shown: {e.Message}", StatusTone.Bad));
        }
    }

    private PageContext NewContext(DeviceInfo? pageFor) => new()
    {
        Host = engine, Device = pageFor, Navigate = Navigate,
        NavigateToAnchor = (page, anchor) => { Navigate(page); Reveal(page, anchor); },
    };

    /// <summary>Puts the new page over the old one and slides (or cross-fades) between them.</summary>
    private void Show(FrameworkElement content, bool animate, bool forward)
    {
        var old = pageHost.Children.Count > 0 ? pageHost.Children[pageHost.Children.Count - 1] as FrameworkElement : null;
        pageHost.Children.Add(content);
        if (old == null || !animate)
        {
            for (var i = pageHost.Children.Count - 2; i >= 0; i--) pageHost.Children.RemoveAt(i);
            return;
        }
        old.IsHitTestVisible = false;
        PerchMotion.SlidePages(old, content, forward, pageHost.ActualWidth, () =>
        {
            pageHost.Children.Remove(old);
            Settle(content);
        });
    }

    /// <summary>Takes the slide's leftovers off a page that has arrived.</summary>
    private static void Settle(FrameworkElement content)
    {
        content.BeginAnimation(OpacityProperty, null);
        content.Opacity = 1;
        content.RenderTransform = Transform.Identity;
    }

    /// <summary>Builds the current page again where it is (a status changed): no history, no slide, and the scroll position is kept.</summary>
    private void Refresh(string id)
    {
        if (id != currentId || Find(id) is not { } page) return;
        var offset = pageHost.Children.Count > 0 ? FirstScroller(pageHost.Children[pageHost.Children.Count - 1])?.VerticalOffset ?? 0 : 0;
        current?.Closed();
        var content = BuildContent(page);
        Show(content, animate: false, forward: true);
        if (offset > 0) Dispatcher.BeginInvoke(new Action(() => FirstScroller(content)?.ScrollToVerticalOffset(offset)), System.Windows.Threading.DispatcherPriority.Loaded);
    }

    private static ScrollViewer? FirstScroller(DependencyObject root)
    {
        if (root is ScrollViewer sv) return sv;
        foreach (var child in LogicalTreeHelper.GetChildren(root))
            if (child is DependencyObject d && FirstScroller(d) is { } found) return found;
        return null;
    }

    // ---------------------------------------------------------------- keys and the mouse

    private void OnPreviewKey(object sender, KeyEventArgs e)
    {
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        var ctrl = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
        var alt = (Keyboard.Modifiers & ModifierKeys.Alt) != 0;
        if (ctrl && !alt && key == Key.K) { if (palette == null) OpenSearch(); else CloseSearch(); e.Handled = true; return; }
        if (palette != null) return;                                                  // while Search is open the keys are its own
        if (key == Key.Escape && drawerOpen) { SetDrawer(false); e.Handled = true; return; }
        if (alt && !ctrl && key == Key.Left) { GoBack(); e.Handled = true; return; }
        if (alt && !ctrl && key == Key.Home) { Navigate("home"); e.Handled = true; return; }
        if (key == Key.Back && Keyboard.Modifiers == ModifierKeys.None && !EditingText()) { GoBack(); e.Handled = true; return; }
        if (ctrl && !alt && key is Key.D1 or Key.D2 or Key.D3)
        {
            Navigate(key == Key.D1 ? HubPage.Presenting : key == Key.D2 ? HubPage.Shared : HubPage.Devices);
            e.Handled = true;
        }
    }

    /// <summary>Whether the keyboard is in something that takes typing (so Backspace is a letter, not "go back").</summary>
    private static bool EditingText() =>
        Keyboard.FocusedElement is TextBoxBase or PasswordBox or ComboBox { IsEditable: true } || Keyboard.FocusedElement is TextBox || Keyboard.FocusedElement is Wpf.Ui.Controls.TextBox;

    private void OnPreviewMouse(object sender, MouseButtonEventArgs e)
    {
        if (e.ChangedButton == MouseButton.XButton1 && palette == null) { GoBack(); e.Handled = true; }
    }

    // ---------------------------------------------------------------- Search

    private SearchPalette? palette;

    private void OpenSearch(string initial = "")
    {
        if (palette != null) { palette.FocusField(); return; }
        var entries = SearchIndexBuilder.Build(features, engine, PageKnown, DevicePageEntries());
        palette = new SearchPalette(entries, initial, AppearanceSettings.SearchRecents, Choose, CloseSearch);
        overlay.Children.Add(palette);
        palette.Open();
    }

    private void CloseSearch()
    {
        var p = palette;
        if (p == null) return;
        palette = null;
        p.Close(() => overlay.Children.Remove(p));
    }

    /// <summary>Whether a page of this id exists in this build (a feature can fail to start).</summary>
    private bool PageKnown(string id) => id is "general" or "automation" || features.GlobalPages().Any(p => p.Id == id);

    /// <summary>Each device's pages, as (device, page id, page title) for the index.</summary>
    private IReadOnlyList<(DeviceInfo Device, string PageId, string PageTitle)> DevicePageEntries()
    {
        var list = new List<(DeviceInfo, string, string)>();
        foreach (var d in features.Devices())
        {
            var pages = new List<PerchPage>();
            if (d.Class == DeviceClass.Mouse) pages.Add(new ButtonsPage());
            pages.AddRange(features.PagesFor(d));
            foreach (var p in pages) list.Add((d, p.Id, p.Title));
            if (d.PointerKind != null)
            {
                var pointer = features.AllDevices().FirstOrDefault(x => x.Kind == d.PointerKind)
                              ?? new DeviceInfo { Kind = d.PointerKind, Title = d.Title + " trackball", Class = DeviceClass.Mouse, Status = d.Status, Tone = d.Tone };
                foreach (var p in new PerchPage[] { new ButtonsPage() }.Concat(features.PagesFor(pointer).Where(x => !x.Id.StartsWith("sync.", StringComparison.Ordinal))))
                    list.Add((d, p.Id, p.Title));
            }
        }
        return list;
    }

    private void Choose(SearchEntry entry)
    {
        var recents = AppearanceSettings.SearchRecents;
        recents.Record(entry.Id);
        AppearanceSettings.SearchRecents = recents;
        CloseSearch();
        try { Route(entry); }
        catch (Exception e) { Log.Error("Search: could not open " + entry.Id, e); ToastCenter.Show("That could not be opened: " + e.Message, SymbolRegularName("Warning24")); }
    }

    private static Wpf.Ui.Controls.SymbolRegular SymbolRegularName(string name) =>
        Enum.TryParse<Wpf.Ui.Controls.SymbolRegular>(name, out var s) ? s : Wpf.Ui.Controls.SymbolRegular.Info24;

    private void Route(SearchEntry entry)
    {
        var d = entry.Destination;
        switch (d.Kind)
        {
            case SearchDestinationKind.Command: RunCommand(entry, d); return;
            case SearchDestinationKind.Home: Navigate("home"); return;
            case SearchDestinationKind.Hub: Navigate("hub." + d.Name); return;
            case SearchDestinationKind.Page:
            {
                if (d.Name == null || !SearchCatalog.WindowsPageIds.TryGetValue(d.Name, out var id) || Find(id) == null)
                {
                    ToastCenter.Show("That page is not available on this PC.", SymbolRegularName("Info24"));
                    return;
                }
                Navigate(id);
                Reveal(id, entry.Anchor);
                return;
            }
            case SearchDestinationKind.Device:
            {
                var info = features.Devices().FirstOrDefault(x => x.Kind == d.Name);
                if (info == null) { ToastCenter.Show("That device is not here now.", SymbolRegularName("Info24")); return; }
                Remember();
                device = info;
                RebuildSidebar();
                var target = d.DevicePage != null && Find(d.DevicePage) != null ? d.DevicePage : devicePageIds.FirstOrDefault() ?? "home";
                Go(target, forward: true);
                Reveal(target, entry.Anchor);
                return;
            }
        }
    }

    /// <summary>After a result opened its page: let the page open the right part (Effects' sub-pages), then scroll to the row and light it.</summary>
    private void Reveal(string pageId, string? anchor)
    {
        if (anchor == null) return;
        if (Find(pageId) is IAnchorAware aware) aware.Prepare(anchor);
        if (pageHost.Children.Count > 0 && pageHost.Children[pageHost.Children.Count - 1] is FrameworkElement el) Anchors.Reveal(el, anchor);
    }

    /// <summary>Runs a command from the palette and says so in a toast.</summary>
    private void RunCommand(SearchEntry entry, SearchDestination d)
    {
        var args = d.Args.ToDictionary(kv => kv.Key, kv => (JsonNode?)JsonValue.Create(kv.Value));
        var result = new WindowsAutomationHost(engine).RunNow(new AutomationInvocation(d.Name!, args));
        var symbol = Enum.TryParse<Wpf.Ui.Controls.SymbolRegular>(PerchSymbols.Fluent(entry.Symbol), out var s) ? s : Wpf.Ui.Controls.SymbolRegular.Circle24;
        if (result.Ok) ToastCenter.Show(string.IsNullOrEmpty(result.Message) ? entry.Title : result.Message, symbol);
        else ToastCenter.Show(result.Error ?? "That did not work.", SymbolRegularName("Warning24"));
    }

    // ---------------------------------------------------------------- the self test

    /// <summary>
    /// Build every page twice (the second build is what opening a page again does, on the same page object), for every device, and report which ones throw. Used by <c>Perch.exe --selftest-ui</c> to catch
    /// problems that only show when a page is built on a real Windows desktop (a missing theme resource, a bad binding). It also reports every
    /// Search anchor the catalogue names that no built page carries.
    /// </summary>
    public string SelfTest()
    {
        var sb = new System.Text.StringBuilder();
        var bad = 0;
        var anchors = new HashSet<string>();
        void Try(PerchPage p, DeviceInfo? d)
        {
            var label = $"{p.Id}{(d != null ? "  [" + d.Title + "]" : "")}";
            FrameworkElement? first;               // kept alive on purpose: the shell still holds the old page while the next one is built
            try
            {
                first = p.Build(new PageContext { Host = engine, Device = d, Navigate = _ => { } });
                foreach (var a in Anchors.All(first)) anchors.Add(a);
                // A value box beside a slider that shows nothing (its text was never filled in) is the bug that left every slider on a real PC blank.
                var blank = EditableNumber.BlankUnder(first).ToList();
                if (blank.Count > 0) { bad++; sb.AppendLine($"FAIL  {label}: {blank.Count} value box(es) with no number in them: {string.Join("; ", blank)}"); }
                p.Closed();
            }
            catch (Exception e) { bad++; sb.AppendLine($"FAIL  {label}: first build: {e}"); Log.Error("Self-test: page failed: " + p.Id, e); try { p.Closed(); } catch { } return; }
            try
            {
                // The shell keeps one page object and builds it again every time the page is opened. An element kept from the first build and added to the
                // second ("already the logical child of another element") only shows up here.
                var second = p.Build(new PageContext { Host = engine, Device = d, Navigate = _ => { } });
                GC.KeepAlive(first);
                GC.KeepAlive(second);
                var blank = EditableNumber.BlankUnder(second).ToList();
                if (blank.Count > 0) { bad++; sb.AppendLine($"FAIL  {label}: second build: {blank.Count} value box(es) with no number in them: {string.Join("; ", blank)}"); }
                sb.AppendLine($"ok    {label}  (built twice)");
                p.Closed();
            }
            catch (Exception e) { bad++; sb.AppendLine($"FAIL  {label}: second build (the page was opened again): {e}"); Log.Error("Self-test: page failed on its second build: " + p.Id, e); try { p.Closed(); } catch { } }
        }
        foreach (var p in features.GlobalPages().Append(new AutomationPage()).Append(new GeneralPage())) Try(p, null);
        Try(new HomePage(features, _ => { }, () => { }), null);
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
        var missing = SearchCatalog.Anchors.Where(a => !anchors.Contains(a)).ToList();
        if (missing.Count > 0) sb.AppendLine("note  anchors no page showed on first build (some sit under a switch or a sub-page): " + string.Join(", ", missing));
        sb.Insert(0, bad == 0 ? "UI self-test: all pages built.\n" : $"UI self-test: {bad} page(s) failed.\n");
        return sb.ToString();
    }
}
