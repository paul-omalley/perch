using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// The pointer tools: Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump. A port of Sources/RemapperCore/PointerTools.swift:
// the settings and the pure logic live here (no system calls), so they are tested anywhere; the Windows app does the drawing and the moving.
//
// Positions are in virtual desktop pixels with y pointing down, which is how Windows reports them. They are physical pixels throughout (Perch
// is per-monitor DPI aware), so nothing in here knows about scaling except Mouse Jump's map, which is laid out in device independent units.

/// <summary>Which modifier key, tapped twice, shines the spotlight on the pointer. On Windows option is Alt and command is the Windows key.</summary>
[JsonConverter(typeof(CamelEnum<SpotlightKey>))]
public enum SpotlightKey { Control, Option, Shift, Command }

public static class SpotlightKeys
{
    /// <summary>The Mac's name for it.</summary>
    public static string Title(this SpotlightKey k) => k.ToString();

    /// <summary>What the key is called on a Windows keyboard.</summary>
    public static string WindowsTitle(this SpotlightKey k) => k switch
    {
        SpotlightKey.Control => "Ctrl", SpotlightKey.Option => "Alt", SpotlightKey.Shift => "Shift", _ => "Windows key",
    };

    public static PointerModifiers Modifier(this SpotlightKey k) => k switch
    {
        SpotlightKey.Control => PointerModifiers.Control, SpotlightKey.Option => PointerModifiers.Option,
        SpotlightKey.Shift => PointerModifiers.Shift, _ => PointerModifiers.Command,
    };
}

/// <summary>The four modifier keys, by their Mac names (option is Alt, command is the Windows key).</summary>
[Flags]
public enum PointerModifiers { None = 0, Control = 1, Option = 2, Shift = 4, Command = 8 }

[JsonConverter(typeof(PointerToolsSettingsConverter))]
public sealed class PointerToolsSettings : IEquatable<PointerToolsSettings>
{
    // Cursor Wrap
    public bool WrapEnabled { get; set; }
    public bool WrapHorizontal { get; set; } = true;
    public bool WrapVertical { get; set; } = true;
    /// <summary>With one display there is nothing to wrap between, so by default it stays out of the way.</summary>
    public bool WrapOnSingleDisplay { get; set; }
    /// <summary>A button held down (dragging a window or a selection) never wraps unless this is on.</summary>
    public bool WrapWhileDragging { get; set; }

    // Auto Hide Cursor
    public bool HideEnabled { get; set; }
    /// <summary>Seconds without moving before the pointer hides.</summary>
    public double HideAfterSeconds { get; set; } = 3;
    public bool HideWhileTyping { get; set; } = true;

    // Spotlight (tap a modifier twice)
    public bool SpotlightEnabled { get; set; }
    public SpotlightKey SpotlightKey { get; set; } = SpotlightKey.Control;
    public double SpotlightRadius { get; set; } = 140;
    public double SpotlightDim { get; set; } = 0.6;
    /// <summary>0 keeps it until a click, Esc or another double tap; above 0 it fades away after that many seconds.</summary>
    public double SpotlightFadeSeconds { get; set; }

    // Mouse Jump
    public bool JumpEnabled { get; set; }
    /// <summary>A macOS virtual key code (the config is shared with the Mac); <see cref="MacKeyMap"/> turns it into a Windows key.</summary>
    public int? JumpKeyCode { get; set; }
    /// <summary>Any of control, option, command and shift (option is Alt, command is the Windows key).</summary>
    public List<string> JumpModifiers { get; set; } = new();
    /// <summary>How wide the map is, as a fraction of the display it opens on.</summary>
    public double JumpMapWidth { get; set; } = 0.6;
    /// <summary>Show a picture of each display on the map; without it the map shows names.</summary>
    public bool JumpPreviews { get; set; } = true;

    /// <summary>Fields this version does not know about, kept so a save does not lose them.</summary>
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public PointerToolsSettings Clone()
    {
        var c = (PointerToolsSettings)MemberwiseClone();
        c.JumpModifiers = new List<string>(JumpModifiers);
        c.Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra);
        return c;
    }

    /// <summary>The same settings held to their limits.</summary>
    public PointerToolsSettings Clamped()
    {
        var s = Clone();
        s.HideAfterSeconds = Math.Min(Math.Max(HideAfterSeconds, 0.5), 60);
        s.SpotlightRadius = Math.Min(Math.Max(SpotlightRadius, 60), 400);
        s.SpotlightDim = Math.Min(Math.Max(SpotlightDim, 0.1), 0.95);
        s.SpotlightFadeSeconds = Math.Min(Math.Max(SpotlightFadeSeconds, 0), 30);
        s.JumpMapWidth = Math.Min(Math.Max(JumpMapWidth, 0.3), 0.9);
        return s;
    }

    public bool Equals(PointerToolsSettings? o) =>
        o != null && WrapEnabled == o.WrapEnabled && WrapHorizontal == o.WrapHorizontal && WrapVertical == o.WrapVertical
        && WrapOnSingleDisplay == o.WrapOnSingleDisplay && WrapWhileDragging == o.WrapWhileDragging
        && HideEnabled == o.HideEnabled && HideAfterSeconds == o.HideAfterSeconds && HideWhileTyping == o.HideWhileTyping
        && SpotlightEnabled == o.SpotlightEnabled && SpotlightKey == o.SpotlightKey && SpotlightRadius == o.SpotlightRadius
        && SpotlightDim == o.SpotlightDim && SpotlightFadeSeconds == o.SpotlightFadeSeconds
        && JumpEnabled == o.JumpEnabled && JumpKeyCode == o.JumpKeyCode && JumpModifiers.SequenceEqual(o.JumpModifiers)
        && JumpMapWidth == o.JumpMapWidth && JumpPreviews == o.JumpPreviews;

    public override bool Equals(object? obj) => Equals(obj as PointerToolsSettings);
    public override int GetHashCode() => HashCode.Combine(WrapEnabled, HideEnabled, SpotlightEnabled, JumpEnabled, SpotlightKey, JumpKeyCode);
}

/// <summary>
/// Reads and writes the settings in the Mac's shape (camelCase keys, the same defaults). Reading is forgiving, one key at a time, as the Mac's
/// decoder is: a missing key, or one of the wrong type or an unknown word, takes its default and the rest are kept. Keys it does not know
/// are kept and written back.
/// </summary>
internal sealed class PointerToolsSettingsConverter : JsonConverter<PointerToolsSettings>
{
    private static bool Bool(JsonElement e, bool fallback) => e.ValueKind switch { JsonValueKind.True => true, JsonValueKind.False => false, _ => fallback };
    private static double Number(JsonElement e, double fallback) => e.ValueKind == JsonValueKind.Number && e.TryGetDouble(out var d) && !double.IsNaN(d) && !double.IsInfinity(d) ? d : fallback;

    private static int? WholeNumber(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Number || !e.TryGetDouble(out var d) || d != Math.Round(d) || Math.Abs(d) > int.MaxValue) return null;
        return (int)d;
    }

    private static List<string> Strings(JsonElement e, List<string> fallback)
    {
        if (e.ValueKind != JsonValueKind.Array) return fallback;
        var list = new List<string>();
        foreach (var item in e.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String) return fallback;
            list.Add(item.GetString() ?? "");
        }
        return list;
    }

    private static SpotlightKey Key(JsonElement e, SpotlightKey fallback)
    {
        if (e.ValueKind != JsonValueKind.String) return fallback;
        var text = e.GetString();
        foreach (var k in Enum.GetValues<SpotlightKey>())
            if (string.Equals(k.ToString(), text, StringComparison.OrdinalIgnoreCase)) return k;
        return fallback;
    }

    public override PointerToolsSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var s = new PointerToolsSettings();
        if (doc.RootElement.ValueKind != JsonValueKind.Object) return s;
        var d = new PointerToolsSettings();
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "wrapEnabled": s.WrapEnabled = Bool(v, d.WrapEnabled); break;
                case "wrapHorizontal": s.WrapHorizontal = Bool(v, d.WrapHorizontal); break;
                case "wrapVertical": s.WrapVertical = Bool(v, d.WrapVertical); break;
                case "wrapOnSingleDisplay": s.WrapOnSingleDisplay = Bool(v, d.WrapOnSingleDisplay); break;
                case "wrapWhileDragging": s.WrapWhileDragging = Bool(v, d.WrapWhileDragging); break;
                case "hideEnabled": s.HideEnabled = Bool(v, d.HideEnabled); break;
                case "hideAfterSeconds": s.HideAfterSeconds = Number(v, d.HideAfterSeconds); break;
                case "hideWhileTyping": s.HideWhileTyping = Bool(v, d.HideWhileTyping); break;
                case "spotlightEnabled": s.SpotlightEnabled = Bool(v, d.SpotlightEnabled); break;
                case "spotlightKey": s.SpotlightKey = Key(v, d.SpotlightKey); break;
                case "spotlightRadius": s.SpotlightRadius = Number(v, d.SpotlightRadius); break;
                case "spotlightDim": s.SpotlightDim = Number(v, d.SpotlightDim); break;
                case "spotlightFadeSeconds": s.SpotlightFadeSeconds = Number(v, d.SpotlightFadeSeconds); break;
                case "jumpEnabled": s.JumpEnabled = Bool(v, d.JumpEnabled); break;
                case "jumpKeyCode": s.JumpKeyCode = WholeNumber(v); break;
                case "jumpModifiers": s.JumpModifiers = Strings(v, d.JumpModifiers); break;
                case "jumpMapWidth": s.JumpMapWidth = Number(v, d.JumpMapWidth); break;
                case "jumpPreviews": s.JumpPreviews = Bool(v, d.JumpPreviews); break;
                default: (s.Extra ??= new Dictionary<string, JsonElement>())[p.Name] = v.Clone(); break;
            }
        }
        return s;
    }

    public override void Write(Utf8JsonWriter w, PointerToolsSettings s, JsonSerializerOptions options)
    {
        w.WriteStartObject();
        w.WriteBoolean("wrapEnabled", s.WrapEnabled);
        w.WriteBoolean("wrapHorizontal", s.WrapHorizontal);
        w.WriteBoolean("wrapVertical", s.WrapVertical);
        w.WriteBoolean("wrapOnSingleDisplay", s.WrapOnSingleDisplay);
        w.WriteBoolean("wrapWhileDragging", s.WrapWhileDragging);
        w.WriteBoolean("hideEnabled", s.HideEnabled);
        w.WriteNumber("hideAfterSeconds", s.HideAfterSeconds);
        w.WriteBoolean("hideWhileTyping", s.HideWhileTyping);
        w.WriteBoolean("spotlightEnabled", s.SpotlightEnabled);
        w.WriteString("spotlightKey", s.SpotlightKey.ToString().ToLowerInvariant());
        w.WriteNumber("spotlightRadius", s.SpotlightRadius);
        w.WriteNumber("spotlightDim", s.SpotlightDim);
        w.WriteNumber("spotlightFadeSeconds", s.SpotlightFadeSeconds);
        w.WriteBoolean("jumpEnabled", s.JumpEnabled);
        if (s.JumpKeyCode is { } code) w.WriteNumber("jumpKeyCode", code);      // absent when there is none, as the Mac writes it
        w.WriteStartArray("jumpModifiers");
        foreach (var m in s.JumpModifiers) w.WriteStringValue(m);
        w.WriteEndArray();
        w.WriteNumber("jumpMapWidth", s.JumpMapWidth);
        w.WriteBoolean("jumpPreviews", s.JumpPreviews);
        if (s.Extra != null)
            foreach (var (name, value) in s.Extra) { w.WritePropertyName(name); value.WriteTo(w); }
        w.WriteEndObject();
    }
}

// ---- Cursor Wrap

public static class CursorWrap
{
    private static bool Contains(RectD r, PointD p) => p.X >= r.MinX && p.X < r.MaxX && p.Y >= r.MinY && p.Y < r.MaxY;
    private static RectD Inset(RectD r, double d) => new(r.X + d, r.Y + d, r.Width - 2 * d, r.Height - 2 * d);

    /// <summary>
    /// Where the pointer should go when it is pushed against the outer edge of the display layout, or null when it is not (or the layout does
    /// not allow wrapping). <paramref name="position"/> is in virtual desktop pixels (origin top left, y down) and <paramref name="delta"/> is
    /// the push of that move. The new point is a couple of pixels inside the far side, at the same height (or width), on the display that is there.
    /// </summary>
    public static PointD? Target(PointD position, PointD delta, IReadOnlyList<RectD> displays, bool horizontal, bool vertical, bool singleDisplayOk = false)
    {
        if (displays.Count == 0 || !(singleDisplayOk || displays.Count > 1)) return null;
        const double edge = 1.5, inset = 2;
        var p = position;
        var cur = Current(p, displays);
        if (cur == null) return null;
        var c = cur.Value;
        bool HasDisplay(PointD at) { for (var i = 0; i < displays.Count; i++) if (Contains(displays[i], at)) return true; return false; }

        if (horizontal)
        {
            if (delta.X < 0 && p.X <= c.MinX + edge && !HasDisplay(new PointD(c.MinX - 1, p.Y)))
            {
                var far = displays.Max(d => d.MaxX);
                if (FarDisplayAcross(displays, p.Y, d => d.MaxX == far) is { } t)
                    return new PointD(t.MaxX - inset, Math.Min(Math.Max(p.Y, t.MinY + 1), t.MaxY - inset));
            }
            if (delta.X > 0 && p.X >= c.MaxX - edge && !HasDisplay(new PointD(c.MaxX + 1, p.Y)))
            {
                var far = displays.Min(d => d.MinX);
                if (FarDisplayAcross(displays, p.Y, d => d.MinX == far) is { } t)
                    return new PointD(t.MinX + inset, Math.Min(Math.Max(p.Y, t.MinY + 1), t.MaxY - inset));
            }
        }
        if (vertical)
        {
            if (delta.Y < 0 && p.Y <= c.MinY + edge && !HasDisplay(new PointD(p.X, c.MinY - 1)))
            {
                var far = displays.Max(d => d.MaxY);
                if (FarDisplayDown(displays, p.X, d => d.MaxY == far) is { } t)
                    return new PointD(Math.Min(Math.Max(p.X, t.MinX + 1), t.MaxX - inset), t.MaxY - inset);
            }
            if (delta.Y > 0 && p.Y >= c.MaxY - edge && !HasDisplay(new PointD(p.X, c.MaxY + 1)))
            {
                var far = displays.Min(d => d.MinY);
                if (FarDisplayDown(displays, p.X, d => d.MinY == far) is { } t)
                    return new PointD(Math.Min(Math.Max(p.X, t.MinX + 1), t.MaxX - inset), t.MinY + inset);
            }
        }
        return null;
    }

    /// <summary>The display the pointer is on (with half a pixel to spare), else the nearest one.</summary>
    private static RectD? Current(PointD p, IReadOnlyList<RectD> displays)
    {
        for (var i = 0; i < displays.Count; i++) if (Contains(Inset(displays[i], -0.5), p)) return displays[i];
        RectD? best = null;
        var bestDistance = double.MaxValue;
        for (var i = 0; i < displays.Count; i++)
        {
            var d = Distance(p, displays[i]);
            if (d < bestDistance) { bestDistance = d; best = displays[i]; }
        }
        return best;
    }

    private static double Distance(PointD p, RectD r) =>
        Math.Sqrt(Math.Pow(Math.Max(Math.Max(r.MinX - p.X, 0), p.X - r.MaxX), 2) + Math.Pow(Math.Max(Math.Max(r.MinY - p.Y, 0), p.Y - r.MaxY), 2));

    /// <summary>The display on the far side that is level with the pointer; when none is, the one on that side nearest to it.</summary>
    private static RectD? FarDisplayAcross(IReadOnlyList<RectD> displays, double y, Func<RectD, bool> matching)
    {
        var side = displays.Where(matching).ToList();
        foreach (var d in side) if (d.MinY <= y && y < d.MaxY) return d;
        RectD? best = null;
        foreach (var d in side) if (best == null || Math.Abs(d.Centre.Y - y) < Math.Abs(best.Value.Centre.Y - y)) best = d;
        return best;
    }

    private static RectD? FarDisplayDown(IReadOnlyList<RectD> displays, double x, Func<RectD, bool> matching)
    {
        var side = displays.Where(matching).ToList();
        foreach (var d in side) if (d.MinX <= x && x < d.MaxX) return d;
        RectD? best = null;
        foreach (var d in side) if (best == null || Math.Abs(d.Centre.X - x) < Math.Abs(best.Value.Centre.X - x)) best = d;
        return best;
    }
}

// ---- Auto Hide Cursor

public enum CursorChange { None, Hide, Show }

/// <summary>When the pointer should be hidden: after it has been still for a while, or while typing, and shown again by the next movement. Times are seconds on any steady clock.</summary>
public sealed class AutoHideCursor
{
    public double After { get; set; }
    public bool WhileTyping { get; set; }
    public bool Hidden { get; private set; }
    private double lastMove;

    public AutoHideCursor(double after, bool whileTyping, double now) { After = after; WhileTyping = whileTyping; lastMove = now; }

    public CursorChange Moved(double t)
    {
        lastMove = t;
        if (!Hidden) return CursorChange.None;
        Hidden = false;
        return CursorChange.Show;
    }

    public CursorChange KeyPressed(double t)
    {
        if (!WhileTyping) return CursorChange.None;
        if (Hidden) return CursorChange.None;
        Hidden = true;
        return CursorChange.Hide;
    }

    /// <summary>Call about ten times a second.</summary>
    public CursorChange Tick(double t)
    {
        if (Hidden || t - lastMove < After) return CursorChange.None;
        Hidden = true;
        return CursorChange.Hide;
    }

    /// <summary>The feature was switched off or Perch is quitting: the pointer must come back.</summary>
    public CursorChange Reset(double t)
    {
        lastMove = t;
        if (!Hidden) return CursorChange.None;
        Hidden = false;
        return CursorChange.Show;
    }
}

// ---- Spotlight: tap a modifier twice

public sealed class DoubleTapDetector
{
    public double Interval { get; set; }
    /// <summary>A press held longer than this is not a tap.</summary>
    public double LongestTap { get; set; }
    private double? pressedAt, lastTap;

    public DoubleTapDetector(double interval = 0.4, double longestTap = 0.3) { Interval = interval; LongestTap = longestTap; }

    /// <summary>The watched modifier went down. True when this is the second tap.</summary>
    public bool Pressed(double t)
    {
        pressedAt = t;
        if (lastTap is { } last && t - last <= Interval) { lastTap = null; pressedAt = null; return true; }
        return false;
    }

    public void Released(double t)
    {
        var p = pressedAt;
        pressedAt = null;
        if (p is { } pressed && t - pressed <= LongestTap) lastTap = pressed;
        else lastTap = null;
    }

    /// <summary>Any other key or modifier was used (as in Ctrl+C): that was not a tap.</summary>
    public void Interrupted() { pressedAt = null; lastTap = null; }
}

/// <summary>
/// Watches the modifier keys for the double tap (the Mac's modifiersChanged): tell it which of the four are down after every change, and what else
/// was pressed. It only ever sees which modifiers are held, never what is typed.
/// </summary>
public sealed class SpotlightKeyWatcher
{
    private readonly DoubleTapDetector detector = new();
    private bool watchedDown;
    private SpotlightKey key = SpotlightKey.Control;

    public SpotlightKey Key
    {
        get => key;
        set { if (value == key) return; key = value; Reset(); }
    }

    public void Reset() { detector.Interrupted(); watchedDown = false; }

    /// <summary>A normal key (not a modifier) was pressed: a tap in between does not count.</summary>
    public void OtherKey() => detector.Interrupted();

    /// <summary>The set of modifiers held changed. True when the watched one was just tapped for the second time.</summary>
    public bool ModifiersChanged(PointerModifiers held, double t)
    {
        var mine = key.Modifier();
        if ((held & ~mine) != PointerModifiers.None)
        {
            detector.Interrupted();
            watchedDown = (held & mine) != PointerModifiers.None;
            return false;
        }
        var down = (held & mine) != PointerModifiers.None;
        var fired = false;
        if (down && !watchedDown) fired = detector.Pressed(t);
        else if (!down && watchedDown) detector.Released(t);
        watchedDown = down;
        return fired;
    }
}

// ---- Mouse Jump

public readonly record struct SizeD(double Width, double Height);

/// <summary>A small map of the displays: where each one is drawn, and which real point a click on the map means.</summary>
public sealed class JumpMap
{
    public sealed record Entry(int Index, RectD Real, RectD Drawn);

    public SizeD Size { get; }
    public double Scale { get; }
    public IReadOnlyList<Entry> Entries { get; }

    public JumpMap(SizeD size, double scale, IReadOnlyList<Entry> entries) { Size = size; Scale = scale; Entries = entries; }

    private static bool Contains(RectD r, PointD p) => p.X >= r.MinX && p.X < r.MaxX && p.Y >= r.MinY && p.Y < r.MaxY;

    /// <summary>Fit all the displays (virtual desktop pixels) into <paramref name="width"/> units across, with <paramref name="padding"/> around the edge.</summary>
    public static JumpMap Layout(IReadOnlyList<RectD> displays, double width, double padding = 16, double gap = 6)
    {
        if (displays.Count == 0) return new JumpMap(new SizeD(0, 0), 1, Array.Empty<Entry>());
        var minX = displays.Min(d => d.MinX); var minY = displays.Min(d => d.MinY);
        var maxX = displays.Max(d => d.MaxX); var maxY = displays.Max(d => d.MaxY);
        var unionWidth = maxX - minX; var unionHeight = maxY - minY;
        var scale = (width - padding * 2) / Math.Max(unionWidth, 1);
        var entries = new List<Entry>();
        for (var i = 0; i < displays.Count; i++)
        {
            var r = displays[i];
            var drawn = new RectD(padding + (r.MinX - minX) * scale, padding + (r.MinY - minY) * scale, r.Width * scale, r.Height * scale);
            if (displays.Count > 1) drawn = new RectD(drawn.X + gap / 2, drawn.Y + gap / 2, drawn.Width - gap, drawn.Height - gap);
            entries.Add(new Entry(i, r, drawn));
        }
        return new JumpMap(new SizeD(width, unionHeight * scale + padding * 2), scale, entries);
    }

    /// <summary>The real point for a click on the map, or null when the click is between displays.</summary>
    public PointD? RealPoint(PointD m)
    {
        var e = Entries.FirstOrDefault(x => Contains(x.Drawn, m));
        if (e == null) return null;
        var fx = (m.X - e.Drawn.MinX) / Math.Max(e.Drawn.Width, 1);
        var fy = (m.Y - e.Drawn.MinY) / Math.Max(e.Drawn.Height, 1);
        return new PointD(e.Real.MinX + fx * e.Real.Width, e.Real.MinY + fy * e.Real.Height);
    }

    /// <summary>Where a real point sits on the map (for the marker showing where the pointer is now).</summary>
    public PointD? MapPoint(PointD real)
    {
        var e = Entries.FirstOrDefault(x => Contains(x.Real, real));
        if (e == null) return null;
        var fx = (real.X - e.Real.MinX) / Math.Max(e.Real.Width, 1);
        var fy = (real.Y - e.Real.MinY) / Math.Max(e.Real.Height, 1);
        return new PointD(e.Drawn.MinX + fx * e.Drawn.Width, e.Drawn.MinY + fy * e.Drawn.Height);
    }

    /// <summary>The entry a map point is over, or null between displays (for the hover highlight).</summary>
    public int? IndexAt(PointD m) => Entries.FirstOrDefault(x => Contains(x.Drawn, m))?.Index;
}
