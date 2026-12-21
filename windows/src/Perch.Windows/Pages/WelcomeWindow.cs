using System.Windows;
using System.Windows.Controls;
using Perch.Core.Design;
using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Elecom;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

/// <summary>
/// The first-run window, the Mac's Welcome window for Windows: what Perch is, where it lives (the tray, which Windows often tucks into the hidden icons), start at
/// login, and what ELECOM mice need (Mouse Assistant installed but not running). It has no permissions to ask for, which is most of the Mac one. It updates itself
/// as things change, can be opened again from Perch Settings, and "Start using Perch" opens Perch and remembers it has been seen. 540 by 640.
/// </summary>
internal sealed class WelcomeWindow : FluentWindow
{
    private readonly Action openPerch;
    private readonly StackPanel cards = new();
    private readonly System.Windows.Threading.DispatcherTimer tick = new() { Interval = TimeSpan.FromSeconds(2) };
    private string signature = "";

    public WelcomeWindow(Action openPerch)
    {
        this.openPerch = openPerch;
        Title = "Welcome to Perch";
        Width = 540; Height = 640; MinWidth = 440; MinHeight = 480;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        WindowBackdropType = WindowBackdropType.None;
        ExtendsContentIntoTitleBar = true;

        var root = new Grid();
        root.SetResourceReference(Panel.BackgroundProperty, PerchTheme.Window);
        root.SetResourceReference(System.Windows.Documents.TextElement.FontFamilyProperty, PerchTheme.FontFamilyKey);
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var bar = new TitleBar { Title = Title, ShowMinimize = false, ShowMaximize = false };
        Grid.SetRow(bar, 0);
        root.Children.Add(bar);

        var head = new StackPanel { Margin = new Thickness(28, 8, 28, 16), HorizontalAlignment = HorizontalAlignment.Center };
        head.Children.Add(PerchText.Line(PerchTypeScale.LargeTitle, "Welcome to Perch", FontWeights.Bold, heading: true));
        var intro = Ui.Text("Your mice, trackballs, keyboards and presenting tools, set up your way. Perch runs near the clock and replaces the vendors' own apps.", PerchTypeScale.Body.Size, null, secondary: true);
        intro.TextAlignment = TextAlignment.Center; intro.MaxWidth = 420; intro.Margin = new Thickness(0, 8, 0, 0);
        head.Children.Add(intro);

        var scroller = new ScrollViewer { Content = new StackPanel { Children = { head, cards } }, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        cards.Margin = new Thickness(28, 0, 28, 12);
        Grid.SetRow(scroller, 1);
        root.Children.Add(scroller);

        var start = Ui.ButtonFor("Start using Perch", Finish, accent: true);
        start.IsDefault = true; start.MinWidth = 220; start.HorizontalAlignment = HorizontalAlignment.Center; start.Margin = new Thickness(0, 14, 0, 18);
        Grid.SetRow(start, 2);
        root.Children.Add(start);
        Content = root;

        Rebuild();
        tick.Tick += (_, _) => Rebuild();
        tick.Start();
        Closed += (_, _) => { tick.Stop(); AppearanceSettings.SetWelcomeShown(true); };
    }

    private void Finish()
    {
        AppearanceSettings.SetWelcomeShown(true);
        Close();
        try { openPerch(); } catch (Exception e) { Log.Warn("The welcome window could not open Perch: " + e.Message); }
    }

    /// <summary>The cards, rebuilt only when what they say changes (a login switch flipped, Mouse Assistant started or closed), so a click is never lost to a redraw.</summary>
    private void Rebuild()
    {
        var login = false;
        try { login = Startup.IsEnabled; } catch (Exception e) { Log.Warn("Could not read Start with Windows: " + e.Message); }
        var assistantInstalled = File.Exists(Paths.ElecomAgentDll);
        var assistantRunning = ElecomEngine.MouseAssistantRunning();
        var optionsPlus = OptionsPlusRunning();
        var now = $"{login}|{assistantInstalled}|{assistantRunning}|{optionsPlus}";
        if (now == signature) return;
        signature = now;
        cards.Children.Clear();

        cards.Children.Add(Card(SymbolRegular.Pin24, "Find Perch near the clock",
            "Perch has no window until you open it. Look for its bird by the clock. Windows may tuck it behind the up arrow (hidden icons): drag it out to keep it in view. Click it to open Perch, or right-click for the quick menu."));

        var loginSwitch = new ToggleSwitch { IsChecked = login, HorizontalAlignment = HorizontalAlignment.Left, OnContent = "On", OffContent = "Off" };
        System.Windows.Automation.AutomationProperties.SetName(loginSwitch, "Open Perch at login");
        void SetLogin(bool on)
        {
            try { Startup.Set(on); } catch (Exception e) { Log.Error("Could not change Start with Windows", e); }
        }
        loginSwitch.Checked += (_, _) => SetLogin(true);
        loginSwitch.Unchecked += (_, _) => SetLogin(false);
        cards.Children.Add(Card(SymbolRegular.Power24, "Open Perch at login", "So your buttons work as soon as you sit down. It opens quietly near the clock.", loginSwitch));

        var assistantBody = assistantInstalled
            ? "Perch uses ELECOM's driver for the IST Pro and HUGE buttons, so keep Mouse Assistant installed, but do not run it at the same time. Perch never bundles it."
            : "Only needed for an ELECOM mouse such as the IST Pro or HUGE: Perch talks to them through ELECOM's own driver, which comes with ELECOM Mouse Assistant. Install it, then restart Perch. Other mice do not need it.";
        var assistant = Card(assistantInstalled ? SymbolRegular.CheckmarkCircle24 : SymbolRegular.Info24, assistantInstalled ? "ELECOM Mouse Assistant found" : "ELECOM mice need Mouse Assistant", assistantBody);
        cards.Children.Add(assistant);
        if (assistantRunning)
            cards.Children.Add(Warning("ELECOM Mouse Assistant is running. Quit it so Perch can run your ELECOM mouse.", "Quit Mouse Assistant", MouseAssistantControl.Quit));
        if (optionsPlus)
            cards.Children.Add(Warning("Logi Options+ is running. Quit it so Perch can run your Logitech devices.", null, null));
    }

    private static bool OptionsPlusRunning()
    {
        try
        {
            var names = new List<string>();
            foreach (var p in System.Diagnostics.Process.GetProcesses()) { using (p) { try { names.Add(p.ProcessName); } catch (Exception) { } } }
            return Conflicts.Detect(names).OptionsPlus;
        }
        catch (Exception) { return false; }
    }

    private static FrameworkElement Card(SymbolRegular symbol, string title, string body, UIElement? control = null)
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(40) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var icon = new SymbolIcon(symbol) { FontSize = 22, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) };
        icon.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, PerchTheme.Accent);
        var text = new StackPanel();
        text.Children.Add(Ui.Text(title, PerchTypeScale.Headline.Size, FontWeights.SemiBold));
        text.Children.Add(Ui.Text(body, PerchTypeScale.Callout.Size, null, secondary: true).WithMargin(0, 2, 0, 0));
        if (control != null) text.Children.Add(((FrameworkElement)control).WithMargin(0, 8, 0, 0));
        Grid.SetColumn(icon, 0); Grid.SetColumn(text, 1);
        grid.Children.Add(icon); grid.Children.Add(text);
        var card = Ui.Card(grid, 14);
        card.Margin = new Thickness(0, 0, 0, 12);
        System.Windows.Automation.AutomationProperties.SetName(card, title);
        return card;
    }

    private static FrameworkElement Warning(string text, string? buttonTitle, Action? action) =>
        HomeUi.Attention(SymbolRegular.Warning24, text, buttonTitle, action);
}
