using Perch.Core.Config;
using Perch.Core.Input;

namespace Perch.Pointer.Core;

// The hold-to-peek cheat sheet, the Windows side of the Mac's CheatSheet.swift: what each control does in the app in front, the Actions Rings,
// and the keyboard's layers. This only decides what is on the sheet; the overlay draws it.

/// <summary>The optional global shortcut that shows the sheet while it is held. Unset by default.</summary>
public sealed class CheatSheetSettings
{
    public int? KeyCode { get; set; }
    public List<string> Modifiers { get; set; } = new();
}

public sealed record CheatSheetDevice(string Kind, string Title, IReadOnlyList<ControlInfo> Controls);
/// <param name="FromApp">This app has its own setting for the control; otherwise it is the same as everywhere.</param>
public sealed record CheatSheetRow(string Control, string Action, bool FromApp);
/// <param name="Slots">The bubbles clockwise from the top; "" is an empty one.</param>
public sealed record CheatSheetRing(string Control, IReadOnlyList<string> Slots, bool FromApp);
public sealed record CheatSheetSection(string Title, IReadOnlyList<CheatSheetRow> Rows, IReadOnlyList<CheatSheetRing> Rings);
public sealed record CheatSheetKeyPlace(double X, double Y, double W, double H, int Row, int Col);
public sealed record CheatSheetKey(double X, double Y, double W, double H, string Label);
public sealed record CheatSheetLayer(int Index, IReadOnlyList<CheatSheetKey> Keys);
/// <param name="Note">Why there are no layers to show, or null.</param>
public sealed record CheatSheetBoard(string Title, IReadOnlyList<CheatSheetLayer> Layers, string? Note);

public static class CheatSheet
{
    public const int MaxLayers = 4;
    private const ushort Transparent = 1;

    /// <summary>One section for each device, holding only the controls that do something other than their normal job.</summary>
    public static IReadOnlyList<CheatSheetSection> Sections(AppConfig config, string? app, IEnumerable<CheatSheetDevice> devices, Func<ActionSpec, string> describe)
    {
        var sections = new List<CheatSheetSection>();
        foreach (var device in devices)
        {
            var scope = new BindingScope(device.Kind, app);
            var rows = new List<CheatSheetRow>();
            var rings = new List<CheatSheetRing>();
            foreach (var control in device.Controls)
            {
                var fromApp = config.BindingSource(control.Trigger, scope)?.App != null;
                var action = config.EffectiveBinding(control.Trigger, scope)?.Action;
                if (action == null || action.Kind == ActionKinds.Passthrough)
                {
                    // The app turns off what the control does elsewhere: worth saying.
                    if (fromApp) rows.Add(new(control.Title, "Normal action", true));
                    continue;
                }
                if (action.Kind == ActionKinds.Ring)
                    rings.Add(new(control.Title, ActionsRingSpec.From(action).Slots.Select(s => s.Kind == ActionKinds.None ? "" : Describe(s, describe)).ToList(), fromApp));
                else rows.Add(new(control.Title, Describe(action, describe), fromApp));
            }
            if (rows.Count > 0 || rings.Count > 0) sections.Add(new(device.Title, rows, rings));
        }
        return sections;
    }

    /// <summary>Typed text and shell commands are never repeated: they can hold secrets.</summary>
    private static string Describe(ActionSpec action, Func<ActionSpec, string> describe) =>
        action.Kind == ActionKinds.TypeText ? "Type text" : action.Kind == ActionKinds.Shell ? "Run a command" : describe(action);

    /// <summary>The keyboard's layers: the base layer, then each layer that changes anything. A see-through or empty key has no label.</summary>
    public static IReadOnlyList<CheatSheetLayer> Layers(int count, IReadOnlyList<CheatSheetKeyPlace> keys, Func<int, int, int, ushort?> code, Func<int, ushort, string> label)
    {
        var layers = new List<CheatSheetLayer>();
        for (var layer = 0; layer < count && layers.Count < MaxLayers; layer++)
        {
            var used = false;
            var drawn = keys.Select(k =>
            {
                var c = code(layer, k.Row, k.Col) ?? 0;
                if (c > Transparent) used = true;
                return new CheatSheetKey(k.X, k.Y, k.W, k.H, c > Transparent ? label(layer, c) : "");
            }).ToList();
            if (layer == 0 || used) layers.Add(new(layer, drawn));
        }
        return layers;
    }
}
