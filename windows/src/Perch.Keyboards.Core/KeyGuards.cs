using System.Globalization;

namespace Perch.Keyboards.Core;

/// <summary>Checks made before something is written to a keyboard, so a slip does not cost anything.</summary>
public static class KeyGuards
{
    /// <summary>
    /// A sentence to show before this code is put on a key, or null if it is an ordinary key. The codes that restart the keyboard into
    /// its bootloader, restart it, or erase its settings do exactly that when pressed, which is rarely what a key is for.
    /// </summary>
    public static string? ConfirmationFor(ushort code) => code switch
    {
        0x7C00 => "This key will put the keyboard into its bootloader (update mode) when pressed. It stops being a keyboard until it is unplugged and plugged in again. Use it?",
        0x7C01 => "This key will restart the keyboard when pressed. Use it?",
        0x7C03 => "This key will erase the keyboard's saved settings (keys, macros and lighting) when pressed. Use it?",
        0x7C02 => "This key turns the keyboard's debug mode on and off. Use it?",
        _ => null,
    };

    /// <summary>The dangerous codes (boot, reboot, erase, debug) among these.</summary>
    public static List<ushort> HazardsIn(IEnumerable<ushort> codes) => codes.Where(QmkKeycode.Hazardous.Contains).Distinct().OrderBy(c => c).ToList();

    /// <summary>The dangerous codes a macro would send when it runs.</summary>
    public static List<ushort> HazardsIn(IEnumerable<MacroAction> actions) =>
        HazardsIn(actions.Where(a => a.Kind is MacroKind.Tap or MacroKind.Down or MacroKind.Up).Select(a => a.Key));

    /// <summary>The Alice Duo's layer 0 has a Grave key at its top right on purpose. Loads and restores never change it without a typed confirmation.</summary>
    public const int ProtectedVendorId = 0x4F57, ProtectedProductId = 0x4110;
    public const ushort Grave = 0x0035;

    /// <summary>
    /// The layer 0 keys of this keyboard that a load or restore may not change without the person typing a confirmation: on the Alice Duo, its top-right key
    /// (the rightmost key of the top row, as drawn for the chosen layout options) and any layer 0 key that is a Grave key now. Empty for any other keyboard.
    /// </summary>
    public static HashSet<(int Layer, int Row, int Col)> ProtectedKeys(int vendorId, int productId, ViaDefinition definition, IReadOnlyList<int> options, ViaKeymap current)
    {
        var set = new HashSet<(int, int, int)>();
        if (vendorId != ProtectedVendorId || productId != ProtectedProductId) return set;
        var keys = definition.VisibleKeys(options);
        if (keys.Count > 0)
        {
            var minY = keys.Min(k => k.Center().Y);
            var topRight = keys.Where(k => k.Center().Y <= minY + 0.7).OrderByDescending(k => k.Center().X).First();
            set.Add((0, topRight.Row, topRight.Col));
        }
        for (var r = 0; r < current.Rows; r++)
            for (var c = 0; c < current.Cols; c++)
                if (current.Code(0, r, c) is Grave or (ushort)0x7C16) set.Add((0, r, c));
        return set;
    }

    /// <summary>
    /// What a load or restore needs checking for before anything is sent: dangerous codes among the new key, knob and macro codes (those are refused), and which of
    /// the key changes land on protected keys (those need a typed confirmation).
    /// </summary>
    public static (List<ushort> Hazards, List<(int Layer, int Row, int Col)> Protected) Assess(
        int vendorId, int productId, ViaDefinition definition, IReadOnlyList<int> options, ViaKeymap current,
        IReadOnlyList<(int Layer, int Row, int Col, ushort Code)> keyChanges, IEnumerable<ushort> knobCodes, IEnumerable<ushort> macroCodes)
    {
        var hazards = HazardsIn(keyChanges.Select(c => c.Code).Concat(knobCodes).Concat(macroCodes));
        var guarded = ProtectedKeys(vendorId, productId, definition, options, current);
        return (hazards, keyChanges.Where(c => guarded.Contains((c.Layer, c.Row, c.Col))).Select(c => (c.Layer, c.Row, c.Col)).ToList());
    }
}

/// <summary>What loading a saved layout would change, in words, so the person can see it before it happens.</summary>
public sealed record LayoutChange(int KeyChanges, int KnobChanges, IReadOnlyList<int> KeysPerLayer)
{
    /// <summary>Keys whose RMK native action would be written, or cleared back to a plain key (a Vial keyboard only).</summary>
    public int NativeChanges { get; init; }
    public bool IsEmpty => KeyChanges == 0 && KnobChanges == 0 && NativeChanges == 0;
    /// <summary>Keys on the layer the person types on would change.</summary>
    public bool TouchesLayerZero => KeysPerLayer.Count > 0 && KeysPerLayer[0] > 0;

    public static LayoutChange Between(ViaKeymap current, ViaKeymap target, int knobChanges = 0)
    {
        var perLayer = new int[current.Layers];
        foreach (var d in target.Differences(current)) perLayer[d.Layer]++;
        return new LayoutChange(perLayer.Sum(), knobChanges, perLayer);
    }

    /// <summary>For example "12 keys will change (layer 0: 3, layer 2: 9)".</summary>
    public string Describe()
    {
        if (IsEmpty) return "Nothing would change: the keyboard already matches that layout.";
        var parts = new List<string>();
        if (KeyChanges > 0)
        {
            var where = string.Join(", ", KeysPerLayer.Select((n, l) => (n, l)).Where(t => t.n > 0).Select(t => $"layer {t.l}: {t.n}"));
            parts.Add($"{KeyChanges} key{(KeyChanges == 1 ? "" : "s")} will change ({where})");
        }
        if (KnobChanges > 0) parts.Add($"{KnobChanges} knob setting{(KnobChanges == 1 ? "" : "s")} will change");
        if (NativeChanges > 0) parts.Add($"{NativeChanges} native key action{(NativeChanges == 1 ? "" : "s")} will be written or cleared");
        return string.Join("; ", parts) + ".";
    }
}
