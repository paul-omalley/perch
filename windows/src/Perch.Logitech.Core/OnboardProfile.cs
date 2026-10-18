using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Core.Input;

namespace Perch.Logitech.Core;

/// <summary>CRC-16/CCITT (polynomial 0x1021, starting at 0xFFFF), the checksum Logitech gaming mice keep in the last two bytes of every onboard-memory sector.</summary>
public static class Crc16
{
    public static ushort Ccitt(IEnumerable<byte> bytes)
    {
        ushort crc = 0xFFFF;
        foreach (var b in bytes)
        {
            crc ^= (ushort)(b << 8);
            for (var i = 0; i < 8; i++) crc = (crc & 0x8000) != 0 ? (ushort)((crc << 1) ^ 0x1021) : (ushort)(crc << 1);
        }
        return crc;
    }
}

public enum OnboardKind { None, MouseButton, Key, Consumer, Function, Raw }

/// <summary>
/// What a button does when its onboard profile runs on its own, in the four bytes the mouse keeps for it. Anything this does not
/// recognise is kept as <see cref="OnboardKind.Raw"/> and written back untouched.
/// </summary>
public readonly record struct OnboardButtonAction(OnboardKind Kind, int A = 0, int B = 0, byte[]? RawBytes = null)
{
    public static OnboardButtonAction None => new(OnboardKind.None);
    /// <summary>A mouse button, as a bit mask: 1 left, 2 right, 4 middle, 8 back, 16 forward.</summary>
    public static OnboardButtonAction Mouse(int mask) => new(OnboardKind.MouseButton, mask);
    /// <summary>A keyboard key with modifiers (the USB HID modifier byte and key usage).</summary>
    public static OnboardButtonAction Key(int modifiers, int usage) => new(OnboardKind.Key, modifiers, usage);
    /// <summary>A media key, by USB HID consumer usage.</summary>
    public static OnboardButtonAction Consumer(int usage) => new(OnboardKind.Consumer, usage);
    /// <summary>One of the mouse's own functions (cycle DPI, switch profile...).</summary>
    public static OnboardButtonAction Function(int code, int data) => new(OnboardKind.Function, code, data);
    public static OnboardButtonAction Raw(byte[] bytes) => new(OnboardKind.Raw, 0, 0, bytes);

    public static OnboardButtonAction FromBytes(IReadOnlyList<byte> b)
    {
        if (b.Count != 4) return Raw(b.ToArray());
        return (b[0], b[1]) switch
        {
            (0x80, 0x00) => None,
            (0x80, 0x01) => Mouse(b[2] << 8 | b[3]),
            (0x80, 0x02) => Key(b[2], b[3]),
            (0x80, 0x03) => Consumer(b[2] << 8 | b[3]),
            (0x90, _) => Function(b[1], b[3]),
            _ => Raw(b.ToArray()),
        };
    }

    public byte[] ToBytes() => Kind switch
    {
        OnboardKind.None => new byte[] { 0x80, 0x00, 0xFF, 0xFF },
        OnboardKind.MouseButton => new byte[] { 0x80, 0x01, (byte)(A >> 8), (byte)(A & 0xFF) },
        OnboardKind.Key => new byte[] { 0x80, 0x02, (byte)A, (byte)B },
        OnboardKind.Consumer => new byte[] { 0x80, 0x03, (byte)(A >> 8), (byte)(A & 0xFF) },
        OnboardKind.Function => new byte[] { 0x90, (byte)A, 0xFF, (byte)B },
        _ => RawBytes ?? new byte[4],
    };

    public bool Equals(OnboardButtonAction other) =>
        Kind == other.Kind && A == other.A && B == other.B && (RawBytes ?? Array.Empty<byte>()).AsSpan().SequenceEqual(other.RawBytes ?? Array.Empty<byte>());

    public override int GetHashCode() => HashCode.Combine(Kind, A, B, RawBytes?.Length ?? 0);
}

/// <summary>One entry of the mouse's resolution table.</summary>
public readonly record struct OnboardDpiStep(int X, int Y, byte Lod);

/// <summary>
/// A profile sector of the PRO X2 SUPERSTRIKE (profile format 8): 255 bytes, the last two a CRC. The layout is what was read from
/// that mouse, checked by recomputing the CRC of every populated sector, and by writing nothing it does not understand: every
/// byte outside the fields named here is kept exactly as read. It is not a published format and has been seen on one model only,
/// so other mice must not use it.
/// <code>
/// 0x00  report rate (Logitech's extended index: 3 is 1 ms)
/// 0x01  default resolution step    0x02  shift resolution step
/// 0x04  five steps of five bytes: x (2, little endian), y (2), lift-off distance (1)
/// 0x30  five buttons of four bytes: G1 left, G2 right, G3 middle, G4 back, G5 forward
/// </code>
/// </summary>
public sealed class OnboardProfileV8
{
    public const int SectorSize = 255, StepCount = 5, ButtonCount = 5;
    private const int DpiOffset = 4, ButtonOffset = 0x30;

    private readonly byte[] bytes;

    /// <summary>The sector exactly as it stands, CRC included.</summary>
    public byte[] Bytes => (byte[])bytes.Clone();

    private OnboardProfileV8(byte[] b) { bytes = b; }

    /// <summary>The profile, or null unless this is a full sector whose CRC checks out.</summary>
    public static OnboardProfileV8? TryParse(IReadOnlyList<byte> sector)
    {
        if (sector.Count != SectorSize) return null;
        var stored = (ushort)(sector[SectorSize - 2] << 8 | sector[SectorSize - 1]);
        if (stored != Crc16.Ccitt(sector.Take(SectorSize - 2))) return null;
        return new OnboardProfileV8(sector.ToArray());
    }

    public int ReportRateIndex { get => bytes[0]; set => bytes[0] = (byte)Math.Clamp(value, 0, 255); }
    public int DefaultStep { get => bytes[1]; set => bytes[1] = (byte)Math.Clamp(value, 0, StepCount - 1); }
    public int ShiftStep { get => bytes[2]; set => bytes[2] = (byte)Math.Clamp(value, 0, StepCount - 1); }

    public IReadOnlyList<OnboardDpiStep> Steps
    {
        get
        {
            var list = new List<OnboardDpiStep>();
            for (var i = 0; i < StepCount; i++)
            {
                var o = DpiOffset + i * 5;
                list.Add(new OnboardDpiStep(bytes[o] | bytes[o + 1] << 8, bytes[o + 2] | bytes[o + 3] << 8, bytes[o + 4]));
            }
            return list;
        }
        set
        {
            var i = 0;
            foreach (var step in value.Take(StepCount))
            {
                var o = DpiOffset + i * 5;
                var x = Math.Clamp(step.X, 100, 32000); var y = Math.Clamp(step.Y, 100, 32000);
                bytes[o] = (byte)(x & 0xFF); bytes[o + 1] = (byte)(x >> 8);
                bytes[o + 2] = (byte)(y & 0xFF); bytes[o + 3] = (byte)(y >> 8);
                bytes[o + 4] = step.Lod;
                i++;
            }
        }
    }

    public IReadOnlyList<OnboardButtonAction> Buttons
    {
        get
        {
            var list = new List<OnboardButtonAction>();
            for (var i = 0; i < ButtonCount; i++) list.Add(OnboardButtonAction.FromBytes(bytes.AsSpan(ButtonOffset + i * 4, 4).ToArray()));
            return list;
        }
        set
        {
            var i = 0;
            foreach (var a in value.Take(ButtonCount)) { a.ToBytes().CopyTo(bytes, ButtonOffset + i * 4); i++; }
        }
    }

    /// <summary>The sector ready to write: the same bytes with the CRC worked out afresh.</summary>
    public byte[] Serialised()
    {
        var body = bytes.AsSpan(0, SectorSize - 2).ToArray();
        var crc = Crc16.Ccitt(body);
        var outBytes = new byte[SectorSize];
        body.CopyTo(outBytes, 0);
        outBytes[SectorSize - 2] = (byte)(crc >> 8); outBytes[SectorSize - 1] = (byte)(crc & 0xFF);
        return outBytes;
    }
}

/// <summary>
/// What of Perch's configuration for a mouse can run on the mouse itself. Only single presses of a mouse button, a keyboard
/// shortcut or a media key can: anything that needs Perch to think (gestures, effects, window snapping...) cannot, and is listed as
/// skipped. On Windows this matters most for the G PRO X2 Superstrike, whose ordinary buttons cannot be read or swallowed by
/// Perch: saving them to the mouse is how they get remapped.
/// </summary>
public static class OnboardExport
{
    public sealed record Skipped(int Button, string Title);

    public sealed record Plan(IReadOnlyList<OnboardButtonAction> Actions, IReadOnlyList<Skipped> Skipped);

    /// <summary>One per button, in order; a button with no binding (or one that needs Perch) keeps its normal job.</summary>
    public static Plan PlanFrom(PlannedBindings bindings, int buttons = OnboardProfileV8.ButtonCount)
    {
        var actions = new List<OnboardButtonAction>();
        var skipped = new List<Skipped>();
        for (var i = 0; i < buttons; i++)
        {
            var normal = OnboardButtonAction.Mouse(1 << i);
            var planned = bindings.Get(Trigger.Button(i));
            if (planned == null) { actions.Add(normal); continue; }
            var action = ActionFor(planned.Plan);
            if (action is { } a) actions.Add(a);
            else
            {
                actions.Add(normal);
                skipped.Add(new Skipped(i + 1, ActionCatalog.Title(planned.Binding.Action)));
            }
        }
        return new Plan(actions, skipped);
    }

    /// <summary>The onboard equivalent of a Windows plan, or null when the mouse cannot do it alone.</summary>
    public static OnboardButtonAction? ActionFor(ActionPlan plan)
    {
        switch (plan)
        {
            case NothingPlan:
                return OnboardButtonAction.None;
            case ClickPlan { Count: 1, Button: >= 0 and <= 4 } click:
                return OnboardButtonAction.Mouse(1 << click.Button);
            case ChordPlan chord:
            {
                byte modifiers = 0; ushort? key = null;
                foreach (var vk in chord.Keys)
                {
                    var m = ModifierBit(vk);
                    if (m != 0) modifiers |= m;
                    else if (key == null) key = vk;
                    else return null;                           // two ordinary keys at once is not a shortcut the mouse can send
                }
                if (key == null) return null;
                var usage = HidUsage(key.Value);
                return usage == null ? null : OnboardButtonAction.Key(modifiers, usage.Value);
            }
            case MediaPlan media:
                return ConsumerUsage(media.Vk) is { } u ? OnboardButtonAction.Consumer(u) : null;
            default:
                return null;
        }
    }

    /// <summary>USB HID modifier byte bit for a Windows modifier key: Control 1, Shift 2, Alt 4, Windows 8. Zero for any other key.</summary>
    public static byte ModifierBit(ushort vk) => vk switch
    {
        0xA2 or 0xA3 or 0x11 => 0x01,
        0xA0 or 0xA1 or 0x10 => 0x02,
        0xA4 or 0xA5 or 0x12 => 0x04,
        0x5B or 0x5C => 0x08,
        _ => 0,
    };

    /// <summary>The USB HID consumer usage for a Windows media virtual key.</summary>
    public static int? ConsumerUsage(ushort vk) => vk switch
    {
        0xB3 => 0x00CD,    // play / pause
        0xB0 => 0x00B5,    // next track
        0xB1 => 0x00B6,    // previous track
        0xB2 => 0x00B7,    // stop
        0xAF => 0x00E9,    // volume up
        0xAE => 0x00EA,    // volume down
        0xAD => 0x00E2,    // mute
        _ => null,
    };

    /// <summary>The USB HID keyboard usage for a Windows virtual key, for the keys a shortcut is likely to use.</summary>
    public static byte? HidUsage(ushort vk)
    {
        if (vk >= 0x41 && vk <= 0x5A) return (byte)(0x04 + vk - 0x41);                 // A to Z
        if (vk >= 0x31 && vk <= 0x39) return (byte)(0x1E + vk - 0x31);                 // 1 to 9
        if (vk == 0x30) return 0x27;                                                    // 0
        if (vk >= 0x70 && vk <= 0x7B) return (byte)(0x3A + vk - 0x70);                 // F1 to F12
        if (vk >= 0x7C && vk <= 0x87) return (byte)(0x68 + vk - 0x7C);                 // F13 to F24
        return vk switch
        {
            0x0D => 0x28, 0x1B => 0x29, 0x08 => 0x2A, 0x09 => 0x2B, 0x20 => 0x2C,
            0xBD => 0x2D, 0xBB => 0x2E, 0xDB => 0x2F, 0xDD => 0x30, 0xDC => 0x31, 0xBA => 0x33, 0xDE => 0x34,
            0xC0 => 0x35, 0xBC => 0x36, 0xBE => 0x37, 0xBF => 0x38,
            0x2C => 0x46, 0x2D => 0x49, 0x24 => 0x4A, 0x21 => 0x4B, 0x2E => 0x4C, 0x23 => 0x4D, 0x22 => 0x4E,
            0x27 => 0x4F, 0x25 => 0x50, 0x28 => 0x51, 0x26 => 0x52,
            _ => null,
        };
    }

    private static readonly IReadOnlyDictionary<int, string> HidKeyNames = BuildKeyNames();

    private static Dictionary<int, string> BuildKeyNames()
    {
        var m = new Dictionary<int, string>
        {
            [0x28] = "Enter", [0x29] = "Esc", [0x2A] = "Backspace", [0x2B] = "Tab", [0x2C] = "Space",
            [0x4F] = "Right Arrow", [0x50] = "Left Arrow", [0x51] = "Down Arrow", [0x52] = "Up Arrow",
            [0x4A] = "Home", [0x4B] = "Page Up", [0x4D] = "End", [0x4E] = "Page Down", [0x4C] = "Delete", [0x46] = "Print Screen",
        };
        for (var i = 0; i < 26; i++) m[0x04 + i] = ((char)('A' + i)).ToString();
        for (var i = 0; i < 9; i++) m[0x1E + i] = (i + 1).ToString();
        m[0x27] = "0";
        for (var i = 0; i < 12; i++) m[0x3A + i] = "F" + (i + 1);
        return m;
    }

    /// <summary>A short description of an onboard action, for the confirmation shown before saving.</summary>
    public static string Describe(OnboardButtonAction action)
    {
        switch (action.Kind)
        {
            case OnboardKind.None: return "Does nothing";
            case OnboardKind.MouseButton:
                return action.A switch { 1 => "Left click", 2 => "Right click", 4 => "Middle click", 8 => "Back", 16 => "Forward", _ => "Mouse button" };
            case OnboardKind.Key:
            {
                var parts = new List<string>();
                if ((action.A & 0x01) != 0) parts.Add("Ctrl");
                if ((action.A & 0x04) != 0) parts.Add("Alt");
                if ((action.A & 0x02) != 0) parts.Add("Shift");
                if ((action.A & 0x08) != 0) parts.Add("Windows");
                parts.Add(HidKeyNames.TryGetValue(action.B, out var k) ? k : $"key 0x{action.B:X2}");
                return string.Join(" + ", parts);
            }
            case OnboardKind.Consumer:
                return action.A switch
                {
                    0x00CD => "Media: play / pause", 0x00B5 => "Media: next", 0x00B6 => "Media: previous", 0x00B7 => "Media: stop",
                    0x00E9 => "Media: volume up", 0x00EA => "Media: volume down", 0x00E2 => "Media: mute", _ => "Media key",
                };
            case OnboardKind.Function: return $"Mouse function {action.A}";
            default: return "Left as it is";
        }
    }
}
