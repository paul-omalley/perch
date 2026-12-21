using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core.HyperKey;

/// <summary>What happens when the Hyper key is pressed and let go with nothing else pressed in between.</summary>
[JsonConverter(typeof(CamelEnum<HyperTapAction>))]
public enum HyperTapAction
{
    Nothing,
    Escape,
    CapsLock,
    Shortcut,
}

public static class HyperTapActionExtensions
{
    public static string Title(this HyperTapAction action) => action switch
    {
        HyperTapAction.Nothing => "Does nothing",
        HyperTapAction.Escape => "Escape",
        HyperTapAction.CapsLock => "Caps Lock",
        HyperTapAction.Shortcut => "Keyboard shortcut",
        _ => "Does nothing",
    };

    public static IReadOnlyList<HyperTapAction> Offered(HyperSource source, HyperTapAction saved)
    {
        var list = new List<HyperTapAction> { HyperTapAction.Nothing, HyperTapAction.Escape };
        if (source.Equals(HyperSource.CapsLock) || saved == HyperTapAction.CapsLock)
            list.Add(HyperTapAction.CapsLock);
        list.Add(HyperTapAction.Shortcut);
        return list;
    }
}

/// <summary>
/// The physical key that becomes Hyper. Stored as a JSON string: "capsLock", "rightCommand", "rightOption",
/// "rightControl", "rightShift", or "usage:&lt;decimal USB keyboard-page usage&gt;".
/// </summary>
[JsonConverter(typeof(HyperSourceJsonConverter))]
public sealed record HyperSource(string Encoded, int HidUsage)
{
    public const int MinUsage = 0x04;
    public const int MaxUsage = 0xE7;

    public static readonly HyperSource CapsLock = new("capsLock", 0x39);
    public static readonly HyperSource RightCommand = new("rightCommand", 0xE7);
    public static readonly HyperSource RightOption = new("rightOption", 0xE6);
    public static readonly HyperSource RightControl = new("rightControl", 0xE4);
    public static readonly HyperSource RightShift = new("rightShift", 0xE5);

    public static readonly IReadOnlyList<HyperSource> Presets = new[]
    {
        CapsLock, RightCommand, RightOption, RightControl, RightShift,
    };

    public static HyperSource ForUsage(int usage)
    {
        foreach (var p in Presets) if (p.HidUsage == usage) return p;
        return new HyperSource($"usage:{usage}", usage);
    }

    public static HyperSource? TryParse(string? encoded)
    {
        switch (encoded)
        {
            case "capsLock": return CapsLock;
            case "rightCommand": return RightCommand;
            case "rightOption": return RightOption;
            case "rightControl": return RightControl;
            case "rightShift": return RightShift;
            default:
                if (encoded != null && encoded.StartsWith("usage:", StringComparison.Ordinal)
                    && int.TryParse(encoded.AsSpan("usage:".Length), out var usage)
                    && usage >= MinUsage && usage <= MaxUsage)
                {
                    return ForUsage(usage);
                }
                return null;
        }
    }

    public string Title => Encoded switch
    {
        "capsLock" => "Caps Lock",
        "rightCommand" => "Right Win (Command)",
        "rightOption" => "Right Alt (Option)",
        "rightControl" => "Right Control",
        "rightShift" => "Right Shift",
        _ => HyperKeyMapping.KeyName(HidUsage) ?? $"Key (usage 0x{HidUsage:X2})",
    };

    public bool Equals(HyperSource? other) => other != null && Encoded == other.Encoded && HidUsage == other.HidUsage;
    public override int GetHashCode() => HashCode.Combine(Encoded, HidUsage);
}

public sealed class HyperSourceJsonConverter : JsonConverter<HyperSource>
{
    public override HyperSource Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType == JsonTokenType.String && HyperSource.TryParse(reader.GetString()) is { } s)
            return s;
        return HyperSource.CapsLock;
    }

    public override void Write(Utf8JsonWriter writer, HyperSource value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.Encoded);
}

/// <summary>Hyper key settings matching docs/schemas/settings/hyperKey.json.</summary>
public sealed class HyperKeySettings : IEquatable<HyperKeySettings>
{
    public bool Enabled { get; set; }
    public HyperSource Source { get; set; } = HyperSource.CapsLock;
    public HyperTapAction TapAction { get; set; } = HyperTapAction.Nothing;
    public int? TapKeyCode { get; set; }
    public List<string> TapModifiers { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public HyperKeySettings() { }

    public HyperKeySettings(bool enabled = false, HyperSource? source = null, HyperTapAction tapAction = HyperTapAction.Nothing, int? tapKeyCode = null, List<string>? tapModifiers = null)
    {
        Enabled = enabled;
        Source = source ?? HyperSource.CapsLock;
        TapAction = tapAction;
        TapKeyCode = tapKeyCode;
        TapModifiers = tapModifiers ?? new();
    }

    [JsonIgnore]
    public HyperTapAction EffectiveTapAction =>
        TapAction == HyperTapAction.CapsLock && !Source.Equals(HyperSource.CapsLock)
            ? HyperTapAction.Nothing
            : TapAction;

    [JsonIgnore]
    public bool HasTapShortcut => TapKeyCode != null;

    public HyperKeySettings Clone() => new(Enabled, Source, TapAction, TapKeyCode, new List<string>(TapModifiers))
    {
        Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra),
    };

    public bool Equals(HyperKeySettings? other) =>
        other != null
        && Enabled == other.Enabled
        && Source.Equals(other.Source)
        && TapAction == other.TapAction
        && TapKeyCode == other.TapKeyCode
        && TapModifiers.SequenceEqual(other.TapModifiers, StringComparer.Ordinal);

    public override bool Equals(object? obj) => Equals(obj as HyperKeySettings);
    public override int GetHashCode() => HashCode.Combine(Enabled, Source, TapAction, TapKeyCode, TapModifiers.Count);
}

/// <summary>Windows VK to USB HID keyboard-page usage mapping, key names, and binding conflict warnings.</summary>
public static class HyperKeyMapping
{
    public const int TriggerMacKeyCode = 80; // F19
    public const int TriggerUsage = 0x6E;

    private static readonly (ushort Vk, int Usage)[] Table = BuildTable();
    private static readonly Dictionary<ushort, int> VkToUsageMap = Table.ToDictionary(x => x.Vk, x => x.Usage);
    private static readonly Dictionary<int, ushort> UsageToVkMap = Table.ToDictionary(x => x.Usage, x => x.Vk);

    private static (ushort Vk, int Usage)[] BuildTable()
    {
        var list = new List<(ushort, int)>();
        for (var i = 0; i < 26; i++) list.Add(((ushort)(0x41 + i), 0x04 + i));      // A..Z
        for (var i = 0; i < 9; i++) list.Add(((ushort)(0x31 + i), 0x1E + i));       // 1..9
        list.Add((0x30, 0x27));                                                     // 0
        list.Add((0x0D, 0x28)); // Enter
        list.Add((0x1B, 0x29)); // Esc
        list.Add((0x08, 0x2A)); // Backspace
        list.Add((0x09, 0x2B)); // Tab
        list.Add((0x20, 0x2C)); // Space
        list.Add((0xBD, 0x2D)); // -
        list.Add((0xBB, 0x2E)); // =
        list.Add((0xDB, 0x2F)); // [
        list.Add((0xDD, 0x30)); // ]
        list.Add((0xDC, 0x31)); // \
        list.Add((0xBA, 0x33)); // ;
        list.Add((0xDE, 0x34)); // '
        list.Add((0xC0, 0x35)); // `
        list.Add((0xBC, 0x36)); // ,
        list.Add((0xBE, 0x37)); // .
        list.Add((0xBF, 0x38)); // /
        list.Add((0x14, 0x39)); // Caps Lock
        for (var i = 0; i < 12; i++) list.Add(((ushort)(0x70 + i), 0x3A + i));      // F1..F12
        list.Add((0x24, 0x4A)); // Home
        list.Add((0x21, 0x4B)); // Page Up
        list.Add((0x2E, 0x4C)); // Delete
        list.Add((0x23, 0x4D)); // End
        list.Add((0x22, 0x4E)); // Page Down
        list.Add((0x27, 0x4F)); // Right Arrow
        list.Add((0x25, 0x50)); // Left Arrow
        list.Add((0x28, 0x51)); // Down Arrow
        list.Add((0x26, 0x52)); // Up Arrow
        for (var i = 0; i < 8; i++) list.Add(((ushort)(0x7C + i), 0x68 + i));       // F13..F20
        list.Add((0xA3, 0xE4)); // Right Control
        list.Add((0xA1, 0xE5)); // Right Shift
        list.Add((0xA5, 0xE6)); // Right Alt (Option)
        list.Add((0x5C, 0xE7)); // Right Win (Command)
        return list.ToArray();
    }

    public static int? UsageForVk(ushort vk) => VkToUsageMap.TryGetValue(vk, out var u) ? u : null;

    public static ushort? VkForUsage(int usage) => UsageToVkMap.TryGetValue(usage, out var vk) ? vk : null;

    public static ushort? VkForSource(HyperSource source) => VkForUsage(source.HidUsage);

    public static int? UsageForMacKeyCode(int macCode) =>
        MacKeyMap.WindowsVk(macCode) is { } vk ? UsageForVk(vk) : null;

    public static int? MacKeyCodeForUsage(int usage) =>
        usage switch
        {
            0x39 => 57, // Caps Lock
            0xE7 => 54, // Right Command
            0xE6 => 61, // Right Option
            0xE4 => 59, // Right Control
            0xE5 => 60, // Right Shift
            _ => VkForUsage(usage) is { } vk ? MacKeyMap.MacCode(vk) : null,
        };

    public static string? KeyName(int usage) => usage switch
    {
        0x39 => "Caps Lock",
        0xE7 => "Right Win (Command)",
        0xE6 => "Right Alt (Option)",
        0xE4 => "Right Control",
        0xE5 => "Right Shift",
        >= 0x04 and <= 0x1D => ((char)('A' + usage - 0x04)).ToString(),
        >= 0x1E and <= 0x26 => (usage - 0x1E + 1).ToString(),
        0x27 => "0",
        0x28 => "Enter",
        0x29 => "Esc",
        0x2A => "Backspace",
        0x2B => "Tab",
        0x2C => "Space",
        >= 0x3A and <= 0x45 => $"F{usage - 0x3A + 1}",
        >= 0x68 and <= 0x6F => $"F{usage - 0x68 + 13}",
        0x4A => "Home",
        0x4B => "Page Up",
        0x4C => "Delete",
        0x4D => "End",
        0x4E => "Page Down",
        0x4F => "Right Arrow",
        0x50 => "Left Arrow",
        0x51 => "Down Arrow",
        0x52 => "Up Arrow",
        _ => VkForUsage(usage) is { } vk && MacKeyMap.MacCode(vk) is { } mc ? MacKeyMap.Name(mc) : null,
    };

    public static string? Warning(HyperSource source, IReadOnlySet<int> bindingKeyCodes)
    {
        if (source.HidUsage == TriggerUsage)
            return $"{source.Title} is the key Perch reserves internally. Choose a different key.";
        if (MacKeyCodeForUsage(source.HidUsage) is { } mac && bindingKeyCodes.Contains(mac))
            return $"{source.Title} already has a button binding. With Hyper on it will no longer be the key that binding sees.";
        if (source.HidUsage is < HyperSource.MinUsage or > HyperSource.MaxUsage)
            return "That is not a key Perch can use as Hyper.";
        return null;
    }
}
