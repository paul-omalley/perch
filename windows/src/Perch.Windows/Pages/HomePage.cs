using System.Windows;
using System.Windows.Controls;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;

namespace Perch.Windows.Pages;

/// <summary>Home: how Perch is doing, and a card for every device. Pick a card and the sidebar fills with that device's pages.</summary>
internal sealed class HomePage : PerchPage
{
    private readonly FeatureHost features;
    private readonly Action<DeviceInfo> select;

    public HomePage(FeatureHost features, Action<DeviceInfo> select) { this.features = features; this.select = select; }

    public override string Id => "home";
    public override string Title => "Home";
    public override SymbolRegular Icon => SymbolRegular.Home24;

    public override FrameworkElement Build(PageContext ctx)
    {
        var host = ctx.Host;
        var content = new List<UIElement>();

        // Status of Perch itself.
        var status = new List<UIElement>
        {
            Ui.ToggleRow("Perch is running", host.IsPaused ? "Paused: the mouse hooks are off and the ELECOM driver is reset." : "Remapping is on.", !host.IsPaused,
                         on => host.SetPaused(!on)),
        };
        content.Add(Ui.Section(null, null, status.ToArray()));
        var elecom = ((Engine.PerchEngine)host).ElecomStatus;
        if (elecom.Contains("Mouse Assistant is running"))
            content.Add(Ui.Notice(elecom, StatusTone.Warning));

        // What every device shares: set things here once, then adjust a device on its own pages.
        content.Add(Ui.Text("Shared by every device", 16, FontWeights.SemiBold).WithMargin(2, 4, 0, 8));
        var tiles = new WrapPanel();
        void Tile(string title, string detail, SymbolRegular symbol, string page)
        {
            if (!features.GlobalPages().Any(p => p.Id == page) && page != "general") return;
            var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            text.Children.Add(Ui.Text(title, 14, FontWeights.SemiBold, wrap: false));
            text.Children.Add(Ui.Text(detail, 12, null, secondary: true).WithMargin(0, 2, 0, 0));
            var icon = new SymbolIcon(symbol) { FontSize = 22, Margin = new Thickness(0, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            row.Children.Add(icon); row.Children.Add(text);
            var card = Ui.Card(row, 14);
            card.Width = 300; card.Height = 76;
            card.Margin = new Thickness(0, 0, 14, 14);
            card.Cursor = System.Windows.Input.Cursors.Hand;
            card.MouseLeftButtonUp += (_, _) => ctx.Navigate(page);
            card.Focusable = true;
            card.FocusVisualStyle = null;
            System.Windows.Automation.AutomationProperties.SetName(card, title + ". " + detail);
            card.KeyDown += (_, e) => { if (e.Key is System.Windows.Input.Key.Enter or System.Windows.Input.Key.Space) { e.Handled = true; ctx.Navigate(page); } };
            tiles.Children.Add(card);
        }
        Tile("Effects", "Spotlight, magnifier and the cursor ring", SymbolRegular.Sparkle24, "pointer.shared.effects");
        Tile("Pointer speed", "How fast the pointer goes when slowed", SymbolRegular.CursorHover24, "pointer.shared.speed");
        Tile("Wheel and scrolling", "Direction, smooth scrolling and ball scroll", SymbolRegular.ArrowSort24, "pointer.shared.wheel");
        Tile("Keystrokes", "Key caps on screen and keyboard sounds", SymbolRegular.Keyboard24, "pointer.shared.keystrokes");
        Tile("Keep Awake", "Stop the PC sleeping while you present", SymbolRegular.WeatherSunny24, "pointer.shared.keepawake");
        Tile("Desktop", "Hide the desktop icons, dim all but the active window", SymbolRegular.Desktop24, "pointer.shared.desktop");
        Tile("Mirror", "Your camera in a small window over everything", SymbolRegular.Video24, "pointer.shared.mirror");
        Tile("Macros", "Lists of keys, text and clicks a button can play", SymbolRegular.RecordStop24, "macros");
        Tile("Backup and sync", "Back up, and keep your PCs and Macs in step", SymbolRegular.ArrowSync24, "sync.backup");
        Tile("Perch settings", "Startup, appearance and permissions", SymbolRegular.Settings24, "general");
        content.Add(tiles);
        content.Add(Ui.Caption("Change things here once, then adjust any device on its own pages.").WithMargin(2, 0, 0, 12));

        // Devices.
        var devices = features.Devices();
        content.Add(Ui.Text("Your devices", 16, FontWeights.SemiBold).WithMargin(2, 4, 0, 8));
        if (devices.Count == 0)
            content.Add(Ui.Notice("No devices found yet. Plug in or wake a mouse or keyboard Perch supports and it will appear here.", StatusTone.Info));
        var wrap = new WrapPanel();
        foreach (var d in devices.OrderBy(d => d.Class).ThenBy(d => d.Title)) wrap.Children.Add(Card(d));
        content.Add(wrap);

        return Ui.ScrollPage(Ui.PageHeader("Home", "Everything Perch can see on this PC."), content.ToArray());
    }

    private FrameworkElement Card(DeviceInfo d)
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
