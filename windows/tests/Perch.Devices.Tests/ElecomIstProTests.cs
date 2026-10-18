using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

/// <summary>A port of the Mac's ElecomProtocolTests ("ELECOM IST Pro resolution messages").</summary>
public class ElecomIstProTests
{
    private static string Hex(byte[] f) => string.Concat(f.Take(10).Select(b => b.ToString("x2")));

    [Fact]
    public void TheMessagesMatchWhatMouseAssistantSent()
    {
        // Captured from Mouse Assistant: stage 2 set to 1100 (0x0B), direct and through the dongle.
        Assert.Equal("05006201050005000000", Hex(ElecomIstPro.SetStageFrame(0, 500, false)));
        Assert.Equal("0500620106000b000000", Hex(ElecomIstPro.SetStageFrame(1, 1100, false)));
        Assert.Equal("0500620107000f000000", Hex(ElecomIstPro.SetStageFrame(2, 1500, false)));
        Assert.StartsWith("050062400100000000", Hex(ElecomIstPro.CommitFrame(false)));
        Assert.StartsWith("05040062010500050000", Hex(ElecomIstPro.SetStageFrame(0, 500, true)));
        Assert.StartsWith("050400620106000b00", Hex(ElecomIstPro.SetStageFrame(1, 1100, true)));
        Assert.StartsWith("0504006240010000", Hex(ElecomIstPro.CommitFrame(true)));
        Assert.Equal(64, ElecomIstPro.SetStageFrame(1, 1000, false).Length);
        Assert.Equal(64, ElecomIstPro.CommitFrame(true).Length);
    }

    [Fact]
    public void ASequenceIsEveryStageThenTheCommit()
    {
        var seq = ElecomIstPro.Sequence(new[] { 500, 1100, 1500 }, false);
        Assert.Equal(4, seq.Count);
        Assert.Equal(new byte[] { 0x01, 0x01, 0x01, 0x40 }, seq.Select(f => f[3]).ToArray());
        Assert.Equal(new byte[] { 5, 11, 15, 0 }, seq.Select(f => f[6]).ToArray());
    }

    [Fact]
    public void AShortListOfStagesIsFilledFromTheDefaults()
    {
        var seq = ElecomIstPro.Sequence(new[] { 700 }, false);
        Assert.Equal(new byte[] { 7, 10, 15, 0 }, seq.Select(f => f[6]).ToArray());
    }

    [Fact]
    public void ValuesAreKeptInRangeAndInHundreds()
    {
        Assert.Equal(1000, ElecomIstPro.Clamped(1049));
        Assert.Equal(1100, ElecomIstPro.Clamped(1050));
        Assert.Equal(100, ElecomIstPro.Clamped(5));
        Assert.Equal(100, ElecomIstPro.Clamped(-4000));
        Assert.Equal(12000, ElecomIstPro.Clamped(99999));
        Assert.Equal(12000, ElecomIstPro.Clamped(int.MaxValue));
        Assert.Equal(120, ElecomIstPro.CpiChoices.Count);
        Assert.Equal(100, ElecomIstPro.CpiChoices[0]);
        Assert.Equal(12000, ElecomIstPro.CpiChoices[^1]);
    }

    [Fact]
    public void RepliesAreRecognisedByTheirEcho()
    {
        var request = ElecomIstPro.SetStageFrame(1, 1100, false);
        // From the capture: 05 00 62 21 06 00 0b 00 ...
        var reply = new byte[] { 0x05, 0x00, 0x62, 0x21, 0x06, 0x00, 0x0B, 0x00 }.Concat(new byte[56]).ToArray();
        Assert.True(ElecomIstPro.Answers(reply, request, false));
        var wrong = (byte[])reply.Clone(); wrong[4] = 0x07;
        Assert.False(ElecomIstPro.Answers(wrong, request, false));

        var bridgedRequest = ElecomIstPro.SetStageFrame(1, 1100, true);
        var bridgedReply = new byte[] { 0x05, 0x04, 0x00, 0x62, 0x21, 0x06, 0x00, 0x0B }.Concat(new byte[56]).ToArray();
        Assert.True(ElecomIstPro.Answers(bridgedReply, bridgedRequest, true));

        // A commit is answered with command 0x21 too (from the capture: 05 00 62 21 01 00 0a 00).
        var commitReply = new byte[] { 0x05, 0x00, 0x62, 0x21, 0x01, 0x00, 0x0A, 0x00 }.Concat(new byte[56]).ToArray();
        Assert.True(ElecomIstPro.Answers(commitReply, ElecomIstPro.CommitFrame(false), false));

        // A stage must echo the value we sent, not just its id.
        var stale = (byte[])reply.Clone(); stale[6] = 0x0A;
        Assert.False(ElecomIstPro.Answers(stale, request, false));

        // The dongle's "still working" answer is not an answer.
        var pending = new byte[] { 0x05, 0x80, 0x00, 0x62, 0x21, 0x06 }.Concat(new byte[58]).ToArray();
        Assert.False(ElecomIstPro.Answers(pending, bridgedRequest, true));
    }

    [Fact]
    public void NothingAndShortRepliesAreNotAnswers()
    {
        var request = ElecomIstPro.SetStageFrame(0, 500, false);
        Assert.False(ElecomIstPro.Answers(null, request, false));
        Assert.False(ElecomIstPro.Answers(new byte[] { 5, 0, 0x62 }, request, false));
        Assert.False(ElecomIstPro.Answers(new byte[64], request, false));
    }

    [Fact]
    public void NormaliseKeepsThreeValidStages()
    {
        Assert.Equal(new[] { 500, 1000, 1500 }, ElecomIstPro.NormaliseStages(null));
        Assert.Equal(new[] { 100, 12000, 1500 }, ElecomIstPro.NormaliseStages(new[] { 3, 50000 }));
        Assert.Equal(new[] { 200, 300, 400 }, ElecomIstPro.NormaliseStages(new[] { 200, 300, 400, 500 }));
    }
}
