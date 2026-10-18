namespace Perch.Touchpad.Core;

/// <summary>
/// One value (a number field) of the touchpad's input report as Windows' HID parser describes it. The glue project fills these in from
/// <c>HidP_GetValueCaps</c>, and finds <c>BitOffset</c> by asking the parser to set the field in a blank report and seeing which bit
/// changed (the capabilities do not say where in the report a field sits). -1 means it could not be found.
/// </summary>
public sealed record ValueCapInfo(
    int ReportId, int LinkCollection, int UsagePage, int Usage, int BitSize,
    int LogicalMin, int LogicalMax, int PhysicalMin, int PhysicalMax, uint Units, uint UnitsExp, int BitOffset);

/// <summary>One on/off field (the tip switch and the palm flag are these), as <c>HidP_GetButtonCaps</c> describes it.</summary>
public sealed record ButtonCapInfo(int ReportId, int LinkCollection, int UsagePage, int Usage, int BitOffset);

public sealed record TouchpadLayoutResult(TouchpadLayout? Layout, string? Problem)
{
    public bool Ok => Layout != null;
}

/// <summary>The usages of the Windows Precision Touchpad report (Microsoft's "Windows Precision Touchpad Input Reports" document).</summary>
public static class PtpUsages
{
    public const int PageGenericDesktop = 0x01, PageDigitizer = 0x0D;
    public const int X = 0x30, Y = 0x31;
    public const int TipSwitch = 0x42, Confidence = 0x47, Width = 0x48, Height = 0x49, ContactId = 0x51, ContactCount = 0x54, ScanTime = 0x56;
    /// <summary>The top level collection Perch registers for: Digitizers, Touch Pad.</summary>
    public const int TouchPadUsagePage = 0x0D, TouchPadUsage = 0x05;
}

/// <summary>Builds a <see cref="TouchpadLayout"/> from the parser's description of the report. Pure, so it is tested with made-up descriptions.</summary>
public static class TouchpadLayoutBuilder
{
    public static TouchpadLayoutResult Build(IReadOnlyList<ValueCapInfo> values, IReadOnlyList<ButtonCapInfo> buttons, int inputReportLength)
    {
        // The touch report is the one that has X fields in finger collections.
        var xs = values.Where(v => v.UsagePage == PtpUsages.PageGenericDesktop && v.Usage == PtpUsages.X && v.LinkCollection != 0).ToList();
        if (xs.Count == 0) return Fail("the report has no finger positions");
        var reportId = xs.GroupBy(v => v.ReportId).OrderByDescending(g => g.Count()).First().Key;

        ValueCapInfo? V(int link, int page, int usage) =>
            values.FirstOrDefault(v => v.ReportId == reportId && v.LinkCollection == link && v.UsagePage == page && v.Usage == usage);
        // The tip switch and the palm flag are one bit each, so the parser calls them buttons; a descriptor that made them values is also read.
        BitField Flag(int link, int usage)
        {
            var b = buttons.FirstOrDefault(c => c.ReportId == reportId && c.LinkCollection == link && c.UsagePage == PtpUsages.PageDigitizer && c.Usage == usage);
            if (b != null) return b.BitOffset >= 0 ? new BitField(b.BitOffset, 1) : BitField.None;
            var v = V(link, PtpUsages.PageDigitizer, usage);
            return v is { BitOffset: >= 0 } ? new BitField(v.BitOffset, 1) : BitField.None;
        }
        static BitField Field(ValueCapInfo? v) => v is { BitOffset: >= 0, BitSize: > 0 } ? new BitField(v.BitOffset, v.BitSize, v.LogicalMin < 0) : BitField.None;

        var slots = new List<(FingerSlotLayout Slot, ValueCapInfo X, ValueCapInfo Y, ValueCapInfo? W, ValueCapInfo? H)>();
        foreach (var x in xs.Where(v => v.ReportId == reportId))
        {
            var link = x.LinkCollection;
            var y = V(link, PtpUsages.PageGenericDesktop, PtpUsages.Y);
            var id = V(link, PtpUsages.PageDigitizer, PtpUsages.ContactId);
            if (y == null || id == null) continue;
            var slot = new FingerSlotLayout(
                Flag(link, PtpUsages.TipSwitch), Flag(link, PtpUsages.Confidence), Field(id), Field(x), Field(y),
                Field(V(link, PtpUsages.PageDigitizer, PtpUsages.Width)), Field(V(link, PtpUsages.PageDigitizer, PtpUsages.Height)));
            if (!slot.Tip.IsPresent || !slot.ContactId.IsPresent || !slot.X.IsPresent || !slot.Y.IsPresent)
                return Fail("a finger's position, id or tip switch could not be located in the report");
            slots.Add((slot, x, y, V(link, PtpUsages.PageDigitizer, PtpUsages.Width), V(link, PtpUsages.PageDigitizer, PtpUsages.Height)));
        }
        if (slots.Count == 0) return Fail("no finger has both a position and an id");
        slots.Sort((a, b) => a.Slot.X.Offset.CompareTo(b.Slot.X.Offset));

        // The report's own fields (the clock and the count) sit outside the finger collections, in the top level collection.
        ValueCapInfo? Top(int usage) => values
            .Where(v => v.ReportId == reportId && v.UsagePage == PtpUsages.PageDigitizer && v.Usage == usage && !slots.Any(s => s.X.LinkCollection == v.LinkCollection))
            .OrderBy(v => v.LinkCollection).FirstOrDefault();
        var count = Field(Top(PtpUsages.ContactCount));
        if (!count.IsPresent) return Fail("the report has no contact count, so a frame cannot be put together");
        var scan = Field(Top(PtpUsages.ScanTime));

        var first = slots[0];
        var widthMm = PhysicalExtentMm(first.X);
        var heightMm = PhysicalExtentMm(first.Y);
        if (widthMm is < 20 or > 500 || heightMm is < 15 or > 400) { widthMm = 0; heightMm = 0; }
        var perX = ContactScaleMm(first.W, first.X);
        var perY = ContactScaleMm(first.H, first.Y);
        if (!slots.Any(s => s.Slot.Width.IsPresent)) perX = 0;
        if (!slots.Any(s => s.Slot.Height.IsPresent)) perY = 0;

        var geometry = new PadGeometry(first.X.LogicalMin, first.X.LogicalMax, first.Y.LogicalMin, first.Y.LogicalMax, widthMm, heightMm, perX, perY);
        var layout = new TouchpadLayout
        {
            ReportId = reportId,
            ReportLength = inputReportLength,
            Slots = slots.Select(s => s.Slot).ToArray(),
            ScanTime = scan,
            ContactCount = count,
            Geometry = geometry,
        };
        var problem = layout.Problem();
        return problem == null ? new TouchpadLayoutResult(layout, null) : Fail(problem);
    }

    private static TouchpadLayoutResult Fail(string why) => new(null, why);

    /// <summary>The millimetres per raw unit of a contact's width or height: its own units if it states them, else those of the position it shares an axis with.</summary>
    private static double ContactScaleMm(ValueCapInfo? contact, ValueCapInfo axis)
    {
        if (contact == null) return 0;
        var own = MillimetresPerUnit(contact);
        var scale = own > 0 ? own : MillimetresPerUnit(axis);
        return scale is > 0 and < 5 ? scale : 0;                 // a unit bigger than 5 mm cannot be a contact measure: ignore it
    }

    private static double PhysicalExtentMm(ValueCapInfo v) => MillimetresPerUnit(v) * Math.Max(0, v.LogicalMax - v.LogicalMin);

    /// <summary>How many millimetres one logical unit of this field is, or 0 if the field has no usable length unit.</summary>
    public static double MillimetresPerUnit(ValueCapInfo v)
    {
        var range = (double)v.LogicalMax - v.LogicalMin;
        var physical = (double)v.PhysicalMax - v.PhysicalMin;
        if (range <= 0 || physical <= 0) return 0;
        var mm = ToMillimetres(v.Units, v.UnitsExp, physical);
        return mm > 0 ? mm / range : 0;
    }

    /// <summary>
    /// A HID physical extent in millimetres. <c>units</c> is the HID unit word (nibbles: system, then length, mass, time and so on) and
    /// <c>exponent</c> the unit exponent nibble. Only a plain length (centimetres or inches, to the power 1, nothing else) counts; 0 otherwise.
    /// </summary>
    public static double ToMillimetres(uint units, uint exponent, double physicalExtent)
    {
        if (units == 0) return 0;
        var system = (int)(units & 0xF);
        var length = (int)((units >> 4) & 0xF);
        if (length != 1 || (units >> 8) != 0) return 0;          // not a length to the power one, or it carries other dimensions
        var perUnitMm = system switch { 1 => 10.0, 3 => 25.4, _ => 0.0 };      // SI linear: centimetres; English linear: inches
        if (perUnitMm == 0) return 0;
        var e = exponent <= 15 ? (int)exponent : unchecked((int)exponent);
        if (exponent <= 15 && e > 7) e -= 16;                    // a 4 bit two's complement exponent
        if (e is < -8 or > 8) return 0;
        return physicalExtent * Math.Pow(10, e) * perUnitMm;
    }
}
