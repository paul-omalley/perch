using System.Windows;
using System.Windows.Controls;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using static Perch.Keyboards.KeyboardUi;

namespace Perch.Keyboards;

/// <summary>
/// A keyboard that is not on a cable now (it is on Bluetooth, or unplugged), drawn read only from the keys Perch last read from it. Bluetooth and a 2.4 GHz receiver do not
/// carry a keyboard's settings channel on most boards, so nothing can be read or changed until it is plugged in.
/// </summary>
internal sealed class LastKnownKeysPage : PerchPage
{
    private readonly ViaDefinition definition;
    private readonly KeyboardDefinitions.LastKeys last;
    private readonly int vendorId;
    private int layer;
    private ContentControl? holder;

    public LastKnownKeysPage(ViaDefinition definition, KeyboardDefinitions.LastKeys last, int vendorId)
    {
        this.definition = definition; this.last = last; this.vendorId = vendorId;
    }

    public override string Id => "keyboards.lastknown";
    public override string Title => "Keys";
    public override SymbolRegular Icon => SymbolRegular.Keyboard24;
    public override int Order => 20;
    public override string? Subtitle => "As last read from the keyboard. Read only.";

    private IReadOnlyList<string> CustomNames() => definition.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList();
    private bool OsLayers => vendorId == Keychron.VendorId && last.Keymap.Layers >= 4 && KeychronOs.MacModifierIndexes(definition.CustomKeycodes).Count > 0;

    public override FrameworkElement Build(PageContext ctx)
    {
        holder = new ContentControl();
        holder.Content = Render();
        return holder;
    }

    private void Redraw() { if (holder != null) holder.Content = Render(); }

    private FrameworkElement Render()
    {
        var header = Ui.PageHeader(definition.Name, "Keys");
        var saved = last.Saved.ToLocalTime().ToString("d MMM yyyy, h:mm tt");
        var parts = new List<UIElement>
        {
            Ui.Notice($"Last read from the keyboard on {saved}. It is not on a cable now (Bluetooth and a 2.4 GHz receiver do not carry its keys), so this is read only. Plug it in to change anything.", StatusTone.Info),
        };
        var layers = last.Keymap.Layers;
        if (layer >= layers) layer = 0;
        parts.Add(Segmented(Enumerable.Range(0, layers).Select(l => OsLayers && KeychronOs.Name(l, layers) is { } n ? $"Layer {l} · {n}" : $"Layer {l}").ToList(), layer, l => { layer = l; Redraw(); }));
        var naming = OsLayers && KeychronOs.IsWindows(layer) ? KeyNaming.Windows : KeyNaming.Mac;
        var keys = definition.VisibleKeys(last.Options);
        var canvas = new KeyboardCanvas(keys, key => last.Keymap.Code(layer, key.Row, key.Col) is ushort c ? QmkKeycode.Label(c, CustomNames(), naming) : null, _ => { });
        canvas.Refresh();
        parts.Add(Ui.Card(canvas, 14).WithMargin(0, 0, 0, 18));
        return Ui.ScrollPage(header, parts.ToArray());
    }
}
