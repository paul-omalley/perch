using Perch.Core.Config;

namespace Perch.Logitech.Core;

/// <summary>Which Logitech model a device is, from the name it reports over HID++, and what that model can do.</summary>
public static class Models
{
    public const string Spotlight1 = "spotlight1";

    public static string? KindForModelId(int? modelId) => modelId switch
    {
        0xB042 or 0xB048 => DeviceKinds.MxMaster4,
        _ => null,
    };

    /// <summary>A built-in model by the name the device reports, as the Mac does (<c>DeviceKind.from(logitechName:)</c>).</summary>
    public static string? BuiltInKindForName(string name)
    {
        var n = name.ToLowerInvariant();
        if (n.Contains("mx master 4")) return DeviceKinds.MxMaster4;
        if (n.Contains("mx master 3s")) return DeviceKinds.MxMaster3S;
        if (n.Contains("superstrike")) return DeviceKinds.ProX2Superstrike;
        if (n.Contains("spotlight 2")) return DeviceKinds.Spotlight2;
        if (n.Contains("spotlight")) return Spotlight1;
        return null;
    }

    /// <summary>The id for a Logitech device known only by the name it reports: <c>logi-</c> and a slug of the name.</summary>
    public static string CustomKind(string name)
    {
        var chars = name.ToLowerInvariant().Select(c => char.IsLetterOrDigit(c) ? c : '-').ToArray();
        var parts = new string(chars).Split('-', StringSplitOptions.RemoveEmptyEntries);
        return "logi-" + string.Join("-", parts);
    }

    /// <summary>
    /// The kind Perch gives a device: a built-in model (model ID first, then reported name), or (for a mouse, trackball or presenter
    /// the Mac has no built-in support for) a <c>logi-</c> kind. Keyboards and everything else get none, and are never touched.
    /// </summary>
    public static string? KindFor(string name, int? deviceType, int? modelId = null)
    {
        var byModel = KindForModelId(modelId);
        if (byModel != null) return byModel;
        var known = BuiltInKindForName(name);
        if (known != null) return known;
        return IsMouseLike(deviceType) && name.Length > 0 ? CustomKind(name) : null;
    }

    public static bool IsBuiltIn(string kind) => kind is DeviceKinds.MxMaster3S or DeviceKinds.MxMaster4 or DeviceKinds.Spotlight2 or DeviceKinds.ProX2Superstrike or Spotlight1
        or DeviceKinds.IstPro or DeviceKinds.Huge;

    /// <summary>HID++ device types: 3 mouse, 4 trackpad, 5 trackball, 6 presenter.</summary>
    public static bool IsMouseLike(int? deviceType) => deviceType is 3 or 4 or 5 or 6;

    /// <summary>Gaming mice send their ordinary buttons as standard mouse buttons, which Windows will not let Perch read from the mouse itself.</summary>
    public static bool UsesStandardButtons(string kind) => kind == DeviceKinds.ProX2Superstrike;

    public static bool IsGaming(string kind) => UsesStandardButtons(kind);

    public static bool IsPresenter(string kind) => kind is Spotlight1 or DeviceKinds.Spotlight2;

    public static bool HasScrollWheel(string kind) => !IsPresenter(kind);

    /// <summary>The names of the HID++ device types, for the diagnostics page.</summary>
    public static readonly string[] DeviceTypeNames =
    {
        "keyboard", "remote control", "numpad", "mouse", "trackpad", "trackball", "presenter", "receiver", "headset", "webcam",
        "steering wheel", "joystick", "gamepad", "dock", "speaker", "microphone", "illumination light", "programmable controller",
    };

    public static string DeviceTypeName(int? t) => t is { } v && v >= 0 && v < DeviceTypeNames.Length ? DeviceTypeNames[v] : t == null ? "?" : $"type {t}";

    /// <summary>The kind's title: the built-in one, or the name the device reported.</summary>
    public static string TitleFor(string kind, string reportedName) => IsBuiltIn(kind) ? DeviceKinds.Title(kind) : reportedName;

    /// <summary>How to say the connection on the Devices page.</summary>
    public static string ConnectionName(bool isReceiver, int productId)
    {
        if (!isReceiver) return "Bluetooth";
        return productId switch
        {
            0xC54D or 0xC547 => "Lightspeed receiver",
            0xC52B or 0xC534 => "Unifying receiver",
            _ => "Bolt receiver",
        };
    }
}
