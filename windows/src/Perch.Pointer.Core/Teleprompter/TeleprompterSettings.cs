using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>One teleprompter global hot key (a macOS virtual key code so configs sync cleanly; null means unset) with modifier names.</summary>
public sealed class TeleprompterKey : IEquatable<TeleprompterKey>
{
    public int? KeyCode { get; set; }
    public List<string> Modifiers { get; set; } = new();

    public TeleprompterKey() { }

    public TeleprompterKey(int? keyCode, IEnumerable<string>? modifiers = null)
    {
        KeyCode = keyCode;
        Modifiers = modifiers != null ? modifiers.ToList() : new List<string>();
    }

    public TeleprompterKey Clone() => new(KeyCode, Modifiers);

    public bool Equals(TeleprompterKey? other) =>
        other != null && KeyCode == other.KeyCode && Modifiers.SequenceEqual(other.Modifiers, StringComparer.Ordinal);

    public override bool Equals(object? obj) => Equals(obj as TeleprompterKey);
    public override int GetHashCode() => HashCode.Combine(KeyCode, Modifiers.Count);
}

/// <summary>How the script moves: by hand, at a steady pace, or following the speaker's voice.</summary>
[JsonConverter(typeof(TeleprompterModeConverter))]
public enum TeleprompterMode
{
    Manual,
    Pace,
    Voice,
}

public static class TeleprompterModeExtensions
{
    public static string Wire(this TeleprompterMode mode) => mode switch
    {
        TeleprompterMode.Pace => "pace",
        TeleprompterMode.Voice => "voice",
        _ => "manual",
    };

    public static string Title(this TeleprompterMode mode) => mode switch
    {
        TeleprompterMode.Pace => "Pace",
        TeleprompterMode.Voice => "Voice",
        _ => "Manual",
    };

    public static bool TryParse(string? text, out TeleprompterMode mode)
    {
        switch (text?.Trim().ToLowerInvariant())
        {
            case "manual": mode = TeleprompterMode.Manual; return true;
            case "pace": mode = TeleprompterMode.Pace; return true;
            case "voice": mode = TeleprompterMode.Voice; return true;
            default: mode = TeleprompterMode.Manual; return false;
        }
    }
}

internal sealed class TeleprompterModeConverter : JsonConverter<TeleprompterMode>
{
    public override TeleprompterMode Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        reader.TokenType == JsonTokenType.String && TeleprompterModeExtensions.TryParse(reader.GetString(), out var m)
            ? m
            : TeleprompterMode.Manual;

    public override void Write(Utf8JsonWriter writer, TeleprompterMode value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.Wire());
}

/// <summary>What the script cleaner strips from a note before it is read (all on by default).</summary>
[JsonConverter(typeof(CleanerOptionsConverter))]
public sealed class CleanerOptions : IEquatable<CleanerOptions>
{
    public static readonly string[] DefaultRelatedHeadings = { "Related", "Links", "References" };
    public static readonly string[] DefaultScriptCalloutTitles = { "Script", "Say" };

    public bool FrontMatter { get; set; } = true;
    public bool Comments { get; set; } = true;
    public bool Callouts { get; set; } = true;
    public bool CodeAndQueries { get; set; } = true;
    public bool WikiLinks { get; set; } = true;
    public bool Markdown { get; set; } = true;
    public bool Directions { get; set; } = true;
    public bool TagsAndTasks { get; set; } = true;
    public bool RelatedSections { get; set; } = true;
    public bool SpeakerLabels { get; set; } = true;
    public List<string> RelatedHeadings { get; set; } = DefaultRelatedHeadings.ToList();
    public List<string> ScriptCalloutTitles { get; set; } = DefaultScriptCalloutTitles.ToList();

    public CleanerOptions Clone() => new()
    {
        FrontMatter = FrontMatter,
        Comments = Comments,
        Callouts = Callouts,
        CodeAndQueries = CodeAndQueries,
        WikiLinks = WikiLinks,
        Markdown = Markdown,
        Directions = Directions,
        TagsAndTasks = TagsAndTasks,
        RelatedSections = RelatedSections,
        SpeakerLabels = SpeakerLabels,
        RelatedHeadings = new List<string>(RelatedHeadings),
        ScriptCalloutTitles = new List<string>(ScriptCalloutTitles),
    };

    public CleanerOptions Clamped()
    {
        var s = Clone();
        s.RelatedHeadings = CleanTitles(RelatedHeadings);
        s.ScriptCalloutTitles = CleanTitles(ScriptCalloutTitles);
        return s;
    }

    private static List<string> CleanTitles(IEnumerable<string> list) =>
        list.Select(x =>
            {
                var t = (x ?? "").Trim();
                return t.Length > 64 ? t[..64] : t;
            })
            .Where(t => t.Length > 0)
            .Take(20)
            .ToList();

    public bool Equals(CleanerOptions? o) =>
        o != null
        && FrontMatter == o.FrontMatter && Comments == o.Comments && Callouts == o.Callouts
        && CodeAndQueries == o.CodeAndQueries && WikiLinks == o.WikiLinks && Markdown == o.Markdown
        && Directions == o.Directions && TagsAndTasks == o.TagsAndTasks && RelatedSections == o.RelatedSections
        && SpeakerLabels == o.SpeakerLabels
        && RelatedHeadings.SequenceEqual(o.RelatedHeadings, StringComparer.Ordinal)
        && ScriptCalloutTitles.SequenceEqual(o.ScriptCalloutTitles, StringComparer.Ordinal);

    public override bool Equals(object? obj) => Equals(obj as CleanerOptions);
    public override int GetHashCode() => HashCode.Combine(FrontMatter, Comments, Callouts, CodeAndQueries, WikiLinks, Markdown, Directions, TagsAndTasks);
}

internal sealed class CleanerOptionsConverter : JsonConverter<CleanerOptions>
{
    private static List<string>? ReadStrings(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Array) return null;
        var list = new List<string>();
        foreach (var item in e.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String) return null;
            list.Add(item.GetString() ?? "");
        }
        return list;
    }

    public override CleanerOptions Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        var s = new CleanerOptions();
        using var doc = JsonDocument.ParseValue(ref reader);
        if (doc.RootElement.ValueKind != JsonValueKind.Object) return s;
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "frontMatter" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.FrontMatter = v.GetBoolean(); break;
                case "comments" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.Comments = v.GetBoolean(); break;
                case "callouts" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.Callouts = v.GetBoolean(); break;
                case "codeAndQueries" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.CodeAndQueries = v.GetBoolean(); break;
                case "wikiLinks" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.WikiLinks = v.GetBoolean(); break;
                case "markdown" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.Markdown = v.GetBoolean(); break;
                case "directions" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.Directions = v.GetBoolean(); break;
                case "tagsAndTasks" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.TagsAndTasks = v.GetBoolean(); break;
                case "relatedSections" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.RelatedSections = v.GetBoolean(); break;
                case "speakerLabels" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.SpeakerLabels = v.GetBoolean(); break;
                case "relatedHeadings": if (ReadStrings(v) is { } rh) s.RelatedHeadings = rh; break;
                case "scriptCalloutTitles": if (ReadStrings(v) is { } sc) s.ScriptCalloutTitles = sc; break;
            }
        }
        return s;
    }

    public override void Write(Utf8JsonWriter writer, CleanerOptions value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WriteBoolean("frontMatter", value.FrontMatter);
        writer.WriteBoolean("comments", value.Comments);
        writer.WriteBoolean("callouts", value.Callouts);
        writer.WriteBoolean("codeAndQueries", value.CodeAndQueries);
        writer.WriteBoolean("wikiLinks", value.WikiLinks);
        writer.WriteBoolean("markdown", value.Markdown);
        writer.WriteBoolean("directions", value.Directions);
        writer.WriteBoolean("tagsAndTasks", value.TagsAndTasks);
        writer.WriteBoolean("relatedSections", value.RelatedSections);
        writer.WriteBoolean("speakerLabels", value.SpeakerLabels);
        WriteStrings(writer, "relatedHeadings", value.RelatedHeadings);
        WriteStrings(writer, "scriptCalloutTitles", value.ScriptCalloutTitles);
        writer.WriteEndObject();
    }

    private static void WriteStrings(Utf8JsonWriter w, string name, List<string> values)
    {
        w.WritePropertyName(name);
        w.WriteStartArray();
        foreach (var s in values) w.WriteStringValue(s);
        w.WriteEndArray();
    }
}

/// <summary>Teleprompter settings matching <c>global/teleprompter</c> and <c>docs/schemas/settings/teleprompter.json</c>.</summary>
[JsonConverter(typeof(TeleprompterSettingsConverter))]
public sealed class TeleprompterSettings : IEquatable<TeleprompterSettings>
{
    public static readonly string[] KeyNames =
    {
        "show", "playPause", "faster", "slower", "back", "nextSection", "voice", "clickThrough",
    };

    public static readonly string[] AllowedModifiers = { "control", "option", "command", "shift" };

    public const int MinWpm = 60, MaxWpm = 300;
    public const double MinOpacity = 0.2, MaxOpacity = 1.0;
    public const double MinFontSize = 24.0, MaxFontSize = 160.0;
    public const double MinLineSpacing = 1.0, MaxLineSpacing = 2.5;
    public const double MinSideMargin = 0.0, MaxSideMargin = 200.0;

    public static RGBA DefaultTextColor() => new(1, 1, 1, 1);
    public static RGBA DefaultBackgroundColor() => new(0, 0, 0, 1);

    public Dictionary<string, TeleprompterKey> Keys { get; set; } = new(StringComparer.Ordinal);
    public TeleprompterMode Mode { get; set; } = TeleprompterMode.Manual;
    public int Wpm { get; set; } = 150;
    public double Opacity { get; set; } = 0.9;
    public double FontSize { get; set; } = 56;
    public double LineSpacing { get; set; } = 1.4;
    public double SideMargin { get; set; } = 40;
    public RGBA TextColor { get; set; } = DefaultTextColor();
    public RGBA BackgroundColor { get; set; } = DefaultBackgroundColor();
    public bool Mirror { get; set; }
    public bool GuideBand { get; set; } = true;
    public bool ClickThrough { get; set; }
    public bool ExcludeFromCapture { get; set; } = true;
    public bool Countdown { get; set; } = true;
    public bool SnapToTop { get; set; }
    public bool ClickerStepsBySentence { get; set; } = true;
    /// <summary>Jump to "# Slide N" as Page Up, Page Down and the arrows change slides in another app.</summary>
    public bool FollowSlides { get; set; }
    public string VoiceModel { get; set; } = "";
    public string MicrophoneID { get; set; } = "";
    public CleanerOptions Cleaner { get; set; } = new();
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public TeleprompterSettings Clone() => new()
    {
        Keys = Keys.ToDictionary(kv => kv.Key, kv => kv.Value.Clone(), StringComparer.Ordinal),
        Mode = Mode,
        Wpm = Wpm,
        Opacity = Opacity,
        FontSize = FontSize,
        LineSpacing = LineSpacing,
        SideMargin = SideMargin,
        TextColor = TextColor.Clone(),
        BackgroundColor = BackgroundColor.Clone(),
        Mirror = Mirror,
        GuideBand = GuideBand,
        ClickThrough = ClickThrough,
        ExcludeFromCapture = ExcludeFromCapture,
        Countdown = Countdown,
        SnapToTop = SnapToTop,
        ClickerStepsBySentence = ClickerStepsBySentence,
        FollowSlides = FollowSlides,
        VoiceModel = VoiceModel,
        MicrophoneID = MicrophoneID,
        Cleaner = Cleaner.Clone(),
        Extra = TolerantJson.CloneExtra(Extra),
    };

    public static List<string> CleanModifiers(IEnumerable<string>? modifiers)
    {
        if (modifiers == null) return new List<string>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var outList = new List<string>();
        foreach (var raw in modifiers)
        {
            var m = raw?.Trim().ToLowerInvariant() ?? "";
            if (AllowedModifiers.Contains(m, StringComparer.Ordinal) && seen.Add(m))
                outList.Add(m);
        }
        return outList;
    }

    public TeleprompterSettings Clamped()
    {
        var s = Clone();
        var known = new Dictionary<string, TeleprompterKey>(StringComparer.Ordinal);
        foreach (var name in KeyNames)
        {
            if (Keys.TryGetValue(name, out var k))
                known[name] = new TeleprompterKey(k.KeyCode, CleanModifiers(k.Modifiers));
        }
        s.Keys = known;
        s.Wpm = Math.Clamp(Wpm, MinWpm, MaxWpm);
        s.Opacity = ClampNumber(Opacity, MinOpacity, MaxOpacity, 0.9);
        s.FontSize = ClampNumber(FontSize, MinFontSize, MaxFontSize, 56);
        s.LineSpacing = ClampNumber(LineSpacing, MinLineSpacing, MaxLineSpacing, 1.4);
        s.SideMargin = ClampNumber(SideMargin, MinSideMargin, MaxSideMargin, 40);
        s.TextColor = ClampColour(TextColor, DefaultTextColor());
        s.BackgroundColor = ClampColour(BackgroundColor, DefaultBackgroundColor());
        s.VoiceModel = Truncate(VoiceModel, 128);
        s.MicrophoneID = Truncate(MicrophoneID, 256);
        s.Cleaner = Cleaner.Clamped();
        return s;
    }

    private static double ClampNumber(double x, double min, double max, double fallback) =>
        Math.Clamp(double.IsFinite(x) ? x : fallback, min, max);

    private static RGBA ClampColour(RGBA c, RGBA fallback) =>
        double.IsFinite(c.R) && double.IsFinite(c.G) && double.IsFinite(c.B)
            ? new RGBA(Math.Clamp(c.R, 0, 1), Math.Clamp(c.G, 0, 1), Math.Clamp(c.B, 0, 1), 1)
            : fallback;

    private static string Truncate(string? value, int max)
    {
        var t = (value ?? "").Trim();
        return t.Length > max ? t[..max] : t;
    }

    private static bool SameColour(RGBA a, RGBA b) => a.R == b.R && a.G == b.G && a.B == b.B && a.A == b.A;

    private static bool SameKeys(Dictionary<string, TeleprompterKey> a, Dictionary<string, TeleprompterKey> b) =>
        a.Count == b.Count && a.All(kv => b.TryGetValue(kv.Key, out var ov) && kv.Value.Equals(ov));

    public bool Equals(TeleprompterSettings? o) =>
        o != null
        && SameKeys(Keys, o.Keys)
        && Mode == o.Mode && Wpm == o.Wpm && Opacity == o.Opacity
        && FontSize == o.FontSize && LineSpacing == o.LineSpacing && SideMargin == o.SideMargin
        && SameColour(TextColor, o.TextColor) && SameColour(BackgroundColor, o.BackgroundColor)
        && Mirror == o.Mirror && GuideBand == o.GuideBand && ClickThrough == o.ClickThrough
        && ExcludeFromCapture == o.ExcludeFromCapture && Countdown == o.Countdown
        && SnapToTop == o.SnapToTop && ClickerStepsBySentence == o.ClickerStepsBySentence && FollowSlides == o.FollowSlides
        && string.Equals(VoiceModel, o.VoiceModel, StringComparison.Ordinal)
        && string.Equals(MicrophoneID, o.MicrophoneID, StringComparison.Ordinal)
        && Cleaner.Equals(o.Cleaner)
        && TolerantJson.SameExtra(Extra, o.Extra);

    public override bool Equals(object? obj) => Equals(obj as TeleprompterSettings);
    public override int GetHashCode() => HashCode.Combine(Mode, Wpm, Opacity, FontSize, Mirror, ExcludeFromCapture, VoiceModel, MicrophoneID);
}

internal sealed class TeleprompterSettingsConverter : JsonConverter<TeleprompterSettings>
{
    private static int? ReadInt(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Number) return null;
        if (e.TryGetInt32(out var i)) return i;
        if (e.TryGetDouble(out var d) && double.IsFinite(d) && Math.Abs(d) < 1e9) return (int)Math.Round(d);
        return null;
    }

    private static double? ReadDouble(JsonElement e) =>
        e.ValueKind == JsonValueKind.Number && e.TryGetDouble(out var d) && double.IsFinite(d) ? d : null;

    private static RGBA? ReadColour(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object) return null;
        var c = new RGBA(0, 0, 0, 1);
        foreach (var p in e.EnumerateObject())
        {
            if (ReadDouble(p.Value) is not { } n) continue;
            switch (p.Name)
            {
                case "r": c.R = n; break;
                case "g": c.G = n; break;
                case "b": c.B = n; break;
                case "a": c.A = n; break;
            }
        }
        return c;
    }

    private static TeleprompterKey? ReadKey(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object) return null;
        int? keyCode = null;
        var modifiers = new List<string>();
        foreach (var p in e.EnumerateObject())
        {
            if (p.Name == "keyCode")
            {
                keyCode = p.Value.ValueKind == JsonValueKind.Null ? null : ReadInt(p.Value);
            }
            else if (p.Name == "modifiers" && p.Value.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in p.Value.EnumerateArray())
                    if (item.ValueKind == JsonValueKind.String && item.GetString() is { } s) modifiers.Add(s);
            }
        }
        return new TeleprompterKey(keyCode, modifiers);
    }

    public override TeleprompterSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        var s = new TeleprompterSettings();
        using var doc = JsonDocument.ParseValue(ref reader);
        if (doc.RootElement.ValueKind != JsonValueKind.Object) return s;
        Dictionary<string, JsonElement>? extra = null;
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "keys":
                    if (v.ValueKind == JsonValueKind.Object)
                    {
                        var map = new Dictionary<string, TeleprompterKey>(StringComparer.Ordinal);
                        foreach (var kp in v.EnumerateObject())
                            if (ReadKey(kp.Value) is { } k) map[kp.Name] = k;
                        s.Keys = map;
                    }
                    break;
                case "mode" when v.ValueKind == JsonValueKind.String && TeleprompterModeExtensions.TryParse(v.GetString(), out var mode):
                    s.Mode = mode; break;
                case "wpm": if (ReadInt(v) is { } wpm) s.Wpm = wpm; break;
                case "opacity": if (ReadDouble(v) is { } op) s.Opacity = op; break;
                case "fontSize": if (ReadDouble(v) is { } fs) s.FontSize = fs; break;
                case "lineSpacing": if (ReadDouble(v) is { } ls) s.LineSpacing = ls; break;
                case "sideMargin": if (ReadDouble(v) is { } sm) s.SideMargin = sm; break;
                case "textColor": if (ReadColour(v) is { } tc) s.TextColor = tc; break;
                case "backgroundColor": if (ReadColour(v) is { } bc) s.BackgroundColor = bc; break;
                case "mirror" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.Mirror = v.GetBoolean(); break;
                case "guideBand" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.GuideBand = v.GetBoolean(); break;
                case "clickThrough" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.ClickThrough = v.GetBoolean(); break;
                case "excludeFromCapture" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.ExcludeFromCapture = v.GetBoolean(); break;
                case "countdown" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.Countdown = v.GetBoolean(); break;
                case "snapToTop" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.SnapToTop = v.GetBoolean(); break;
                case "clickerStepsBySentence" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.ClickerStepsBySentence = v.GetBoolean(); break;
                case "followSlides" when v.ValueKind is JsonValueKind.True or JsonValueKind.False: s.FollowSlides = v.GetBoolean(); break;
                case "voiceModel" when v.ValueKind == JsonValueKind.String: s.VoiceModel = v.GetString() ?? ""; break;
                case "microphoneID" when v.ValueKind == JsonValueKind.String: s.MicrophoneID = v.GetString() ?? ""; break;
                case "cleaner" when v.ValueKind == JsonValueKind.Object:
                    s.Cleaner = JsonSerializer.Deserialize<CleanerOptions>(v.GetRawText(), options) ?? new CleanerOptions();
                    break;
                default:
                    extra ??= new Dictionary<string, JsonElement>();
                    extra[p.Name] = v.Clone();
                    break;
            }
        }
        s.Extra = extra;
        return s;
    }

    public override void Write(Utf8JsonWriter writer, TeleprompterSettings value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WritePropertyName("keys");
        writer.WriteStartObject();
        foreach (var kv in value.Keys.OrderBy(k => k.Key, StringComparer.Ordinal))
        {
            writer.WritePropertyName(kv.Key);
            writer.WriteStartObject();
            if (kv.Value.KeyCode is { } code) writer.WriteNumber("keyCode", code);
            else writer.WriteNull("keyCode");
            writer.WritePropertyName("modifiers");
            writer.WriteStartArray();
            foreach (var m in kv.Value.Modifiers) writer.WriteStringValue(m);
            writer.WriteEndArray();
            writer.WriteEndObject();
        }
        writer.WriteEndObject();
        writer.WriteString("mode", value.Mode.Wire());
        writer.WriteNumber("wpm", value.Wpm);
        writer.WriteNumber("opacity", value.Opacity);
        writer.WriteNumber("fontSize", value.FontSize);
        writer.WriteNumber("lineSpacing", value.LineSpacing);
        writer.WriteNumber("sideMargin", value.SideMargin);
        WriteColour(writer, "textColor", value.TextColor);
        WriteColour(writer, "backgroundColor", value.BackgroundColor);
        writer.WriteBoolean("mirror", value.Mirror);
        writer.WriteBoolean("guideBand", value.GuideBand);
        writer.WriteBoolean("clickThrough", value.ClickThrough);
        writer.WriteBoolean("excludeFromCapture", value.ExcludeFromCapture);
        writer.WriteBoolean("countdown", value.Countdown);
        writer.WriteBoolean("snapToTop", value.SnapToTop);
        writer.WriteBoolean("clickerStepsBySentence", value.ClickerStepsBySentence);
        writer.WriteBoolean("followSlides", value.FollowSlides);
        writer.WriteString("voiceModel", value.VoiceModel);
        writer.WriteString("microphoneID", value.MicrophoneID);
        writer.WritePropertyName("cleaner");
        JsonSerializer.Serialize(writer, value.Cleaner, options);
        if (value.Extra != null)
            foreach (var kv in value.Extra) { writer.WritePropertyName(kv.Key); kv.Value.WriteTo(writer); }
        writer.WriteEndObject();
    }

    private static void WriteColour(Utf8JsonWriter w, string name, RGBA c)
    {
        w.WritePropertyName(name);
        w.WriteStartObject();
        w.WriteNumber("r", c.R);
        w.WriteNumber("g", c.G);
        w.WriteNumber("b", c.B);
        w.WriteNumber("a", c.A);
        w.WriteEndObject();
    }
}
