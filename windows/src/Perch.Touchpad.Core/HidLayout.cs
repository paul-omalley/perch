namespace Perch.Touchpad.Core;

/// <summary>
/// A run of bits in an input report. <c>Offset</c> counts bits from the first byte of the report as Raw Input delivers it (the report
/// id byte included when the pad numbers its reports); bit 0 is the least significant bit of byte 0, and a field is little endian.
/// </summary>
public readonly record struct BitField(int Offset, int Size, bool Signed = false)
{
    public static BitField None => default;
    public bool IsPresent => Size > 0;

    /// <summary>The field exists and lies inside a report of this many bytes.</summary>
    public bool FitsIn(int reportBytes) => IsPresent && Offset >= 0 && Size <= 32 && (long)Offset + Size <= (long)reportBytes * 8;

    public long Read(ReadOnlySpan<byte> report)
    {
        long v = 0;
        for (var k = 0; k < Size; k++)
        {
            var bit = Offset + k;
            if ((report[bit >> 3] >> (bit & 7) & 1) != 0) v |= 1L << k;
        }
        if (Signed && Size > 0 && (v & (1L << (Size - 1))) != 0) v -= 1L << Size;
        return v;
    }

    public void Write(Span<byte> report, long value)
    {
        for (var k = 0; k < Size; k++)
        {
            var bit = Offset + k;
            var mask = (byte)(1 << (bit & 7));
            if ((value >> k & 1) != 0) report[bit >> 3] |= mask; else report[bit >> 3] &= (byte)~mask;
        }
    }
}

/// <summary>Where one finger slot keeps its values. A report has several slots (the pad's hybrid mode may fill only some of them).</summary>
public sealed record FingerSlotLayout(BitField Tip, BitField Confidence, BitField ContactId, BitField X, BitField Y, BitField Width, BitField Height);

/// <summary>
/// The pad's size in its own units, and what they mean. <c>WidthMm</c> and <c>HeightMm</c> are 0 when the pad did not say.
/// Windows reports Y from the top; <see cref="NormaliseY"/> flips it to the Mac's bottom-left origin.
/// </summary>
public sealed record PadGeometry(int XMin, int XMax, int YMin, int YMax, double WidthMm, double HeightMm, double ContactMmPerUnitX, double ContactMmPerUnitY)
{
    public bool HasPhysicalSize => WidthMm > 0 && HeightMm > 0;
    public bool ReportsContactSize => ContactMmPerUnitX > 0 || ContactMmPerUnitY > 0;

    public double NormaliseX(long raw) => Math.Clamp((double)(raw - XMin) / Math.Max(1, XMax - XMin), 0, 1);

    /// <summary>0 at the bottom of the pad, 1 at the top.</summary>
    public double NormaliseY(long raw) => 1 - Math.Clamp((double)(raw - YMin) / Math.Max(1, YMax - YMin), 0, 1);

    /// <summary>The recogniser's contact size: the larger side of the contact in units of 10 mm, or 0 when the pad does not say.</summary>
    public double ContactSize(long width, long height)
    {
        var w = ContactMmPerUnitX > 0 ? Math.Max(0, width) * ContactMmPerUnitX : 0;
        var h = ContactMmPerUnitY > 0 ? Math.Max(0, height) * ContactMmPerUnitY : 0;
        return Math.Max(w, h) / TouchpadLayout.MmPerSizeUnit;
    }
}

/// <summary>Everything needed to read the pad's input reports without asking Windows again for every report.</summary>
public sealed class TouchpadLayout
{
    /// <summary>The recogniser's size unit: a contact this many millimetres across has size 1.</summary>
    public const double MmPerSizeUnit = 10.0;

    /// <summary>The report id of the touch report, or 0 if the pad does not number its reports.</summary>
    public required int ReportId { get; init; }
    /// <summary>The size of the touch report in bytes, including the report id byte.</summary>
    public required int ReportLength { get; init; }
    /// <summary>The finger slots in report order.</summary>
    public required IReadOnlyList<FingerSlotLayout> Slots { get; init; }
    /// <summary>The report's clock in 100 microsecond ticks (a 16 bit counter that wraps), or absent.</summary>
    public BitField ScanTime { get; init; }
    /// <summary>The number of fingers on the pad. In a hybrid pad's first report it is the total; in continuation reports it is 0.</summary>
    public required BitField ContactCount { get; init; }
    public required PadGeometry Geometry { get; init; }

    /// <summary>
    /// The fewest bytes a report can have and still hold every field. A pad that numbers several kinds of report may deliver the
    /// touch report shorter than the longest report, so this, not <see cref="ReportLength"/>, is what a report is checked against.
    /// </summary>
    public int RequiredBytes
    {
        get
        {
            var end = 0;
            void Take(BitField f) { if (f.IsPresent) end = Math.Max(end, f.Offset + f.Size); }
            Take(ScanTime); Take(ContactCount);
            foreach (var s in Slots) { Take(s.Tip); Take(s.Confidence); Take(s.ContactId); Take(s.X); Take(s.Y); Take(s.Width); Take(s.Height); }
            return (end + 7) / 8;
        }
    }

    /// <summary>Why this layout cannot be used, or null if it can.</summary>
    public string? Problem()
    {
        if (Slots.Count == 0) return "no finger slots";
        if (ReportLength <= 0) return "no report length";
        if (Geometry.XMax <= Geometry.XMin || Geometry.YMax <= Geometry.YMin) return "the pad's size range is empty";
        if (!ContactCount.FitsIn(ReportLength)) return "the contact count is outside the report";
        if (ScanTime.IsPresent && !ScanTime.FitsIn(ReportLength)) return "the scan time is outside the report";
        for (var i = 0; i < Slots.Count; i++)
        {
            var s = Slots[i];
            if (!s.Tip.FitsIn(ReportLength) || !s.X.FitsIn(ReportLength) || !s.Y.FitsIn(ReportLength) || !s.ContactId.FitsIn(ReportLength))
                return $"finger slot {i + 1} has a field outside the report";
            if (s.Confidence.IsPresent && !s.Confidence.FitsIn(ReportLength)) return $"finger slot {i + 1} has its palm flag outside the report";
            if (s.Width.IsPresent && !s.Width.FitsIn(ReportLength)) return $"finger slot {i + 1} has its width outside the report";
            if (s.Height.IsPresent && !s.Height.FitsIn(ReportLength)) return $"finger slot {i + 1} has its height outside the report";
        }
        // Two fields must never share a bit, or the probe that found them went wrong.
        var used = new bool[ReportLength * 8];
        if (ReportId != 0) for (var b = 0; b < 8 && b < used.Length; b++) used[b] = true;      // the report id byte belongs to no field
        bool Claim(BitField f)
        {
            if (!f.IsPresent) return true;
            for (var b = f.Offset; b < f.Offset + f.Size; b++) { if (used[b]) return false; used[b] = true; }
            return true;
        }
        if (!Claim(ContactCount) || !Claim(ScanTime)) return "the clock and the contact count overlap";
        foreach (var s in Slots)
            if (!(Claim(s.Tip) && Claim(s.Confidence) && Claim(s.ContactId) && Claim(s.X) && Claim(s.Y) && Claim(s.Width) && Claim(s.Height)))
                return "two fields overlap, or one covers the report id";
        return null;
    }
}

/// <summary>One finger slot's raw values, straight from the report.</summary>
public readonly record struct RawContact(int Slot, bool Tip, bool Confident, int Id, long X, long Y, long Width, long Height);

/// <summary>One input report, decoded but not yet assembled into a frame.</summary>
public sealed class DecodedReport
{
    public required int ContactCount { get; init; }
    /// <summary>The report's clock ticks, or null if the pad has none.</summary>
    public required uint? ScanTime { get; init; }
    /// <summary>Every slot in the report, used or not. The assembler decides which are real.</summary>
    public required IReadOnlyList<RawContact> Contacts { get; init; }
}

public static class TouchpadReportDecoder
{
    /// <summary>Read one report. Null if it is not the touch report (another report id) or is too short.</summary>
    public static DecodedReport? TryDecode(TouchpadLayout layout, ReadOnlySpan<byte> report)
    {
        if (report.Length == 0 || report.Length < layout.RequiredBytes) return null;
        if (layout.ReportId != 0 && report[0] != layout.ReportId) return null;
        var slots = layout.Slots;
        var contacts = new RawContact[slots.Count];
        for (var i = 0; i < slots.Count; i++)
        {
            var s = slots[i];
            contacts[i] = new RawContact(
                i,
                s.Tip.Read(report) != 0,
                !s.Confidence.IsPresent || s.Confidence.Read(report) != 0,
                (int)s.ContactId.Read(report),
                s.X.Read(report), s.Y.Read(report),
                s.Width.IsPresent ? s.Width.Read(report) : 0,
                s.Height.IsPresent ? s.Height.Read(report) : 0);
        }
        return new DecodedReport
        {
            ContactCount = (int)layout.ContactCount.Read(report),
            ScanTime = layout.ScanTime.IsPresent ? (uint)layout.ScanTime.Read(report) : null,
            Contacts = contacts,
        };
    }
}

/// <summary>Writes reports in a layout. For tests, and for checking a layout against Windows' own parser before trusting it.</summary>
public static class TouchpadReportEncoder
{
    public static byte[] NewReport(TouchpadLayout layout)
    {
        var r = new byte[layout.ReportLength];
        if (layout.ReportId != 0) r[0] = (byte)layout.ReportId;
        return r;
    }

    public static void SetContact(TouchpadLayout layout, Span<byte> report, int slot, bool tip, bool confident, int id, long x, long y, long width = 0, long height = 0)
    {
        var s = layout.Slots[slot];
        s.Tip.Write(report, tip ? 1 : 0);
        if (s.Confidence.IsPresent) s.Confidence.Write(report, confident ? 1 : 0);
        s.ContactId.Write(report, id);
        s.X.Write(report, x);
        s.Y.Write(report, y);
        if (s.Width.IsPresent) s.Width.Write(report, width);
        if (s.Height.IsPresent) s.Height.Write(report, height);
    }

    public static void SetHeader(TouchpadLayout layout, Span<byte> report, int contactCount, uint scanTime)
    {
        layout.ContactCount.Write(report, contactCount);
        if (layout.ScanTime.IsPresent) layout.ScanTime.Write(report, scanTime);
    }
}
