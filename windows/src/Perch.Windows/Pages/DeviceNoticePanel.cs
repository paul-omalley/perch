using System.Windows;
using System.Windows.Controls;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;

namespace Perch.Windows.Pages;

/// <summary>
/// The "new mouse found" and "new keyboard found" cards on Home: one for each device that has a prompt, with the buttons the device's feature gives it
/// (Set up, Not now, Ignore for a mouse; Choose file, Find online for a keyboard with no key layout). Empty, and collapsed, when nothing is waiting.
/// Call <see cref="Update"/> as often as you like (the Home page does each second): it only redraws when something changed.
/// </summary>
internal sealed class DeviceNoticePanel
{
    private readonly Action<DeviceInfo> select;
    private readonly Dictionary<string, string> messages = new();       // by device kind: the line a card shows after one of its buttons was pressed
    private IReadOnlyList<DeviceInfo> last = Array.Empty<DeviceInfo>();
    private string signature = "\0";
    private bool busy;

    public StackPanel Root { get; } = new() { Margin = new Thickness(0, 0, 0, 8), Visibility = Visibility.Collapsed };

    public DeviceNoticePanel(Action<DeviceInfo> select) { this.select = select; }

    public void Update(IEnumerable<DeviceInfo> devices)
    {
        last = devices.ToList();
        var noticed = last.Where(d => d.Notice != null).ToList();
        var now = string.Join("|", noticed.Select(d => $"{d.Kind}/{d.Notice!.Heading}/{messages.GetValueOrDefault(d.Kind)}/{busy}"));
        if (now == signature) return;
        signature = now;
        Root.Children.Clear();
        foreach (var d in noticed) Root.Children.Add(Card(d));
        Root.Visibility = noticed.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    private UIElement Card(DeviceInfo d)
    {
        var notice = d.Notice!;
        var stack = new StackPanel();
        var head = new StackPanel { Orientation = Orientation.Horizontal };
        head.Children.Add(new SymbolIcon(d.Class == DeviceClass.Keyboard ? SymbolRegular.Keyboard24 : SymbolRegular.Cursor24) { FontSize = 22, Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center });
        head.Children.Add(Ui.Text(notice.Heading, 15, FontWeights.SemiBold, wrap: false));
        stack.Children.Add(head);
        var body = Ui.Text(notice.Body, 12, null, secondary: true);
        body.Margin = new Thickness(0, 6, 0, 0);
        stack.Children.Add(body);
        if (messages.GetValueOrDefault(d.Kind) is { } message)
        {
            var line = Ui.Text(message, 12);
            line.Margin = new Thickness(0, 6, 0, 0);
            stack.Children.Add(line);
        }
        var buttons = new WrapPanel { Margin = new Thickness(0, 10, 0, 0) };
        foreach (var action in notice.Actions)
        {
            var a = action;
            var button = Ui.ButtonFor(a.Title, () => _ = Press(d, a), accent: a.Accent);
            button.Margin = new Thickness(0, 0, 8, 0);
            button.IsEnabled = !busy;
            buttons.Children.Add(button);
        }
        stack.Children.Add(buttons);
        var card = Ui.Card(stack, 14);
        card.Margin = new Thickness(0, 0, 0, 10);
        System.Windows.Automation.AutomationProperties.SetName(card, notice.Heading);
        return card;
    }

    private async Task Press(DeviceInfo d, DeviceNoticeAction action)
    {
        if (busy) return;
        busy = true;
        Redraw();
        string? message = null;
        try { message = await action.Run(); }
        catch (Exception e) { Log.Warn("A device prompt's button failed: " + e.Message); message = "That did not work: " + e.Message; }
        busy = false;
        if (message != null) messages[d.Kind] = message; else messages.Remove(d.Kind);
        if (action.OpensDevice) select(d);
        Redraw();
    }

    private void Redraw() { signature = "\0"; Update(last); }
}
