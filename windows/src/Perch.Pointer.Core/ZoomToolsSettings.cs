using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// Zoom, Draw and the break timer (a presenting tool in the spirit of Sysinternals ZoomIt; behaviour only). The contract is docs/zoomit.md.
// The settings here are the Mac's global/zoomTools in the same JSON, so they sync. No system calls: all of it is tested anywhere.

/// <summary>
/// The Zoom and Draw settings (<c>global/zoomTools</c>). Everything is off and unset to begin with (no hot keys). Reading is forgiving one key at a time, as
/// the Mac's decoder is: a key of the wrong type takes its default and the rest are kept; keys this version does not know survive a save.
/// </summary>
[JsonConverter(typeof(ZoomToolsSettingsConverter))]
public sealed class ZoomToolsSettings : IEquatable<ZoomToolsSettings>
{
    public const double MinZoomLevel = 1.25, MaxZoomLevel = 8, MinPenWidth = 1, MaxPenWidth = 40, MinHighlighter = 0.1, MaxHighlighter = 0.8, MinTextSize = 12, MaxTextSize = 200;
    public const int MinBreakMinutes = 1, MaxBreakMinutes = 180;
    /// <summary>No sound chosen: each platform plays its own default (the Mac's default is empty too).</summary>
    public const string DefaultSoundName = "";

    /// <summary>A macOS virtual key code (the config is shared with the Mac); <see cref="MacKeyMap"/> turns it into a Windows key. Null means no hot key.</summary>
    public int? ZoomKeyCode { get; set; }
    public List<string> ZoomModifiers { get; set; } = new();
    public int? DrawKeyCode { get; set; }
    public List<string> DrawModifiers { get; set; } = new();
    public int? BreakKeyCode { get; set; }
    public List<string> BreakModifiers { get; set; } = new();

    /// <summary>Live draw: start or end, and switch between drawing and click-through.</summary>
    public int? LiveKeyCode { get; set; }
    public List<string> LiveModifiers { get; set; } = new();
    public int? LiveThroughKeyCode { get; set; }
    public List<string> LiveThroughModifiers { get; set; } = new();
    /// <summary>Whether live draw starts with laser ink, which fades after <see cref="LaserSeconds"/> (1.5 to 4).</summary>
    public bool LiveLaser { get; set; }
    public double LaserSeconds { get; set; } = LiveInk.DefaultLaserSeconds;

    /// <summary>Screen share covers: show or hide the boxes, and put up or take down the curtain.</summary>
    public int? CoverKeyCode { get; set; }
    public List<string> CoverModifiers { get; set; } = new();
    public int? CurtainKeyCode { get; set; }
    public List<string> CurtainModifiers { get; set; } = new();
    public const string DefaultCurtainText = "Back in a moment";
    /// <summary>What the curtain says.</summary>
    public string CurtainText { get; set; } = DefaultCurtainText;

    /// <summary>The level a zoom starts at (1.25 to 8).</summary>
    public double ZoomStartLevel { get; set; } = 2;
    /// <summary>Whether the level eases in and out.</summary>
    public bool ZoomAnimates { get; set; } = true;
    public RGBA PenColor { get; set; } = DefaultPenColor();
    /// <summary>The pen width in pixels (1 to 40).</summary>
    public double PenWidth { get; set; } = 4;
    /// <summary>How solid a highlighter stroke is (0.1 to 0.8).</summary>
    public double HighlighterOpacity { get; set; } = 0.35;
    /// <summary>The text size in pixels (12 to 200).</summary>
    public double TextSize { get; set; } = 36;
    /// <summary>The minutes a break starts with (1 to 180).</summary>
    public int BreakMinutes { get; set; } = 10;
    public RGBA BreakBackground { get; set; } = DefaultBreakBackground();
    /// <summary>After zero, count up how long the break has run over.</summary>
    public bool BreakShowElapsed { get; set; } = true;
    public bool BreakSound { get; set; } = true;
    /// <summary>A macOS system sound name or a Windows system sound alias (see <see cref="BreakSounds"/>).</summary>
    public string BreakSoundName { get; set; } = DefaultSoundName;

    /// <summary>Fields this version does not know about, kept so a save does not lose them.</summary>
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public static RGBA DefaultPenColor() => new(1, 0.12, 0.10, 1);
    public static RGBA DefaultBreakBackground() => new(0, 0, 0, 1);

    public ZoomToolsSettings Clone()
    {
        var c = (ZoomToolsSettings)MemberwiseClone();
        c.ZoomModifiers = new List<string>(ZoomModifiers);
        c.DrawModifiers = new List<string>(DrawModifiers);
        c.BreakModifiers = new List<string>(BreakModifiers);
        c.LiveModifiers = new List<string>(LiveModifiers);
        c.LiveThroughModifiers = new List<string>(LiveThroughModifiers);
        c.CoverModifiers = new List<string>(CoverModifiers);
        c.CurtainModifiers = new List<string>(CurtainModifiers);
        c.PenColor = PenColor.Clone();
        c.BreakBackground = BreakBackground.Clone();
        c.Extra = TolerantJson.CloneExtra(Extra);
        return c;
    }

    /// <summary>The same settings held to their limits (colours are opaque, as on the Mac).</summary>
    public ZoomToolsSettings Clamped()
    {
        var s = Clone();
        s.ZoomStartLevel = Math.Clamp(ZoomStartLevel, MinZoomLevel, MaxZoomLevel);
        s.PenWidth = Math.Clamp(PenWidth, MinPenWidth, MaxPenWidth);
        s.HighlighterOpacity = Math.Clamp(HighlighterOpacity, MinHighlighter, MaxHighlighter);
        s.TextSize = Math.Clamp(TextSize, MinTextSize, MaxTextSize);
        s.LaserSeconds = Math.Clamp(LaserSeconds, LiveInk.MinLaserSeconds, LiveInk.MaxLaserSeconds);
        s.BreakMinutes = Math.Clamp(BreakMinutes, MinBreakMinutes, MaxBreakMinutes);
        var curtain = (CurtainText ?? "").Trim();
        s.CurtainText = curtain.Length > 200 ? curtain[..200] : curtain;
        var soundName = (BreakSoundName ?? "").Trim();
        s.BreakSoundName = soundName.Length > 64 ? soundName[..64] : soundName;
        s.PenColor.R = Math.Clamp(PenColor.R, 0, 1); s.PenColor.G = Math.Clamp(PenColor.G, 0, 1); s.PenColor.B = Math.Clamp(PenColor.B, 0, 1); s.PenColor.A = 1;
        s.BreakBackground.R = Math.Clamp(BreakBackground.R, 0, 1); s.BreakBackground.G = Math.Clamp(BreakBackground.G, 0, 1); s.BreakBackground.B = Math.Clamp(BreakBackground.B, 0, 1); s.BreakBackground.A = 1;
        return s;
    }

    public HotKeySpec? ZoomHotKey => HotKeySpec.From(ZoomKeyCode, ZoomModifiers);
    public HotKeySpec? DrawHotKey => HotKeySpec.From(DrawKeyCode, DrawModifiers);
    public HotKeySpec? BreakHotKey => HotKeySpec.From(BreakKeyCode, BreakModifiers);

    public HotKeySpec? LiveHotKey => HotKeySpec.From(LiveKeyCode, LiveModifiers);
    public HotKeySpec? LiveThroughHotKey => HotKeySpec.From(LiveThroughKeyCode, LiveThroughModifiers);

    public HotKeySpec? CoverHotKey => HotKeySpec.From(CoverKeyCode, CoverModifiers);
    public HotKeySpec? CurtainHotKey => HotKeySpec.From(CurtainKeyCode, CurtainModifiers);

    /// <summary>The Windows system sound aliases Perch offers for the end of a break, with what each is called.</summary>
    public static readonly IReadOnlyList<(string Alias, string Title)> BreakSounds = new[]
    {
        ("SystemAsterisk", "Asterisk"), ("SystemExclamation", "Exclamation"), ("SystemNotification", "Notification"), ("SystemHand", "Critical stop"),
        ("SystemQuestion", "Question"), ("SystemDefault", "Default beep"), ("Notification.Reminder", "Reminder"), ("Notification.Looping.Alarm", "Alarm"),
    };

    private static readonly Dictionary<string, string> MacSoundAliases = new(StringComparer.OrdinalIgnoreCase)
    {
        ["Glass"] = "SystemAsterisk", ["Ping"] = "SystemAsterisk", ["Pop"] = "SystemAsterisk", ["Tink"] = "SystemAsterisk", ["Hero"] = "SystemAsterisk",
        ["Submarine"] = "SystemNotification", ["Sosumi"] = "SystemNotification", ["Blow"] = "SystemExclamation", ["Funk"] = "SystemExclamation",
        ["Basso"] = "SystemHand", ["Bottle"] = "SystemDefault", ["Frog"] = "SystemDefault", ["Morse"] = "SystemQuestion",
        ["Purr"] = "Notification.Reminder",
    };

    /// <summary>The Windows system sound alias to play for a stored sound name: the name itself when it is one of ours, a close match for a Mac sound name, else a plain notice sound.</summary>
    public static string WindowsSoundAlias(string? name)
    {
        var n = (name ?? "").Trim();
        foreach (var (alias, _) in BreakSounds) if (alias.Equals(n, StringComparison.OrdinalIgnoreCase)) return alias;
        return MacSoundAliases.TryGetValue(n, out var mapped) ? mapped : "SystemAsterisk";
    }

    public bool Equals(ZoomToolsSettings? o) =>
        o != null && ZoomKeyCode == o.ZoomKeyCode && ZoomModifiers.SequenceEqual(o.ZoomModifiers) && DrawKeyCode == o.DrawKeyCode && DrawModifiers.SequenceEqual(o.DrawModifiers)
        && BreakKeyCode == o.BreakKeyCode && BreakModifiers.SequenceEqual(o.BreakModifiers)
        && LiveKeyCode == o.LiveKeyCode && LiveModifiers.SequenceEqual(o.LiveModifiers) && LiveThroughKeyCode == o.LiveThroughKeyCode && LiveThroughModifiers.SequenceEqual(o.LiveThroughModifiers)
        && CoverKeyCode == o.CoverKeyCode && CoverModifiers.SequenceEqual(o.CoverModifiers) && CurtainKeyCode == o.CurtainKeyCode && CurtainModifiers.SequenceEqual(o.CurtainModifiers)
        && CurtainText == o.CurtainText
        && LiveLaser == o.LiveLaser && LaserSeconds == o.LaserSeconds && ZoomStartLevel == o.ZoomStartLevel && ZoomAnimates == o.ZoomAnimates
        && SameColour(PenColor, o.PenColor) && PenWidth == o.PenWidth && HighlighterOpacity == o.HighlighterOpacity && TextSize == o.TextSize
        && BreakMinutes == o.BreakMinutes && SameColour(BreakBackground, o.BreakBackground) && BreakShowElapsed == o.BreakShowElapsed
        && BreakSound == o.BreakSound && BreakSoundName == o.BreakSoundName && TolerantJson.SameExtra(Extra, o.Extra);

    private static bool SameColour(RGBA a, RGBA b) => a.R == b.R && a.G == b.G && a.B == b.B && a.A == b.A;
    public override bool Equals(object? obj) => Equals(obj as ZoomToolsSettings);
    public override int GetHashCode() => HashCode.Combine(ZoomKeyCode, DrawKeyCode, BreakKeyCode, ZoomStartLevel, PenWidth, BreakMinutes);
}

internal sealed class ZoomToolsSettingsConverter : JsonConverter<ZoomToolsSettings>
{
    private static RGBA? Colour(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object) return null;
        var c = new RGBA(0, 0, 0, 1);
        foreach (var p in e.EnumerateObject())
        {
            switch (p.Name)
            {
                case "r": c.R = TolerantJson.Number(p.Value, c.R); break;
                case "g": c.G = TolerantJson.Number(p.Value, c.G); break;
                case "b": c.B = TolerantJson.Number(p.Value, c.B); break;
                case "a": c.A = TolerantJson.Number(p.Value, c.A); break;
                default: (c.Extra ??= new Dictionary<string, JsonElement>())[p.Name] = p.Value.Clone(); break;
            }
        }
        return c;
    }

    private static int Minutes(JsonElement e, int fallback)
    {
        var n = TolerantJson.Number(e, double.NaN);
        return double.IsNaN(n) || Math.Abs(n) > 1e6 ? fallback : (int)Math.Round(n, MidpointRounding.AwayFromZero);
    }

    public override ZoomToolsSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var s = new ZoomToolsSettings();
        if (doc.RootElement.ValueKind != JsonValueKind.Object) return s;
        var d = new ZoomToolsSettings();
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "zoomKeyCode": s.ZoomKeyCode = TolerantJson.WholeNumber(v); break;
                case "zoomModifiers": s.ZoomModifiers = TolerantJson.Strings(v, d.ZoomModifiers); break;
                case "drawKeyCode": s.DrawKeyCode = TolerantJson.WholeNumber(v); break;
                case "drawModifiers": s.DrawModifiers = TolerantJson.Strings(v, d.DrawModifiers); break;
                case "breakKeyCode": s.BreakKeyCode = TolerantJson.WholeNumber(v); break;
                case "breakModifiers": s.BreakModifiers = TolerantJson.Strings(v, d.BreakModifiers); break;
                case "liveKeyCode": s.LiveKeyCode = TolerantJson.WholeNumber(v); break;
                case "liveModifiers": s.LiveModifiers = TolerantJson.Strings(v, d.LiveModifiers); break;
                case "liveThroughKeyCode": s.LiveThroughKeyCode = TolerantJson.WholeNumber(v); break;
                case "liveThroughModifiers": s.LiveThroughModifiers = TolerantJson.Strings(v, d.LiveThroughModifiers); break;
                case "coverKeyCode": s.CoverKeyCode = TolerantJson.WholeNumber(v); break;
                case "coverModifiers": s.CoverModifiers = TolerantJson.Strings(v, d.CoverModifiers); break;
                case "curtainKeyCode": s.CurtainKeyCode = TolerantJson.WholeNumber(v); break;
                case "curtainModifiers": s.CurtainModifiers = TolerantJson.Strings(v, d.CurtainModifiers); break;
                case "curtainText": s.CurtainText = TolerantJson.Text(v) ?? d.CurtainText; break;
                case "liveLaser": s.LiveLaser = TolerantJson.Bool(v, d.LiveLaser); break;
                case "laserSeconds": s.LaserSeconds = TolerantJson.Number(v, d.LaserSeconds); break;
                case "zoomStartLevel": s.ZoomStartLevel = TolerantJson.Number(v, d.ZoomStartLevel); break;
                case "zoomAnimates": s.ZoomAnimates = TolerantJson.Bool(v, d.ZoomAnimates); break;
                case "penColor": s.PenColor = Colour(v) ?? ZoomToolsSettings.DefaultPenColor(); break;
                case "penWidth": s.PenWidth = TolerantJson.Number(v, d.PenWidth); break;
                case "highlighterOpacity": s.HighlighterOpacity = TolerantJson.Number(v, d.HighlighterOpacity); break;
                case "textSize": s.TextSize = TolerantJson.Number(v, d.TextSize); break;
                case "breakMinutes": s.BreakMinutes = Minutes(v, d.BreakMinutes); break;
                case "breakBackground": s.BreakBackground = Colour(v) ?? ZoomToolsSettings.DefaultBreakBackground(); break;
                case "breakShowElapsed": s.BreakShowElapsed = TolerantJson.Bool(v, d.BreakShowElapsed); break;
                case "breakSound": s.BreakSound = TolerantJson.Bool(v, d.BreakSound); break;
                case "breakSoundName": s.BreakSoundName = TolerantJson.Text(v) ?? d.BreakSoundName; break;
                default: (s.Extra ??= new Dictionary<string, JsonElement>())[p.Name] = v.Clone(); break;
            }
        }
        return s;
    }

    private static void WriteColour(Utf8JsonWriter w, string name, RGBA c)
    {
        w.WriteStartObject(name);
        w.WriteNumber("r", c.R); w.WriteNumber("g", c.G); w.WriteNumber("b", c.B); w.WriteNumber("a", c.A);
        TolerantJson.WriteExtra(w, c.Extra);
        w.WriteEndObject();
    }

    private static void WriteModifiers(Utf8JsonWriter w, string name, IEnumerable<string> mods)
    {
        w.WriteStartArray(name);
        foreach (var m in mods) w.WriteStringValue(m);
        w.WriteEndArray();
    }

    public override void Write(Utf8JsonWriter w, ZoomToolsSettings s, JsonSerializerOptions options)
    {
        w.WriteStartObject();
        if (s.ZoomKeyCode is { } z) w.WriteNumber("zoomKeyCode", z);        // absent when there is none, as the Mac writes it
        WriteModifiers(w, "zoomModifiers", s.ZoomModifiers);
        if (s.DrawKeyCode is { } dr) w.WriteNumber("drawKeyCode", dr);
        WriteModifiers(w, "drawModifiers", s.DrawModifiers);
        if (s.BreakKeyCode is { } br) w.WriteNumber("breakKeyCode", br);
        WriteModifiers(w, "breakModifiers", s.BreakModifiers);
        if (s.LiveKeyCode is { } lk) w.WriteNumber("liveKeyCode", lk);
        WriteModifiers(w, "liveModifiers", s.LiveModifiers);
        if (s.LiveThroughKeyCode is { } lt) w.WriteNumber("liveThroughKeyCode", lt);
        WriteModifiers(w, "liveThroughModifiers", s.LiveThroughModifiers);
        if (s.CoverKeyCode is { } ck) w.WriteNumber("coverKeyCode", ck);
        WriteModifiers(w, "coverModifiers", s.CoverModifiers);
        if (s.CurtainKeyCode is { } uk) w.WriteNumber("curtainKeyCode", uk);
        WriteModifiers(w, "curtainModifiers", s.CurtainModifiers);
        w.WriteString("curtainText", s.CurtainText);
        w.WriteBoolean("liveLaser", s.LiveLaser);
        w.WriteNumber("laserSeconds", s.LaserSeconds);
        w.WriteNumber("zoomStartLevel", s.ZoomStartLevel);
        w.WriteBoolean("zoomAnimates", s.ZoomAnimates);
        WriteColour(w, "penColor", s.PenColor);
        w.WriteNumber("penWidth", s.PenWidth);
        w.WriteNumber("highlighterOpacity", s.HighlighterOpacity);
        w.WriteNumber("textSize", s.TextSize);
        w.WriteNumber("breakMinutes", s.BreakMinutes);
        WriteColour(w, "breakBackground", s.BreakBackground);
        w.WriteBoolean("breakShowElapsed", s.BreakShowElapsed);
        w.WriteBoolean("breakSound", s.BreakSound);
        w.WriteString("breakSoundName", s.BreakSoundName);
        TolerantJson.WriteExtra(w, s.Extra);
        w.WriteEndObject();
    }
}
