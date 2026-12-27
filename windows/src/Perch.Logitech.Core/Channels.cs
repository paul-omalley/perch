using System.Text.RegularExpressions;
using Perch.Core.Actions;
using Perch.Core.Config;

namespace Perch.Logitech.Core;

public enum ChannelKind { None, Short, Long }

/// <summary>
/// Which HID interfaces Windows lists carry HID++. A Bolt or Lightspeed receiver has a 7-byte "short" channel (report id 0x10,
/// usage page FF00 usage 1) and a 20-byte "long" channel (report id 0x11, FF00 usage 2). A Bluetooth device has one long channel on
/// usage page FF43. Every HID++ 2.0 request and answer uses the long one; the short one only carries a receiver's HID++ 1.0 notices
/// (a device has connected or dropped). The receivers' mouse and keyboard interfaces are locked to ordinary apps on Windows and are
/// never opened.
/// </summary>
public static class Channels
{
    public const ushort LogitechVendor = 0x046D;
    public const ushort ReceiverPage = 0xFF00, BluetoothPage = 0xFF43;

    public static bool IsReceiverPage(ushort usagePage) => usagePage == ReceiverPage;

    /// <summary>Classify a HID interface by its vendor, usage page and report sizes (which include the leading report id byte).</summary>
    public static ChannelKind Classify(ushort vendorId, ushort usagePage, ushort usage, int inputLength, int outputLength)
    {
        if (vendorId != LogitechVendor || (usagePage != ReceiverPage && usagePage != BluetoothPage)) return ChannelKind.None;
        if (inputLength == Hidpp.LongLength && outputLength == Hidpp.LongLength) return ChannelKind.Long;
        if (usagePage == ReceiverPage && usage == 2 && inputLength >= Hidpp.LongLength && outputLength >= Hidpp.LongLength) return ChannelKind.Long;
        if (usagePage == ReceiverPage && inputLength == Hidpp.ShortLength && outputLength == Hidpp.ShortLength) return ChannelKind.Short;
        return ChannelKind.None;
    }

    private static readonly Regex ColumnSuffix = new(@"&col[0-9a-f]+", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    private static readonly Regex InstanceTail = new(@"&[0-9a-f]{4}$", RegexOptions.IgnoreCase | RegexOptions.Compiled);

    /// <summary>
    /// A key shared by the interfaces of one receiver (its short and long channels), so they can be paired up. The interface paths
    /// differ only in their collection number (<c>&amp;col01</c>, <c>&amp;col02</c>) and the last four digits of the instance id. If the path
    /// is not in the usual shape, the whole path is the key and the channel simply stands alone.
    /// </summary>
    public static string GroupKey(string path)
    {
        var parts = path.ToLowerInvariant().Split('#');
        if (parts.Length < 3) return path.ToLowerInvariant();
        var device = ColumnSuffix.Replace(parts[1], "");
        var instance = InstanceTail.Replace(parts[2], "");
        return device + "#" + instance;
    }

    /// <summary>A short line about an interface for the log and the diagnostics page: "046d:c548 FF00/0002 in/out 20/20 (long)".</summary>
    public static string Describe(ushort vid, ushort pid, ushort page, ushort usage, int inLen, int outLen, ChannelKind kind) =>
        $"{vid:x4}:{pid:x4} {page:X4}/{usage:X4} in/out {inLen}/{outLen} ({kind.ToString().ToLowerInvariant()})";
}

/// <summary>Other software that also runs Logitech devices and so fights with Perch over them.</summary>
public static class Conflicts
{
    public static readonly string[] OptionsPlusProcesses = { "logioptionsplus_agent", "logioptionsplus" };
    public static readonly string[] GHubProcesses = { "lghub", "lghub_agent", "lghub_system_tray" };

    public readonly record struct State(bool OptionsPlus, bool GHub);

    /// <summary>Which of them are running, from the names of the running processes (with or without ".exe", any case).</summary>
    public static State Detect(IEnumerable<string> processNames)
    {
        var names = processNames.Select(n => n.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? n[..^4] : n).ToHashSet(StringComparer.OrdinalIgnoreCase);
        return new State(OptionsPlusProcesses.Any(names.Contains), GHubProcesses.Any(names.Contains));
    }

    /// <summary>The warnings to show on a device's pages, as the Mac does: Options+ for Logitech devices, G HUB for gaming mice.</summary>
    public static IEnumerable<string> Warnings(string? kind, State state)
    {
        var gaming = kind != null && Models.UsesStandardButtons(kind);
        if (state.OptionsPlus && !gaming)
            yield return "Logi Options+ is running. It also manages Logitech devices, so settings changed here may be overwritten and button presses may do two things. Quit it to let Perch run them.";
        if (state.GHub && (kind == null || gaming))
            yield return "Logitech G HUB is running. It also manages gaming mice, so settings changed here may be overwritten. Quit it to let Perch run them.";
    }
}

/// <summary>Teaching the shared action planner about the action kinds this feature owns.</summary>
public static class LogitechRegistration
{
    public const string OwnerId = "logitech";

    /// <summary>Call from <c>Start</c> (and from tests). Safe to call more than once.</summary>
    public static void RegisterKinds()
    {
        ActionPlanner.RegisterKind(ActionKinds.Haptic, spec => new FeaturePlan(OwnerId, ActionKinds.Haptic, spec));
        ActionPlanner.RegisterSystemAction("toggleRatchet", spec => new FeaturePlan(OwnerId, "ratchet", spec));
    }

    /// <summary>The pattern a haptic action plays: its own waveform, or the default one.</summary>
    public static int WaveformFor(ActionSpec spec) => spec.Waveform ?? HapticPattern.DefaultId;
}

/// <summary>Playing a haptic pattern.</summary>
public static class Haptics
{
    /// <summary>
    /// HapticFeedback function that plays a waveform (function 4; function 3 is a harmless query that answers with zeros).
    /// </summary>
    public const int PlayFunction = 4;

    /// <summary>Play pattern <paramref name="waveform"/> on a device. False if the pattern is not one the device is known to have, or the device refused.</summary>
    public static async Task<bool> Play(HidppDevice dev, int waveform)
    {
        if (HapticPattern.Named(waveform) == null || dev.S.Status.HapticCapabilities is { } caps && !caps.Supports(waveform))
        {
            dev.Log($"haptic pattern {waveform} is not one this device is known to have; not sent");
            return false;
        }
        var r = await dev.Call(FeatureId.Haptics, PlayFunction, waveform, 0).ConfigureAwait(false);
        dev.Log($"haptic pattern {waveform} {(r == null ? "was refused" : "played")}");
        return r != null;
    }
}

/// <summary>
/// Which standard mouse buttons belong to which Logitech device. A receiver presents one mouse interface to Windows however many mice
/// are paired to it, so the buttons of a mouse on a receiver can be told apart only when it is the one pointing device on that receiver.
/// The Mac does this for mice it has no built-in support for; Windows needs it for every pointing device (the Superstrike's buttons
/// are read from the receiver's mouse interface, and cannot be diverted).
/// </summary>
public static class ButtonAliases
{
    /// <summary>Receiver product id to the one pointing device on it. A receiver holding two pointing devices is left out.</summary>
    public static Dictionary<int, string> For(IEnumerable<(string Kind, int ProductId)> devices)
    {
        var perLink = new Dictionary<int, HashSet<string>>();
        foreach (var (kind, pid) in devices)
        {
            if (!Models.HasScrollWheel(kind)) continue;           // a presenter has no pointer of its own to attribute
            if (!perLink.TryGetValue(pid, out var set)) perLink[pid] = set = new HashSet<string>();
            set.Add(kind);
        }
        return perLink.Where(kv => kv.Value.Count == 1).ToDictionary(kv => kv.Key, kv => kv.Value.First());
    }
}
