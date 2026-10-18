using System.Text;

namespace Perch.Keyboards.Core;

/// <summary>
/// The settings Keychron adds to VIA's raw-HID channel (debounce, snap click, wireless power saving), as their open firmware
/// (<c>keyboards/keychron/common/keychron_raw_hid.c</c>) defines them. A board says which it has: the feature bits from <c>0xA2</c>, then the
/// "misc" bits from <c>0xA7 0x01</c>. Perch only asks a board for what it says it has. A port of KeychronProtocol.swift.
/// </summary>
public static class Keychron
{
    public const int VendorId = 0x3434;

    private static class Cmd
    {
        public const byte FirmwareVersion = 0xA1, SupportedFeatures = 0xA2, Misc = 0xA7;
    }

    private static class MiscSub
    {
        public const byte ProtocolVersion = 0x01, DfuInfo = 0x02;
        public const byte GetDebounce = 0x05, SetDebounce = 0x06;
        public const byte SnapClickInfo = 0x07, GetSnapClick = 0x08, SetSnapClick = 0x09, SaveSnapClick = 0x0A;
        public const byte GetLowPower = 0x0B, SetLowPower = 0x0C;
    }

    [Flags]
    public enum Features : byte
    {
        None = 0, DefaultLayer = 1 << 0, Bluetooth = 1 << 1, Receiver24G = 1 << 2, AnalogMatrix = 1 << 3,
        InfoChangedNotify = 1 << 4, DynamicDebounce = 1 << 5, SnapClick = 1 << 6, KeychronRgb = 1 << 7,
    }

    [Flags]
    public enum MiscFeatures : byte
    {
        None = 0, DfuInfo = 1 << 0, Language = 1 << 1, Debounce = 1 << 2, SnapClick = 1 << 3, WirelessLowPower = 1 << 4, ReportRate = 1 << 5,
    }

    // ---- requests

    public static byte[] RequestFeatures() => Via.Pad(Cmd.SupportedFeatures);
    public static byte[] RequestFirmwareVersion() => Via.Pad(Cmd.FirmwareVersion);
    public static byte[] RequestMiscVersion() => Via.Pad(Cmd.Misc, MiscSub.ProtocolVersion);
    public static byte[] RequestDfuInfo() => Via.Pad(Cmd.Misc, MiscSub.DfuInfo);
    public static byte[] RequestDebounce() => Via.Pad(Cmd.Misc, MiscSub.GetDebounce);
    public static byte[] SetDebounce(byte type, byte milliseconds) => Via.Pad(Cmd.Misc, MiscSub.SetDebounce, type, milliseconds);
    public static byte[] RequestSnapClickCount() => Via.Pad(Cmd.Misc, MiscSub.SnapClickInfo);
    public static byte[] RequestSnapClick(int start, int count) => Via.Pad(Cmd.Misc, MiscSub.GetSnapClick, (byte)start, (byte)count);

    public static byte[] SetSnapClick(int start, IReadOnlyList<SnapClick> pairs)
    {
        var bytes = new List<byte> { Cmd.Misc, MiscSub.SetSnapClick, (byte)start, (byte)pairs.Count };
        foreach (var p in pairs) { bytes.Add((byte)p.Type); bytes.Add(p.First); bytes.Add(p.Second); }
        return Via.Pad(bytes.ToArray());
    }

    public static byte[] SaveSnapClick() => Via.Pad(Cmd.Misc, MiscSub.SaveSnapClick);
    public static byte[] RequestLowPower() => Via.Pad(Cmd.Misc, MiscSub.GetLowPower);

    public static byte[] SetLowPower(LowPower s) =>
        Via.Pad(Cmd.Misc, MiscSub.SetLowPower, (byte)(s.BacklightSeconds & 0xFF), (byte)(s.BacklightSeconds >> 8), (byte)(s.SleepSeconds & 0xFF), (byte)(s.SleepSeconds >> 8));

    // ---- replies

    public static Features? ParseFeatures(byte[] reply) =>
        reply.Length >= 3 && reply[0] == Cmd.SupportedFeatures ? (Features)reply[2] : null;

    /// <summary>"v1.0.5 2024-..." as the firmware reports it.</summary>
    public static string? ParseFirmwareVersion(byte[] reply)
    {
        if (reply.Length < 2 || reply[0] != Cmd.FirmwareVersion) return null;
        var bytes = reply.Skip(1).TakeWhile(b => b != 0).ToArray();
        var text = Encoding.UTF8.GetString(bytes).Trim();
        return text.Length == 0 ? null : text;
    }

    private static bool Ok(byte[] reply, byte sub) => reply.Length >= 3 && reply[0] == Cmd.Misc && reply[1] == sub && reply[2] == 0;

    public static (int Version, MiscFeatures Features)? ParseMiscFeatures(byte[] reply) =>
        Ok(reply, MiscSub.ProtocolVersion) && reply.Length >= 6 ? (reply[3] | reply[4] << 8, (MiscFeatures)reply[5]) : null;

    public static byte SetDebounceSub => MiscSub.SetDebounce;
    public static byte SetSnapClickSub => MiscSub.SetSnapClick;
    public static byte SaveSnapClickSub => MiscSub.SaveSnapClick;
    public static byte SetLowPowerSub => MiscSub.SetLowPower;

    /// <summary>Did the keyboard accept a set command (a status of zero)?</summary>
    public static bool Accepted(byte[] reply, byte sub) => Ok(reply, sub);

    // ---- debounce

    public enum DebounceType : byte
    {
        SymmetricDeferGlobal, SymmetricDeferPerRow, SymmetricDeferPerKey, SymmetricEagerPerRow, SymmetricEagerPerKey, AsymmetricEagerDeferPerKey, None,
    }

    public static string Label(DebounceType t) => t switch
    {
        DebounceType.SymmetricDeferGlobal => "Defer, whole keyboard",
        DebounceType.SymmetricDeferPerRow => "Defer, per row",
        DebounceType.SymmetricDeferPerKey => "Defer, per key",
        DebounceType.SymmetricEagerPerRow => "Eager, per row",
        DebounceType.SymmetricEagerPerKey => "Eager, per key",
        DebounceType.AsymmetricEagerDeferPerKey => "Eager press, deferred release",
        _ => "None",
    };

    public readonly record struct Debounce(DebounceType Type, int Milliseconds);

    public static Debounce? ParseDebounce(byte[] reply)
    {
        if (!Ok(reply, MiscSub.GetDebounce) || reply.Length < 6 || reply[4] > (byte)DebounceType.None) return null;
        return new Debounce((DebounceType)reply[4], reply[5]);
    }

    // ---- snap click

    /// <summary>Two keys that cannot both be held: when both are pressed, one of them wins.</summary>
    public enum SnapClickType : byte { Off, Regular, LastInput, FirstKey, SecondKey, Neutral }

    public static string Label(SnapClickType t) => t switch
    {
        SnapClickType.Off => "Off",
        SnapClickType.Regular => "Regular",
        SnapClickType.LastInput => "Last input wins",
        SnapClickType.FirstKey => "First key wins",
        SnapClickType.SecondKey => "Second key wins",
        _ => "Neutral (both cancel)",
    };

    public readonly record struct SnapClick(SnapClickType Type, byte First, byte Second);

    public static int? ParseSnapClickCount(byte[] reply) => Ok(reply, MiscSub.SnapClickInfo) && reply.Length >= 4 ? reply[3] : null;

    public static List<SnapClick>? ParseSnapClicks(byte[] reply, int count)
    {
        if (!Ok(reply, MiscSub.GetSnapClick) || reply.Length < 3 + count * 3) return null;
        var list = new List<SnapClick>();
        for (var i = 0; i < count; i++)
        {
            var type = reply[3 + i * 3];
            if (type <= (byte)SnapClickType.Neutral) list.Add(new SnapClick((SnapClickType)type, reply[4 + i * 3], reply[5 + i * 3]));
        }
        return list;
    }

    // ---- wireless power saving

    /// <summary>
    /// How long a wireless board waits, in seconds, before it turns its backlight off and before it goes to sleep. The firmware refuses
    /// less than 5 and less than 60.
    /// </summary>
    public readonly record struct LowPower(int BacklightSeconds, int SleepSeconds)
    {
        public const int MinimumBacklight = 5, MinimumSleep = 60;
        public bool IsAcceptable => BacklightSeconds >= MinimumBacklight && SleepSeconds >= MinimumSleep && BacklightSeconds <= 0xFFFF && SleepSeconds <= 0xFFFF;
    }

    public static LowPower? ParseLowPower(byte[] reply) =>
        Ok(reply, MiscSub.GetLowPower) && reply.Length >= 7 ? new LowPower(reply[3] | reply[4] << 8, reply[5] | reply[6] << 8) : null;

    // ---- firmware and chip (read only; Perch for Windows never flashes)

    public enum Bootloader : byte { Unknown = 0, Stm32 = 1, Wb32 = 2 }

    /// <summary>The chip name (such as "STM32L432xx") and which bootloader the keyboard has.</summary>
    public static (string Chip, Bootloader Bootloader)? ParseDfuInfo(byte[] reply)
    {
        if (reply.Length < 8 || reply[0] != Cmd.Misc || reply[1] != MiscSub.DfuInfo || reply[2] != 0 || reply[3] != 1) return null;
        var length = reply[4];
        if (reply.Length < 5 + length + 3 || reply[5 + length] != 2) return null;
        var chip = Encoding.UTF8.GetString(reply, 5, length);
        var b = reply[5 + length + 2];
        return (chip, b <= 2 ? (Bootloader)b : Bootloader.Unknown);
    }
}

/// <summary>
/// QwertyKeys boards report one version per chip (host, then each half) through a custom value, and the standard VIA "firmware version"
/// value as a single number. Reading only: this is how Perch says what a keyboard runs, never how it would change it.
/// </summary>
public static class QmkFirmwareVersions
{
    public static byte[] StandardPacket => Via.Pad(Via.Command.GetKeyboardValue, Via.KeyboardValue.FirmwareVersion);
    public static byte[] AlicePacket => Via.RequestCustomValue(66, 100, 0);

    /// <summary>"1.0.5" from the number VIA stores: major in the second byte, then minor and patch as a nibble each.</summary>
    public static string Format(uint value) => $"{(value >> 8) & 0xFF}.{(value >> 4) & 0xF}.{value & 0xF}";

    public static string? Standard(byte[] reply)
    {
        if (reply.Length < 6 || reply[0] != Via.Command.GetKeyboardValue || reply[1] != Via.KeyboardValue.FirmwareVersion) return null;
        var value = (uint)reply[2] << 24 | (uint)reply[3] << 16 | (uint)reply[4] << 8 | reply[5];
        return value == 0 ? null : Format(value);
    }

    /// <summary>One version per chip, or null if the board does not answer this.</summary>
    public static List<string>? Alice(byte[] reply)
    {
        if (reply.Length < 4 || reply[0] != Via.Command.CustomGet || reply[1] != 66 || reply[2] != 100) return null;
        int count = reply[3];
        if (count < 1 || count > 4 || reply.Length < 4 + count * 4) return null;
        return Enumerable.Range(0, count).Select(i =>
        {
            var b = 4 + i * 4;
            return Format((uint)reply[b] << 24 | (uint)reply[b + 1] << 16 | (uint)reply[b + 2] << 8 | reply[b + 3]);
        }).ToList();
    }

    /// <summary>The chips' versions in words: three means host, left half and right half; one means the main controller.</summary>
    public static string Describe(IReadOnlyList<string> versions) => versions.Count switch
    {
        3 => $"Host v{versions[0]} · Left half v{versions[1]} · Right half v{versions[2]}",
        1 => $"v{versions[0]}",
        _ => string.Join(" · ", versions.Select(v => "v" + v)),
    };
}
