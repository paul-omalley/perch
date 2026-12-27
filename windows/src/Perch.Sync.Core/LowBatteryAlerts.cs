using System.Text.Json;

namespace Perch.Sync.Core;

/// <summary>
/// The opt-in low-battery notice, once at 20% and once at 10% until the device has charged. The switch and what has already been
/// said are kept per PC in the health folder.
/// </summary>
public static class LowBatteryAlerts
{
    public const int Low = 20, VeryLow = 10, Recovered = 30;

    private sealed class State { public bool Enabled { get; set; } public Dictionary<string, int> Warned { get; set; } = new(); }

    private static readonly object gate = new();

    private static string PathIn(string folder) => Path.Combine(folder, "low-battery.json");

    private static State Load(string folder)
    {
        try { return JsonSerializer.Deserialize<State>(File.ReadAllText(PathIn(folder))) ?? new(); }
        catch { return new(); }
    }

    private static void Save(string folder, State state)
    {
        try { Directory.CreateDirectory(folder); File.WriteAllText(PathIn(folder), JsonSerializer.Serialize(state)); }
        catch { /* a notice that repeats is better than a crash */ }
    }

    public static bool Enabled(string folder) { lock (gate) return Load(folder).Enabled; }

    public static void SetEnabled(string folder, bool on)
    {
        lock (gate) { var s = Load(folder); s.Enabled = on; s.Warned.Clear(); Save(folder, s); }
    }

    /// <summary>The level to remember and whether to say something now. <paramref name="warned"/> is 0 if nothing has been said.</summary>
    public static (int Warned, bool Notify) Next(int warned, int percent, bool charging)
    {
        if (charging || percent >= Recovered) return (0, false);
        var level = percent <= VeryLow ? VeryLow : percent <= Low ? Low : 0;
        return level != 0 && (warned == 0 || level < warned) ? (level, true) : (warned, false);
    }

    /// <summary>Note a reading. True when the person has asked for notices and this one is due.</summary>
    public static bool Note(string folder, string device, int percent, bool charging)
    {
        lock (gate)
        {
            var s = Load(folder);
            if (!s.Enabled) return false;
            var before = s.Warned.GetValueOrDefault(device);
            var (warned, notify) = Next(before, percent, charging);
            if (warned != before) { s.Warned[device] = warned; Save(folder, s); }
            return notify;
        }
    }
}
