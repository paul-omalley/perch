namespace Perch.Devices.Core;

/// <summary>One way to reach an IST Pro: the cable, or the Bridge G1000 dongle, with the interfaces that might take its messages.</summary>
public sealed record IstProRoute(ushort Pid, bool Bridged, string Name, IReadOnlyList<HidInterface> Candidates);

public static class IstProRoutes
{
    /// <summary>The report id the resolution messages use.</summary>
    private const int FeatureId = ElecomIstPro.ReportId;

    /// <summary>
    /// The routes that are present and have something to talk to. Only vendor channels (usage page FF00) that carry 64-byte feature
    /// reports are candidates; the mouse and keyboard interfaces are never touched, nor is the dongle's input-only channel.
    /// Only channels known to carry feature report 5 are used.
    /// </summary>
    public static IReadOnlyList<IstProRoute> Find(IEnumerable<HidInterface> interfaces)
    {
        var routes = new List<IstProRoute>();
        var all = interfaces.Where(h => h.Vid == ElecomIstPro.VendorId && ElecomIstPro.IsIstProPid(h.Pid)).ToList();
        foreach (var pid in new[] { ElecomIstPro.DonglePid, ElecomIstPro.WiredPid })
        {
            var mine = all.Where(h => h.Pid == pid).ToList();
            if (mine.Count == 0) continue;
            // Only channels KNOWN to carry feature report 5 are candidates. If the report ids could not be read, nothing is written there.
            var candidates = mine
                .Where(h => h.IsVendorChannel && h.FeatureLength >= ElecomIstPro.ReportLength)
                .Where(h => h.FeatureReportIds != null && h.FeatureReportIds.Contains(FeatureId))
                .OrderBy(h => h.Usage)
                .ToList();
            routes.Add(new IstProRoute(pid, pid == ElecomIstPro.DonglePid, pid == ElecomIstPro.DonglePid ? "dongle" : "cable", candidates));
        }
        return routes;
    }
}
