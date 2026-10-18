using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Sync.Core;

/// <summary>
/// JSON the way the Mac app writes and reads it, so files can travel between the two. The Mac uses Swift's JSONEncoder with
/// pretty printing, sorted keys, "/" escaped as "\/", and dates as ISO 8601 to the second (always with a trailing Z, never with
/// fractions: Swift will not read them). Values are kept as <see cref="JsonElement"/> so nothing in them is ever reinterpreted.
/// </summary>
public static class PerchJson
{
    private static readonly JsonDocumentOptions ReadOptions = new() { AllowTrailingCommas = true, CommentHandling = JsonCommentHandling.Skip, MaxDepth = 64 };

    public static JsonElement Parse(string text)
    {
        using var d = JsonDocument.Parse(text, ReadOptions);
        return d.RootElement.Clone();
    }

    public static JsonElement Parse(ReadOnlyMemory<byte> bytes)
    {
        using var d = JsonDocument.Parse(bytes, ReadOptions);
        return d.RootElement.Clone();
    }

    public static bool TryParse(ReadOnlyMemory<byte> bytes, out JsonElement element)
    {
        try { element = Parse(bytes); return true; }
        catch (JsonException) { element = default; return false; }
    }

    /// <summary>Any tree (or object) as an element.</summary>
    public static JsonElement ToElement(JsonNode? node) => JsonSerializer.SerializeToElement(node);

    public static JsonElement Null => Parse("null");

    // ---- comparing

    /// <summary>Structural equality as the Mac sees it: numbers compare as doubles, objects ignore key order.</summary>
    public static bool DeepEquals(JsonElement a, JsonElement b)
    {
        if (a.ValueKind != b.ValueKind)
        {
            var aBool = a.ValueKind is JsonValueKind.True or JsonValueKind.False;
            var bBool = b.ValueKind is JsonValueKind.True or JsonValueKind.False;
            return aBool && bBool && a.ValueKind == b.ValueKind;
        }
        switch (a.ValueKind)
        {
            case JsonValueKind.Number:
                return a.TryGetDouble(out var x) && b.TryGetDouble(out var y) ? x == y : a.GetRawText() == b.GetRawText();
            case JsonValueKind.String:
                return string.Equals(a.GetString(), b.GetString(), StringComparison.Ordinal);
            case JsonValueKind.Array:
                if (a.GetArrayLength() != b.GetArrayLength()) return false;
                using (var ea = a.EnumerateArray().GetEnumerator())
                using (var eb = b.EnumerateArray().GetEnumerator())
                {
                    while (ea.MoveNext() && eb.MoveNext()) if (!DeepEquals(ea.Current, eb.Current)) return false;
                }
                return true;
            case JsonValueKind.Object:
                var pa = a.EnumerateObject().ToList();
                var pb = b.EnumerateObject().ToDictionary(p => p.Name, p => p.Value, StringComparer.Ordinal);
                if (pa.Count != pb.Count) return false;
                foreach (var p in pa)
                    if (!pb.TryGetValue(p.Name, out var other) || !DeepEquals(p.Value, other)) return false;
                return true;
            default:
                return true;      // true/true, false/false, null/null
        }
    }

    public static bool DeepEquals(JsonElement? a, JsonElement? b) =>
        a.HasValue && b.HasValue ? DeepEquals(a.Value, b.Value) : !a.HasValue && !b.HasValue;

    /// <summary>Whether two item sets hold the same keys with the same values.</summary>
    public static bool SameItems(IReadOnlyDictionary<string, JsonElement> a, IReadOnlyDictionary<string, JsonElement> b)
    {
        if (a.Count != b.Count) return false;
        foreach (var (k, v) in a)
            if (!b.TryGetValue(k, out var o) || !DeepEquals(v, o)) return false;
        return true;
    }

    public static Dictionary<string, JsonElement> CopyItems(IEnumerable<KeyValuePair<string, JsonElement>> items)
    {
        var d = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var (k, v) in items) d[k] = v.Clone();
        return d;
    }

    // ---- dates

    /// <summary>"2026-10-17T09:30:42Z": whole seconds, UTC. This is the only date shape the Mac will read.</summary>
    public static string FormatDate(DateTimeOffset date) =>
        date.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    public static DateTimeOffset FloorToSecond(DateTimeOffset date) =>
        DateTimeOffset.FromUnixTimeSeconds(date.ToUnixTimeSeconds());

    public static bool TryParseDate(string? text, out DateTimeOffset date)
    {
        date = default;
        if (string.IsNullOrWhiteSpace(text)) return false;
        return DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out date);
    }

    // ---- reading fields

    public static string? Str(this JsonElement o, string name) =>
        o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    public static int? Int(this JsonElement o, string name) =>
        o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) ? (int)d : null;

    public static JsonElement? Prop(this JsonElement o, string name) =>
        o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out var v) ? v : null;

    // ---- writing, in Swift's pretty-printed shape

    /// <summary>Text exactly as Swift's JSONEncoder would print it with .prettyPrinted and .sortedKeys.</summary>
    public static string Write(JsonElement value)
    {
        var sb = new StringBuilder();
        WriteValue(sb, value, 0);
        return sb.ToString();
    }

    public static byte[] WriteBytes(JsonElement value) => new UTF8Encoding(false).GetBytes(Write(value));

    public static string Write(JsonNode? node) => Write(ToElement(node));

    private static void Indent(StringBuilder sb, int level) => sb.Append(' ', level * 2);

    private static void WriteValue(StringBuilder sb, JsonElement v, int level)
    {
        switch (v.ValueKind)
        {
            case JsonValueKind.Object:
            {
                var props = v.EnumerateObject().OrderBy(p => p.Name, StringComparer.Ordinal).ToList();
                if (props.Count == 0) { sb.Append("{\n\n"); Indent(sb, level); sb.Append('}'); return; }
                sb.Append("{\n");
                for (var i = 0; i < props.Count; i++)
                {
                    Indent(sb, level + 1);
                    WriteString(sb, props[i].Name);
                    sb.Append(" : ");
                    WriteValue(sb, props[i].Value, level + 1);
                    sb.Append(i < props.Count - 1 ? ",\n" : "\n");
                }
                Indent(sb, level); sb.Append('}');
                return;
            }
            case JsonValueKind.Array:
            {
                var n = v.GetArrayLength();
                if (n == 0) { sb.Append("[\n\n"); Indent(sb, level); sb.Append(']'); return; }
                sb.Append("[\n");
                var i = 0;
                foreach (var e in v.EnumerateArray())
                {
                    Indent(sb, level + 1);
                    WriteValue(sb, e, level + 1);
                    sb.Append(++i < n ? ",\n" : "\n");
                }
                Indent(sb, level); sb.Append(']');
                return;
            }
            case JsonValueKind.String: WriteString(sb, v.GetString() ?? ""); return;
            case JsonValueKind.Number: sb.Append(v.GetRawText()); return;
            case JsonValueKind.True: sb.Append("true"); return;
            case JsonValueKind.False: sb.Append("false"); return;
            default: sb.Append("null"); return;
        }
    }

    private static void WriteString(StringBuilder sb, string s)
    {
        sb.Append('"');
        foreach (var c in s)
        {
            switch (c)
            {
                case '"': sb.Append("\\\""); break;
                case '\\': sb.Append("\\\\"); break;
                case '/': sb.Append("\\/"); break;
                case '\b': sb.Append("\\b"); break;
                case '\f': sb.Append("\\f"); break;
                case '\n': sb.Append("\\n"); break;
                case '\r': sb.Append("\\r"); break;
                case '\t': sb.Append("\\t"); break;
                default:
                    if (c < 0x20) sb.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                    else sb.Append(c);
                    break;
            }
        }
        sb.Append('"');
    }

    // ---- building

    public static JsonObject Obj(params (string Key, JsonNode? Value)[] members)
    {
        var o = new JsonObject();
        foreach (var (k, v) in members) o[k] = v;
        return o;
    }

    public static JsonNode? Node(JsonElement e) => JsonNode.Parse(e.GetRawText());

    public static JsonObject ItemsObject(IReadOnlyDictionary<string, JsonElement> items)
    {
        var o = new JsonObject();
        foreach (var (k, v) in items) o[k] = Node(v);
        return o;
    }
}
