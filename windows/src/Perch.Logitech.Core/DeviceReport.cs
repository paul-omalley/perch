using System.Text;

namespace Perch.Logitech.Core;

/// <summary>
/// A read-only description of one device for the diagnostics page: protocol, name, type, every feature it lists (from IFeatureSet)
/// and every control with whether something has taken it over. The same things the Mac app's <c>--hidpp-probe</c> prints. Nothing
/// here changes the device.
/// </summary>
public static class DeviceReport
{
    public static async Task<string> Describe(HidppDevice dev)
    {
        var sb = new StringBuilder();
        var protocol = await Discovery.Ping(dev, 1).ConfigureAwait(false);
        if (protocol == null) return "  did not answer\n";
        sb.AppendLine($"  answers: HID++ {protocol}");
        sb.AppendLine($"  name: {dev.S.Name}");
        sb.AppendLine($"  type: {Models.DeviceTypeName(dev.S.DeviceType)}");
        sb.AppendLine($"  Perch treats it as: {dev.S.Kind ?? "(not a mouse Perch manages)"}");
        if (dev.S.Status.Firmware != null) sb.AppendLine($"  firmware: {dev.S.Status.Firmware}");

        var count = (await dev.Call(FeatureId.FeatureSet, 0).ConfigureAwait(false))?[4];
        if (count == null) sb.AppendLine("  (no feature set)");
        else
        {
            sb.AppendLine($"  features ({count}):");
            for (var i = 0; i <= count; i++)
            {
                var r = await dev.Call(FeatureId.FeatureSet, 1, i).ConfigureAwait(false);
                if (r == null || r.Length < 7) continue;
                var id = (ushort)(r[4] << 8 | r[5]);
                var flags = r[6];
                var name = FeatureId.NameOf(id);
                var note = (flags & 0x20) != 0 ? "  [hidden]" : (flags & 0x40) != 0 ? "  [engineering]" : "";
                sb.AppendLine($"    index {i,2}  0x{id:X4}{(name.Length > 0 ? "  " + name : "")}{note}");
            }
        }

        // The wheel, read only: capabilities and mode of the hi-res wheel feature, and the ratchet feature.
        if (await dev.Call(FeatureId.HiResWheel, 0).ConfigureAwait(false) is { Length: > 5 } caps)
        {
            var mode = await dev.Call(FeatureId.HiResWheel, 1).ConfigureAwait(false);
            sb.AppendLine($"  wheel (0x2121): capabilities {Hidpp.Hex(caps.Skip(4).Take(4))} (first byte is the multiplier), mode {(mode == null ? "no answer" : mode[4].ToString("X2"))} (bit 0 diverted, bit 1 hi-res, bit 2 inverted)");
        }
        if (await dev.Call(FeatureId.SmartShift, 0).ConfigureAwait(false) is { Length: > 6 } ss)
            sb.AppendLine($"  ratchet (0x2110): mode {ss[4]} ({(ss[4] == 1 ? "free spin" : "ratchet")}), threshold {ss[5]}");

        var rIdx = await dev.FeatureIndex(FeatureId.ReprogControls).ConfigureAwait(false);
        var n = rIdx == null ? null : (await dev.Request(rIdx.Value, 0).ConfigureAwait(false))?[4];
        if (rIdx != null && n != null)
        {
            sb.AppendLine($"  controls ({n}):");
            for (var i = 0; i < n; i++)
            {
                var r = await dev.Request(rIdx.Value, 1, new[] { (byte)i }).ConfigureAwait(false);
                if (r == null || r.Length < 13) continue;
                var cid = r[4] << 8 | r[5];
                var tid = r[6] << 8 | r[7];
                var flags = r[12] << 8 | r[8];
                var state = await dev.Request(rIdx.Value, 2, new[] { r[4], r[5] }).ConfigureAwait(false);
                var taken = state is { Length: > 6 } && (state[6] & 0x01) != 0;
                var byPerch = dev.S.Applied.ContainsKey(cid);
                sb.AppendLine($"    control {i,2}  CID 0x{cid:X4}  task 0x{tid:X4}  flags 0x{flags:X4}  {LogitechControls.NameOf(cid, dev.S.Kind)}"
                              + ((r[8] & 0x10) != 0 ? " [reprogrammable]" : "") + ((r[8] & 0x20) != 0 ? " [divertable]" : "")
                              + (taken ? (byPerch ? "  taken over by Perch" : "  ** TAKEN OVER by another program **") : ""));
            }
        }
        return sb.ToString();
    }
}
