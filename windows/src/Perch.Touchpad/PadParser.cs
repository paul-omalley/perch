using Perch.Platform.Native;
using Perch.Touchpad.Core;
using static Perch.Touchpad.TouchpadNative;

namespace Perch.Touchpad;

/// <summary>
/// Works out how one touchpad lays out its input report, using Windows' own HID parser once, so that every later report can be read
/// by the pure code in Perch.Touchpad.Core without a call into Windows. The parser's capabilities say what each field is but not where
/// in the report it sits, so each field is found by having the parser set it in a blank report and looking at which bit changed. Then
/// every field is checked the other way round: a value written at the found place by Perch's own bit code must be read back by the
/// parser as the same number. A pad that fails any step is reported as unreadable rather than guessed at.
/// </summary>
internal static class PadParser
{
    public static TouchpadLayoutResult Parse(IntPtr preparsed)
    {
        try { return ParseCore(preparsed); }
        catch (Exception e) { return new TouchpadLayoutResult(null, "the report could not be read (" + e.GetType().Name + ")"); }
    }

    private sealed record Probe(int Page, int Link, int Usage, bool IsButton, int BitSize, int LogicalMin, int LogicalMax, int Offset);

    private static TouchpadLayoutResult ParseCore(IntPtr pp)
    {
        if (Win32.HidP_GetCaps(pp, out var caps) != HIDP_STATUS_SUCCESS) return Fail("Windows would not describe the touchpad");
        if (caps.UsagePage != PtpUsages.TouchPadUsagePage || caps.Usage != PtpUsages.TouchPadUsage) return Fail("it is not a Precision Touchpad");
        var length = (int)caps.InputReportByteLength;
        if (length <= 1 || length > 1024) return Fail("it has an unusual report size");

        // What the report holds.
        var valueCaps = new HIDP_VALUE_CAPS[caps.NumberInputValueCaps];
        var vn = (ushort)valueCaps.Length;
        if (vn > 0 && HidP_GetValueCaps(HidpInput, valueCaps, ref vn, pp) != HIDP_STATUS_SUCCESS) return Fail("Windows would not list the touchpad's values");
        var buttonCaps = new HIDP_BUTTON_CAPS[caps.NumberInputButtonCaps];
        var bn = (ushort)buttonCaps.Length;
        if (bn > 0 && HidP_GetButtonCaps(HidpInput, buttonCaps, ref bn, pp) != HIDP_STATUS_SUCCESS) return Fail("Windows would not list the touchpad's switches");

        var values = new List<ValueCapInfo>();
        var buttons = new List<ButtonCapInfo>();
        var probes = new List<Probe>();

        for (var i = 0; i < vn; i++)
        {
            var c = valueCaps[i];
            if (c.IsAlias != 0) continue;
            var first = c.IsRange != 0 ? c.UsageMin : c.Usage;
            var last = c.IsRange != 0 ? c.UsageMax : c.Usage;
            for (int usage = first; usage <= last; usage++)
            {
                var wanted = Wanted(c.UsagePage, usage);
                var offset = wanted && c.ReportCount <= 1 ? ProbeValue(pp, length, c.ReportID, c.UsagePage, c.LinkCollection, usage, c.LogicalMin) : -1;
                values.Add(new ValueCapInfo(c.ReportID, c.LinkCollection, c.UsagePage, usage, c.BitSize, c.LogicalMin, c.LogicalMax, c.PhysicalMin, c.PhysicalMax, c.Units, c.UnitsExp, offset));
                if (offset >= 0) probes.Add(new Probe(c.UsagePage, c.LinkCollection, usage, false, c.BitSize, c.LogicalMin, c.LogicalMax, offset));
            }
        }
        for (var i = 0; i < bn; i++)
        {
            var c = buttonCaps[i];
            if (c.IsAlias != 0) continue;
            var first = c.IsRange != 0 ? c.UsageMin : c.Usage;
            var last = c.IsRange != 0 ? c.UsageMax : c.Usage;
            for (int usage = first; usage <= last; usage++)
            {
                var offset = Wanted(c.UsagePage, usage) ? ProbeButton(pp, length, c.ReportID, c.UsagePage, c.LinkCollection, usage) : -1;
                buttons.Add(new ButtonCapInfo(c.ReportID, c.LinkCollection, c.UsagePage, usage, offset));
                if (offset >= 0) probes.Add(new Probe(c.UsagePage, c.LinkCollection, usage, true, 1, 0, 1, offset));
            }
        }

        var built = TouchpadLayoutBuilder.Build(values, buttons, length);
        if (!built.Ok) return built;

        // The check the other way round, for every field that was found.
        foreach (var p in probes)
            if (!Verify(pp, length, built.Layout!.ReportId, p))
                return Fail("Windows and Perch read the touchpad's report differently");
        return built;
    }

    private static TouchpadLayoutResult Fail(string why) => new(null, why);

    /// <summary>The fields Perch reads; probing the rest would only add risk.</summary>
    private static bool Wanted(int page, int usage) =>
        (page == PtpUsages.PageGenericDesktop && (usage == PtpUsages.X || usage == PtpUsages.Y)) ||
        (page == PtpUsages.PageDigitizer && usage is PtpUsages.TipSwitch or PtpUsages.Confidence or PtpUsages.Width or PtpUsages.Height
            or PtpUsages.ContactId or PtpUsages.ContactCount or PtpUsages.ScanTime);

    private static byte[] Blank(int length, int reportId)
    {
        var r = new byte[length];
        r[0] = (byte)reportId;
        return r;
    }

    private static int SingleSetBit(byte[] report, int reportId)
    {
        var found = -1;
        for (var bit = reportId != 0 ? 8 : 0; bit < report.Length * 8; bit++)
        {
            if ((report[bit >> 3] >> (bit & 7) & 1) == 0) continue;
            if (found >= 0) return -1;
            found = bit;
        }
        return found;
    }

    /// <summary>Set the value 1 in a blank report and see which bit went on. -1 if the parser refused or more than one bit changed.</summary>
    private static int ProbeValue(IntPtr pp, int length, int reportId, int page, int link, int usage, int logicalMin)
    {
        if (logicalMin > 1) return -1;                       // 1 would be out of range, and the lowest set bit of anything else is no use
        var report = Blank(length, reportId);
        if (HidP_SetUsageValue(HidpInput, (ushort)page, (ushort)link, (ushort)usage, 1, pp, report, (uint)length) != HIDP_STATUS_SUCCESS) return -1;
        return SingleSetBit(report, reportId);
    }

    private static int ProbeButton(IntPtr pp, int length, int reportId, int page, int link, int usage)
    {
        var report = Blank(length, reportId);
        var u = (ushort)usage;
        uint n = 1;
        if (HidP_SetUsages(HidpInput, (ushort)page, (ushort)link, ref u, ref n, pp, report, (uint)length) != HIDP_STATUS_SUCCESS) return -1;
        return SingleSetBit(report, reportId);
    }

    /// <summary>Write values with Perch's own bit code and have Windows' parser read them back.</summary>
    private static bool Verify(IntPtr pp, int length, int reportId, Probe p)
    {
        if (p.IsButton)
        {
            var report = Blank(length, reportId);
            new BitField(p.Offset, 1).Write(report, 1);
            var list = new ushort[Math.Max(1, (int)HidP_MaxUsageListLength(HidpInput, (ushort)p.Page, pp))];
            var n = (uint)list.Length;
            if (HidP_GetUsages(HidpInput, (ushort)p.Page, (ushort)p.Link, list, ref n, pp, report, (uint)length) != HIDP_STATUS_SUCCESS) return false;
            return list.Take((int)n).Contains((ushort)p.Usage);
        }
        if (p.LogicalMax <= 0 || p.BitSize <= 0 || p.BitSize > 32) return true;          // nothing sensible to compare with
        var candidates = new[] { p.LogicalMax, Math.Max(p.LogicalMin, p.LogicalMax / 3), Math.Max(p.LogicalMin, p.LogicalMax / 7 + 1) };
        foreach (var v in candidates.Distinct())
        {
            if (v < 0 || (p.BitSize < 32 && v >= 1L << p.BitSize)) continue;
            var report = Blank(length, reportId);
            new BitField(p.Offset, p.BitSize).Write(report, v);
            if (HidP_GetUsageValue(HidpInput, (ushort)p.Page, (ushort)p.Link, (ushort)p.Usage, out var read, pp, report, (uint)length) != HIDP_STATUS_SUCCESS) return false;
            if (read != (uint)v) return false;
        }
        return true;
    }
}
