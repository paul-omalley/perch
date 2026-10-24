using System.Windows;
using System.Windows.Controls;
using Perch.Devices.Core;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using SymbolRegular = Wpf.Ui.Controls.SymbolRegular;

namespace Perch.Devices;

/// <summary>The mice Perch has seen (other than the IST Pro and HUGE), and the ones that were hidden, so a hidden one can be brought back.</summary>
internal sealed class KnownMicePage : PerchPage
{
    private readonly DevicesFeature feature;
    public KnownMicePage(DevicesFeature feature) { this.feature = feature; }

    public override string Id => "devices.mice";
    public override string Title => "Other mice";
    public override SymbolRegular Icon => SymbolRegular.Cursor24;
    public override int Order => 200;
    public override string? Subtitle => "Mice Perch has seen on this PC.";

    public override FrameworkElement Build(PageContext ctx)
    {
        var content = new List<UIElement>();
        try
        {
            var (known, hidden) = feature.Registry();
            if (known.Count == 0 && hidden.Count == 0)
                content.Add(Ui.Notice("No other mice have been seen yet. Plug one in and it will be listed here and on Home.", StatusTone.Info));

            if (known.Count > 0)
            {
                var rows = known.Select(k => (UIElement)Ui.Row(k.Traits.Name, $"USB {k.Traits.VendorID:X4}:{k.Traits.ProductID:X4}",
                    Ui.Horizontal(Ui.ButtonFor("Hide", () => { feature.Hide(k.Kind); Refresh(ctx); }),
                                  Ui.ButtonFor("Forget", () => { Forget(k.Kind); Refresh(ctx); })))).ToArray();
                content.Add(Ui.Section("Seen before", "Forgetting a mouse that is plugged in only makes Perch notice it afresh.", rows));
            }
            if (hidden.Count > 0)
            {
                var rows = hidden.Select(k => (UIElement)Ui.Row(k.Traits?.Name ?? k.Kind, k.Traits == null ? null : $"USB {k.Traits.VendorID:X4}:{k.Traits.ProductID:X4}",
                    Ui.Horizontal(Ui.ButtonFor("Show again", () => { feature.Show(k.Kind); Refresh(ctx); }),
                                  Ui.ButtonFor("Forget", () => { Forget(k.Kind); Refresh(ctx); })))).ToArray();
                content.Add(Ui.Section("Hidden", "These are kept off Home. Mice that Perch handles elsewhere (Logitech devices and the keyboards' own mouse parts) never appear here.", rows));
            }
        }
        catch (Exception e)
        {
            content.Add(Ui.Notice("This list could not be read: " + e.Message, StatusTone.Bad));
        }
        return Ui.ScrollPage(Ui.PageHeader("Other mice", Subtitle), content.ToArray());
    }

    private void Refresh(PageContext ctx) => ctx.Navigate(Id);

    /// <summary>Forgets a mouse at once, with Undo for ten seconds.</summary>
    private void Forget(string kind)
    {
        if (feature.ForgetUndoable(kind) is not { } forgotten) return;
        ToastCenter.OfferUndo($"Forgot {forgotten.Name}", forgotten.Undo);
    }
}
