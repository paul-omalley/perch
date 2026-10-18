using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Core.Config;
using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using TextBox = System.Windows.Controls.TextBox;

namespace Perch.Logitech;

/// <summary>
/// The Logitech page under "Perch": what receivers and devices Perch found, other software that fights over them, and a read-only
/// dump of what each device reports (its features and controls) for when something does not show up or behave.
/// </summary>
internal sealed class LogitechOverviewPage : LogitechPageBase
{
    private TextBox? dump;

    public LogitechOverviewPage(LogitechService svc, IPerchHost host) : base(svc, host) { }

    public override string Id => "logitech.overview";
    public override string Title => "Logitech";
    public override SymbolRegular Icon => SymbolRegular.Cursor24;
    public override int Order => 70;
    public override string? Subtitle => "Receivers and devices";
    protected override string HeaderTitle => "Logitech";
    protected override string? HeaderSubtitle => "Receivers, devices and what they report";

    protected override string Signature() => string.Join("|", Svc.Devices().Select(d => $"{d.Kind};{d.Subtitle};{d.Status}")) + "#" + Svc.LinkCount;

    protected override IEnumerable<UIElement> BuildBody(PageContext ctx)
    {
        var body = new List<UIElement>();
        body.AddRange(ConflictNotices(null));

        var devices = Svc.Devices();
        if (Svc.LinkCount == 0)
            body.Add(Ui.Notice("No Logitech receiver found. Plug in the Bolt or Lightspeed receiver and give it a few seconds. If it is plugged in and this stays, press the button below and send me what it lists.", StatusTone.Info));
        else if (devices.Count == 0)
            body.Add(Ui.Notice("A receiver is open but no device has answered yet. Move the mouse to wake it. Devices that sleep are found again every ten seconds.", StatusTone.Info));

        if (devices.Count > 0)
        {
            var rows = devices.Select(d =>
            {
                var chip = Ui.Chip(d.Status, d.Tone);
                var right = Ui.Horizontal(chip);
                return (UIElement)Ui.Row(d.Title, d.Subtitle, right);
            }).ToArray();
            body.Add(Ui.Section("Connected", "Mice, trackballs and presenters Perch can manage.", rows));
        }

        dump = new TextBox
        {
            IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap, FontFamily = new FontFamily("Consolas"), FontSize = 12,
            MinHeight = 160, MaxHeight = 420, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            Text = "Press \"Read everything\" to list what Windows shows for Logitech and what each connected device says it can do. Nothing is written to any device.",
        };
        var buttons = Ui.Horizontal(
            Ui.ButtonFor("Read everything", ReadAll, SymbolRegular.ArrowClockwise24, accent: true),
            Ui.ButtonFor("Copy", Copy, SymbolRegular.Copy24));
        body.Add(Ui.Section("What the devices report", "Read only. Useful when a device does not show up or a control does not behave.", buttons.WithMargin(0, 0, 0, 8), dump));
        return body;
    }

    private async void ReadAll()
    {
        try
        {
            if (dump != null) dump.Text = "Reading… (a device that is asleep can take a few seconds)";
            var text = await Svc.DescribeAsync();
            if (dump != null) dump.Text = text;
        }
        catch (Exception e)
        {
            Log.Error("logitech: reading the devices failed", e);
            if (dump != null) dump.Text = "That did not work: " + e.Message;
        }
    }

    private void Copy()
    {
        try { if (dump != null && dump.Text.Length > 0) Clipboard.SetText(dump.Text); }
        catch (Exception e) { Log.Warn("logitech: could not copy: " + e.Message); }
    }
}
