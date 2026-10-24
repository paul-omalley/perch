using System.Text;

namespace Perch.Keyboards.Core;

/// <summary>
/// Passes only reads to a keyboard: any packet that could change one (VIA's set commands, Vial's unlock, lock, setting and dynamic entry writes) is refused and counted.
/// The self check runs through this, so it cannot unlock, lock or change anything even by mistake.
/// </summary>
public sealed class ReadOnlyViaTransport : IViaTransport
{
    private readonly IViaTransport inner;
    public int Sent { get; private set; }
    public int Refused { get; private set; }
    public SortedDictionary<string, int> ByCommand { get; } = new();

    public ReadOnlyViaTransport(IViaTransport inner) { this.inner = inner; }

    /// <summary>Does this packet change a keyboard? (Vial's FE 0D is a read only for op 00, 01, 03, 05 and 07.)</summary>
    public static bool ChangesKeyboard(byte[] p)
    {
        if (p.Length < 3) return true;
        if (p[0] == Vial.Prefix)
        {
            if (p[1] == Vial.Sub.DynamicEntry) return p[2] is not (0x00 or 0x01 or 0x03 or 0x05 or 0x07);
            return p[1] is Vial.Sub.UnlockStart or Vial.Sub.Lock or Vial.Sub.SettingsSet or 0x04 or 0x0C;
        }
        return p[0] is 0x03 or 0x05 or 0x07 or 0x09 or 0x0F or 0x13 or 0x15 or 0x10;
    }

    public byte[]? Transact(byte[] packet, int timeoutMs)
    {
        if (ChangesKeyboard(packet)) { Refused++; return null; }
        Sent++;
        var key = packet[0] == Vial.Prefix ? $"FE {packet[1]:X2}" : $"{packet[0]:X2}";
        ByCommand[key] = ByCommand.GetValueOrDefault(key) + 1;
        return inner.Transact(packet, timeoutMs);
    }

    public void DiscardPending() => inner.DiscardPending();
}

/// <summary>The text of <c>Perch.exe --vial-check</c>: what a Vial keyboard answered, read only. Pure, so its shape is tested.</summary>
public static class VialReport
{
    public const string Heading = "Perch Vial check";

    /// <summary>One native action for the report: the words Perch reads it as, and its bytes (so what Perch could not read is still shown exactly).</summary>
    public static string NativeLine(byte[] payload) =>
        (RmkCodec.Decode(payload) is { } a ? RmkLabels.Name(a) + $" ({RmkNotation.Format(a)})" : "not read by Perch") + $" [{Convert.ToHexString(payload)}]";

    public static string Header(DateTime now, bool perchRunning)
    {
        var sb = new StringBuilder();
        sb.AppendLine($"{Heading}   {now:yyyy-MM-dd HH:mm:ss}   (read only: no unlock, lock or change is ever sent)");
        if (perchRunning) sb.AppendLine("Note: Perch itself is running and also talks to the keyboard; its replies can mix with this check's. Quit Perch and run the check again for a clean report.");
        return sb.ToString();
    }

    public static string Footer(ReadOnlyViaTransport t) =>
        $"Packets sent: {t.Sent} (by command: {string.Join(", ", t.ByCommand.Select(kv => $"{kv.Key} x{kv.Value}"))}); writes refused by the check's own filter: {t.Refused}";

    /// <summary>Everything about one Vial keyboard. False if a step that matters failed.</summary>
    public static bool Describe(string idText, string? product, VialIdentity identity, VialSession vial, ViaSession via, Action<string> L)
    {
        var ok = true;
        L($"Vial keyboard: {idText}  {product}");
        L($"  Vial protocol {identity.Protocol}, keyboard id {identity.KeyboardIdHex}");
        L($"  VIA protocol {(via.Send(Via.RequestProtocolVersion()) is { } v ? Via.ProtocolVersion(v)?.ToString() ?? "?" : "no answer")}");
        L("");

        L("== Definition (FE 01, FE 02)");
        var read = vial.ReadDefinition(identity, out var problem);
        if (read == null) { L("  Not read: " + problem); return false; }
        var def = read.Definition;
        L($"  compressed {read.CompressedDefinition.Length} bytes, decoded {read.DefinitionJson.Length} bytes, SHA-256 {Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(read.DefinitionJson)).ToLowerInvariant()}");
        L($"  name: {def.Via.Name}   ids: {def.Via.VendorId:X4}:{def.Via.ProductId:X4}   firmware: {def.Extras.FirmwareText ?? "not named"}");
        L($"  matrix {def.Via.MatrixRows} x {def.Via.MatrixCols}, {def.Via.VisibleKeys(new[] { 0 }).Count} keys, {def.Via.Labels.Count} layout option(s), {def.Via.EncoderCount} knob(s), {def.Via.CustomKeycodes.Count} custom keycode(s), {def.Extras.Settings.Count} settings group(s)");
        L($"  custom keycodes: {string.Join(", ", def.Via.CustomKeycodes.Select(c => c.Name))}");
        L("");

        L("== Lock (FE 05)");
        if (vial.ReadLockStatus() is { } status)
            L($"  {(status.Unlocked ? "unlocked" : "locked")}, unlock in progress: {status.InProgress}, unlock keys: {(status.UnlockKeys.Count == 0 ? "none listed" : string.Join(" and ", status.UnlockKeys))}");
        else { L("  No answer."); ok = false; }
        L("");

        L("== Dynamic entries (FE 0D 00)");
        var dynCounts = vial.ReadDynamicCounts();
        if (dynCounts is { } counts) L($"  tap dance {counts.TapDance}, combos {counts.Combos}, key overrides {counts.KeyOverrides}, alt repeat {counts.AltRepeat}, feature bits 0x{counts.FeatureBits:X2}");
        else L("  No answer.");
        L("");

        L("== QMK settings the definition lists (FE 0A)");
        foreach (var group in def.Extras.Settings)
            foreach (var field in group.Fields)
            {
                var value = vial.ReadSetting((ushort)field.Qsid, VialSettings.Width(field));
                L($"  {group.Name} / {field.Title} (qsid {field.Qsid}): {(value == null ? "no answer" : value.Ok ? VialSettings.ValueOf(field, value.Value).ToString() : "status " + value.Status)}");
            }
        L("");

        L("== Supported QMK settings (FE 09)");
        var supported = vial.ReadSupportedSettings();
        if (supported.Count == 0) L("  none reported (or no answer)");
        else
        {
            L("  ids: " + string.Join(", ", supported));
            var unknownIds = VialQmkSettings.Unknown(supported);
            if (unknownIds.Count > 0) L("  not in Vial's table (not drawn by Perch): " + string.Join(", ", unknownIds));
            foreach (var g in VialQmkSettings.ForKeyboard(supported))
                foreach (var f in g.Fields)
                {
                    var sv = vial.ReadSetting((ushort)f.Qsid, VialSettings.Width(f));
                    L($"  {g.Name} / {f.Title} (qsid {f.Qsid}): {(sv == null ? "no answer" : sv.Ok ? VialSettings.ValueOf(f, VialSettings.Mask(f, sv.Value)).ToString() : "status " + sv.Status)}");
                }
        }
        L("");

        L("== Ergohaven extras (08 E8 ..)");
        var caps = vial.ReadCapabilities();
        L(caps is { } c ? $"  capabilities 0x{(ushort)c:X4}: {VialErgohaven.CapabilityText(c)}" : "  capabilities: no answer (not an Ergohaven keyboard, or an older firmware)");
        if (def.Extras.Entropy.BatteryHalves)
        {
            var b = vial.ReadBattery();
            L(b == null ? "  battery: no answer" : $"  battery: left {(b.LeftPercent is int l ? l + "%" : "n/a")}, right {(b.RightPercent is int r ? r + "%" : "n/a")} (version {b.Version}, flags {b.Flags})");
        }
        if (caps is { } cc && cc.HasFlag(ErgohavenCapabilities.KeyActions))
        {
            var native = vial.ReadNativeActions(def.Via.MatrixRows, def.Via.MatrixCols, 64);
            L($"  native key actions: {native.Count}{(native.Count == 0 ? "" : " (layer, row, column: what Perch reads it as [bytes])")}");
            foreach (var n in native.Take(20)) L($"    {n.Layer}, {n.Row}, {n.Col}: {NativeLine(n.Payload)}");
            if (native.Count > 20) L($"    ... and {native.Count - 20} more");
            if (dynCounts is { } dc && (cc.HasFlag(ErgohavenCapabilities.ComboOutput) || cc.HasFlag(ErgohavenCapabilities.Morse)))
            {
                var dynamic = vial.ReadDynamicActions(Math.Min(dc.Combos, 255), Math.Min(dc.TapDance, 255));
                L($"  native combo outputs and tap dance actions: {dynamic.Count}");
                foreach (var d in dynamic.Take(20))
                    L($"    {(d.IsCombo ? $"combo {d.Index} output" : $"tap dance {d.Index} {new[] { "tap", "hold", "double tap", "tap then hold" }[Math.Clamp(d.Field, 0, 3)]}")}: {NativeLine(d.Payload)}");
            }
            if (dynCounts is { } lc && cc.HasFlag(ErgohavenCapabilities.ComboLayers))
            {
                var limited = new List<string>();
                var unanswered = 0;
                for (var i = 0; i < Math.Min(lc.Combos, 64); i++)
                {
                    var (okLayer, layer) = vial.ReadComboLayer(i);
                    if (!okLayer) unanswered++;
                    else if (layer is int l) limited.Add($"combo {i} on layer {l}");
                }
                L($"  combos limited to a layer: {(limited.Count == 0 ? "none" : string.Join(", ", limited))}{(unanswered > 0 ? $" ({unanswered} did not answer)" : "")}");
            }
        }
        L("");

        L("== Keymap (VIA reads)");
        try
        {
            var state = via.ReadState(def.Via.MatrixRows, def.Via.MatrixCols, def.Via.EncoderCount);
            L($"  {state.LayerCount} layers of {def.Via.MatrixRows} x {def.Via.MatrixCols}, layout options value 0x{state.LayoutOptionsValue:X8}, {state.MacroCount} macros ({state.MacroBufferSize} bytes), {state.Encoders.Count} knob turns read");
            if (state.WriteBlockedReason != null) L("  Perch would refuse writes on this keyboard: " + state.WriteBlockedReason);
            var custom = def.Via.CustomKeycodes.Select(c2 => c2.ShortName ?? c2.Name).ToList();
            var unknown = new SortedSet<ushort>();
            for (var layer = 0; layer < state.LayerCount; layer++)
            {
                L($"  layer {layer}:");
                for (var row = 0; row < state.Keymap.Rows; row++)
                {
                    var cells = new List<string>();
                    for (var col = 0; col < state.Keymap.Cols; col++)
                    {
                        var code = state.Keymap.Code(layer, row, col) ?? 0;
                        cells.Add(code.ToString("x4"));
                        if (QmkKeycode.Label(code, custom).Kind == KeyKind.Unknown) unknown.Add(code);
                    }
                    L("    " + string.Join(" ", cells));
                }
            }
            L(unknown.Count == 0 ? "  Every keycode has a name in Perch." : "  Keycodes Perch has no name for: " + string.Join(", ", unknown.Select(x => "0x" + x.ToString("x4"))));
        }
        catch (ViaProtocolException e) { L("  Not read: " + e.Message); ok = false; }
        return ok;
    }
}
