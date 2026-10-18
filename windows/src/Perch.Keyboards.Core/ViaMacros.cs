using System.Text;

namespace Perch.Keyboards.Core;

public enum MacroKind { Text, Tap, Down, Up, Delay, Raw }

/// <summary>
/// One step of a keyboard macro, as QMK stores it. Typed text can be a password, so nothing here ever prints it:
/// <see cref="ToString"/> says only what kind of step it is and how long.
/// </summary>
public sealed class MacroAction : IEquatable<MacroAction>
{
    public MacroKind Kind { get; }
    /// <summary>The typed text (printable ASCII, tab and new line). Only for <see cref="MacroKind.Text"/>.</summary>
    public string Text { get; }
    /// <summary>The key, for tap, down and up.</summary>
    public ushort Key { get; }
    /// <summary>The wait in milliseconds, for a delay.</summary>
    public int Milliseconds { get; }
    /// <summary>Bytes this version does not understand, kept exactly so saving never damages them.</summary>
    public byte[] Bytes { get; }

    private MacroAction(MacroKind kind, string text = "", ushort key = 0, int ms = 0, byte[]? bytes = null)
    {
        Kind = kind; Text = text; Key = key; Milliseconds = ms; Bytes = bytes ?? Array.Empty<byte>();
    }

    public static MacroAction TextOf(string text) => new(MacroKind.Text, text: text);
    public static MacroAction Tap(ushort key) => new(MacroKind.Tap, key: key);
    public static MacroAction Down(ushort key) => new(MacroKind.Down, key: key);
    public static MacroAction Up(ushort key) => new(MacroKind.Up, key: key);
    public static MacroAction Delay(int ms) => new(MacroKind.Delay, ms: ms);
    public static MacroAction Raw(byte[] bytes) => new(MacroKind.Raw, bytes: (byte[])bytes.Clone());

    public MacroAction WithText(string text) => TextOf(text);

    public bool Equals(MacroAction? o) =>
        o != null && Kind == o.Kind && Text == o.Text && Key == o.Key && Milliseconds == o.Milliseconds && Bytes.AsSpan().SequenceEqual(o.Bytes);
    public override bool Equals(object? obj) => Equals(obj as MacroAction);
    public override int GetHashCode() => HashCode.Combine(Kind, Text.Length, Key, Milliseconds);

    /// <summary>Never the contents.</summary>
    public override string ToString() => Kind switch
    {
        MacroKind.Text => $"text ({Text.Length} characters)",
        MacroKind.Raw => $"raw ({Bytes.Length} bytes)",
        MacroKind.Delay => $"wait {Milliseconds} ms",
        _ => Kind.ToString().ToLowerInvariant() + " key",
    };

    public static bool ListEquals(IReadOnlyList<MacroAction> a, IReadOnlyList<MacroAction> b) => a.Count == b.Count && a.Zip(b).All(p => p.First.Equals(p.Second));

    public static bool ListsEqual(IReadOnlyList<IReadOnlyList<MacroAction>> a, IReadOnlyList<IReadOnlyList<MacroAction>> b) =>
        a.Count == b.Count && a.Zip(b).All(p => ListEquals(p.First, p.Second));
}

/// <summary>
/// Reads and writes the keyboard's macro buffer: every macro is a run of bytes ending in a zero byte. Plain bytes are typed
/// characters; byte 1 begins an action (tap, down, up, delay) followed by what it acts on. A port of VIAMacros.swift.
/// </summary>
public static class ViaMacros
{
    private const byte Prefix = 0x01;
    private const byte TapCode = 0x01, DownCode = 0x02, UpCode = 0x03, DelayCode = 0x04;
    /// <summary>The same three with a 16-bit keycode (low byte first), for keys above 0xFF.</summary>
    private const byte Tap16 = 0x05, Down16 = 0x06, Up16 = 0x07;

    public const int MaxDelay = 254 + 254 * 255;

    /// <summary>Can this character be typed by a macro?</summary>
    public static bool IsTypable(char c) => (c >= 0x20 && c <= 0x7E) || c == '\t' || c == '\n';

    // ---- decoding

    public static List<List<MacroAction>> Decode(byte[] buffer, int count) => DecodeWithRanges(buffer, count).Select(m => m.Actions).ToList();

    /// <summary>Each macro with where its bytes sit in the buffer: from <c>Start</c> up to (not including) the zero that ends it.</summary>
    public static List<(List<MacroAction> Actions, int Start, int End)> DecodeWithRanges(byte[] buffer, int count)
    {
        var macros = new List<(List<MacroAction> Actions, int Start, int End)>();
        var i = 0;
        while (macros.Count < count)
        {
            var start = Math.Min(i, buffer.Length);
            var actions = new List<MacroAction>();
            var text = new StringBuilder();
            void Flush() { if (text.Length > 0) { actions.Add(MacroAction.TextOf(text.ToString())); text.Clear(); } }
            void Rest()
            {
                var end = i;
                while (end < buffer.Length && buffer[end] != 0) end++;
                actions.Add(MacroAction.Raw(buffer.AsSpan(i, end - i).ToArray()));
                i = end;
            }

            while (i < buffer.Length && buffer[i] != 0)
            {
                var b = buffer[i];
                if (b != Prefix) { text.Append((char)b); i++; continue; }
                Flush();
                if (i + 1 >= buffer.Length) { Rest(); break; }
                var code = buffer[i + 1];
                if (code == TapCode || code == DownCode || code == UpCode)
                {
                    if (!(i + 2 < buffer.Length && buffer[i + 2] != 0)) { Rest(); break; }
                    var kc = (ushort)buffer[i + 2];
                    actions.Add(code == TapCode ? MacroAction.Tap(kc) : code == DownCode ? MacroAction.Down(kc) : MacroAction.Up(kc));
                    i += 3;
                }
                else if (code == Tap16 || code == Down16 || code == Up16)
                {
                    if (!(i + 3 < buffer.Length && (buffer[i + 2] != 0 || buffer[i + 3] != 0))) { Rest(); break; }
                    var kc = (ushort)(buffer[i + 2] | buffer[i + 3] << 8);
                    actions.Add(code == Tap16 ? MacroAction.Tap(kc) : code == Down16 ? MacroAction.Down(kc) : MacroAction.Up(kc));
                    i += 4;
                }
                else if (code == DelayCode)
                {
                    if (!(i + 3 < buffer.Length && buffer[i + 2] != 0 && buffer[i + 3] != 0)) { Rest(); break; }
                    actions.Add(MacroAction.Delay(buffer[i + 2] - 1 + (buffer[i + 3] - 1) * 255));
                    i += 4;
                }
                else
                {
                    // Something newer than we know: keep the rest of this macro untouched.
                    Rest();
                    break;
                }
            }
            Flush();
            macros.Add((actions, start, Math.Min(i, buffer.Length)));
            if (i < buffer.Length && buffer[i] == 0) i++;
            else if (i >= buffer.Length) break;
        }
        while (macros.Count < count) macros.Add((new List<MacroAction>(), buffer.Length, buffer.Length));
        return macros;
    }

    // ---- encoding

    /// <summary>The bytes of one macro, without its closing zero. Null if it holds something that cannot be stored.</summary>
    public static byte[]? Encode(IEnumerable<MacroAction> actions)
    {
        var output = new List<byte>();
        foreach (var action in actions)
        {
            switch (action.Kind)
            {
                case MacroKind.Text:
                    foreach (var ch in action.Text)
                    {
                        if (!IsTypable(ch)) return null;
                        output.Add((byte)ch);
                    }
                    break;
                case MacroKind.Tap: if (KeyBytes(action.Key, TapCode, Tap16) is not { } t) return null; output.AddRange(t); break;
                case MacroKind.Down: if (KeyBytes(action.Key, DownCode, Down16) is not { } d) return null; output.AddRange(d); break;
                case MacroKind.Up: if (KeyBytes(action.Key, UpCode, Up16) is not { } u) return null; output.AddRange(u); break;
                case MacroKind.Delay:
                {
                    var v = Math.Min(Math.Max(action.Milliseconds, 0), MaxDelay);
                    output.AddRange(new[] { Prefix, DelayCode, (byte)(v % 255 + 1), (byte)(v / 255 + 1) });
                    break;
                }
                case MacroKind.Raw: output.AddRange(action.Bytes); break;
            }
        }
        return output.ToArray();
    }

    private static byte[]? KeyBytes(ushort kc, byte shortCode, byte longCode)
    {
        if (kc == 0) return null;
        if (kc <= 0xFF) return new[] { Prefix, shortCode, (byte)kc };
        return new[] { Prefix, longCode, (byte)(kc & 0xFF), (byte)(kc >> 8) };
    }

    public static int? SizeOf(IEnumerable<MacroAction> actions) => Encode(actions)?.Length;

    /// <summary>The whole buffer for every macro, zero-padded to <paramref name="bufferSize"/>. Null if a macro cannot be stored or they do not fit.</summary>
    public static byte[]? Buffer(IEnumerable<IEnumerable<MacroAction>> macros, int bufferSize)
    {
        var output = new List<byte>();
        foreach (var m in macros)
        {
            var bytes = Encode(m);
            if (bytes == null) return null;
            output.AddRange(bytes);
            output.Add(0);
        }
        if (output.Count > bufferSize) return null;
        var buffer = new byte[bufferSize];
        output.CopyTo(buffer);
        return buffer;
    }

    /// <summary>The bytes of each macro in a buffer, found the way <see cref="Decode"/> walks it (so a key code with a zero byte in it does not split a macro).</summary>
    public static List<byte[]> Segments(byte[] buffer, int count) =>
        DecodeWithRanges(buffer, count).Select(m => buffer.AsSpan(m.Start, m.End - m.Start).ToArray()).ToList();

    /// <summary>
    /// Like <see cref="Buffer"/>, but a macro that is the same as it was keeps exactly the bytes it had on the keyboard, so one Perch only partly
    /// understands (or writes in a different but equal way) is never rewritten. Null if a changed macro cannot be stored or they do not fit.
    /// </summary>
    public static byte[]? BufferPreserving(IReadOnlyList<IReadOnlyList<MacroAction>> macros, IReadOnlyList<IReadOnlyList<MacroAction>> before, byte[] oldBytes, int bufferSize)
    {
        var segments = Segments(oldBytes, before.Count);
        var output = new List<byte>();
        for (var i = 0; i < macros.Count; i++)
        {
            byte[]? bytes;
            if (i < before.Count && MacroAction.ListEquals(macros[i], before[i])) bytes = segments[i];
            else bytes = Encode(macros[i]);
            if (bytes == null) return null;
            output.AddRange(bytes);
            output.Add(0);
        }
        if (output.Count > bufferSize) return null;
        var buffer = new byte[bufferSize];
        output.CopyTo(buffer);
        return buffer;
    }

    /// <summary>The first position at which two buffers differ (the length of the shorter if one is a prefix of the other).</summary>
    public static int FirstDifference(byte[] a, byte[] b)
    {
        var n = Math.Min(a.Length, b.Length);
        for (var i = 0; i < n; i++) if (a[i] != b[i]) return i;
        return n;
    }

    /// <summary>The last position at which two buffers of the same length differ, or -1 if they do not.</summary>
    public static int LastDifference(byte[] a, byte[] b)
    {
        for (var i = Math.Min(a.Length, b.Length) - 1; i >= 0; i--) if (a[i] != b[i]) return i;
        return a.Length == b.Length ? -1 : Math.Min(a.Length, b.Length);
    }

    /// <summary>What saving a set of macros would do to the keyboard's macro memory, worked out without touching the keyboard.</summary>
    public sealed record MacroPlan(byte[]? Bytes, int Start, int End, IReadOnlyList<int> UneditedSlotsRewritten, string? Problem)
    {
        public bool NothingToWrite => Bytes != null && End <= Start;
    }

    /// <summary>
    /// Plan a macro save: the whole new buffer (a macro that did not change keeps exactly the bytes it had), the span that has to be written (from the first byte
    /// that differs to the last, nothing else), and which slots the person did not edit but whose bytes fall inside that span. Editing a slot so that its length
    /// changes moves every slot after it, and those are written again; the list names them (by number only) so the person can be asked first.
    /// </summary>
    public static MacroPlan Plan(byte[] old, int count, int bufferSize, IReadOnlyList<IReadOnlyList<MacroAction>> macros)
    {
        if (old.Length != bufferSize || macros.Count != count) return new MacroPlan(null, 0, 0, Array.Empty<int>(), "The macros do not match the keyboard's macro memory.");
        var before = DecodeWithRanges(old, count);
        var beforeActions = before.Select(m => (IReadOnlyList<MacroAction>)m.Actions).ToList();
        var bytes = BufferPreserving(macros, beforeActions, old, bufferSize);
        if (bytes == null) return new MacroPlan(null, 0, 0, Array.Empty<int>(), $"Those macros do not fit in the keyboard's {bufferSize} bytes of macro memory, or hold text it cannot type.");
        var last = LastDifference(old, bytes);
        if (last < 0) return new MacroPlan(bytes, 0, 0, Array.Empty<int>(), null);
        var start = FirstDifference(old, bytes);
        var end = last + 1;
        var after = DecodeWithRanges(bytes, count);
        var rewritten = new List<int>();
        for (var i = 0; i < count; i++)
        {
            if (!MacroAction.ListEquals(macros[i], beforeActions[i])) continue;          // edited: expected
            bool Overlaps((List<MacroAction> Actions, int Start, int End) r) => r.End > r.Start && r.Start < end && r.End > start;
            if (Overlaps(before[i]) || Overlaps(after[i])) rewritten.Add(i);
        }
        return new MacroPlan(bytes, start, end, rewritten, null);
    }

    /// <summary>How many bytes of a buffer are in use: up to and including its last non-zero byte.</summary>
    public static int LastUsedByte(byte[] buffer)
    {
        for (var i = buffer.Length - 1; i >= 0; i--) if (buffer[i] != 0) return i + 1;
        return 0;
    }

    /// <summary>How many bytes the macros use, including each one's closing zero.</summary>
    public static int BytesUsed(IEnumerable<IEnumerable<MacroAction>> macros) => macros.Sum(m => (SizeOf(m) ?? 0) + 1);
}

/// <summary>
/// A macro as VIA's configurator writes it in a saved layout: typed text as is, <c>{KC_A}</c> for a tap, <c>{+KC_LSFT}</c> and <c>{-KC_LSFT}</c> for holding
/// and letting go, <c>{KC_LCTL,KC_C}</c> for a chord and <c>{250}</c> for a wait in milliseconds. A brace in typed text is written <c>\{</c>.
/// </summary>
public static class ViaMacroText
{
    public static string? Expression(IEnumerable<MacroAction> actions, int protocolVersion = 12)
    {
        var sb = new StringBuilder();
        foreach (var action in actions)
        {
            switch (action.Kind)
            {
                case MacroKind.Text: sb.Append(action.Text.Replace("{", "\\{")); break;
                case MacroKind.Tap: sb.Append('{').Append(ViaKeycodeNames.Name(action.Key, protocolVersion)).Append('}'); break;
                case MacroKind.Down: sb.Append("{+").Append(ViaKeycodeNames.Name(action.Key, protocolVersion)).Append('}'); break;
                case MacroKind.Up: sb.Append("{-").Append(ViaKeycodeNames.Name(action.Key, protocolVersion)).Append('}'); break;
                case MacroKind.Delay: sb.Append('{').Append(action.Milliseconds).Append('}'); break;
                default: return null;      // bytes Perch does not understand cannot be written as text
            }
        }
        return sb.ToString();
    }

    /// <summary>The actions a macro expression stands for, or null if part of it cannot be read or stored.</summary>
    public static List<MacroAction>? Actions(string expression)
    {
        var output = new List<MacroAction>();
        var text = new StringBuilder();
        void Flush() { if (text.Length > 0) { output.Add(MacroAction.TextOf(text.ToString())); text.Clear(); } }
        var i = 0;
        while (i < expression.Length)
        {
            var c = expression[i];
            if (c == '\\' && i + 1 < expression.Length && expression[i + 1] == '{') { text.Append('{'); i += 2; continue; }
            if (c != '{')
            {
                if (!ViaMacros.IsTypable(c)) return null;
                text.Append(c); i++; continue;
            }
            var close = expression.IndexOf('}', i + 1);
            if (close < 0) return null;
            var body = expression.Substring(i + 1, close - i - 1).Trim();
            i = close + 1;
            Flush();
            if (body.Length > 0 && body.All(char.IsDigit))
            {
                if (!int.TryParse(body, out var ms)) return null;
                output.Add(MacroAction.Delay(Math.Min(ms, ViaMacros.MaxDelay)));
                continue;
            }
            var hold = body.Length > 0 ? body[0] : '\0';
            var names = (hold == '+' || hold == '-' ? body.Substring(1) : body)
                .Split(',').Select(n => n.Trim()).Where(n => n.Length > 0).ToList();
            if (names.Count == 0) continue;
            var codes = new List<ushort>();
            foreach (var name in names)
            {
                if (ViaKeycodeNames.Code(name) is not ushort code || code == 0) return null;
                codes.Add(code);
            }
            if (hold == '+') output.Add(MacroAction.Down(codes[0]));
            else if (hold == '-') output.Add(MacroAction.Up(codes[0]));
            else if (codes.Count == 1) output.Add(MacroAction.Tap(codes[0]));
            else
            {
                output.AddRange(codes.Select(MacroAction.Down));
                output.AddRange(Enumerable.Reverse(codes).Select(MacroAction.Up));
            }
        }
        Flush();
        return output;
    }
}
