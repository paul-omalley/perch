using System.Globalization;

namespace Perch.Sync.Core;

/// <summary>
/// Turns a keyboard's key down and up events into counts, as the Mac does: one key down is one press, and a down within 30 ms of that
/// key's own previous up is counted as a suspected double-type (switch chatter). Auto-repeat (a down while the key is already down) is
/// not a new press. Only totals per key per day are kept: never the order of keys, never text, never a time finer than the day.
/// Not thread-safe: the caller serialises access.
/// </summary>
public sealed class KeyUseCounter
{
    private readonly ChatterDetector detector;
    private readonly HashSet<int> held = new();

    public KeyActivityLog Log { get; }
    /// <summary>Whether anything was counted since the log was last saved.</summary>
    public bool Dirty { get; set; }

    public KeyUseCounter(KeyActivityLog? log = null, double chatterMilliseconds = 30)
    {
        Log = log ?? new KeyActivityLog();
        detector = new ChatterDetector(chatterMilliseconds);
    }

    /// <summary>Feed each event in order. <paramref name="timeNanoseconds"/> is only for telling a bounce from a press; <paramref name="now"/> picks the day.</summary>
    public void Feed(int usage, bool down, ulong timeNanoseconds, DateTimeOffset now, TimeZoneInfo? zone = null)
    {
        if (usage is < 0x04 or > 0xE7) return;                     // not a key (rollover markers and the like)
        if (down)
        {
            if (!held.Add(usage)) return;                           // already down: auto-repeat, not a new press
            var bounced = detector.Process(usage, true, timeNanoseconds);
            Log.Record(usage, bounced, now, zone);
            Dirty = true;
        }
        else
        {
            held.Remove(usage);
            detector.Process(usage, false, timeNanoseconds);
        }
    }

    /// <summary>Forget everything counted so far.</summary>
    public void Reset()
    {
        Log.Days.Clear(); held.Clear(); Dirty = true;
    }
}

/// <summary>Key counts on disk: <c>keys-&lt;device&gt;.json</c> in the health folder, in the Mac's shape (<see cref="KeyActivityLog.ToJson"/>).</summary>
public sealed class KeyActivityStore
{
    public const int KeepDays = 120;
    private readonly string folder;

    public KeyActivityStore(string folder) { this.folder = folder; }

    public string FileFor(string deviceId)
    {
        var safe = new string(deviceId.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c).ToArray());
        return Path.Combine(folder, $"keys-{safe}.json");
    }

    public KeyActivityLog Load(string deviceId)
    {
        try
        {
            var file = FileFor(deviceId);
            if (File.Exists(file)) return KeyActivityLog.FromJson(File.ReadAllText(file));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return new KeyActivityLog();
    }

    /// <summary>Prunes to <see cref="KeepDays"/> days, then writes the file whole. False if it could not be written.</summary>
    public bool Save(string deviceId, KeyActivityLog log, DateTimeOffset? now = null, TimeZoneInfo? zone = null)
    {
        try
        {
            log.Prune(KeepDays, now, zone);
            Directory.CreateDirectory(folder);
            var file = FileFor(deviceId);
            var temp = file + ".tmp";
            File.WriteAllText(temp, log.ToJson());
            File.Move(temp, file, true);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    public void Delete(string deviceId)
    {
        try { File.Delete(FileFor(deviceId)); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}

/// <summary>Collects the arrival times of each mouse's movement reports for the report-rate test. Only times are kept, never the movement.</summary>
public sealed class PollingCollector
{
    private readonly Dictionary<string, List<ulong>> arrivals = new(StringComparer.Ordinal);
    private readonly int limitPerMouse;
    public int EventsHeard { get; private set; }

    public PollingCollector(int limitPerMouse = 20_000) { this.limitPerMouse = limitPerMouse; }

    public void Add(string? kind, ulong nowNanoseconds)
    {
        EventsHeard++;
        var key = kind ?? "";
        if (!arrivals.TryGetValue(key, out var list)) arrivals[key] = list = new List<ulong>();
        if (list.Count < limitPerMouse) list.Add(nowNanoseconds);
    }

    public sealed record Heard(string Kind, PollingResult? Result, int Reports);

    /// <summary>Each mouse heard, the busiest first.</summary>
    public List<Heard> Results() =>
        arrivals.Select(e => new Heard(e.Key, PollingStats.Analyse(e.Value), e.Value.Count)).OrderByDescending(r => r.Reports).ThenBy(r => r.Kind, StringComparer.Ordinal).ToList();
}
