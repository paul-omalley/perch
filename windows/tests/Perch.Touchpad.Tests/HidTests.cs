using Perch.Touchpad.Core;
using Xunit;

namespace Perch.Touchpad.Tests;

/// <summary>A made-up Precision Touchpad: report id 1, a few finger slots of 7 bytes each, then the scan time and contact count.</summary>
internal static class Pad
{
    public const int SlotBits = 56;

    public static TouchpadLayout Layout(int slots = 3, bool scanTime = true, bool size = true, int reportId = 1, int xMax = 3000, int yMax = 2000)
    {
        var first = reportId != 0 ? 8 : 0;
        var list = new List<FingerSlotLayout>();
        for (var s = 0; s < slots; s++)
        {
            var b = first + s * SlotBits;
            list.Add(new FingerSlotLayout(
                new BitField(b, 1), new BitField(b + 1, 1), new BitField(b + 4, 4),
                new BitField(b + 8, 16), new BitField(b + 24, 16),
                size ? new BitField(b + 40, 8) : BitField.None, size ? new BitField(b + 48, 8) : BitField.None));
        }
        var after = first + slots * SlotBits;
        return new TouchpadLayout
        {
            ReportId = reportId,
            ReportLength = (after + 24) / 8,
            Slots = list,
            ScanTime = scanTime ? new BitField(after, 16) : BitField.None,
            ContactCount = new BitField(after + 16, 8),
            // 120 mm by 80 mm; a contact unit is a quarter of a millimetre (the field has 8 bits), so a width of 24 is 6 mm.
            Geometry = new PadGeometry(0, xMax, 0, yMax, 120, 80, size ? 0.25 : 0, size ? 0.25 : 0),
        };
    }

    public readonly record struct C(bool Tip, bool Confident, int Id, long X, long Y, long W = 24, long H = 24)
    {
        public static C Down(int id, long x, long y, long w = 24, long h = 24) => new(true, true, id, x, y, w, h);
        public static C Lift(int id, long x, long y) => new(false, true, id, x, y);
        public static C Palm(int id, long x, long y) => new(true, false, id, x, y, 200, 200);
    }

    /// <summary>One report with the given fingers in the first slots and the stated header.</summary>
    public static byte[] Report(TouchpadLayout layout, int count, uint scan, params C[] fingers)
    {
        var r = TouchpadReportEncoder.NewReport(layout);
        TouchpadReportEncoder.SetHeader(layout, r, count, scan);
        for (var i = 0; i < fingers.Length; i++)
            TouchpadReportEncoder.SetContact(layout, r, i, fingers[i].Tip, fingers[i].Confident, fingers[i].Id, fingers[i].X, fingers[i].Y, fingers[i].W, fingers[i].H);
        return r;
    }

    /// <summary>
    /// A whole frame as a pad in hybrid mode sends it: the first report holds as many fingers as there are slots and the total count,
    /// and the reports after it carry the rest with a count of 0 and the same scan time.
    /// </summary>
    public static IEnumerable<byte[]> Frame(TouchpadLayout layout, uint scan, params C[] fingers)
    {
        var slots = layout.Slots.Count;
        if (fingers.Length == 0) { yield return Report(layout, 0, scan); yield break; }
        for (var i = 0; i < fingers.Length; i += slots)
            yield return Report(layout, i == 0 ? fingers.Length : 0, scan, fingers.Skip(i).Take(slots).ToArray());
    }
}

/// <summary>Feeds synthetic touches through reports, the assembler and the recogniser, as the real pad's reports would travel.</summary>
internal sealed class Rig
{
    public TouchpadLayout Layout;
    public TouchpadFrameAssembler Assembler;
    public TouchpadRecogniser Recogniser = new();
    public List<TouchpadGesture> Gestures = new();
    private double host;
    private uint scan = 100;

    public Rig(TouchpadLayout layout) { Layout = layout; Assembler = new TouchpadFrameAssembler(layout); }

    /// <summary>One frame, 8 ms after the last.</summary>
    public void Send(params Pad.C[] fingers)
    {
        host += 0.008; scan += 80;
        foreach (var report in Pad.Frame(Layout, scan & 0xFFFF, fingers))
            if (Assembler.TryAdd(report, host, out var frame))
                foreach (var e in Recogniser.Process(frame!)) Gestures.Add(e.Gesture);
    }

    /// <summary>Fingers held for some frames and moved from one place to another, then lifted.</summary>
    public void Touch(int frames, Func<int, double, Pad.C[]> at, bool lift = true)
    {
        for (var i = 0; i < frames; i++) Send(at(i, frames <= 1 ? 0 : (double)i / (frames - 1)));
        if (lift)
        {
            var last = at(frames - 1, 1);
            Send(last.Select(c => Pad.C.Lift(c.Id, c.X, c.Y)).ToArray());
            Send();
        }
    }
}

public class HidTests
{
    private static List<TouchpadFrame> Assemble(TouchpadLayout layout, IEnumerable<(byte[] Report, double Host)> reports)
    {
        var a = new TouchpadFrameAssembler(layout);
        var frames = new List<TouchpadFrame>();
        foreach (var (report, host) in reports) if (a.TryAdd(report, host, out var f)) frames.Add(f!);
        return frames;
    }

    // ---- bit fields

    [Fact]
    public void ABitFieldReadsLittleEndianFromBitZero()
    {
        var report = new byte[] { 0b0000_0101, 0b0000_0010, 0xFF };
        Assert.Equal(1, new BitField(0, 1).Read(report));
        Assert.Equal(0, new BitField(1, 1).Read(report));
        Assert.Equal(0b10_0000_0101, new BitField(0, 10).Read(report));
        Assert.Equal(0x0201 >> 4, new BitField(4, 8).Read(report));
        Assert.Equal(0xFF, new BitField(16, 8).Read(report));
    }

    [Fact]
    public void ASignedBitFieldExtendsItsSign()
    {
        var report = new byte[] { 0xFE, 0xFF };
        Assert.Equal(-2, new BitField(0, 16, Signed: true).Read(report));
        Assert.Equal(65534, new BitField(0, 16).Read(report));
        Assert.Equal(-1, new BitField(4, 4, Signed: true).Read(new byte[] { 0xF0 }));
    }

    [Fact]
    public void WritingAFieldAndReadingItBackAgreesAtEveryOffset()
    {
        for (var offset = 0; offset < 20; offset++)
            foreach (var size in new[] { 1, 3, 4, 8, 12, 16, 17 })
            {
                var buffer = new byte[6];
                var f = new BitField(offset, size);
                var value = (1L << size) - 1 & 0x1A5A5;
                f.Write(buffer, value);
                Assert.Equal(value, f.Read(buffer));
            }
    }

    [Fact]
    public void WritingAFieldLeavesItsNeighboursAlone()
    {
        var buffer = new byte[] { 0xFF, 0xFF };
        new BitField(4, 4).Write(buffer, 0);
        Assert.Equal(new byte[] { 0x0F, 0xFF }, buffer);
    }

    // ---- layout checks

    [Fact] public void AGoodLayoutHasNoProblem() => Assert.Null(Pad.Layout().Problem());

    [Fact]
    public void ALayoutWithAFieldOutsideTheReportIsRejected()
    {
        var good = Pad.Layout(2);
        var bad = new TouchpadLayout { ReportId = 1, ReportLength = 4, Slots = good.Slots, ScanTime = good.ScanTime, ContactCount = good.ContactCount, Geometry = good.Geometry };
        Assert.NotNull(bad.Problem());
    }

    [Fact]
    public void ALayoutWithOverlappingFieldsIsRejected()
    {
        var good = Pad.Layout(2);
        var overlapping = new[] { good.Slots[0], good.Slots[0] };
        Assert.Contains("overlap", new TouchpadLayout { ReportId = 1, ReportLength = good.ReportLength, Slots = overlapping, ScanTime = good.ScanTime, ContactCount = good.ContactCount, Geometry = good.Geometry }.Problem());
    }

    [Fact]
    public void ALayoutThatCoversTheReportIdIsRejected()
    {
        var good = Pad.Layout(1);
        var slot = good.Slots[0] with { Tip = new BitField(0, 1) };
        Assert.NotNull(new TouchpadLayout { ReportId = 1, ReportLength = good.ReportLength, Slots = new[] { slot }, ScanTime = good.ScanTime, ContactCount = good.ContactCount, Geometry = good.Geometry }.Problem());
    }

    [Fact]
    public void ALayoutWithNoSlotsOrAnEmptyRangeIsRejected()
    {
        var good = Pad.Layout(1);
        Assert.NotNull(new TouchpadLayout { ReportId = 1, ReportLength = 8, Slots = Array.Empty<FingerSlotLayout>(), ContactCount = good.ContactCount, Geometry = good.Geometry }.Problem());
        Assert.NotNull(new TouchpadLayout { ReportId = 1, ReportLength = good.ReportLength, Slots = good.Slots, ContactCount = good.ContactCount, Geometry = good.Geometry with { XMax = 0 } }.Problem());
    }

    // ---- decoding

    [Fact]
    public void AReportDecodesToItsContacts()
    {
        var layout = Pad.Layout();
        var d = TouchpadReportDecoder.TryDecode(layout, Pad.Report(layout, 2, 1234, Pad.C.Down(3, 1500, 500, 40, 30), Pad.C.Down(5, 100, 1900)))!;
        Assert.Equal(2, d.ContactCount);
        Assert.Equal(1234u, d.ScanTime);
        Assert.Equal(new RawContact(0, true, true, 3, 1500, 500, 40, 30), d.Contacts[0]);
        Assert.Equal(5, d.Contacts[1].Id);
        Assert.Equal(1900, d.Contacts[1].Y);
    }

    [Fact]
    public void AReportWithAnotherIdOrTooShortIsIgnored()
    {
        var layout = Pad.Layout();
        var other = Pad.Report(layout, 1, 0, Pad.C.Down(1, 1, 1));
        other[0] = 2;
        Assert.Null(TouchpadReportDecoder.TryDecode(layout, other));
        Assert.Null(TouchpadReportDecoder.TryDecode(layout, new byte[3]));
        Assert.Null(TouchpadReportDecoder.TryDecode(layout, ReadOnlySpan<byte>.Empty));
    }

    [Fact]
    public void AReportShorterThanTheLongestReportIsStillReadIfItHoldsEveryField()
    {
        var layout = Pad.Layout();
        var full = Pad.Report(layout, 1, 9, Pad.C.Down(1, 1500, 500));
        Assert.Equal(layout.ReportLength, layout.RequiredBytes);
        var longer = new TouchpadLayout { ReportId = 1, ReportLength = layout.ReportLength + 6, Slots = layout.Slots, ScanTime = layout.ScanTime, ContactCount = layout.ContactCount, Geometry = layout.Geometry };
        Assert.NotNull(TouchpadReportDecoder.TryDecode(longer, full));
        Assert.Null(TouchpadReportDecoder.TryDecode(longer, full.AsSpan(0, full.Length - 1)));
    }

    [Fact]
    public void BitsThePadSendsThatTheLayoutDoesNotKnowAreIgnored()
    {
        var layout = Pad.Layout(2, size: false);
        var clean = Pad.Report(layout, 1, 7, Pad.C.Down(2, 1000, 1000));
        var noisy = (byte[])clean.Clone();
        // Bits 2 and 3 of each slot are not in the layout (a reserved gap): whatever is there must not matter.
        noisy[1] |= 0b0000_1100;
        noisy[8] |= 0b0000_1100;
        var a = TouchpadReportDecoder.TryDecode(layout, clean)!;
        var b = TouchpadReportDecoder.TryDecode(layout, noisy)!;
        Assert.Equal(a.Contacts, b.Contacts);
        Assert.Equal(a.ContactCount, b.ContactCount);
    }

    [Fact]
    public void ALayoutWithoutAClockStillDecodes()
    {
        var layout = Pad.Layout(scanTime: false);
        var d = TouchpadReportDecoder.TryDecode(layout, Pad.Report(layout, 1, 999, Pad.C.Down(1, 1, 1)))!;
        Assert.Null(d.ScanTime);
    }

    // ---- assembling frames

    [Fact]
    public void OneReportThatHoldsEveryFingerIsOneFrame()
    {
        var layout = Pad.Layout();
        var frames = Assemble(layout, new[] { (Pad.Report(layout, 2, 10, Pad.C.Down(1, 1500, 500), Pad.C.Down(2, 300, 1500)), 1.0) });
        var f = Assert.Single(frames);
        Assert.Equal(2, f.Fingers.Count);
        Assert.True(f.Fingers.All(x => x.Touching));
    }

    [Fact]
    public void PositionsAreNormalisedWithTheOriginAtTheBottomLeft()
    {
        var layout = Pad.Layout();      // x 0 to 3000, y 0 to 2000, and Windows counts y from the top
        var f = Assert.Single(Assemble(layout, new[] { (Pad.Report(layout, 1, 10, Pad.C.Down(1, 1500, 500)), 1.0) })).Fingers[0];
        Assert.Equal(0.5, f.X, 6);
        Assert.Equal(0.75, f.Y, 6);     // a quarter of the way down from the top is three quarters of the way up
    }

    [Fact]
    public void TheYAxisIsFlippedAtTheEdges()
    {
        var layout = Pad.Layout();
        var top = Assemble(layout, new[] { (Pad.Report(layout, 1, 10, Pad.C.Down(1, 0, 0)), 1.0) })[0].Fingers[0];
        var bottom = Assemble(layout, new[] { (Pad.Report(layout, 1, 10, Pad.C.Down(1, 3000, 2000)), 1.0) })[0].Fingers[0];
        Assert.Equal((0.0, 1.0), (top.X, top.Y));        // top left of the pad is the top of the Mac's space
        Assert.Equal((1.0, 0.0), (bottom.X, bottom.Y));
    }

    [Fact]
    public void ReadingsBeyondTheRangeAreClamped()
    {
        var layout = Pad.Layout(xMax: 1000, yMax: 1000);
        var f = Assemble(layout, new[] { (Pad.Report(layout, 1, 10, Pad.C.Down(1, 5000, 9000)), 1.0) })[0].Fingers[0];
        Assert.Equal((1.0, 0.0), (f.X, f.Y));
    }

    [Fact]
    public void AHybridFrameIsPutTogetherFromItsReports()
    {
        var layout = Pad.Layout(slots: 3);       // room for three fingers a report, five on the pad
        var five = Enumerable.Range(1, 5).Select(i => Pad.C.Down(i, i * 400, 1000)).ToArray();
        var reports = Pad.Frame(layout, 500, five).ToList();
        Assert.Equal(2, reports.Count);
        var a = new TouchpadFrameAssembler(layout);
        Assert.False(a.TryAdd(reports[0], 1.0, out var early));
        Assert.Null(early);
        Assert.True(a.TryAdd(reports[1], 1.001, out var frame));
        Assert.Equal(new[] { 1, 2, 3, 4, 5 }, frame!.Fingers.Select(x => x.Id).ToArray());
        Assert.Equal(0, a.DroppedFrames);
    }

    [Fact]
    public void ContinuationReportsNeedNotCarryAZeroCountIfTheScanTimeMatches()
    {
        var layout = Pad.Layout(slots: 2);
        var a = new TouchpadFrameAssembler(layout);
        Assert.False(a.TryAdd(Pad.Report(layout, 3, 77, Pad.C.Down(1, 100, 100), Pad.C.Down(2, 200, 200)), 1.0, out _));
        Assert.True(a.TryAdd(Pad.Report(layout, 3, 77, Pad.C.Down(3, 300, 300)), 1.0, out var frame));
        Assert.Equal(3, frame!.Fingers.Count);
    }

    [Fact]
    public void AFrameThatIsCutShortIsDroppedNotHalfUsed()
    {
        var layout = Pad.Layout(slots: 2);
        var a = new TouchpadFrameAssembler(layout);
        Assert.False(a.TryAdd(Pad.Report(layout, 4, 100, Pad.C.Down(1, 1, 1), Pad.C.Down(2, 2, 2)), 1.0, out _));
        // The next frame starts (a different scan time and a count) before the other two fingers came.
        Assert.True(a.TryAdd(Pad.Report(layout, 1, 200, Pad.C.Down(9, 9, 9)), 1.008, out var frame));
        Assert.Equal(1, a.DroppedFrames);
        Assert.Equal(new[] { 9 }, frame!.Fingers.Select(x => x.Id).ToArray());
    }

    [Fact]
    public void SlotsBeyondTheCountAreNotFingers()
    {
        var layout = Pad.Layout(slots: 3);
        // A pad with one finger down leaves the other two slots with whatever was there before.
        var report = Pad.Report(layout, 1, 10, Pad.C.Down(1, 100, 100), Pad.C.Down(7, 2000, 1000), Pad.C.Down(8, 2500, 1500));
        var f = Assert.Single(Assemble(layout, new[] { (report, 1.0) }));
        Assert.Single(f.Fingers);
    }

    [Fact]
    public void AContactTheTouchpadCallsAPalmIsLeftOut()
    {
        var layout = Pad.Layout();
        var report = Pad.Report(layout, 3, 10, Pad.C.Down(1, 100, 100), Pad.C.Palm(2, 1500, 1900), Pad.C.Down(3, 900, 100));
        var f = Assert.Single(Assemble(layout, new[] { (report, 1.0) }));
        Assert.Equal(new[] { 1, 3 }, f.Fingers.Select(x => x.Id).ToArray());
    }

    [Fact]
    public void APalmStillUsesUpItsSlotInAHybridFrame()
    {
        var layout = Pad.Layout(slots: 2);
        var fingers = new[] { Pad.C.Down(1, 100, 100), Pad.C.Palm(2, 1500, 1900), Pad.C.Down(3, 900, 100) };
        var frames = Assemble(layout, Pad.Frame(layout, 50, fingers).Select(r => (r, 1.0)));
        Assert.Equal(new[] { 1, 3 }, Assert.Single(frames).Fingers.Select(x => x.Id).ToArray());
    }

    [Fact]
    public void AFingerLiftingIsReportedWithItsTipOff()
    {
        var layout = Pad.Layout();
        var f = Assert.Single(Assemble(layout, new[] { (Pad.Report(layout, 1, 10, Pad.C.Lift(4, 1500, 1000)), 1.0) })).Fingers[0];
        Assert.False(f.Touching);
        Assert.Equal(4, f.Id);
    }

    [Fact]
    public void AReportWithNoContactsIsAnEmptyFrame()
    {
        var layout = Pad.Layout();
        var f = Assert.Single(Assemble(layout, new[] { (Pad.Report(layout, 0, 10), 1.0) }));
        Assert.Empty(f.Fingers);
    }

    [Fact]
    public void ReportsThatAreNotTheTouchReportAreCountedAndIgnored()
    {
        var layout = Pad.Layout();
        var a = new TouchpadFrameAssembler(layout);
        var wrong = Pad.Report(layout, 1, 10, Pad.C.Down(1, 1, 1));
        wrong[0] = 9;
        Assert.False(a.TryAdd(wrong, 1.0, out _));
        Assert.False(a.TryAdd(new byte[2], 1.0, out _));
        Assert.Equal(2, a.IgnoredReports);
    }

    [Fact]
    public void ContactSizeIsTheLargerSideInTensOfMillimetres()
    {
        var layout = Pad.Layout();      // a quarter of a millimetre a unit
        var f = Assert.Single(Assemble(layout, new[] { (Pad.Report(layout, 1, 10, Pad.C.Down(1, 1, 1, 24, 16)), 1.0) })).Fingers[0];
        Assert.Equal(0.6, f.Size, 6);
        var palm = Assert.Single(Assemble(layout, new[] { (Pad.Report(layout, 1, 10, Pad.C.Down(1, 1, 1, 200, 100)), 1.0) })).Fingers[0];
        Assert.Equal(5.0, palm.Size, 6);
    }

    [Fact]
    public void APadThatReportsNoSizeGivesSizeZero()
    {
        var layout = Pad.Layout(size: false);
        var f = Assert.Single(Assemble(layout, new[] { (Pad.Report(layout, 1, 10, Pad.C.Down(1, 1, 1, 200, 200)), 1.0) })).Fingers[0];
        Assert.Equal(0, f.Size);
    }

    // ---- the frame clock

    [Fact]
    public void TheScanTimeSetsTheStepsWithinATouch()
    {
        var layout = Pad.Layout();
        var frames = Assemble(layout, new[]
        {
            (Pad.Report(layout, 1, 1000, Pad.C.Down(1, 1, 1)), 5.000),
            (Pad.Report(layout, 1, 1080, Pad.C.Down(1, 1, 1)), 5.010),      // 80 ticks of 100 microseconds is 8 ms; the host saw 10
        });
        Assert.Equal(0.008, frames[1].Time - frames[0].Time, 6);
    }

    [Fact]
    public void TheScanTimeCounterWrapsWithoutAJump()
    {
        var layout = Pad.Layout();
        var frames = Assemble(layout, new[]
        {
            (Pad.Report(layout, 1, 65500, Pad.C.Down(1, 1, 1)), 5.000),
            (Pad.Report(layout, 1, 44, Pad.C.Down(1, 1, 1)), 5.008),        // (44 - 65500) mod 65536 = 80 ticks
        });
        Assert.Equal(0.008, frames[1].Time - frames[0].Time, 6);
    }

    [Fact]
    public void ALongIdleGapIsTimedByTheHostNotTheWrappingCounter()
    {
        var layout = Pad.Layout();
        var frames = Assemble(layout, new[]
        {
            (Pad.Report(layout, 1, 1000, Pad.C.Down(1, 1, 1)), 5.0),
            (Pad.Report(layout, 1, 1050, Pad.C.Down(1, 1, 1)), 11.55),      // the counter went round once and a bit: it says 5 ticks
        });
        Assert.Equal(6.55, frames[1].Time - frames[0].Time, 6);
    }

    [Fact]
    public void ACounterThatDisagreesWithTheHostByHalfASecondIsNotTrusted()
    {
        var layout = Pad.Layout();
        var frames = Assemble(layout, new[]
        {
            (Pad.Report(layout, 1, 1000, Pad.C.Down(1, 1, 1)), 5.0),
            (Pad.Report(layout, 1, 20000, Pad.C.Down(1, 1, 1)), 5.4),       // 1.9 s on the counter, 0.4 s on the host
        });
        Assert.Equal(0.4, frames[1].Time - frames[0].Time, 6);
    }

    [Fact]
    public void WithoutAClockTheHostTimesTheFrames()
    {
        var layout = Pad.Layout(scanTime: false);
        var frames = Assemble(layout, new[]
        {
            (Pad.Report(layout, 1, 0, Pad.C.Down(1, 1, 1)), 5.0),
            (Pad.Report(layout, 1, 0, Pad.C.Down(1, 1, 1)), 5.016),
        });
        Assert.Equal(0.016, frames[1].Time - frames[0].Time, 6);
    }

    [Fact]
    public void AHybridFramesReportsShareOneTime()
    {
        var layout = Pad.Layout(slots: 2);
        var reports = Pad.Frame(layout, 300, Pad.C.Down(1, 1, 1), Pad.C.Down(2, 2, 2), Pad.C.Down(3, 3, 3)).ToList();
        var frames = Assemble(layout, new[] { (reports[0], 2.000), (reports[1], 2.002) });
        Assert.Single(frames);
        Assert.Equal(2.0, frames[0].Time, 6);
    }

    [Fact]
    public void ResettingTheAssemblerForgetsAFrameInProgress()
    {
        var layout = Pad.Layout(slots: 2);
        var a = new TouchpadFrameAssembler(layout);
        var reports = Pad.Frame(layout, 300, Pad.C.Down(1, 1, 1), Pad.C.Down(2, 2, 2), Pad.C.Down(3, 3, 3)).ToList();
        a.TryAdd(reports[0], 1.0, out _);
        a.Reset();
        // The continuation now has nothing to continue: it is a count of 0, which reads as "no fingers".
        Assert.True(a.TryAdd(reports[1], 1.002, out var frame));
        Assert.Empty(frame!.Fingers);
    }

    // ---- end to end: reports, frames, gestures

    [Fact]
    public void AThreeFingerTapOnAPadWithRoomForThreeIsRecognised()
    {
        var rig = new Rig(Pad.Layout(slots: 3));
        rig.Touch(8, (_, _) => new[] { Pad.C.Down(1, 1000, 1000), Pad.C.Down(2, 1500, 1000), Pad.C.Down(3, 2000, 1000) });
        Assert.Equal(new[] { TouchpadGesture.ThreeFingerTap }, rig.Gestures);
    }

    [Fact]
    public void AFourFingerSwipeThroughHybridReportsOnAPadWithTwoSlots()
    {
        var rig = new Rig(Pad.Layout(slots: 2));
        // Swiping up is toward the top of the pad: the Windows y value gets smaller.
        rig.Touch(40, (_, p) => Enumerable.Range(0, 4).Select(i => Pad.C.Down(i + 1, 800 + i * 500, (long)(1500 - p * 900))).ToArray());
        Assert.Equal(new[] { TouchpadGesture.FourFingerSwipeUp }, rig.Gestures);
    }

    [Fact]
    public void SwipingTowardTheBottomOfThePadIsASwipeDown()
    {
        var rig = new Rig(Pad.Layout(slots: 3));
        rig.Touch(40, (_, p) => Enumerable.Range(0, 3).Select(i => Pad.C.Down(i + 1, 800 + i * 500, (long)(500 + p * 900))).ToArray());
        Assert.Equal(new[] { TouchpadGesture.ThreeFingerSwipeDown }, rig.Gestures);
    }

    [Fact]
    public void ASidewaysSwipeIsLeftOrRightInTheSameSenseAsTheMac()
    {
        var right = new Rig(Pad.Layout(slots: 3));
        right.Touch(40, (_, p) => Enumerable.Range(0, 3).Select(i => Pad.C.Down(i + 1, (long)(600 + p * 1200) + i * 400, 1000)).ToArray());
        Assert.Equal(new[] { TouchpadGesture.ThreeFingerSwipeRight }, right.Gestures);
        var left = new Rig(Pad.Layout(slots: 3));
        left.Touch(40, (_, p) => Enumerable.Range(0, 3).Select(i => Pad.C.Down(i + 1, (long)(2400 - p * 1200) + i * 100, 1000)).ToArray());
        Assert.Equal(new[] { TouchpadGesture.ThreeFingerSwipeLeft }, left.Gestures);
    }

    [Fact]
    public void ATapNearTheTopLeftOfThePadIsTheTopLeftCorner()
    {
        var rig = new Rig(Pad.Layout());
        rig.Touch(6, (_, _) => new[] { Pad.C.Down(1, 200, 150) });        // Windows: small y is the top
        Assert.Equal(new[] { TouchpadGesture.CornerTapTopLeft }, rig.Gestures);
    }

    [Fact]
    public void ATapNearTheBottomRightOfThePadIsTheBottomRightCorner()
    {
        var rig = new Rig(Pad.Layout());
        rig.Touch(6, (_, _) => new[] { Pad.C.Down(1, 2850, 1900) });
        Assert.Equal(new[] { TouchpadGesture.CornerTapBottomRight }, rig.Gestures);
    }

    [Fact]
    public void APalmFlaggedByThePadDoesNotTurnATwoFingerTapIntoAThreeFingerTap()
    {
        var rig = new Rig(Pad.Layout(slots: 3));
        rig.Touch(8, (_, _) => new[] { Pad.C.Down(1, 1000, 800), Pad.C.Down(2, 1400, 800), Pad.C.Palm(3, 1500, 1900) });
        Assert.Equal(new[] { TouchpadGesture.TwoFingerTap }, rig.Gestures);
    }

    [Fact]
    public void ABigContactIsAPalmEvenIfThePadDoesNotFlagIt()
    {
        var rig = new Rig(Pad.Layout(slots: 3));
        rig.Touch(8, (_, _) => new[] { Pad.C.Down(1, 1000, 800), Pad.C.Down(2, 1400, 800), Pad.C.Down(3, 1500, 1900, w: 180, h: 120) });    // 45 mm wide
        Assert.Equal(new[] { TouchpadGesture.TwoFingerTap }, rig.Gestures);
    }

    [Fact]
    public void ASingleFingerInTheMiddleOfThePadDoesNothing()
    {
        var rig = new Rig(Pad.Layout());
        rig.Touch(6, (_, _) => new[] { Pad.C.Down(1, 1500, 1000) });
        Assert.Empty(rig.Gestures);
    }

    [Fact]
    public void TwoFingerScrollingDoesNothing()
    {
        var rig = new Rig(Pad.Layout(slots: 2));
        rig.Touch(60, (_, p) => new[] { Pad.C.Down(1, 1000, (long)(1800 - p * 1500)), Pad.C.Down(2, 1500, (long)(1800 - p * 1500)) });
        Assert.Empty(rig.Gestures);
    }

    // ---- building a layout from the parser's description

    private static (List<ValueCapInfo>, List<ButtonCapInfo>) Caps(int slots = 3, int reportId = 1, bool width = true, uint units = 0x11, uint exp = 0xE, int physX = 1200, int physY = 800)
    {
        var values = new List<ValueCapInfo>();
        var buttons = new List<ButtonCapInfo>();
        var layout = Pad.Layout(slots, size: width);
        for (var s = 0; s < slots; s++)
        {
            var link = s + 1;
            var f = layout.Slots[s];
            buttons.Add(new ButtonCapInfo(reportId, link, 0x0D, 0x42, f.Tip.Offset));
            buttons.Add(new ButtonCapInfo(reportId, link, 0x0D, 0x47, f.Confidence.Offset));
            values.Add(new ValueCapInfo(reportId, link, 0x0D, 0x51, 4, 0, 15, 0, 0, 0, 0, f.ContactId.Offset));
            values.Add(new ValueCapInfo(reportId, link, 0x01, 0x30, 16, 0, 3000, 0, physX, units, exp, f.X.Offset));
            values.Add(new ValueCapInfo(reportId, link, 0x01, 0x31, 16, 0, 2000, 0, physY, units, exp, f.Y.Offset));
            if (width)
            {
                values.Add(new ValueCapInfo(reportId, link, 0x0D, 0x48, 8, 0, 255, 0, 0, 0, 0, f.Width.Offset));
                values.Add(new ValueCapInfo(reportId, link, 0x0D, 0x49, 8, 0, 255, 0, 0, 0, 0, f.Height.Offset));
            }
        }
        values.Add(new ValueCapInfo(reportId, 0, 0x0D, 0x56, 16, 0, 65535, 0, 0, 0, 0, layout.ScanTime.Offset));
        values.Add(new ValueCapInfo(reportId, 0, 0x0D, 0x54, 8, 0, 5, 0, 0, 0, 0, layout.ContactCount.Offset));
        return (values, buttons);
    }

    [Fact]
    public void ALayoutIsBuiltFromTheParsersDescription()
    {
        var (v, b) = Caps();
        var r = TouchpadLayoutBuilder.Build(v, b, Pad.Layout().ReportLength);
        Assert.True(r.Ok, r.Problem);
        var layout = r.Layout!;
        var reference = Pad.Layout();
        Assert.Equal(1, layout.ReportId);
        Assert.Equal(3, layout.Slots.Count);
        Assert.Equal(reference.Slots[1].X, layout.Slots[1].X);
        Assert.Equal(reference.Slots[2].ContactId, layout.Slots[2].ContactId);
        Assert.Equal(reference.ScanTime, layout.ScanTime);
        Assert.Equal(reference.ContactCount, layout.ContactCount);
        Assert.Equal(new BitField(8 + 1, 1), layout.Slots[0].Confidence);
    }

    [Fact]
    public void ABuiltLayoutReadsReportsLikeTheReferenceLayout()
    {
        var (v, b) = Caps();
        var built = TouchpadLayoutBuilder.Build(v, b, Pad.Layout().ReportLength).Layout!;
        var reference = Pad.Layout();
        var report = Pad.Report(reference, 2, 4321, Pad.C.Down(3, 1234, 777, 50, 20), Pad.C.Down(9, 2999, 1));
        var a = TouchpadReportDecoder.TryDecode(built, report)!;
        var c = TouchpadReportDecoder.TryDecode(reference, report)!;
        Assert.Equal(c.Contacts, a.Contacts);
        Assert.Equal(c.ScanTime, a.ScanTime);
    }

    [Fact]
    public void ThePadSizeComesFromTheUnitsAndPhysicalRange()
    {
        var (v, b) = Caps(physX: 1200, physY: 800);          // centimetres with exponent -2: 12 cm by 8 cm
        var g = TouchpadLayoutBuilder.Build(v, b, 30).Layout!.Geometry;
        Assert.Equal(120.0, g.WidthMm, 6);
        Assert.Equal(80.0, g.HeightMm, 6);
        Assert.True(g.HasPhysicalSize);
        Assert.Equal(3000, g.XMax);
    }

    [Fact]
    public void ContactSizeUsesThePositionUnitsWhenWidthStatesNone()
    {
        var (v, b) = Caps();
        var g = TouchpadLayoutBuilder.Build(v, b, 30).Layout!.Geometry;
        Assert.Equal(0.04, g.ContactMmPerUnitX, 6);          // 120 mm over 3000 units
        Assert.True(g.ReportsContactSize);
    }

    [Fact]
    public void APadWithoutWidthAndHeightReportsNoContactSize()
    {
        var (v, b) = Caps(width: false);
        var layout = TouchpadLayoutBuilder.Build(v, b, 30).Layout!;
        Assert.False(layout.Geometry.ReportsContactSize);
        Assert.False(layout.Slots[0].Width.IsPresent);
    }

    [Fact]
    public void SlotsAreOrderedByTheirPlaceInTheReportWhateverOrderTheCapsComeIn()
    {
        var (v, b) = Caps(slots: 3);
        v.Reverse(); b.Reverse();
        var layout = TouchpadLayoutBuilder.Build(v, b, Pad.Layout().ReportLength).Layout!;
        Assert.True(layout.Slots[0].X.Offset < layout.Slots[1].X.Offset && layout.Slots[1].X.Offset < layout.Slots[2].X.Offset);
    }

    [Fact]
    public void ALayoutIsNotBuiltWhenAFieldCouldNotBeLocated()
    {
        var (v, b) = Caps();
        v[1] = v[1] with { BitOffset = -1 };      // slot 1's X
        var r = TouchpadLayoutBuilder.Build(v, b, 30);
        Assert.False(r.Ok);
        Assert.Contains("could not be located", r.Problem);
    }

    [Fact]
    public void ALayoutIsNotBuiltWithoutAContactCount()
    {
        var (v, b) = Caps();
        v.RemoveAll(x => x.Usage == 0x54);
        Assert.Contains("contact count", TouchpadLayoutBuilder.Build(v, b, 30).Problem);
    }

    [Fact]
    public void ALayoutIsNotBuiltFromAReportWithNoFingers()
    {
        var r = TouchpadLayoutBuilder.Build(new List<ValueCapInfo>(), new List<ButtonCapInfo>(), 30);
        Assert.False(r.Ok);
        Assert.NotNull(r.Problem);
    }

    [Fact]
    public void ALayoutWorksWithoutAScanTime()
    {
        var (v, b) = Caps();
        v.RemoveAll(x => x.Usage == 0x56);
        var layout = TouchpadLayoutBuilder.Build(v, b, 30).Layout!;
        Assert.False(layout.ScanTime.IsPresent);
    }

    [Fact]
    public void AnImplausiblePhysicalSizeIsTreatedAsUnknown()
    {
        var (v, b) = Caps(physX: 3, physY: 2);               // 0.03 mm: nonsense
        var g = TouchpadLayoutBuilder.Build(v, b, 30).Layout!.Geometry;
        Assert.False(g.HasPhysicalSize);
    }

    [Fact]
    public void APadWithNoUnitsHasNoPhysicalSizeButStillWorks()
    {
        var (v, b) = Caps(units: 0, exp: 0);
        var r = TouchpadLayoutBuilder.Build(v, b, 30);
        Assert.True(r.Ok);
        Assert.False(r.Layout!.Geometry.HasPhysicalSize);
    }

    [Fact]
    public void ThePtpFieldsMayAlsoBeDescribedAsValues()
    {
        var (v, b) = Caps();
        // A descriptor that gave the tip switch a logical range of 0 to 3 is a value, not a button.
        var tip = b.First(x => x.Usage == 0x42 && x.LinkCollection == 1);
        b.Remove(tip);
        v.Add(new ValueCapInfo(1, 1, 0x0D, 0x42, 1, 0, 1, 0, 0, 0, 0, tip.BitOffset));
        Assert.True(TouchpadLayoutBuilder.Build(v, b, Pad.Layout().ReportLength).Ok);
    }

    [Fact]
    public void ANegativeLogicalMinimumReadsSigned()
    {
        var (v, b) = Caps();
        v[1] = v[1] with { LogicalMin = -100 };
        var layout = TouchpadLayoutBuilder.Build(v, b, Pad.Layout().ReportLength).Layout!;
        Assert.True(layout.Slots[0].X.Signed);
        Assert.Equal(-100, layout.Geometry.XMin);
    }

    // ---- units

    [Theory]
    [InlineData(0x11u, 0xEu, 1200.0, 120.0)]            // centimetres, exponent -2: 12 cm
    [InlineData(0x11u, 0xFu, 1200.0, 1200.0)]           // centimetres, exponent -1: 120 cm (an odd pad, but arithmetic)
    [InlineData(0x13u, 0xDu, 5000.0, 127.0)]            // inches, exponent -3: 5 inches
    [InlineData(0x11u, 0xFFFFFFFEu, 1200.0, 120.0)]     // the exponent as a whole signed word
    [InlineData(0x11u, 0x0u, 12.0, 120.0)]              // exponent 0: 12 cm
    public void LengthUnitsBecomeMillimetres(uint units, uint exp, double extent, double expected) =>
        Assert.Equal(expected, TouchpadLayoutBuilder.ToMillimetres(units, exp, extent), 6);

    [Theory]
    [InlineData(0x0u)]          // no unit
    [InlineData(0x12u)]         // a length squared
    [InlineData(0x1011u)]       // length divided by time (a velocity)
    [InlineData(0x15u)]         // a length to the fifth
    [InlineData(0x21u)]         // rotation, not linear length
    public void AnythingButAPlainLengthIsNotAPhysicalSize(uint units) =>
        Assert.Equal(0, TouchpadLayoutBuilder.ToMillimetres(units, 0xE, 1000));
}
