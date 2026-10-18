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
