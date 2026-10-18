using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class ViaProtocolTests
{
    [Fact]
    public void EveryRequestIsOneThirtyTwoBytePacketStartingWithItsCommand()
    {
        var requests = new[]
        {
            Via.RequestProtocolVersion(), Via.RequestLayerCount(), Via.RequestLayoutOptions(), Via.RequestMacroCount(), Via.RequestMacroBufferSize(),
            Via.RequestKeymapBuffer(28, 28), Via.RequestMacroBuffer(0, 28), Via.RequestKeycode(3, 0, 0), Via.SetKeycode(3, 0, 0, 4),
            Via.RequestEncoder(0, 0, true), Via.SetEncoder(0, 0, true, 4), Via.SetLayoutOptions(5), Via.SaveCustomChannel(21),
        };
        Assert.All(requests, r => Assert.Equal(32, r.Length));
        Assert.Equal(0x01, Via.RequestProtocolVersion()[0]);
        Assert.Equal(0x11, Via.RequestLayerCount()[0]);
        Assert.Equal(new byte[] { 0x02, 0x02 }, Via.RequestLayoutOptions().Take(2));
        Assert.Equal(new byte[] { 0x12, 0x00, 0x1C, 28 }, Via.RequestKeymapBuffer(28, 28).Take(4));
        Assert.Equal(new byte[] { 0x0E, 0x01, 0x00, 28 }, Via.RequestMacroBuffer(256, 28).Take(4));
        Assert.Equal(new byte[] { 0x0F, 0x00, 0x1C, 3, 0x61, 0x62, 0x63 }, Via.WriteMacroBuffer(28, new byte[] { 0x61, 0x62, 0x63 }).Take(7));
    }

    [Fact]
    public void SettingAKeycodeIsLayerRowColumnThenTheCodeBigEndian()
    {
        Assert.Equal(new byte[] { 0x05, 3, 0, 0, 0x7C, 0x16 }, Via.SetKeycode(3, 0, 0, 0x7C16).Take(6));
        Assert.Equal(new byte[] { 0x04, 3, 0, 0 }, Via.RequestKeycode(3, 0, 0).Take(4));
        Assert.Equal(new byte[] { 0x15, 1, 0, 1, 0x00, 0xA9 }, Via.SetEncoder(1, 0, true, 0xA9).Take(6));
    }

    [Fact]
    public void RepliesAreReadFromTheirFields()
    {
        Assert.Equal(12, Via.ProtocolVersion(Via.Pad(0x01, 0x00, 0x0C)));
        Assert.Equal(0x010C, Via.ProtocolVersion(Via.Pad(0x01, 0x01, 0x0C)));
        Assert.Null(Via.ProtocolVersion(Via.Pad(0x02, 0, 12)));
        Assert.Equal(4, Via.LayerCount(Via.Pad(0x11, 4)));
        Assert.Equal(16, Via.MacroCount(Via.Pad(0x0C, 16)));
        Assert.Equal(1207, Via.MacroBufferSize(Via.Pad(0x0D, 0x04, 0xB7)));
        Assert.Equal(0x01020304u, Via.LayoutOptions(Via.Pad(0x02, 0x02, 1, 2, 3, 4)));
        Assert.Null(Via.LayoutOptions(Via.Pad(0x02, 0x04, 1, 2, 3, 4)));
        Assert.Equal((ushort)0x7C16, Via.Keycode(Via.Pad(0x04, 3, 0, 0, 0x7C, 0x16), 3, 0, 0));
        Assert.Null(Via.Keycode(Via.Pad(0x04, 3, 0, 1, 0x7C, 0x16), 3, 0, 0));        // a reply about another key
        Assert.Equal(new byte[] { 1, 2, 3 }, Via.BufferData(Via.Pad(0x12, 0, 0, 3, 1, 2, 3), 0, 3));
        Assert.Null(Via.BufferData(new byte[5], 0, 3));
        Assert.Null(Via.BufferData(Via.Pad(0x12, 0, 0, 29), 0, 29));
        Assert.Null(Via.BufferData(Via.Pad(0x12, 0, 28, 3, 1, 2, 3), 0, 3));         // a reply about another offset
        Assert.Null(Via.BufferData(Via.Pad(0x12, 0, 0, 4, 1, 2, 3, 4), 0, 3));       // ... or another size
        Assert.Equal((ushort)0x00A9, Via.EncoderCode(Via.Pad(0x14, 0, 0, 1, 0x00, 0xA9), 0, 0, true));
        Assert.Null(Via.EncoderCode(Via.Pad(0x14, 0, 0, 1, 0x00, 0xA9), 0, 0, false));  // the other direction
        Assert.Null(Via.EncoderCode(Via.Pad(0x14, 1, 0, 1, 0x00, 0xA9), 0, 0, true));   // another layer
    }

    [Fact]
    public void ARepliesIsRecognisedByItsCommandByteOrAsUnhandled()
    {
        var req = Via.RequestLayerCount();
        Assert.True(Via.IsReply(Via.Pad(0x11, 4), req));
        Assert.False(Via.IsReply(Via.Pad(0x01, 0, 12), req));
        Assert.True(Via.IsReply(Via.Pad(0xFF), req));
        Assert.True(Via.IsUnhandled(Via.Pad(0xFF)));
        Assert.False(Via.IsReply(Array.Empty<byte>(), req));
    }

    [Fact]
    public void AReplyMustRepeatWhatTheRequestWasAbout()
    {
        // Reads of a buffer: command, offset and size.
        var read = Via.RequestKeymapBuffer(56, 28);
        Assert.True(Via.IsReply(Via.Pad(0x12, 0, 56, 28, 1, 2), read));
        Assert.False(Via.IsReply(Via.Pad(0x12, 0, 28, 28, 1, 2), read));              // the chunk before
        Assert.False(Via.IsReply(Via.Pad(0x12, 0, 56, 12, 1, 2), read));              // another size
        Assert.False(Via.IsReply(Via.Pad(0x0E, 0, 56, 28, 1, 2), read));              // the macro buffer's answer
        Assert.True(Via.IsReply(Via.Pad(0xFF, 0, 56, 28), read));                      // "I do not know that command", about this request
        Assert.False(Via.IsReply(Via.Pad(0xFF, 0, 0, 28), read));                      // ... but not about another one
        // One key: layer, row and column; setting one also repeats the code.
        Assert.True(Via.IsReply(Via.Pad(0x04, 3, 0, 0, 0, 4), Via.RequestKeycode(3, 0, 0)));
        Assert.False(Via.IsReply(Via.Pad(0x04, 3, 0, 1, 0, 4), Via.RequestKeycode(3, 0, 0)));
        Assert.True(Via.IsReply(Via.Pad(0x05, 3, 0, 0, 0, 4), Via.SetKeycode(3, 0, 0, 4)));
        Assert.False(Via.IsReply(Via.Pad(0x05, 3, 0, 0, 0, 5), Via.SetKeycode(3, 0, 0, 4)));
        // A knob: layer, knob and direction.
        Assert.True(Via.IsReply(Via.Pad(0x14, 1, 0, 1, 0, 9), Via.RequestEncoder(1, 0, true)));
        Assert.False(Via.IsReply(Via.Pad(0x14, 1, 0, 0, 0, 9), Via.RequestEncoder(1, 0, true)));
        // A menu control: channel and value id.
        var menu = new ViaMenuAddress("x", 21, new byte[] { 2 });
        Assert.True(Via.IsReply(Via.Pad(0x08, 21, 2, 7), Via.RequestMenuValue(menu)));
        Assert.False(Via.IsReply(Via.Pad(0x08, 21, 3, 7), Via.RequestMenuValue(menu)));
        Assert.False(Via.IsReply(Via.Pad(0x08, 22, 2, 7), Via.RequestMenuValue(menu)));
        // Keychron's misc command: the sub-command.
        Assert.True(Via.IsReply(Via.Pad(0xA7, 0x05, 0, 0, 4, 5), Keychron.RequestDebounce()));
        Assert.False(Via.IsReply(Via.Pad(0xA7, 0x0B, 0, 0, 4, 5), Keychron.RequestDebounce()));
    }

    [Fact]
    public void ChunksCoverTheBufferTwentyEightBytesAtATime()
    {
        Assert.Equal(new[] { (0, 28), (28, 28), (56, 4) }, Via.Chunks(60));
        Assert.Empty(Via.Chunks(0));
        Assert.Equal(new[] { (0, 28) }, Via.Chunks(28));
        Assert.Equal(1207, Via.Chunks(1207).Sum(c => c.Size));
    }

    [Fact]
    public void WindowsReportsCarryTheReportIdThenThePacket()
    {
        var packet = Via.RequestProtocolVersion();
        var report = ViaFraming.ToOutputReport(packet, 33)!;
        Assert.Equal(33, report.Length);
        Assert.Equal(0, report[0]);
        Assert.Equal(0x01, report[1]);
        Assert.Equal(packet, report.Skip(1));
        Assert.Null(ViaFraming.ToOutputReport(packet, 32));            // no room for the report id: not how VIA's channel is declared
        Assert.Null(ViaFraming.ToOutputReport(new byte[10], 33));
        Assert.Equal(33, ViaFraming.ToOutputReport(packet, 0)!.Length);
    }

    [Fact]
    public void AnInputReportLosesItsLeadingReportId()
    {
        var packet = Via.Pad(0x01, 0x00, 0x0C);
        var report = new byte[33];
        Array.Copy(packet, 0, report, 1, 32);
        Assert.Equal(packet, ViaFraming.FromInputReport(report));
        Assert.Equal(packet, ViaFraming.FromInputReport(packet));             // already just the packet
        Assert.Null(ViaFraming.FromInputReport(new byte[12]));
    }

    [Fact]
    public void AKeymapKnowsItsShape()
    {
        var map = new ViaKeymap(2, 2, 3, new ushort[] { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 });
        Assert.Equal((ushort)9, map.Code(1, 0, 2));
        Assert.Null(map.Code(2, 0, 0));
        Assert.Null(map.Code(0, 2, 0));
        Assert.Null(map.Code(0, 0, 3));
        Assert.Null(map.Code(-1, 0, 0));
        var bytes = map.ToBytes();
        Assert.Equal(24, bytes.Length);
        Assert.Equal(map, ViaKeymap.FromBytes(2, 2, 3, bytes));
        Assert.Null(ViaKeymap.FromBytes(2, 2, 3, new byte[23]));
        var other = map.Clone();
        other.Set(99, 1, 1, 1);
        Assert.Equal(new[] { (1, 1, 1, (ushort)99) }, other.Differences(map));
        Assert.Empty(other.Differences(new ViaKeymap(1, 2, 3)));
    }
}
