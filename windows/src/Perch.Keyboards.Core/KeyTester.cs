using System.Globalization;

namespace Perch.Keyboards.Core;

public enum KeyTestKind { Down, Up, Repeat, Chatter }

public sealed record KeyTestEvent(int Vk, int Scan, bool Extended, bool Down, long TimeMs, string Name);

public sealed record KeyTestLine(KeyTestKind Kind, string Text);

/// <summary>
/// The OS-level key tester's brain: feed it each key event and it keeps what is held, the most held at once (rollover), the repeat delay and rate, and notices chatter (the same
/// key going down twice in a short time with an up between). Pure: it only sees the events given to it and keeps no key text beyond the on-screen lines, which the page clears on close.
/// </summary>
public sealed class KeyTesterModel
{
    public const int MaxLines = 300;
    /// <summary>A key that goes down again this soon after it came up is reported as chatter.</summary>
    public int ChatterMs { get; set; } = 50;

    private readonly Dictionary<(int, int, bool), (long Down, string Name, string Mods)> held = new();
    private readonly Dictionary<(int, int, bool), long> lastUp = new();
    private readonly Dictionary<(int, int, bool), long> lastRepeat = new();
    private readonly List<double> repeatIntervals = new();
    private long? t0;

    public List<KeyTestLine> Lines { get; } = new();
    public int MaxHeld { get; private set; }
    public int Presses { get; private set; }
    public int ChatterCount { get; private set; }
    /// <summary>Time from a key going down to its first repeat, in ms (the last one measured).</summary>
    public double? RepeatDelayMs { get; private set; }
    /// <summary>Repeats a second, from the average gap between repeats.</summary>
    public double? RepeatRate => repeatIntervals.Count == 0 ? null : 1000.0 / repeatIntervals.Average();
    public IReadOnlyList<string> HeldNames => held.Values.OrderBy(h => h.Down).Select(h => h.Name).ToList();
    public int HeldCount => held.Count;

    public void Reset()
    {
        held.Clear(); lastUp.Clear(); lastRepeat.Clear(); repeatIntervals.Clear(); Lines.Clear();
        MaxHeld = Presses = ChatterCount = 0; RepeatDelayMs = null; t0 = null;
    }

    private static readonly int[] Ctrl = { 0x11, 0xA2, 0xA3 }, Shift = { 0x10, 0xA0, 0xA1 }, Alt = { 0x12, 0xA4, 0xA5 }, Win = { 0x5B, 0x5C };

    private string Mods()
    {
        var vks = held.Keys.Select(k => k.Item1).ToHashSet();
        var parts = new List<string>();
        if (vks.Overlaps(Ctrl)) parts.Add("Ctrl");
        if (vks.Overlaps(Shift)) parts.Add("Shift");
        if (vks.Overlaps(Alt)) parts.Add("Alt");
        if (vks.Overlaps(Win)) parts.Add("Win");
        return parts.Count == 0 ? "none" : string.Join("+", parts);
    }

    private void Add(KeyTestKind kind, string text)
    {
        Lines.Insert(0, new KeyTestLine(kind, text));
        if (Lines.Count > MaxLines) Lines.RemoveRange(MaxLines, Lines.Count - MaxLines);
    }

    private string At(long t) => $"{(t - (t0 ?? t)) / 1000.0:0.000} s";

    public void Process(KeyTestEvent e)
    {
        t0 ??= e.TimeMs;
        var id = (e.Vk, e.Scan, e.Extended);
        var codes = $"vk 0x{e.Vk:X2}, scan 0x{e.Scan:X2}{(e.Extended ? " (extended)" : "")}";
        if (e.Down)
        {
            if (held.TryGetValue(id, out var h))
            {
                var since = lastRepeat.TryGetValue(id, out var lr) ? e.TimeMs - lr : e.TimeMs - h.Down;
                if (!lastRepeat.ContainsKey(id)) { RepeatDelayMs = since; Add(KeyTestKind.Repeat, $"{e.Name} repeating: starts {since} ms after it went down"); }
                else repeatIntervals.Add(since);
                lastRepeat[id] = e.TimeMs;
                return;
            }
            if (lastUp.TryGetValue(id, out var up) && e.TimeMs - up <= ChatterMs)
            {
                ChatterCount++;
                Add(KeyTestKind.Chatter, $"Chatter: {e.Name} went down again {e.TimeMs - up} ms after it came up ({At(e.TimeMs)})");
            }
            var mods = Mods();
            held[id] = (e.TimeMs, e.Name, mods);
            Presses++;
            MaxHeld = Math.Max(MaxHeld, held.Count);
            Add(KeyTestKind.Down, $"{e.Name} down at {At(e.TimeMs)}: {codes}, modifiers {mods}, {held.Count} held");
        }
        else
        {
            lastUp[id] = e.TimeMs;
            lastRepeat.Remove(id);
            if (held.Remove(id, out var h))
                Add(KeyTestKind.Up, $"{e.Name} up at {At(e.TimeMs)}: held {e.TimeMs - h.Down} ms");
            else Add(KeyTestKind.Up, $"{e.Name} up at {At(e.TimeMs)}: {codes}");
        }
    }
}

/// <summary>How a keyboard's reply to "switch matrix state" lays its bytes out.</summary>
public enum MatrixReplyLayout
{
    /// <summary>Row bytes start at byte 2 (older QMK and Vial firmware: the request's third byte is ignored).</summary>
    From2,
    /// <summary>The request's third byte is a row offset that the reply repeats, and row bytes start at byte 3 (current QMK, VIA protocol 12 and later).</summary>
    From3,
}

/// <summary>VIA's "switch matrix state" (get keyboard value 0x03): request, reply layout and the bits of each row. A read; nothing on the keyboard changes.</summary>
public static class ViaMatrix
{
    public const byte ValueId = 0x03;

    public static int BytesPerRow(int cols) => (cols + 7) / 8;
    /// <summary>Rows one reply can hold: 28 bytes of room divided by the bytes of a row.</summary>
    public static int RowsPerPacket(int cols) => Math.Max(1, 28 / BytesPerRow(cols));

    /// <summary>VIA protocol 12 and later repeat a row offset and start rows at byte 3; earlier ones start at byte 2.</summary>
    public static MatrixReplyLayout LayoutFor(int viaProtocol) => viaProtocol >= 12 ? MatrixReplyLayout.From3 : MatrixReplyLayout.From2;

    public static byte[] Request(int rowOffset = 0) => Via.Pad(Via.Command.GetKeyboardValue, ValueId, (byte)rowOffset);

    /// <summary>The rows in a reply (each a bit set, column 0 the lowest bit, bytes most significant first), from <paramref name="firstRow"/>. Null if the reply is not one.</summary>
    public static uint[]? ParseRows(byte[]? reply, int firstRow, int totalRows, int cols, MatrixReplyLayout layout)
    {
        if (reply == null || reply.Length < 32 || reply[0] != Via.Command.GetKeyboardValue || reply[1] != ValueId) return null;
        var start = layout == MatrixReplyLayout.From3 ? 3 : 2;
        var width = BytesPerRow(cols);
        var count = Math.Min(RowsPerPacket(cols), totalRows - firstRow);
        if (count <= 0 || start + count * width > reply.Length) return null;
        var rows = new uint[count];
        for (var r = 0; r < count; r++)
        {
            uint value = 0;
            for (var b = 0; b < width; b++) value = value << 8 | reply[start + r * width + b];
            rows[r] = value;
        }
        return rows;
    }
}

/// <summary>The matrix tester's memory: which switches are down now, which have ever been seen down (so every switch can be proved), and how many are down.</summary>
public sealed class MatrixTesterState
{
    public HashSet<(int Row, int Col)> Down { get; } = new();
    public HashSet<(int Row, int Col)> Seen { get; } = new();
    public int DownCount => Down.Count;
    public int MaxDown { get; private set; }
    public bool HasRead { get; private set; }

    /// <summary>Take a full read of the matrix (a bit set per row).</summary>
    public void Update(IReadOnlyList<uint> rows, int cols)
    {
        HasRead = true;
        Down.Clear();
        for (var r = 0; r < rows.Count; r++)
            for (var c = 0; c < cols; c++)
                if ((rows[r] >> c & 1) != 0) { Down.Add((r, c)); Seen.Add((r, c)); }
        MaxDown = Math.Max(MaxDown, Down.Count);
    }

    public void Reset() { Down.Clear(); Seen.Clear(); MaxDown = 0; }
}
