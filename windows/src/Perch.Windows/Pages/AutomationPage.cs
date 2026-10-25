using System.Windows;
using System.Windows.Controls;
using Perch.Pointer.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Control;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

/// <summary>Automation: control Perch from the command line, links, Power Automate Desktop and the Stream Deck. These switches belong to this PC and are never synced.</summary>
internal sealed class AutomationPage : PerchPage
{
    public override string Id => "automation";
    public override string Title => "Automation";
    public override SymbolRegular Icon => SymbolRegular.PlugConnected24;
    public override int Order => 900;

    public override FrameworkElement Build(PageContext ctx)
    {
        var service = (Application.Current as App)?.Automation;
        var switches = new List<UIElement>
        {
            Ui.ToggleRow("Allow automation", "Perch listens on this PC only, and every request needs the token below. Off stops it and removes the file that tells tools where to find Perch.",
                         AppearanceSettings.AutomationEnabled, on => AppearanceSettings.SetAutomation(enabled: on)).Anchor("automation.allow"),
            Ui.ToggleRow("Allow perch:// links", "Links such as perch://keep-awake/on?minutes=30 run the safe commands: turning features on and off, pausing, and a few settings.",
                         AppearanceSettings.LinksEnabled, on => AppearanceSettings.SetAutomation(links: on)).Anchor("automation.links"),
            Ui.ToggleRow("Let links run any command", "Also lets a link press a button action or run a macro. Leave this off unless you need it: any web page can open a link.",
                         AppearanceSettings.LinksRunAny, on => AppearanceSettings.SetAutomation(linksRunAny: on)).Anchor("automation.links-any"),
        };

        var tokenText = Ui.Text(service?.Running == true ? $"Listening on 127.0.0.1:{service.Port}" : "Not running", 13, secondary: true);
        var status = new List<UIElement>
        {
            Ui.Row("Control server", "The address tools use. Perch picks another port if 47615 is busy, and writes it to automation.json.", tokenText),
            Ui.Row("Token", "Tools read it from automation.json, so you rarely need it. Copy it to use with your own scripts.", Ui.Horizontal(
                Ui.ButtonFor("Copy token", () => { if (service?.Token is { } t) Clipboard.SetText(t); }, SymbolRegular.Copy24),
                Ui.ButtonFor("Make a new token", () =>
                {
                    var ok = System.Windows.MessageBox.Show("Every tool and Stream Deck button will read the new token on its next try. Make a new one?", "Perch", System.Windows.MessageBoxButton.OKCancel, System.Windows.MessageBoxImage.Question);
                    if (ok == System.Windows.MessageBoxResult.OK) service?.NewToken();
                }, SymbolRegular.ArrowSync24))).Anchor("automation.token"),
        };

        var tool = AutomationService.CliPath;
        var links = new List<UIElement>
        {
            Ui.Caption("Safe commands run from a link: turning features on and off, pausing, and a few settings. Paste one into the Run box (Win+R), a shortcut, a web page or a Stream Deck button."),
        };
        links.AddRange(AutomationExamples.Links.Select(l => Example(l)));

        var toolRows = new List<UIElement>
        {
            Ui.Row("The perch tool", AutomationService.CliPath, Ui.Horizontal(
                Ui.ButtonFor("Copy path", () => Clipboard.SetText(AutomationService.CliPath), SymbolRegular.Copy24),
                Ui.ButtonFor(ProtocolRegistration.OnPath() ? "On my PATH" : "Add perch to my PATH", () =>
                {
                    try
                    {
                        ProtocolRegistration.AddToPath();
                        System.Windows.MessageBox.Show("Done. Open a new terminal window and type: perch ping", "Perch");
                    }
                    catch (Exception e) { Log.Error("Could not add perch to the PATH", e); System.Windows.MessageBox.Show("That did not work: " + e.Message, "Perch"); }
                }, SymbolRegular.Add24))).Anchor("automation.tool"),
        };
        toolRows.AddRange(AutomationExamples.ToolArguments.Select(a => Example(AutomationExamples.ToolLine("perch", a))));
        toolRows.Add(Ui.Caption("These work in a terminal once the perch tool is on your PATH (the button above). Exit codes: 0 done, 1 refused or failed, 2 bad usage, 3 Perch is not running, 4 not authorised. Add --launch to start Perch first and --json for the raw reply."));

        var automate = new List<UIElement>
        {
            Ui.Row("Power Automate for desktop", "Add a \"Run application\" step with the perch tool's path below and one of the arguments in the lines below, or a \"Run PowerShell script\" step.",
                Ui.ButtonFor("Open Power Automate", OpenPowerAutomate, SymbolRegular.Open24)).Anchor("automation.shortcuts"),
            Ui.Caption("Application path (paste into the \"Application path\" field):"),
            Example(tool),
            Ui.Caption("Or paste a whole line into a batch file, a shortcut or the Run box:"),
        };
        automate.AddRange(AutomationExamples.ToolLines(tool).Select(l => Example(l)));
        automate.Add(Example(AutomationExamples.PassThroughLine(tool)));
        automate.Add(Ui.Caption("The last line passes on whatever words the batch file is given, for example \"focus-dim toggle\". The state line prints text a later step can read."));
        automate.Add(Ui.Caption("In a \"Run PowerShell script\" step, a link works too:"));
        automate.Add(Example(AutomationExamples.PowerShellLink(AutomationExamples.Links[1])));

        var streamDeck = Ui.Stack(6,
            Ui.Caption("Install the Perch plugin (streamdeck/ in the repository), then drag its buttons on. They read the token from automation.json and light up from Perch's state."));

        var port = service == null || service.Port == 0 ? "Not running" : service.Port.ToString();
        status.Insert(1, Ui.Row("Port", "Tools find it in automation.json. Perch picks another port if 47615 is busy.", Ui.Horizontal(
            Ui.Text(port, 13, secondary: true).WithMargin(0, 0, 8, 0),
            Ui.ButtonFor("Copy", () => { if (service?.Port is > 0) Clipboard.SetText(service.Port.ToString()); }, SymbolRegular.Copy24))));
        status.Add(Ui.Caption("The token and port are in automation.json beside Perch's settings. They are never synced or put in a backup."));

        return Ui.ScrollPage(Ui.FormColumn, Ui.PageHeader("Automation", "Control Perch from scripts, links, Power Automate and a Stream Deck."),
            Ui.Section("Switches", null, switches.ToArray()),
            Ui.Section("Links", null, links.ToArray()),
            Ui.Section("The perch tool", null, toolRows.ToArray()),
            Ui.Section("Power Automate", null, automate.ToArray()),
            Ui.Section("Stream Deck", null, streamDeck),
            Ui.Section("Connection", null, status.ToArray()),
            Ui.Section("Commands", "Everything Perch can be asked to do. Links may run the safe ones; the guarded ones need the tool, a script or a Stream Deck (or \"Let links run any command\").", CommandList()));
    }

    /// <summary>One copy-ready line: the text in a fixed-width face, and a button that copies it (the Mac's "Copy this example").</summary>
    private static UIElement Example(string text)
    {
        var grid = new Grid { Margin = new Thickness(0, 2, 0, 2) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var label = new System.Windows.Controls.TextBox
        {
            Text = text, IsReadOnly = true, BorderThickness = new Thickness(0), Background = System.Windows.Media.Brushes.Transparent, FontFamily = new System.Windows.Media.FontFamily("Cascadia Mono, Consolas"),
            FontSize = 12, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center,
        };
        label.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, Perch.Platform.Ui.PerchTheme.Secondary);
        var copy = Ui.ButtonFor("Copy", () => { try { Clipboard.SetText(text); } catch (Exception e) { Log.Warn("Could not copy: " + e.Message); } }, SymbolRegular.Copy24);
        copy.Margin = new Thickness(8, 0, 0, 0);
        System.Windows.Automation.AutomationProperties.SetName(copy, "Copy this example");
        Grid.SetColumn(label, 0); Grid.SetColumn(copy, 1);
        grid.Children.Add(label); grid.Children.Add(copy);
        return grid;
    }

    /// <summary>Every command with its id, a "guarded" marker where a link may not run it, and what it does: the Mac page's Commands list, from the same table the server answers from.</summary>
    private static UIElement CommandList()
    {
        var list = new StackPanel();
        foreach (var c in Automation.Commands)
        {
            var grid = new Grid { Margin = new Thickness(0, 3, 0, 3) };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(210) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(70) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var id = new TextBlock { Text = c.Id, FontFamily = new System.Windows.Media.FontFamily("Cascadia Mono, Consolas"), FontSize = 12, VerticalAlignment = VerticalAlignment.Top, TextWrapping = TextWrapping.Wrap };
            id.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
            var marker = new TextBlock { Text = c.Safety == AutomationSafety.Guarded ? "guarded" : "", FontSize = 12, VerticalAlignment = VerticalAlignment.Top, Foreground = new System.Windows.Media.SolidColorBrush(Ui.ToneColor(StatusTone.Warning)) };
            var summary = Ui.Caption(c.Summary + (c.Args.Count > 0 ? "  (" + string.Join(", ", c.Args) + ")" : ""));
            summary.VerticalAlignment = VerticalAlignment.Top;
            Grid.SetColumn(id, 0); Grid.SetColumn(marker, 1); Grid.SetColumn(summary, 2);
            grid.Children.Add(id); grid.Children.Add(marker); grid.Children.Add(summary);
            System.Windows.Automation.AutomationProperties.SetName(grid, c.Id + (c.Safety == AutomationSafety.Guarded ? ", guarded, " : ", ") + c.Summary);
            list.Children.Add(grid);
        }
        return list;
    }

    /// <summary>Open Power Automate for desktop through its own link. It cannot be told whether it is installed first, so a failure says how to get it.</summary>
    private static void OpenPowerAutomate()
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-powerautomate:") { UseShellExecute = true })?.Dispose(); }
        catch (Exception e)
        {
            Log.Info("Power Automate did not open: " + e.Message);
            System.Windows.MessageBox.Show("Power Automate for desktop does not seem to be installed. It is free from the Microsoft Store (search for Power Automate).", "Perch");
        }
    }
}
