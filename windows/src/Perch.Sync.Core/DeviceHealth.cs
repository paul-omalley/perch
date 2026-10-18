using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Sync.Core;

// A port of the Mac's DeviceHealth.swift: battery trend and history, polling rate, key use counts, switch chatter and key heat.
// All pure: the feeds (a battery reading, a mouse report time, a key event) come from whoever can see the device.

public sealed record BatterySample(DateTimeOffset Date, int Percent, bool Charging = false);

public static class BatteryTrend
{
    public sealed record Estimate(double PercentPerHour, double HoursLeft, double HoursObserved)
    {
        public double DaysLeft => HoursLeft / 24;
    }

    /// <summary>The most recent stretch where the device was running down: after the last charge, ignoring a reading that wobbles up a point or two.</summary>
    public static List<BatterySample> DischargeRun(IEnumerable<BatterySample> samples)
    {
        var sorted = samples.OrderBy(s => s.Date).ToList();
        var run = new List<BatterySample>();
        for (var i = sorted.Count - 1; i >= 0; i--)
        {
            var s = sorted[i];
            if (s.Charging) break;
            if (run.Count > 0 && s.Percent < run[^1].Percent - 3) break;           // it was lower before: a charge happened in between
            run.Add(s);
        }
        run.Reverse();
        return run;
    }

    /// <summary>A least-squares estimate over the latest discharge run. Null with too little to go on (under two hours, or a drop of under two points).</summary>
    public static Estimate? EstimateFrom(IEnumerable<BatterySample> samples)
    {
        var run = DischargeRun(samples);
        if (run.Count < 3) return null;
        var first = run[0]; var last = run[^1];
        var hours = (last.Date - first.Date).TotalHours;
        if (hours < 2 || first.Percent - last.Percent < 2) return null;
        var xs = run.Select(s => (s.Date - first.Date).TotalHours).ToArray();
        var ys = run.Select(s => (double)s.Percent).ToArray();
        double n = run.Count, sx = xs.Sum(), sy = ys.Sum();
        var sxx = xs.Sum(x => x * x); var sxy = xs.Zip(ys, (x, y) => x * y).Sum();
        var denominator = n * sxx - sx * sx;
        if (denominator == 0) return null;
        var slope = (n * sxy - sx * sy) / denominator;
        if (slope >= -0.001) return null;
        return new Estimate(-slope, last.Percent / -slope, hours);
    }

    /// <summary>Whether a new reading is worth keeping: it differs from the last, or enough time has passed.</summary>
    public static bool ShouldKeep(BatterySample sample, BatterySample? last, TimeSpan? minimumGap = null)
    {
        if (last == null) return true;
        return sample.Percent != last.Percent || sample.Charging != last.Charging || (sample.Date - last.Date) >= (minimumGap ?? TimeSpan.FromMinutes(30));
    }

    /// <summary>"Running down by about 4% a day, so roughly 22 days left at that rate."</summary>
    public static string Describe(Estimate e)
    {
        var rate = e.PercentPerHour * 24;
        var left = e.HoursLeft >= 48 ? $"about {Math.Round(e.DaysLeft, MidpointRounding.AwayFromZero):0} days" : $"about {Math.Round(e.HoursLeft, MidpointRounding.AwayFromZero):0} hours";
        return $"Running down by about {rate.ToString(rate >= 10 ? "0" : "0.0", CultureInfo.InvariantCulture)}% a day, so roughly {left} left at that rate.";
    }
}

/// <summary>
/// A device's battery readings, one JSON line each, in a file of its own: <c>battery-&lt;device&gt;.jsonl</c>, lines like
/// <c>{"charging":false,"date":1800000000,"percent":80}</c> (the Mac's format). Any feature that learns a battery level can append
/// to the same file with <see cref="Record"/>; Health only reads.
/// </summary>
public sealed class BatteryStore
{
    public string Directory { get; }
    private readonly object gate = new();

    public BatteryStore(string directory) { Directory = directory; }

    public string FileFor(string deviceId)
    {
        var safe = new string(deviceId.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c).ToArray());
        return Path.Combine(Directory, $"battery-{safe}.jsonl");
    }

    public List<BatterySample> Samples(string deviceId)
    {
        var file = FileFor(deviceId);
        var list = new List<BatterySample>();
        try
        {
            if (!File.Exists(file)) return list;
            foreach (var line in File.ReadLines(file))
            {
                if (string.IsNullOrWhiteSpace(line)) continue;
                try
                {
                    var e = PerchJson.Parse(line);
                    if (e.Prop("date") is { ValueKind: JsonValueKind.Number } d && e.Int("percent") is { } pct)
                        list.Add(new BatterySample(DateTimeOffset.FromUnixTimeMilliseconds((long)Math.Round(d.GetDouble() * 1000)), pct, e.Prop("charging") is { ValueKind: JsonValueKind.True }));
                }
                catch (JsonException) { }
            }
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        return list;
    }

    public bool Record(BatterySample sample, string deviceId)
    {
        lock (gate)
        {
            if (!BatteryTrend.ShouldKeep(sample, Samples(deviceId).LastOrDefault())) return false;
            try
            {
                System.IO.Directory.CreateDirectory(Directory);
                var seconds = (sample.Date.ToUnixTimeMilliseconds() / 1000.0).ToString("0.###", CultureInfo.InvariantCulture);
                var line = $"{{\"charging\":{(sample.Charging ? "true" : "false")},\"date\":{seconds},\"percent\":{sample.Percent}}}";
                File.AppendAllText(FileFor(deviceId), line + "\n");
                return true;
            }
            catch (IOException) { return false; }
            catch (UnauthorizedAccessException) { return false; }
        }
    }
}

// ---- polling rate

public sealed record PollingResult(double Hertz, double MedianMilliseconds, double P99Milliseconds, double LateShare, int Reports);

public static class PollingStats
{
    /// <summary>
    /// From the arrival times of a device's reports (in nanoseconds) while it was being moved. A pause in the movement (a gap over
    /// <paramref name="pauseNanoseconds"/>) is left out. Null when there are too few reports to say.
    /// </summary>
    public static PollingResult? Analyse(IReadOnlyList<ulong> arrivals, ulong pauseNanoseconds = 50_000_000, int minimumGaps = 50)
    {
        if (arrivals.Count <= 1) return null;
        var sorted = arrivals.OrderBy(a => a).ToArray();
        var gaps = new List<double>();
        for (var i = 1; i < sorted.Length; i++)
        {
            var gap = sorted[i] - sorted[i - 1];
            if (gap > 0 && gap <= pauseNanoseconds) gaps.Add(gap);
        }
        if (gaps.Count < minimumGaps) return null;
        gaps.Sort();
        var median = gaps[gaps.Count / 2];
        var p99 = gaps[Math.Min(gaps.Count - 1, (int)(gaps.Count * 0.99))];
        var late = (double)gaps.Count(g => g > median * 1.5) / gaps.Count;
        return new PollingResult(1_000_000_000 / median, median / 1_000_000, p99 / 1_000_000, late, arrivals.Count);
    }
}

// ---- key use (counts only, never what was typed)

public sealed class KeyActivityDay
{
    public Dictionary<int, int> Presses { get; } = new();
    public Dictionary<int, int> Chatter { get; } = new();
}

/// <summary>Everything counted for one keyboard: how many times each key was pressed, per day. Never which came after which.</summary>
public sealed class KeyActivityLog
{
    public Dictionary<string, KeyActivityDay> Days { get; } = new(StringComparer.Ordinal);

    public static string DayKey(DateTimeOffset date, TimeZoneInfo? zone = null) =>
        TimeZoneInfo.ConvertTime(date, zone ?? TimeZoneInfo.Local).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    public void Record(int usage, bool chatter, DateTimeOffset on, TimeZoneInfo? zone = null)
    {
        var key = DayKey(on, zone);
        if (!Days.TryGetValue(key, out var day)) Days[key] = day = new KeyActivityDay();
        day.Presses[usage] = day.Presses.GetValueOrDefault(usage) + 1;
        if (chatter) day.Chatter[usage] = day.Chatter.GetValueOrDefault(usage) + 1;
    }

    public KeyActivityDay Totals(int? lastDays = null, DateTimeOffset? now = null, TimeZoneInfo? zone = null)
    {
        string? cutoff = lastDays.HasValue ? DayKey((now ?? DateTimeOffset.UtcNow).AddSeconds(-(lastDays.Value - 1) * 86_400.0), zone) : null;
        var total = new KeyActivityDay();
        foreach (var (key, day) in Days)
        {
            if (cutoff != null && string.CompareOrdinal(key, cutoff) < 0) continue;
            foreach (var (u, n) in day.Presses) total.Presses[u] = total.Presses.GetValueOrDefault(u) + n;
            foreach (var (u, n) in day.Chatter) total.Chatter[u] = total.Chatter.GetValueOrDefault(u) + n;
        }
        return total;
    }

    /// <summary>Drop days older than <paramref name="keepDays"/>.</summary>
    public void Prune(int keepDays = 120, DateTimeOffset? now = null, TimeZoneInfo? zone = null)
    {
        var cutoff = DayKey((now ?? DateTimeOffset.UtcNow).AddSeconds(-keepDays * 86_400.0), zone);
        foreach (var key in Days.Keys.Where(k => string.CompareOrdinal(k, cutoff) < 0).ToList()) Days.Remove(key);
    }

    /// <summary>The Mac's file shape: <c>{"days":{"2027-01-15":{"presses":{"4":120},"chatter":{}}}}</c>.</summary>
    public string ToJson()
    {
        var days = new JsonObject();
        foreach (var (key, day) in Days)
            days[key] = PerchJson.Obj(("presses", Counts(day.Presses)), ("chatter", Counts(day.Chatter)));
        return PerchJson.Write(PerchJson.Obj(("days", days)));
    }

    private static JsonObject Counts(Dictionary<int, int> d)
    {
        var o = new JsonObject();
        foreach (var (k, v) in d) o[k.ToString(CultureInfo.InvariantCulture)] = v;
        return o;
    }

    public static KeyActivityLog FromJson(string text)
    {
        var log = new KeyActivityLog();
        try
        {
            var root = PerchJson.Parse(text);
            if (root.Prop("days") is { ValueKind: JsonValueKind.Object } days)
                foreach (var d in days.EnumerateObject())
                {
                    var day = new KeyActivityDay();
                    Read(d.Value.Prop("presses"), day.Presses); Read(d.Value.Prop("chatter"), day.Chatter);
                    log.Days[d.Name] = day;
                }
        }
        catch (JsonException) { }
        return log;
    }

    private static void Read(JsonElement? e, Dictionary<int, int> into)
    {
        if (e is { ValueKind: JsonValueKind.Object } o)
            foreach (var p in o.EnumerateObject())
                if (int.TryParse(p.Name, NumberStyles.Integer, CultureInfo.InvariantCulture, out var usage) && p.Value.ValueKind == JsonValueKind.Number) into[usage] = (int)p.Value.GetDouble();
    }
}

/// <summary>Spots a switch that registers twice for one press: the key goes down again a few milliseconds after it came up. A held key's auto-repeat is not counted.</summary>
public sealed class ChatterDetector
{
    private readonly ulong windowNanoseconds;
    private readonly Dictionary<int, ulong> lastUp = new();
    private readonly HashSet<int> isDown = new();

    public ChatterDetector(double windowMilliseconds = 30) { windowNanoseconds = (ulong)(windowMilliseconds * 1_000_000); }

    /// <summary>Feed each key event in order. Returns true for a key-down that follows its own release too closely to be a real press.</summary>
    public bool Process(int usage, bool down, ulong time)
    {
        if (down)
        {
            if (isDown.Contains(usage)) return false;                       // already down: a repeat, not a new press
            isDown.Add(usage);
            return lastUp.TryGetValue(usage, out var up) && time >= up && time - up < windowNanoseconds;
        }
        isDown.Remove(usage);
        lastUp[usage] = time;
        return false;
    }
}

/// <summary>Which keys on the base layer produce which keyboard usage, so counts can be drawn on the board.</summary>
public static class KeyHeat
{
    /// <summary>The keyboard usage a keycode types when tapped (basic keys, and the tap side of a mod-tap, layer-tap or modified key).</summary>
    public static int? TapUsage(int code)
    {
        int basic;
        if (code is >= 0x0004 and <= 0x00E7) basic = code;
        else if (code is >= 0x0100 and <= 0x1FFF or >= 0x2000 and <= 0x3FFF or >= 0x4000 and <= 0x4FFF) basic = code & 0xFF;
        else return null;
        return basic is >= 0x04 and <= 0xE7 ? basic : null;
    }

    /// <summary>For each matrix position on a layer, how hot it is from 0 to 1, given counts by usage. A usage on several keys is split between them.</summary>
    public static Dictionary<int, double> Heat(IReadOnlyDictionary<int, int> presses, IReadOnlyList<int> codes, int layer, int rows, int cols)
    {
        var per = rows * cols;
        if (per <= 0 || (layer + 1) * per > codes.Count) return new Dictionary<int, double>();
        var positions = new Dictionary<int, List<int>>();
        for (var i = 0; i < per; i++)
            if (TapUsage(codes[layer * per + i]) is { } u) { if (!positions.TryGetValue(u, out var l)) positions[u] = l = new List<int>(); l.Add(i); }
        var raw = new Dictionary<int, double>();
        foreach (var (usage, count) in presses)
            if (positions.TryGetValue(usage, out var where))
                foreach (var p in where) raw[p] = raw.GetValueOrDefault(p) + (double)count / where.Count;
        if (raw.Count == 0) return new Dictionary<int, double>();
        var top = raw.Values.Max();
        return top > 0 ? raw.ToDictionary(e => e.Key, e => e.Value / top) : new Dictionary<int, double>();
    }

    /// <summary>Positions on a layer that type a key, and were not pressed at all.</summary>
    public static List<int> Unused(IReadOnlyDictionary<int, int> presses, IReadOnlyList<int> codes, int layer, int rows, int cols)
    {
        var per = rows * cols;
        if (per <= 0 || (layer + 1) * per > codes.Count) return new List<int>();
        return Enumerable.Range(0, per).Where(i => TapUsage(codes[layer * per + i]) is { } u && presses.GetValueOrDefault(u) == 0).ToList();
    }
}

/// <summary>
/// Turns what a keyboard's HID elements report into key presses and releases. A keyboard sends its keys either as one on/off element
/// per key (a bitmap), or as a small array of slots that each hold the usage of the key in them, where a slot going back to zero
/// means whatever it held was let go.
/// </summary>
public sealed class KeyEventDecoder
{
    private readonly Dictionary<string, int> slots = new();

    /// <summary>Returns null for anything that is not a key (rollover markers, an empty slot).</summary>
    public (int Usage, bool Down)? Decode(string slot, bool isArray, int usage, int reading)
    {
        var key = usage; var down = reading != 0;
        if (isArray)
        {
            if (reading != 0) { key = reading; slots[slot] = reading; }
            else if (slots.Remove(slot, out var held)) { key = held; down = false; }
            else return null;
        }
        return key is >= 0x04 and <= 0xE7 ? (key, down) : null;
    }
}
