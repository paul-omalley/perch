using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

public class IstProCpiWriterTests
{
    /// <summary>A pretend feature channel that answers the way the mouse does, with knobs for the ways it fails.</summary>
    private sealed class FakeChannel : IFeatureChannel
    {
        public string Name { get; }
        public bool Bridged;
        public bool AcceptWrites = true;
        public int IgnoreFirstWrites;          // writes accepted by Windows but never answered by the mouse
        public int PendingPollsBeforeAnswer;   // the dongle's "05 80 ..." before the real answer
        public readonly List<byte[]> Written = new();
        private byte[]? last;
        private int pending;
        private int writesSeen;

        public FakeChannel(string name, bool bridged = false) { Name = name; Bridged = bridged; }

        public bool SetFeature(byte[] report)
        {
            if (!AcceptWrites) return false;
            Written.Add(report);
            writesSeen++;
            if (writesSeen <= IgnoreFirstWrites) { last = null; return true; }
            last = report;
            pending = PendingPollsBeforeAnswer;
            return true;
        }

        public byte[]? GetFeature(byte reportId)
        {
            if (last == null) return new byte[64];
            if (pending > 0) { pending--; return new byte[] { 5, 0x80, 0, 0x62, 0x21, 0 }.Concat(new byte[58]).ToArray(); }
            var reply = (byte[])last.Clone();
            var b = Bridged ? 4 : 3;           // index of the command byte
            reply[b] = 0x21;                   // the mouse answers every message with command 0x21
            return reply;
        }
    }

    private static readonly Action<int> NoSleep = _ => { };

    [Fact]
    public void ASuccessfulSendWritesEveryStageThenTheCommitAndIsConfirmed()
    {
        var c = new FakeChannel("a");
        var o = IstProCpiWriter.Apply(new[] { c }, new[] { 500, 1100, 1500 }, false, NoSleep);
        Assert.True(o.Confirmed);
        Assert.Equal(1, o.Attempts);
        Assert.Equal(4, c.Written.Count);
        Assert.Equal(new[] { 500, 1100, 1500 }, o.Stages);
        Assert.Equal("a", o.Channel);
    }

    [Fact]
    public void TheDonglesStillWorkingAnswersAreWaitedOut()
    {
        var c = new FakeChannel("d", bridged: true) { PendingPollsBeforeAnswer = 20 };
        var o = IstProCpiWriter.Apply(new[] { c }, new[] { 500, 1000, 1500 }, true, NoSleep);
        Assert.True(o.Confirmed);
        Assert.Equal(4, c.Written.Count);
    }

    [Fact]
    public void AFailedSendIsRepeatedOnceAndThenSaysSo()
    {
        var c = new FakeChannel("d", bridged: true) { IgnoreFirstWrites = 100 };
        var o = IstProCpiWriter.Apply(new[] { c }, new[] { 500, 1000, 1500 }, true, NoSleep);
        Assert.False(o.Confirmed);
        Assert.Equal(2, o.Attempts);
        Assert.Contains("did not answer", o.Failure);
        // Two attempts, each stopping at the first message nobody answered.
        Assert.Equal(2, c.Written.Count);
    }

    [Fact]
    public void AnAttemptThatFailsOnceAndThenWorksIsConfirmedOnTheSecondTry()
    {
        var c = new FakeChannel("d", bridged: true) { IgnoreFirstWrites = 1 };
        var o = IstProCpiWriter.Apply(new[] { c }, new[] { 500, 1000, 1500 }, true, NoSleep);
        Assert.True(o.Confirmed);
        Assert.Equal(2, o.Attempts);
    }

    [Fact]
    public void TheFirstMessageGoesToEachChannelUntilOneAcceptsAndTheRestOnlyToThatOne()
    {
        var wrong = new FakeChannel("wrong") { AcceptWrites = false };     // an interface without feature report 5 refuses it at once
        var right = new FakeChannel("right");
        var o = IstProCpiWriter.Apply(new[] { wrong, right }, new[] { 500, 1000, 1500 }, false, NoSleep);
        Assert.True(o.Confirmed);
        Assert.Empty(wrong.Written);
        Assert.Equal(4, right.Written.Count);
        Assert.Equal("right", o.Channel);
    }

    [Fact]
    public void WhenEveryChannelRefusesNothingIsClaimed()
    {
        var a = new FakeChannel("a") { AcceptWrites = false };
        var o = IstProCpiWriter.Apply(new[] { a }, new[] { 500, 1000, 1500 }, false, NoSleep);
        Assert.False(o.Confirmed);
        Assert.Contains("refused", o.Failure);
        Assert.Null(o.Channel);
    }

    [Fact]
    public void NoChannelsAtAllIsAFailureNotACrash()
    {
        var o = IstProCpiWriter.Apply(Array.Empty<IFeatureChannel>(), new[] { 500, 1000, 1500 }, false, NoSleep);
        Assert.False(o.Confirmed);
    }

    [Fact]
    public void ValuesAreClampedBeforeTheyAreSent()
    {
        var c = new FakeChannel("a");
        var o = IstProCpiWriter.Apply(new[] { c }, new[] { 1, 99999, 1050 }, false, NoSleep);
        Assert.True(o.Confirmed);
        Assert.Equal(new[] { 100, 12000, 1100 }, o.Stages);
        Assert.Equal(new byte[] { 1, 120, 11, 0 }, c.Written.Select(w => w[6]).ToArray());
    }

    [Fact]
    public void ItNeverSleepsForeverAndNeverWritesMoreThanTwoSequences()
    {
        var c = new FakeChannel("a") { IgnoreFirstWrites = int.MaxValue };
        var slept = 0;
        IstProCpiWriter.Apply(new[] { c }, new[] { 500, 1000, 1500 }, false, ms => slept += ms);
        Assert.True(slept < 2000);
        Assert.True(c.Written.Count <= 2);
    }

    /// <summary>Takes every write but never answers it, and always returns the same latched answer.</summary>
    private sealed class LatchedChannel : IFeatureChannel
    {
        public string Name => "latched";
        public int Writes;
        public bool SetFeature(byte[] report) { Writes++; return true; }
        public byte[]? GetFeature(byte reportId) => new byte[] { 5, 0, 0x62, 0x21, 0x05, 0, 0x05, 0 }.Concat(new byte[56]).ToArray();   // an old answer to "stage 1 = 500"
    }

    [Fact]
    public void AnOldLatchedAnswerIsNotTheAnswerToANewMessage()
    {
        // The latched answer matches the first message exactly (stage 1 = 500), but it was there before the send.
        var c = new LatchedChannel();
        var o = IstProCpiWriter.Apply(new IFeatureChannel[] { c }, new[] { 500, 1000, 1500 }, false, NoSleep);
        Assert.False(o.Confirmed);
        Assert.Equal(2, o.Attempts);
    }

    [Fact]
    public void AChannelThatTakesTheWriteButNeverAnswersIsNotChosenAndTheNextOneIsTried()
    {
        var silent = new FakeChannel("silent") { IgnoreFirstWrites = int.MaxValue };
        var good = new FakeChannel("good");
        var o = IstProCpiWriter.Apply(new[] { silent, good }, new[] { 500, 1000, 1500 }, false, NoSleep);
        Assert.True(o.Confirmed);
        Assert.Equal("good", o.Channel);
        Assert.Equal(1, o.Attempts);
        Assert.Single(silent.Written);
        Assert.Equal(4, good.Written.Count);
    }

    [Fact]
    public void ASecondAttemptStartsAgainFromTheFirstCandidate()
    {
        var first = new FakeChannel("first") { IgnoreFirstWrites = 1 };     // silent once, then fine
        var second = new FakeChannel("second") { IgnoreFirstWrites = int.MaxValue };
        var o = IstProCpiWriter.Apply(new[] { first, second }, new[] { 500, 1000, 1500 }, false, NoSleep);
        Assert.True(o.Confirmed);
        Assert.Equal("first", o.Channel);
        Assert.Equal(2, o.Attempts);
    }

    [Fact]
    public void NoKnownChannelIsAClearFailure()
    {
        var o = IstProCpiWriter.Apply(Array.Empty<IFeatureChannel>(), new[] { 500, 1000, 1500 }, false, NoSleep);
        Assert.False(o.Confirmed);
        Assert.Contains("report 5", o.Failure);
    }
}
