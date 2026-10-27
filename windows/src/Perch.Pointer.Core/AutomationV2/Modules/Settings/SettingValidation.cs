using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>What is wrong with a value: <see cref="Failure.Problem"/> objects.</summary>
public sealed class SettingProblems
{
    public List<JsonObject> List { get; }
    public SettingProblems(IEnumerable<JsonObject> list) { List = list.ToList(); }
    public JsonObject? First => List.FirstOrDefault();
}

/// <summary>The result of checking a value: the value tidied, or the problems.</summary>
public readonly record struct Checked(JsonNode? Value, SettingProblems? Problems)
{
    public bool Ok => Problems == null;
    public static Checked Good(JsonNode? v) => new(v, null);
    public static Checked Bad(params JsonObject[] problems) => new(null, new SettingProblems(problems));
}

/// <summary>Checking a value against its descriptor, exactly as strictly on both platforms (docs/cli-api-v2.md section 8.3). Pure. The Swift twin is SettingValidation.swift.</summary>
public static class SettingValidation
{
    public static Checked Check(SettingDescriptor d, JsonNode? value, string path = "value")
    {
        if (value == null) return d.IsNullable ? Checked.Good(null) : Checked.Bad(Failure.Problem(path, "not-null", $"{d.Key} cannot be empty."));
        switch (d.Type)
        {
            case "bool":
                return Jx.Bool(value) != null ? Checked.Good(value) : Checked.Bad(WrongType(d, path, "true or false"));
            case "int": case "number": case "duration-ms":
                return Number(d, value, path, d.Type != "number");
            case "string":
            {
                if (Jx.Str(value) is not { } s) return Checked.Bad(WrongType(d, path, "text"));
                if (d.MaxLength is { } m && new StringInfo(s).LengthInTextElements > m) return Checked.Bad(Failure.Problem(path, "too-long", $"{d.Key} is at most {m} characters.", max: m));
                return Checked.Good(value);
            }
            case "enum":
            {
                if (Jx.Str(value) is not { } s) return Checked.Bad(WrongType(d, path, "text"));
                return d.EnumNames.Contains(s) ? Checked.Good(value) : Checked.Bad(NotAllowed(d, path));
            }
            case "color":
            {
                if (Jx.Str(value) is not { } s) return Checked.Bad(WrongType(d, path, "a colour such as #FFCC00"));
                return Colour.FromHex(s) is { } c ? Checked.Good(JsonValue.Create(c.Hex)) : Checked.Bad(Failure.Problem(path, "not-a-colour", $"{d.Key} is a colour written #RRGGBB or #RRGGBBAA."));
            }
            case "list": return List(d, value, path);
            default: return Checked.Good(value);
        }
    }

    private static JsonObject WrongType(SettingDescriptor d, string path, string expected) => Failure.Problem(path, "wrong-type", $"{d.Key} must be {expected}.");

    private static JsonObject NotAllowed(SettingDescriptor d, string path) =>
        Failure.Problem(path, "not-allowed", $"{d.Key} must be one of {string.Join(", ", d.EnumNames)}.", Jx.Strings(d.EnumNames));

    private static Checked Number(SettingDescriptor d, JsonNode value, string path, bool integer)
    {
        if (Jx.Num(value) is not { } n || double.IsNaN(n) || double.IsInfinity(n)) return Checked.Bad(WrongType(d, path, integer ? "a whole number" : "a number"));
        if (integer && n != Math.Floor(n)) return Checked.Bad(WrongType(d, path, "a whole number"));
        if (d.Min is { } lo && n < lo - 1e-9) return Checked.Bad(Range(d, path));
        if (d.Max is { } hi && n > hi + 1e-9) return Checked.Bad(Range(d, path));
        if (d.Allowed is { } allowed && !allowed.Contains(n))
            return Checked.Bad(Failure.Problem(path, "not-allowed", $"{d.Key} must be one of {string.Join(", ", allowed.Select(Jx.Fmt))}.", Jx.Strings(allowed.Select(Jx.Fmt))));
        // A step is the control's granularity, not a rule, except where the device itself only takes steps (a resolution in hundreds).
        if (d.IsHardwareWrite && d.Step is { } step && step > 0)
        {
            var lo2 = d.Min ?? 0; var k = (n - lo2) / step;
            if (Math.Abs(k - Math.Round(k)) > 1e-6) return Checked.Bad(Failure.Problem(path, "not-a-step", $"{d.Key} goes in steps of {Jx.Fmt(step)} from {Jx.Fmt(lo2)}.", min: lo2, max: d.Max));
        }
        return Checked.Good(Jx.Number(n));
    }

    private static JsonObject Range(SettingDescriptor d, string path)
    {
        string words;
        if (d.Min is { } lo && d.Max is { } hi) words = $"between {Jx.Fmt(lo)} and {Jx.Fmt(hi)}";
        else if (d.Min is { } l2) words = $"at least {Jx.Fmt(l2)}";
        else words = $"at most {(d.Max is { } h2 ? Jx.Fmt(h2) : "")}";
        return Failure.Problem(path, "out-of-range", $"{d.Key} must be {words}.", min: d.Min, max: d.Max);
    }

    private static Checked List(SettingDescriptor d, JsonNode value, string path)
    {
        if (value is not JsonArray items) return Checked.Bad(WrongType(d, path, "a list"));
        if (d.MinItems is { } lo && items.Count < lo)
            return Checked.Bad(Failure.Problem(path, "too-few", $"{d.Key} needs {(lo == d.MaxItems ? "exactly " + lo : "at least " + lo)} values.", min: lo, max: d.MaxItems));
        if (d.MaxItems is { } hi && items.Count > hi)
            return Checked.Bad(Failure.Problem(path, "too-many", $"{d.Key} takes {(d.MinItems == d.MaxItems ? "exactly" : "at most")} {hi} values.", min: d.MinItems, max: hi));
        var outList = new List<JsonNode?>(); var problems = new List<JsonObject>();
        for (var i = 0; i < items.Count; i++)
        {
            var p = $"{path}[{i}]"; var item = items[i];
            switch (d.ItemType ?? "string")
            {
                case "int": case "number":
                {
                    var r = Number(d, item ?? JsonValue.Create(""), p, d.ItemType == "int");
                    if (r.Ok) outList.Add(r.Value); else problems.AddRange(r.Problems!.List);
                    break;
                }
                case "enum":
                {
                    if (Jx.Str(item) is not { } s) { problems.Add(WrongType(d, p, "text")); break; }
                    if (!d.EnumNames.Contains(s)) { problems.Add(NotAllowed(d, p)); break; }
                    if (outList.Any(x => Jx.Str(x) == s)) { problems.Add(Failure.Problem(p, "repeated", $"{d.Key} lists {s} more than once.")); break; }
                    outList.Add(item!.DeepClone());
                    break;
                }
                default:
                    if (Jx.Str(item) == null) problems.Add(WrongType(d, p, "text")); else outList.Add(item!.DeepClone());
                    break;
            }
        }
        return problems.Count == 0 ? Checked.Good(new JsonArray(outList.ToArray())) : Checked.Bad(problems.ToArray());
    }

    // ---- text from a terminal

    /// <summary>Reads a typed value from text (perch setting set ring.size 64): on and off for a bool, a number, an enum member in any case, a colour, a comma separated list, and null or unset for a key that can be unset.</summary>
    public static JsonNode? Coerce(SettingDescriptor d, string raw)
    {
        var t = raw.Trim();
        if (d.IsNullable && (t.Equals("null", StringComparison.OrdinalIgnoreCase) || t.Equals("unset", StringComparison.OrdinalIgnoreCase))) return null;
        switch (d.Type)
        {
            case "bool": return Automation.ParseBool(t) is { } b ? JsonValue.Create(b) : JsonValue.Create(raw);
            case "int": case "number": case "duration-ms":
                return double.TryParse(t, NumberStyles.Float, CultureInfo.InvariantCulture, out var n) ? Jx.Number(n) : JsonValue.Create(raw);
            case "enum": return JsonValue.Create(d.EnumNames.FirstOrDefault(e => e.Equals(t, StringComparison.OrdinalIgnoreCase)) ?? t);
            case "color": return JsonValue.Create(t);
            case "string": return JsonValue.Create(raw);
            default:
                if (t.StartsWith('[')) { try { return JsonNode.Parse(t); } catch (System.Text.Json.JsonException) { } }
                if (t.Length == 0) return new JsonArray();
                var parts = t.Split(',').Select(p => p.Trim()).ToList();
                return (d.ItemType ?? "string") switch
                {
                    "int" or "number" => new JsonArray(parts.Select(p => double.TryParse(p, NumberStyles.Float, CultureInfo.InvariantCulture, out var x) ? Jx.Number(x) : (JsonNode?)JsonValue.Create(p)).ToArray()),
                    "enum" => new JsonArray(parts.Select(p => (JsonNode?)JsonValue.Create(d.EnumNames.FirstOrDefault(e => e.Equals(p, StringComparison.OrdinalIgnoreCase)) ?? p)).ToArray()),
                    _ => new JsonArray(parts.Select(p => (JsonNode?)JsonValue.Create(p)).ToArray()),
                };
        }
    }

    /// <summary>The legacy spellings of the original keys that differ from the model's own (scroll.direction system, focus-dim.mode allWindows).</summary>
    public static JsonNode? LegacyValue(string key, JsonNode? value)
    {
        if (Jx.Str(value) is not { } s) return value;
        return (key, s.ToLowerInvariant()) switch
        {
            ("sharedWheel.scrollDirection", "system") => JsonValue.Create("followSystem"),
            ("desktop.dimMode", "allwindows") => JsonValue.Create("allWindowsOfActiveApp"),
            _ => value,
        };
    }
}

/// <summary>A colour as the config stores it (red, green, blue and alpha from 0 to 1) and as the API writes it (#RRGGBB, or #RRGGBBAA when not opaque). Rounds half away from zero, as the Mac does.</summary>
public readonly record struct Colour(double R, double G, double B, double A = 1)
{
    public static Colour? FromHex(string hex)
    {
        var t = hex.Trim();
        if (!t.StartsWith('#')) return null;
        t = t[1..];
        if (t.Length != 6 && t.Length != 8) return null;
        if (!t.All(c => Uri.IsHexDigit(c))) return null;
        var v = Convert.ToUInt64(t, 16);
        return t.Length == 6 ? new Colour(((v >> 16) & 255) / 255.0, ((v >> 8) & 255) / 255.0, (v & 255) / 255.0)
                             : new Colour(((v >> 24) & 255) / 255.0, ((v >> 16) & 255) / 255.0, ((v >> 8) & 255) / 255.0, (v & 255) / 255.0);
    }

    public static Colour? FromJson(JsonNode? j) =>
        j is JsonObject o && Jx.Num(o["r"]) is { } r && Jx.Num(o["g"]) is { } g && Jx.Num(o["b"]) is { } b ? new Colour(r, g, b, Jx.Num(o["a"]) ?? 1) : null;

    private static int Byte(double x) => Math.Clamp((int)Math.Round(x * 255, MidpointRounding.AwayFromZero), 0, 255);

    public string Hex
    {
        get
        {
            var rgb = $"#{Byte(R):X2}{Byte(G):X2}{Byte(B):X2}";
            return Byte(A) == 255 ? rgb : rgb + Byte(A).ToString("X2");
        }
    }

    public JsonObject ToJson() => new() { ["r"] = R, ["g"] = G, ["b"] = B, ["a"] = A };
}
