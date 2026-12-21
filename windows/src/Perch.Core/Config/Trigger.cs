namespace Perch.Core.Config;

/// <summary>What physically starts a binding. Same JSON as the Mac app: <c>{"kind":"hidBit","value":6}</c>.</summary>
public sealed record Trigger
{
    public const string HidBit = "hidBit";
    public const string Key = "key";
    public const string Wheel = "wheel";
    public const string Control = "control";

    public string Kind { get; init; } = HidBit;
    public int Value { get; init; }

    public Trigger() { }
    public Trigger(string kind, int value) { Kind = kind; Value = value; }

    public static Trigger Button(int hidBit) => new(HidBit, hidBit);
    public static Trigger WheelNotch(WheelDirection d) => new(Wheel, (int)d);

    public override string ToString() => $"{Kind} {Value}";
}

/// <summary>The wheel and tilt controls. Each notch is a single event, not a press and release.</summary>
public enum WheelDirection
{
    Up = 0,
    Down = 1,
    TiltLeft = 2,
    TiltRight = 3,
}

public static class DeviceKinds
{
    public const string IstPro = "istPro";
    public const string Huge = "huge";
    public const string MxMaster3S = "mxMaster3S";
    public const string MxMaster4 = "mxMaster4";
    public const string Spotlight2 = "spotlight2";
    public const string ProX2Superstrike = "proX2Superstrike";

    /// <summary>Mice learned by name over HID++ or by USB id are registered here so any feature can name them and raw input can attribute events to them.</summary>
    private static readonly Dictionary<(string Vid, string Pid), string> usbKinds = new();
    private static readonly Dictionary<string, string> titles = new();
    private static readonly object gate = new();
    private static int version;

    /// <summary>Goes up every time a USB id is registered, so something that cached a name can tell it is out of date.</summary>
    public static int Version => Volatile.Read(ref version);

    /// <summary>Teach Perch that a USB device (hex vendor and product, lower case) is this device kind, with a display title.</summary>
    public static void RegisterUsb(string vid, string pid, string kind, string title)
    {
        lock (gate) { usbKinds[(vid.ToLowerInvariant(), pid.ToLowerInvariant())] = kind; titles[kind] = title; Interlocked.Increment(ref version); }
    }

    public static void RegisterTitle(string kind, string title) { lock (gate) titles[kind] = title; }

    /// <summary>The device kind for a USB vendor and product: a registered one, or <c>usb-vvvv-pppp</c> as on the Mac.</summary>
    public static string FromUsb(string vid, string pid)
    {
        lock (gate)
            return usbKinds.TryGetValue((vid.ToLowerInvariant(), pid.ToLowerInvariant()), out var k) ? k : $"usb-{vid.ToLowerInvariant()}-{pid.ToLowerInvariant()}";
    }

    public static string Title(string? kind) { lock (gate) { if (kind != null && titles.TryGetValue(kind, out var t)) return t; } return BuiltInTitle(kind); }

    private static string BuiltInTitle(string? kind) => kind switch
    {
        null or "" => "Any mouse",
        IstPro => "IST Pro",
        Huge => "HUGE",
        MxMaster3S => "MX Master 3S",
        MxMaster4 => "MX Master 4",
        "spotlight1" => "Spotlight",
        Spotlight2 => "Spotlight 2",
        ProX2Superstrike => "G PRO X2 Superstrike",
        _ => kind,
    };
}
