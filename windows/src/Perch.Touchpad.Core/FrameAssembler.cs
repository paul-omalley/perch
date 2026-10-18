namespace Perch.Touchpad.Core;

/// <summary>
/// Puts input reports together into frames. Windows Precision Touchpads work in hybrid mode: a report has room for only a few fingers,
/// so when more are down, the first report of a frame carries the total in its contact count and the reports that follow carry
/// the rest with a count of 0 and the same scan time. A frame is complete when all the fingers it announced have arrived. A frame
/// that is cut short (a new frame starts first) is dropped, never half used: a finger that seems to vanish for one frame would
/// look like a lift to the recogniser.
///
/// Fingers whose confidence flag is off are palms or other unintended contacts, and are left out of the frame.
/// Positions are normalised to 0 to 1 with the origin at the bottom left, as on the Mac.
/// </summary>
public sealed class TouchpadFrameAssembler
{
    private sealed class Pending
    {
        public required double Time;
        public required uint? Scan;
        public required int Total;
        public int Collected;
        public List<TouchpadFinger> Fingers = new();
    }

    private readonly TouchpadLayout layout;
    private Pending? pending;
    private double? clock, lastHost;
    private uint lastScan;
    private bool haveScan;

    /// <summary>How many frames were dropped because they never completed. For diagnosing a pad whose reports are not as assumed.</summary>
    public int DroppedFrames { get; private set; }
    /// <summary>How many reports were not the touch report or could not be read.</summary>
    public int IgnoredReports { get; private set; }

    public TouchpadFrameAssembler(TouchpadLayout layout) { this.layout = layout; }

    public TouchpadLayout Layout => layout;

    public void Reset()
    {
        pending = null; clock = null; lastHost = null; haveScan = false;
    }

    /// <summary>
    /// Add one report. <paramref name="hostSeconds"/> is the time it arrived, on any steady clock; it keeps the frame clock right
    /// across idle gaps (the pad's own clock wraps every 6.5 seconds). Returns true when a frame is complete.
    /// </summary>
    public bool TryAdd(ReadOnlySpan<byte> report, double hostSeconds, out TouchpadFrame? frame)
    {
        frame = null;
        var d = TouchpadReportDecoder.TryDecode(layout, report);
        if (d == null) { IgnoredReports++; return false; }

        var time = AdvanceClock(d.ScanTime, hostSeconds);
        var slots = d.Contacts;

        var continuation = pending != null && (d.ContactCount == 0 || (d.ScanTime != null && d.ScanTime == pending.Scan));
        if (continuation)
        {
            var p = pending!;
            Take(p, slots, Math.Min(slots.Count, p.Total - p.Collected));
            if (p.Collected < p.Total) return false;
            frame = new TouchpadFrame(p.Time, p.Fingers);
            pending = null;
            return true;
        }

        if (pending != null) { DroppedFrames++; pending = null; }

        if (d.ContactCount == 0)
        {
            frame = new TouchpadFrame(time, Array.Empty<TouchpadFinger>());      // every finger is up
            return true;
        }

        var start = new Pending { Time = time, Scan = d.ScanTime, Total = d.ContactCount };
        Take(start, slots, Math.Min(slots.Count, d.ContactCount));
        if (start.Collected < start.Total) { pending = start; return false; }
        frame = new TouchpadFrame(start.Time, start.Fingers);
        return true;
    }

    private void Take(Pending p, IReadOnlyList<RawContact> slots, int count)
    {
        var g = layout.Geometry;
        for (var i = 0; i < count; i++)
        {
            var c = slots[i];
            p.Collected++;
            if (!c.Confident) continue;                     // a palm or an accidental contact: it takes a slot but is not a finger
            p.Fingers.Add(new TouchpadFinger(c.Id, g.NormaliseX(c.X), g.NormaliseY(c.Y), c.Tip, g.ContactSize(c.Width, c.Height)));
        }
    }

    /// <summary>The frame clock in seconds: the pad's scan time for the precise steps within a touch, the host's for gaps.</summary>
    private double AdvanceClock(uint? scan, double host)
    {
        if (clock == null || lastHost == null)
        {
            clock = host;
        }
        else
        {
            var hostDelta = Math.Max(0, host - lastHost.Value);
            double delta = hostDelta;
            if (scan != null && haveScan)
            {
                var size = layout.ScanTime.Size;
                var mask = size >= 32 ? uint.MaxValue : (1u << size) - 1;
                var scanDelta = ((scan.Value - lastScan) & mask) * 1e-4;
                // Over a long gap the 16 bit counter has wrapped any number of times, and a counter that disagrees with the host
                // by half a second is not telling the time: trust the host in both cases.
                if (hostDelta <= 1.0 && Math.Abs(scanDelta - hostDelta) <= 0.5) delta = scanDelta;
            }
            clock += delta;
        }
        lastHost = host;
        if (scan != null) { lastScan = scan.Value; haveScan = true; } else haveScan = false;
        return clock.Value;
    }
}
