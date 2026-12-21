using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core.Teleprompter;

// Teleprompter: a floating script reader for presenting. The settings are the Mac's global/teleprompter in the same JSON (TeleprompterSettings.swift),
// so they sync. Same shape as ZoomToolsSettings: off by default, no hot keys, forgiving reading one key at a time, unknown keys kept, a Clamped view.

/// <summary>One hot key (a macOS key code shared with the Mac; null for none) with its modifier names.</summary>
public sealed record TeleprompterKey(int? KeyCode, IReadOnlyList<string> Modifiers)
{
    public bool Equals(TeleprompterKey? o) => o != null && KeyCode == o.KeyCode && Modifiers.SequenceEqual(o.Modifiers);
    public override int GetHashCode() => HashCode.Combine(KeyCode, Modifiers.Count);
    public HotKeySpec? HotKey => HotKeySpec.From(KeyCode, Modifiers);
}

/// <summary>How the script moves: by hand, at a steady pace, or following the voice.</summary>
[JsonConverter(typeof(CamelEnum<TeleprompterMode>))]
public enum TeleprompterMode { Manual, Pace, Voice }

/// <summary>What the cleaner strips from a note before it is read (all on by default).</summary>
public sealed class CleanerOptions : IEquatable<CleanerOptions>
{
    public bool FrontMatter { get; set; } = true;
    public bool Comments { get; set; } = true;
    public bool Callouts { get; set; } = true;
    public bool CodeAndQueries { get; set; } = true;
    public bool WikiLinks { get; set; } = true;
    public bool Markdown { get; set; } = true;
    public bool Directions { get; set; } = true;
    public bool TagsAndTasks { get; set; } = true;
    public bool RelatedSections { get; set; } = true;
    /// <summary>Strips the "Name:" at the start of a speaker's turn in a pasted transcript (only names that repeat).</summary>
    public bool SpeakerLabels { get; set; } = true;
    /// <summary>Headings whose section is dropped when <see cref="RelatedSections"/> is on.</summary>
    public List<string> RelatedHeadings { get; set; } = DefaultRelatedHeadings.ToList();
    /// <summary>Callout titles whose content is kept as the script when <see cref="Callouts"/> is on.</summary>
    public List<string> ScriptCalloutTitles { get; set; } = DefaultScriptCalloutTitles.ToList();
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public static readonly IReadOnlyList<string> DefaultRelatedHeadings = new[] { "Related", "Links", "References" };
    public static readonly IReadOnlyList<string> DefaultScriptCalloutTitles = new[] { "Script", "Say" };

    /// <summary>The rule names, in the order the page lists them (each is the JSON key and the name a removal is reported under).</summary>
    public static readonly IReadOnlyList<string> RuleNames = new[] { "frontMatter", "comments", "callouts", "codeAndQueries", "wikiLinks", "markdown", "directions", "tagsAndTasks", "relatedSections", "speakerLabels" };

    public bool Get(string rule) => rule switch
    {
        "frontMatter" => FrontMatter, "comments" => Comments, "callouts" => Callouts, "codeAndQueries" => CodeAndQueries, "wikiLinks" => WikiLinks,
        "markdown" => Markdown, "directions" => Directions, "tagsAndTasks" => TagsAndTasks, "relatedSections" => RelatedSections, "speakerLabels" => SpeakerLabels, _ => false,
    };

    public void Set(string rule, bool on)
    {
        switch (rule)
        {
            case "frontMatter": FrontMatter = on; break; case "comments": Comments = on; break; case "callouts": Callouts = on; break;
            case "codeAndQueries": CodeAndQueries = on; break; case "wikiLinks": WikiLinks = on; break; case "markdown": Markdown = on; break;
            case "directions": Directions = on; break; case "tagsAndTasks": TagsAndTasks = on; break; case "relatedSections": RelatedSections = on; break;
            case "speakerLabels": SpeakerLabels = on; break;
        }
    }

    public CleanerOptions Clone()
    {
        var c = (CleanerOptions)MemberwiseClone();
        c.RelatedHeadings = new List<string>(RelatedHeadings);
        c.ScriptCalloutTitles = new List<string>(ScriptCalloutTitles);
        c.Extra = TolerantJson.CloneExtra(Extra);
        return c;
    }

    /// <summary>Titles trimmed, blanks dropped, each held to 64 characters and the list to 20.</summary>
    public CleanerOptions Clamped()
    {
        static List<string> Titles(IEnumerable<string> list) => list.Select(t => { var s = (t ?? "").Trim(); return s.Length > 64 ? s[..64] : s; }).Where(s => s.Length > 0).Take(20).ToList();
        var c = Clone();
        c.RelatedHeadings = Titles(RelatedHeadings);
        c.ScriptCalloutTitles = Titles(ScriptCalloutTitles);
        return c;
    }

    public bool Equals(CleanerOptions? o) => o != null && RuleNames.All(r => Get(r) == o.Get(r))
        && RelatedHeadings.SequenceEqual(o.RelatedHeadings) && ScriptCalloutTitles.SequenceEqual(o.ScriptCalloutTitles) && TolerantJson.SameExtra(Extra, o.Extra);
    public override bool Equals(object? obj) => Equals(obj as CleanerOptions);
    public override int GetHashCode() => HashCode.Combine(FrontMatter, Markdown, RelatedHeadings.Count);

    internal static CleanerOptions Read(JsonElement e)
    {
        var c = new CleanerOptions();
        if (e.ValueKind != JsonValueKind.Object) return c;
        foreach (var p in e.EnumerateObject())
        {
            if (RuleNames.Contains(p.Name)) { c.Set(p.Name, TolerantJson.Bool(p.Value, true)); continue; }
            switch (p.Name)
            {
                case "relatedHeadings": c.RelatedHeadings = TolerantJson.Strings(p.Value, DefaultRelatedHeadings.ToList()); break;
                case "scriptCalloutTitles": c.ScriptCalloutTitles = TolerantJson.Strings(p.Value, DefaultScriptCalloutTitles.ToList()); break;
                default: (c.Extra ??= new())[p.Name] = p.Value.Clone(); break;
            }
        }
        return c;
    }

    internal void Write(Utf8JsonWriter w, string name)
    {
        w.WriteStartObject(name);
        foreach (var r in RuleNames) w.WriteBoolean(r, Get(r));
        w.WriteStartArray("relatedHeadings"); foreach (var h in RelatedHeadings) w.WriteStringValue(h); w.WriteEndArray();
        w.WriteStartArray("scriptCalloutTitles"); foreach (var h in ScriptCalloutTitles) w.WriteStringValue(h); w.WriteEndArray();
        TolerantJson.WriteExtra(w, Extra);
        w.WriteEndObject();
    }
}

/// <summary>The teleprompter's settings: the Mac's <c>global/teleprompter</c>. Off by default with no hot keys.</summary>
[JsonConverter(typeof(TeleprompterSettingsConverter))]
public sealed class TeleprompterSettings : IEquatable<TeleprompterSettings>
{
    public const int MinWpm = 60, MaxWpm = 300;
    public const double MinOpacity = 0.2, MaxOpacity = 1, MinFontSize = 24, MaxFontSize = 160, MinLineSpacing = 1, MaxLineSpacing = 2.5, MinSideMargin = 0, MaxSideMargin = 200;

    /// <summary>The hot key names, in the order they are shown.</summary>
    public static readonly IReadOnlyList<string> KeyNames = new[] { "show", "playPause", "faster", "slower", "back", "nextSection", "voice", "clickThrough" };

    /// <summary>The hot keys by name (see <see cref="KeyNames"/>). A name that is missing has no key, which is how it starts.</summary>
    public Dictionary<string, TeleprompterKey> Keys { get; set; } = new();
    public TeleprompterMode Mode { get; set; } = TeleprompterMode.Manual;
    /// <summary>Words per minute for the steady pace: 60 to 300.</summary>
    public int Wpm { get; set; } = 150;
    /// <summary>The window's opacity: 0.2 to 1.</summary>
    public double Opacity { get; set; } = 0.9;
    /// <summary>Text size in points: 24 to 160.</summary>
    public double FontSize { get; set; } = 56;
    /// <summary>Line height as a multiple of the text size: 1 to 2.5.</summary>
    public double LineSpacing { get; set; } = 1.4;
    /// <summary>Space either side of the text in points: 0 to 200.</summary>
    public double SideMargin { get; set; } = 40;
    public RGBA TextColor { get; set; } = DefaultTextColor();
    public RGBA BackgroundColor { get; set; } = DefaultBackgroundColor();
    public bool Mirror { get; set; }
    public bool GuideBand { get; set; } = true;
    public bool ClickThrough { get; set; }
    /// <summary>Keep the window out of screen shares and recordings (on Windows, SetWindowDisplayAffinity with WDA_EXCLUDEFROMCAPTURE).</summary>
    public bool ExcludeFromCapture { get; set; } = true;
    public bool Countdown { get; set; } = true;
    /// <summary>Snap the window to the top centre of its display, under the camera, whenever it is let go. Off to start with.</summary>
    public bool SnapToTop { get; set; }
    /// <summary>A clicker press steps a sentence at a time rather than a paragraph.</summary>
    public bool ClickerStepsBySentence { get; set; } = true;
    /// <summary>The voice model's name; empty for none chosen.</summary>
    public string VoiceModel { get; set; } = "";
    /// <summary>The microphone's id; empty for the system default.</summary>
    [JsonPropertyName("microphoneID")] public string MicrophoneId { get; set; } = "";
    public CleanerOptions Cleaner { get; set; } = new();
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public static RGBA DefaultTextColor() => new(1, 1, 1, 1);
    public static RGBA DefaultBackgroundColor() => new(0, 0, 0, 1);

    public TeleprompterSettings Clone()
    {
        var c = (TeleprompterSettings)MemberwiseClone();
        c.Keys = new Dictionary<string, TeleprompterKey>(Keys);
        c.TextColor = TextColor.Clone(); c.BackgroundColor = BackgroundColor.Clone();
        c.Cleaner = Cleaner.Clone();
        c.Extra = TolerantJson.CloneExtra(Extra);
        return c;
    }

    /// <summary>Only the four modifier names, once each, in a fixed order (the Mac's WindowToolsSettings.cleanModifiers).</summary>
    public static List<string> CleanModifiers(IEnumerable<string> names)
    {
        var lowered = new HashSet<string>(names.Select(n => n.ToLowerInvariant()));
        return new[] { "control", "option", "command", "shift" }.Where(lowered.Contains).ToList();
    }

    public TeleprompterSettings Clamped()
    {
        var s = Clone();
        static double Number(double x, double lo, double hi, double fallback) => Math.Min(Math.Max(double.IsFinite(x) ? x : fallback, lo), hi);
        static RGBA Colour(RGBA c, RGBA fallback) =>
            !double.IsFinite(c.R) || !double.IsFinite(c.G) || !double.IsFinite(c.B) ? fallback : new RGBA(Math.Clamp(c.R, 0, 1), Math.Clamp(c.G, 0, 1), Math.Clamp(c.B, 0, 1), 1);
        s.Keys = new();
        foreach (var name in KeyNames) if (Keys.TryGetValue(name, out var k)) s.Keys[name] = new TeleprompterKey(k.KeyCode, CleanModifiers(k.Modifiers));
        s.Wpm = Math.Clamp(Wpm, MinWpm, MaxWpm);
        s.Opacity = Number(Opacity, MinOpacity, MaxOpacity, 0.9);
        s.FontSize = Number(FontSize, MinFontSize, MaxFontSize, 56);
        s.LineSpacing = Number(LineSpacing, MinLineSpacing, MaxLineSpacing, 1.4);
        s.SideMargin = Number(SideMargin, MinSideMargin, MaxSideMargin, 40);
        s.TextColor = Colour(TextColor, DefaultTextColor());
        s.BackgroundColor = Colour(BackgroundColor, DefaultBackgroundColor());
        var vm = (VoiceModel ?? "").Trim(); s.VoiceModel = vm.Length > 128 ? vm[..128] : vm;
        var mic = (MicrophoneId ?? "").Trim(); s.MicrophoneId = mic.Length > 256 ? mic[..256] : mic;
        s.Cleaner = Cleaner.Clamped();
        return s;
    }

    public TeleprompterKey? Key(string name) => Keys.TryGetValue(name, out var k) ? k : null;

    private static bool SameColour(RGBA a, RGBA b) => a.R == b.R && a.G == b.G && a.B == b.B && a.A == b.A;

    public bool Equals(TeleprompterSettings? o) =>
        o != null && Keys.Count == o.Keys.Count && Keys.All(kv => o.Keys.TryGetValue(kv.Key, out var k) && k.Equals(kv.Value))
        && Mode == o.Mode && Wpm == o.Wpm && Opacity == o.Opacity && FontSize == o.FontSize && LineSpacing == o.LineSpacing && SideMargin == o.SideMargin
        && SameColour(TextColor, o.TextColor) && SameColour(BackgroundColor, o.BackgroundColor) && Mirror == o.Mirror && GuideBand == o.GuideBand
        && ClickThrough == o.ClickThrough && ExcludeFromCapture == o.ExcludeFromCapture && Countdown == o.Countdown && SnapToTop == o.SnapToTop
        && ClickerStepsBySentence == o.ClickerStepsBySentence && VoiceModel == o.VoiceModel && MicrophoneId == o.MicrophoneId && Cleaner.Equals(o.Cleaner)
        && TolerantJson.SameExtra(Extra, o.Extra);
    public override bool Equals(object? obj) => Equals(obj as TeleprompterSettings);
    public override int GetHashCode() => HashCode.Combine(Mode, Wpm, FontSize);
}

internal sealed class TeleprompterSettingsConverter : JsonConverter<TeleprompterSettings>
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
                default: (c.Extra ??= new())[p.Name] = p.Value.Clone(); break;
            }
        }
        return c;
    }

    /// <summary>A whole number, or a decimal rounded (the Mac reads 200.0 as 200); anything else is null.</summary>
    private static int? Integer(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Number || !e.TryGetDouble(out var d) || !double.IsFinite(d) || Math.Abs(d) >= 1e9) return null;
        return (int)Math.Round(d, MidpointRounding.AwayFromZero);
    }

    private static TeleprompterKey Key(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object) return new TeleprompterKey(null, Array.Empty<string>());
        int? code = null; IReadOnlyList<string> mods = Array.Empty<string>();
        foreach (var p in e.EnumerateObject())
        {
            if (p.Name == "keyCode") code = Integer(p.Value);
            else if (p.Name == "modifiers") mods = TolerantJson.Strings(p.Value, new List<string>());
        }
        return new TeleprompterKey(code, mods);
    }

    public override TeleprompterSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        return From(doc.RootElement);
    }

    internal static TeleprompterSettings From(JsonElement root)
    {
        var s = new TeleprompterSettings();
        if (root.ValueKind != JsonValueKind.Object) return s;
        var d = new TeleprompterSettings();
        foreach (var p in root.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "keys":
                    if (v.ValueKind == JsonValueKind.Object) foreach (var k in v.EnumerateObject()) s.Keys[k.Name] = Key(k.Value);
                    break;
                case "mode":
                    s.Mode = TolerantJson.Text(v) switch { "manual" => TeleprompterMode.Manual, "pace" => TeleprompterMode.Pace, "voice" => TeleprompterMode.Voice, _ => d.Mode };
                    break;
                case "wpm": s.Wpm = Integer(v) ?? d.Wpm; break;
                case "opacity": s.Opacity = TolerantJson.Number(v, d.Opacity); break;
                case "fontSize": s.FontSize = TolerantJson.Number(v, d.FontSize); break;
                case "lineSpacing": s.LineSpacing = TolerantJson.Number(v, d.LineSpacing); break;
                case "sideMargin": s.SideMargin = TolerantJson.Number(v, d.SideMargin); break;
                case "textColor": s.TextColor = Colour(v) ?? TeleprompterSettings.DefaultTextColor(); break;
                case "backgroundColor": s.BackgroundColor = Colour(v) ?? TeleprompterSettings.DefaultBackgroundColor(); break;
                case "mirror": s.Mirror = TolerantJson.Bool(v, d.Mirror); break;
                case "guideBand": s.GuideBand = TolerantJson.Bool(v, d.GuideBand); break;
                case "clickThrough": s.ClickThrough = TolerantJson.Bool(v, d.ClickThrough); break;
                case "excludeFromCapture": s.ExcludeFromCapture = TolerantJson.Bool(v, d.ExcludeFromCapture); break;
                case "countdown": s.Countdown = TolerantJson.Bool(v, d.Countdown); break;
                case "snapToTop": s.SnapToTop = TolerantJson.Bool(v, d.SnapToTop); break;
                case "clickerStepsBySentence": s.ClickerStepsBySentence = TolerantJson.Bool(v, d.ClickerStepsBySentence); break;
                case "voiceModel": s.VoiceModel = TolerantJson.Text(v) ?? d.VoiceModel; break;
                case "microphoneID": s.MicrophoneId = TolerantJson.Text(v) ?? d.MicrophoneId; break;
                case "cleaner": s.Cleaner = CleanerOptions.Read(v); break;
                default: (s.Extra ??= new())[p.Name] = v.Clone(); break;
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

    public override void Write(Utf8JsonWriter w, TeleprompterSettings s, JsonSerializerOptions options)
    {
        w.WriteStartObject();
        w.WriteStartObject("keys");
        foreach (var (name, k) in s.Keys)
        {
            w.WriteStartObject(name);
            if (k.KeyCode is { } code) w.WriteNumber("keyCode", code);
            w.WriteStartArray("modifiers"); foreach (var m in k.Modifiers) w.WriteStringValue(m); w.WriteEndArray();
            w.WriteEndObject();
        }
        w.WriteEndObject();
        w.WriteString("mode", s.Mode switch { TeleprompterMode.Pace => "pace", TeleprompterMode.Voice => "voice", _ => "manual" });
        w.WriteNumber("wpm", s.Wpm);
        w.WriteNumber("opacity", s.Opacity);
        w.WriteNumber("fontSize", s.FontSize);
        w.WriteNumber("lineSpacing", s.LineSpacing);
        w.WriteNumber("sideMargin", s.SideMargin);
        WriteColour(w, "textColor", s.TextColor);
        WriteColour(w, "backgroundColor", s.BackgroundColor);
        w.WriteBoolean("mirror", s.Mirror);
        w.WriteBoolean("guideBand", s.GuideBand);
        w.WriteBoolean("clickThrough", s.ClickThrough);
        w.WriteBoolean("excludeFromCapture", s.ExcludeFromCapture);
        w.WriteBoolean("countdown", s.Countdown);
        w.WriteBoolean("snapToTop", s.SnapToTop);
        w.WriteBoolean("clickerStepsBySentence", s.ClickerStepsBySentence);
        w.WriteString("voiceModel", s.VoiceModel);
        w.WriteString("microphoneID", s.MicrophoneId);
        s.Cleaner.Write(w, "cleaner");
        TolerantJson.WriteExtra(w, s.Extra);
        w.WriteEndObject();
    }
}
