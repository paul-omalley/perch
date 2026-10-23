using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// Mirror's picture quality: the resolution and the frame rate the camera is asked for. The settings (shared with the Mac as "quality" and "frameRate") hold what the
// person wants; CameraFormatChoice picks the nearest thing the camera really offers and says so in plain words. All pure, so it is tested with made-up camera format lists.

/// <summary>The resolution Mirror asks the camera for. Auto is what Mirror always did: about 720p, the best frame rate.</summary>
[JsonConverter(typeof(MirrorQualityConverter))]
public enum MirrorQuality { Auto, P480, P720, P1080, P2160 }

/// <summary>Reads "auto", "480p", "720p", "1080p" and "2160p" (and a few ways of writing them) and writes them back. Anything it does not know, or a value of the wrong kind, is Auto, so a file from another version still opens.</summary>
public sealed class MirrorQualityConverter : JsonConverter<MirrorQuality>
{
    public static MirrorQuality Parse(string? text)
    {
        switch ((text ?? "").Trim().ToLowerInvariant().Replace(" ", ""))
        {
            case "480p": case "480": return MirrorQuality.P480;
            case "720p": case "720": return MirrorQuality.P720;
            case "1080p": case "1080": return MirrorQuality.P1080;
            case "2160p": case "2160": case "4k": return MirrorQuality.P2160;
            default: return MirrorQuality.Auto;
        }
    }

    public static string Name(MirrorQuality q) => q switch
    {
        MirrorQuality.P480 => "480p", MirrorQuality.P720 => "720p", MirrorQuality.P1080 => "1080p", MirrorQuality.P2160 => "2160p", _ => "auto",
    };

    public override MirrorQuality Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType == JsonTokenType.String) return Parse(reader.GetString());
        if (reader.TokenType is JsonTokenType.StartObject or JsonTokenType.StartArray) reader.Skip();
        return MirrorQuality.Auto;
    }

    public override void Write(Utf8JsonWriter writer, MirrorQuality value, JsonSerializerOptions options) => writer.WriteStringValue(Name(value));
}

/// <summary>Reads a frame rate as a whole number, whatever way it was written (30, 30.0, "30"); anything else is 0 (automatic).</summary>
public sealed class FrameRateConverter : JsonConverter<int>
{
    public override int Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        switch (reader.TokenType)
        {
            case JsonTokenType.Number:
                if (reader.TryGetInt32(out var i)) return Math.Max(i, 0);
                return reader.TryGetDouble(out var d) && d is > 0 and < 1e6 ? (int)Math.Round(d) : 0;
            case JsonTokenType.String:
                return double.TryParse(reader.GetString(), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var s) && s is > 0 and < 1e6 ? (int)Math.Round(s) : 0;
            case JsonTokenType.StartObject:
            case JsonTokenType.StartArray:
                reader.Skip();
                return 0;
            default:
                return 0;
        }
    }

    public override void Write(Utf8JsonWriter writer, int value, JsonSerializerOptions options) => writer.WriteNumberValue(value);
}

/// <summary>One picture size and rate a camera can make.</summary>
public sealed record CameraFormat(int Width, int Height, double FrameRate, string Subtype = "");

/// <summary>What was chosen for a request, and what to tell the person about it.</summary>
public sealed record CameraPick(CameraFormat Format, string Description, bool Adjusted);

public static class CameraFormatChoice
{
    /// <summary>The frame rates Mirror offers (0 in the settings means automatic).</summary>
    public static readonly int[] FrameRates = { 24, 25, 30, 60 };

    private const double SameRate = 0.5;           // 29.97 is 30, 23.976 is 24, 59.94 is 60

    public static int Height(MirrorQuality q) => q switch { MirrorQuality.P480 => 480, MirrorQuality.P1080 => 1080, MirrorQuality.P2160 => 2160, _ => 720 };

    /// <summary>The words for a quality: "Automatic", "480p", "720p", "1080p", "4K".</summary>
    public static string Title(MirrorQuality q) => q == MirrorQuality.Auto ? "Automatic" : HeightLabel(Height(q));

    public static string HeightLabel(int height) => height == 2160 ? "4K" : height + "p";

    public static string RateText(double fps)
    {
        var whole = Math.Round(fps);
        return Math.Abs(fps - whole) < 0.1 ? whole.ToString("0") : fps.ToString("0.#", System.Globalization.CultureInfo.InvariantCulture);
    }

    /// <summary>Landscape pictures only: a camera with portrait formats (the Insta360 Link) must never be turned on its side.</summary>
    public static bool IsLandscape(CameraFormat f) => f.Width > f.Height && f.Height > 0 && f.FrameRate > 0;

    /// <summary>Pick the format to ask the camera for. Null when the camera has nothing Mirror can use (then the camera keeps its own choice).
    /// Auto with no frame rate is exactly what Mirror has always done. Otherwise: the height nearest the request (exactly it, else the nearest lower, else the nearest higher), then the frame rate nearest the request at that height (the same order).</summary>
    public static CameraPick? Pick(IReadOnlyList<CameraFormat> formats, MirrorQuality quality, int frameRate)
    {
        var landscape = formats.Where(IsLandscape).ToList();
        if (landscape.Count == 0) return null;

        if (quality == MirrorQuality.Auto)
        {
            var pool = landscape.Where(f => f.Width <= 1920).ToList();
            if (pool.Count == 0) return null;
            var best = pool.OrderBy(f => Math.Abs(f.Height - 720)).ThenByDescending(f => f.FrameRate).First();
            if (frameRate <= 0) return new CameraPick(best, $"Using {HeightLabel(best.Height)} at {RateText(best.FrameRate)} fps (automatic)", false);
            return AtHeight(pool, best.Height, frameRate, null, false, "(automatic)");
        }

        var target = Height(quality);
        var heights = landscape.Select(f => f.Height).Distinct().ToList();
        int chosen;
        if (heights.Contains(target)) chosen = target;
        else
        {
            var lower = heights.Where(h => h < target).ToList();
            chosen = lower.Count > 0 ? lower.Max() : heights.Min();         // the nearest lower, else (nothing lower) the nearest higher
        }
        var qualityMissing = chosen != target ? $"This camera has no {Title(quality)}" : null;
        return AtHeight(landscape, chosen, frameRate, qualityMissing, qualityMissing != null, "");
    }

    private static CameraPick AtHeight(List<CameraFormat> pool, int height, int frameRate, string? qualityMissing, bool adjustedQuality, string suffix)
    {
        var here = pool.Where(f => f.Height == height).ToList();
        CameraFormat pick;
        var rateMissing = false;
        if (frameRate <= 0) pick = Best(here, here.Max(f => f.FrameRate));
        else
        {
            var exact = here.Where(f => Math.Abs(f.FrameRate - frameRate) < SameRate).ToList();
            if (exact.Count > 0) pick = Best(exact, exact.Max(f => f.FrameRate));
            else
            {
                rateMissing = true;
                var lower = here.Where(f => f.FrameRate < frameRate).ToList();
                var rates = lower.Count > 0 ? lower : here.Where(f => f.FrameRate > frameRate).ToList();
                var rate = lower.Count > 0 ? rates.Max(f => f.FrameRate) : rates.Min(f => f.FrameRate);
                pick = Best(rates, rate);
            }
        }
        var label = HeightLabel(pick.Height);
        var fps = RateText(pick.FrameRate);
        string text;
        if (qualityMissing != null) text = $"{qualityMissing}: using {label} at {fps} fps";
        else if (rateMissing) text = $"This camera cannot do {frameRate} fps at {label}: using {fps} fps";
        else text = $"Using {label} at {fps} fps" + (suffix.Length > 0 ? " " + suffix : "");
        return new CameraPick(pick, text, adjustedQuality || rateMissing);
    }

    /// <summary>Of the formats at one rate, the widest, and among those the kind Mirror reads itself (NV12, then YUY2) before the ones Windows has to convert.</summary>
    private static CameraFormat Best(List<CameraFormat> formats, double rate)
        => formats.Where(f => Math.Abs(f.FrameRate - rate) < 0.001).OrderByDescending(f => f.Width).ThenBy(f => SubtypeRank(f.Subtype)).First();

    private static int SubtypeRank(string subtype) => subtype.ToUpperInvariant() switch { "NV12" => 0, "YUY2" => 1, _ => 2 };

    /// <summary>The qualities to offer for a camera: Auto, and each of 480p, 720p, 1080p and 4K the camera makes (landscape). Auto only when nothing is known.</summary>
    public static IReadOnlyList<MirrorQuality> AvailableQualities(IReadOnlyList<CameraFormat>? formats)
    {
        var list = new List<MirrorQuality> { MirrorQuality.Auto };
        if (formats == null) return list;
        var heights = formats.Where(IsLandscape).Select(f => f.Height).ToHashSet();
        foreach (var q in new[] { MirrorQuality.P480, MirrorQuality.P720, MirrorQuality.P1080, MirrorQuality.P2160 })
            if (heights.Contains(Height(q))) list.Add(q);
        return list;
    }

    /// <summary>The frame rates (of 24, 25, 30 and 60) the camera makes at the size the quality gives. Empty when nothing is known.</summary>
    public static IReadOnlyList<int> AvailableFrameRates(IReadOnlyList<CameraFormat>? formats, MirrorQuality quality)
    {
        if (formats == null || Pick(formats, quality, 0) is not { } pick) return Array.Empty<int>();
        var here = formats.Where(f => IsLandscape(f) && f.Height == pick.Format.Height && (quality != MirrorQuality.Auto || f.Width <= 1920)).ToList();
        return FrameRates.Where(r => here.Any(f => Math.Abs(f.FrameRate - r) < SameRate)).ToList();
    }

    /// <summary>A frame rate setting as the Mac and Windows both allow it: 0 (automatic) or the nearest of 24, 25, 30 and 60.</summary>
    public static int ClampFrameRate(int value)
    {
        if (value <= 0) return 0;
        return FrameRates.OrderBy(r => Math.Abs(r - value)).ThenBy(r => r).First();
    }
}

/// <summary>The formats each camera was last seen to make, kept on disk so the pickers can list what a camera supports before Mirror has been turned on this time (reading them needs the camera to be on).</summary>
public static class CameraFormatCache
{
    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true };

    public static string Encode(IReadOnlyDictionary<string, IReadOnlyList<CameraFormat>> cameras)
        => JsonSerializer.Serialize(cameras.ToDictionary(c => c.Key, c => c.Value.Where(IsSane).ToList()), Options);

    /// <summary>Whatever the file holds; a missing, empty or damaged file is no cameras.</summary>
    public static Dictionary<string, IReadOnlyList<CameraFormat>> Decode(string? text)
    {
        var result = new Dictionary<string, IReadOnlyList<CameraFormat>>();
        if (string.IsNullOrWhiteSpace(text)) return result;
        try
        {
            var read = JsonSerializer.Deserialize<Dictionary<string, List<CameraFormat>>>(text);
            if (read == null) return result;
            foreach (var (id, formats) in read)
                if (formats != null) result[id] = formats.Where(f => f != null && IsSane(f)).ToList();
        }
        catch (JsonException) { }
        catch (NotSupportedException) { }
        return result;
    }

    private static bool IsSane(CameraFormat f) => f.Width is > 0 and < 20000 && f.Height is > 0 and < 20000 && f.FrameRate is > 0 and < 1000;
}
