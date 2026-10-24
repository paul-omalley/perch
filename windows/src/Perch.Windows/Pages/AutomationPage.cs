using System.Windows;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Control;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;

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
                         AppearanceSettings.LinksRunAny, on => AppearanceSettings.SetAutomation(linksRunAny: on)),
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
                }, SymbolRegular.ArrowSync24))),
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
                }, SymbolRegular.Add24))),
        };

        var examples = Ui.Stack(6,
            Ui.Text("Stream Deck", 13, FontWeights.SemiBold),
            Ui.Caption("Install the Perch plugin, then drag its buttons on. They read the token from automation.json and light up from Perch's state."),
            Ui.Text("Power Automate Desktop", 13, FontWeights.SemiBold),
            Ui.Caption("Add a \"Run application\" step that runs the perch tool above with arguments such as:  keep-awake on --minutes 30   or   focus-dim toggle.  A \"Run PowerShell script\" step also works:  Start-Process \"perch://focus-dim/toggle\""),
            Ui.Text("Command line", 13, FontWeights.SemiBold),
            Ui.Caption("perch keep-awake on --until 5pm      perch keep-awake on --app Teams      perch focus-dim toggle\nperch set scroll.direction natural      perch get scroll.smooth      perch action snapLeft      perch state"),
            Ui.Text("Links", 13, FontWeights.SemiBold),
            Ui.Caption("perch://keep-awake/on?minutes=30      perch://hide-desktop/toggle      perch://setting/set?key=scroll.smooth&value=off"));

        return Ui.ScrollPage(Ui.FormColumn, Ui.PageHeader("Automation", "Control Perch from scripts, links and a Stream Deck."),
            Ui.Section("Switches", null, switches.ToArray()),
            Ui.Section("Connection", null, status.ToArray()),
            Ui.Section("Examples", null, examples));
    }
}
