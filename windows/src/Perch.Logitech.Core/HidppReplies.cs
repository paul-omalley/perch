using System.Text;

namespace Perch.Logitech.Core;

public enum HapticLevelsFormat { AllLevels, SpecificLevels }

/// <summary>Pure parsing and encoding of HID++ 2.0 payloads (bytes after the 4-byte header).</summary>
public static class HidppReplies
{
    public static ReadOnlySpan<byte> Payload(byte[] report) =>
        report.Length > 4 ? report.AsSpan(4) : ReadOnlySpan<byte>.Empty;

    internal static int Be16(ReadOnlySpan<byte> p, int at) => p[at] << 8 | p[at + 1];
}

/// <summary>HapticFeedback (0x19B0) fn1 reply and fn2 write: [flags, level]. Bit 0 = enabled, bit 1 = power save.</summary>
public readonly record struct HidppHapticConfig(bool Enabled, bool PowerSave, int Level)
{
    public static HidppHapticConfig? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 2) return null;
        return new HidppHapticConfig((payload[0] & 0x01) != 0, (payload[0] & 0x02) != 0, payload[1]);
    }

    public static byte[] WriteParams(bool enabled, bool powerSave, int level) =>
        new[] { (byte)((enabled ? 0x01 : 0) | (powerSave ? 0x02 : 0)), (byte)Math.Clamp(level, 0, 100) };
}

/// <summary>HapticFeedback (0x19B0) fn0 reply: [_, flags, levels format, default level, waveform mask u32].</summary>
public sealed record HidppHapticCapabilities(bool PowerSaveSupported, HapticLevelsFormat LevelsFormat, int DefaultLevel, uint? WaveformMask)
{
    public static HidppHapticCapabilities? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 8) return null;
        var mask = ((uint)payload[4] << 24) | ((uint)payload[5] << 16) | ((uint)payload[6] << 8) | payload[7];
        return new HidppHapticCapabilities(
            (payload[1] & 0x01) != 0,
            payload[2] == 0 ? HapticLevelsFormat.AllLevels : HapticLevelsFormat.SpecificLevels,
            payload[3],
            mask == 0 ? null : mask);
    }

    public bool Supports(int waveform)
    {
        if (WaveformMask is not { } mask) return true;
        if (waveform is < 0 or >= 32) return false;
        return (mask & (1u << waveform)) != 0;
    }
}

/// <summary>ThumbWheel (0x2150) fn1 reply: [reporting mode, flags]. Bit 0 = inverted, 1 = touch, 2 = proximity.</summary>
public readonly record struct HidppThumbWheelStatus(bool Diverted, bool Inverted, bool Touch, bool Proximity)
{
    public static HidppThumbWheelStatus? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 2) return null;
        return new HidppThumbWheelStatus(payload[0] != 0, (payload[1] & 0x01) != 0, (payload[1] & 0x02) != 0, (payload[1] & 0x04) != 0);
    }
}

/// <summary>DeviceFwInfo (0x0003) fn0 reply: entity count, unit id (ignored), transports, three big-endian model IDs.</summary>
public sealed record HidppModelInfo(int EntityCount, IReadOnlyList<int> ModelIds)
{
    public int? PrimaryModelId => ModelIds.Count > 0 ? ModelIds[0] : null;

    public static HidppModelInfo? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 13) return null;
        var ids = new[] { HidppReplies.Be16(payload, 7), HidppReplies.Be16(payload, 9), HidppReplies.Be16(payload, 11) }
            .Where(id => id != 0).ToArray();
        return new HidppModelInfo(payload[0], ids);
    }
}

/// <summary>SmartShift state: enhanced (0x2111 fn1) [mode, autoDisengage, torque], basic (0x2110 fn0) [mode, autoDisengage].</summary>
public readonly record struct HidppSmartShiftState(WheelStyle Mode, int AutoDisengage, int? Torque)
{
    public static HidppSmartShiftState? ParseEnhanced(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 3) return null;
        return new HidppSmartShiftState(payload[0] == 1 ? WheelStyle.FreeSpin : WheelStyle.Ratchet, payload[1], payload[2]);
    }

    public static HidppSmartShiftState? ParseBasic(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 2) return null;
        return new HidppSmartShiftState(payload[0] == 1 ? WheelStyle.FreeSpin : WheelStyle.Ratchet, payload[1], null);
    }
}

/// <summary>SmartShift enhanced (0x2111 fn0) reply: [flags, defaultAutoDisengage, defaultTorque, maxForce].</summary>
public sealed record HidppSmartShiftCapabilities(bool TunableTorque, int DefaultAutoDisengage, int DefaultTorque, int MaxForce)
{
    public static HidppSmartShiftCapabilities? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 4) return null;
        return new HidppSmartShiftCapabilities((payload[0] & 0x01) != 0, payload[1], payload[2], payload[3]);
    }
}

/// <summary>ForceSensingButton (0x19C0 fn1) reply: [button, flags, default u16, max u16, min u16, thresholds].</summary>
public sealed record HidppForceButtonCapabilities(int Button, bool CanChangeForce, int DefaultForce, int MaxForce, int MinForce, int Thresholds)
{
    public static HidppForceButtonCapabilities? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 9) return null;
        return new HidppForceButtonCapabilities(payload[0], (payload[1] & 0x01) != 0,
            HidppReplies.Be16(payload, 2), HidppReplies.Be16(payload, 4), HidppReplies.Be16(payload, 6), payload[8]);
    }
}

/// <summary>ForceSensingButton (0x19C0 fn2) reply: [force u16, l2Force u16].</summary>
public readonly record struct HidppForceButtonConfig(int Force, int L2Force)
{
    public static HidppForceButtonConfig? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 4) return null;
        return new HidppForceButtonConfig(HidppReplies.Be16(payload, 0), HidppReplies.Be16(payload, 2));
    }
}

/// <summary>ChangeHost (0x1814 fn0) reply: [host count, current host].</summary>
public readonly record struct HidppHostSummary(int Count, int Current)
{
    public static HidppHostSummary? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 2) return null;
        return new HidppHostSummary(payload[0], payload[1]);
    }
}

/// <summary>HostsInfo (0x1815 fn1) reply: [host index, paired, bus, _, name length].</summary>
public readonly record struct HidppHostEntry(int Index, bool Paired, int Bus, int NameLength)
{
    public static HidppHostEntry? Parse(ReadOnlySpan<byte> payload)
    {
        if (payload.Length < 5) return null;
        return new HidppHostEntry(payload[0], payload[1] != 0, payload[2], payload[4]);
    }
}

/// <summary>HostsInfo (0x1815 fn3) page assembly: [host, offset, up to 14 UTF-8 bytes].</summary>
public static class HidppHostName
{
    public static string? Assemble(IReadOnlyList<byte[]> pages, int length)
    {
        if (length <= 0) return null;
        var bytes = new byte?[length];
        foreach (var page in pages)
        {
            if (page.Length < 2) continue;
            var offset = page[1];
            for (var i = 2; i < page.Length; i++)
            {
                var at = offset + (i - 2);
                if (at < length) bytes[at] = page[i];
            }
        }
        if (bytes.Any(b => b == null)) return null;
        try
        {
            var raw = bytes.Select(b => b!.Value).ToArray();
            return new UTF8Encoding(false, throwOnInvalidBytes: true).GetString(raw);
        }
        catch { return null; }
    }
}
