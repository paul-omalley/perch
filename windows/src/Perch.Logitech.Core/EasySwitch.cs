namespace Perch.Logitech.Core;

public sealed record EasySwitchHost(int Index, bool Paired, int Bus, string? Name)
{
    public string BusTitle => Bus switch
    {
        5 => "Bolt",
        4 => "Bluetooth",
        _ => $"Connection type {Bus}",
    };
}

/// <summary>Read-only Easy-Switch channel summary from ChangeHost (0x1814) and HostsInfo (0x1815).</summary>
public sealed record EasySwitchStatus(int Count, int Current, IReadOnlyList<EasySwitchHost> Hosts)
{
    public const int NamePageSize = 14;
    public const int LongestName = 64;

    public string Summary
    {
        get
        {
            if (Current < 0 || Current >= Count) return Count == 1 ? "1 channel" : $"{Count} channels";
            var baseText = $"Channel {Current + 1} of {Count}";
            var host = Hosts.FirstOrDefault(h => h.Index == Current);
            return host != null && host.Bus != 0 ? $"{baseText} ({host.BusTitle})" : baseText;
        }
    }

    public static EasySwitchStatus Make(HidppHostSummary summary, IReadOnlyList<HidppHostEntry> entries, IReadOnlyDictionary<int, string> names)
    {
        var hosts = new List<EasySwitchHost>(summary.Count);
        for (var i = 0; i < summary.Count; i++)
        {
            names.TryGetValue(i, out var name);
            var entry = entries.FirstOrDefault(e => e.Index == i);
            hosts.Add(entry.Equals(default) && !entries.Any(e => e.Index == i)
                ? new EasySwitchHost(i, false, 0, name)
                : new EasySwitchHost(i, entry.Paired, entry.Bus, name));
        }
        return new EasySwitchStatus(summary.Count, summary.Current, hosts);
    }

    public static int[] NameOffsets(int length)
    {
        if (length <= 0 || length > LongestName) return Array.Empty<int>();
        var list = new List<int>();
        for (var i = 0; i < length; i += NamePageSize) list.Add(i);
        return list.ToArray();
    }
}
