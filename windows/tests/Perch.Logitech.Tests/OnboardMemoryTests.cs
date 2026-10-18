using Perch.Logitech.Core;
using Xunit;

namespace Perch.Logitech.Tests;

internal sealed class MemorySink : IBackupSink
{
    public readonly Dictionary<string, string> Files = new();
    public bool Fail;
    public string Save(string fileName, string text)
    {
        if (Fail) throw new IOException("disk full");
        Files[fileName] = text;
        return @"C:\backups\" + fileName;
    }
}

public class OnboardMemoryTests
{
    private static readonly DateTimeOffset Now = new(2026, 10, 18, 9, 30, 15, TimeSpan.Zero);

    private static async Task<(SimMouse, HidppDevice, MemorySink)> Setup()
    {
        var sim = SimMouse.Superstrike();
        var dev = await sim.Found();
        sim.Writes.Clear();
        return (sim, dev, new MemorySink());
    }

    [Fact]
    public async Task TheProfileDirectoryPointsAtTheEnabledProfile()
    {
        var (_, dev, _) = await Setup();
        var info = await OnboardMemory.ProfileInfo(dev);
        Assert.Equal((1, 3), info);
    }

    [Fact]
    public async Task ASectorIsReadInSixteenByteChunksAndEndsOnItsLastByte()
    {
        var (sim, dev, _) = await Setup();
        var before = sim.Requests;
        var sector = await OnboardMemory.ReadSector(dev, 1);
        Assert.Equal(SimMouse.Hex(SimMouse.RealSector1), sector);
        Assert.Equal(16, sim.Requests - before);
        Assert.Empty(sim.Writes);
    }

    [Fact]
    public async Task ASectorTheMouseDoesNotHaveIsNotRead()
    {
        var (_, dev, _) = await Setup();
        Assert.Null(await OnboardMemory.ReadSector(dev, 0x77));
    }

    [Fact]
    public async Task ChangingAButtonBacksUpWritesAndChecksTheSector()
    {
        var (sim, dev, sink) = await Setup();
        var outcome = await OnboardMemory.Update(dev, "proX2Superstrike", "G PRO X2 Superstrike", sink, Now, p =>
        {
            var b = p.Buttons.ToArray();
            b[3] = OnboardButtonAction.Key(0x01, 0x52);
            p.Buttons = b;
        });
        Assert.True(outcome.Succeeded, string.Join(" | ", outcome.Lines));
        // a copy of the directory and the profile was kept first
        var (name, text) = Assert.Single(sink.Files);
        Assert.Equal("proX2Superstrike-before-write-2026-10-18T09-30-15.txt", name);
        Assert.StartsWith("0000 ", text);
        Assert.Contains("\n0001 " + SimMouse.RealSector1, text);
        // the mouse holds the new profile with a good checksum, and nothing else changed
        var stored = OnboardProfileV8.TryParse(sim.Memory[1]);
        Assert.NotNull(stored);
        Assert.Equal(OnboardButtonAction.Key(0x01, 0x52), stored!.Buttons[3]);
        Assert.Equal(OnboardButtonAction.Mouse(1), stored.Buttons[0]);
        Assert.Contains(outcome.Lines, l => l.Contains("read it back: it matches"));
        // it was running its own profile, so it was told to load the new one
        Assert.Equal(1, sim.CurrentSector);
        Assert.Contains(outcome.Lines, l => l.Contains("loaded the new profile"));
    }

    [Fact]
    public async Task WritingWhatIsAlreadyThereWritesNothing()
    {
        var (sim, dev, sink) = await Setup();
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, _ => { });
        Assert.True(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("already matches"));
        Assert.Empty(sim.Writes);
    }

    [Fact]
    public async Task ADryRunSaysWhatItWouldDoAndChangesNothing()
    {
        var (sim, dev, sink) = await Setup();
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5, dryRun: true);
        Assert.True(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("Would write profile sector 1"));
        Assert.Empty(sim.Writes);
        Assert.Equal(3, OnboardProfileV8.TryParse(sim.Memory[1])!.ReportRateIndex);
    }

    [Fact]
    public async Task IfTheBackupCannotBeSavedNothingIsWritten()
    {
        var (sim, dev, sink) = await Setup();
        sink.Fail = true;
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5);
        Assert.False(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("nothing was written"));
        Assert.Empty(sim.Writes);
    }

    [Fact]
    public async Task AProfileWithABadChecksumIsNotTouched()
    {
        var (sim, dev, sink) = await Setup();
        sim.Memory[1][0x30] ^= 0xFF;
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5);
        Assert.False(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("not in a format Perch understands"));
        Assert.Empty(sim.Writes);
        Assert.Empty(sink.Files);
    }

    [Fact]
    public async Task ADirectoryWithABadChecksumIsNotTrusted()
    {
        var (sim, dev, sink) = await Setup();
        sim.Memory[0][0] ^= 0x01;
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5);
        Assert.False(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("failed its checksum"));
        Assert.Empty(sim.Writes);
        Assert.Null(await OnboardMemory.ProfileInfo(dev));
    }

    [Fact]
    public async Task AWriteThatDoesNotVerifyIsRolledBack()
    {
        var (sim, dev, sink) = await Setup();
        sim.CorruptWrites = 1;                                     // the first write is garbled in flash; the restore is fine
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5);
        Assert.False(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("did not verify") && l.Contains("original profile was put back"));
        Assert.Equal(SimMouse.Hex(SimMouse.RealSector1), sim.Memory[1]);
    }

    [Fact]
    public async Task IfTheOriginalCannotBeConfirmedBackTheBackupFileIsNamed()
    {
        var (sim, dev, sink) = await Setup();
        sim.CorruptWrites = 2;
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5);
        Assert.False(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("restore from k-before-write-"));
    }

    [Fact]
    public async Task AMouseInHostModeJustStoresTheProfile()
    {
        var (sim, dev, sink) = await Setup();
        sim.Mode = 2;
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5);
        Assert.True(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("Saved. The mouse will use it"));
        Assert.Equal(2, sim.Mode);                                 // the mode is not changed
        Assert.Equal(5, OnboardProfileV8.TryParse(sim.Memory[1])!.ReportRateIndex);
    }

    [Fact]
    public async Task ADeviceThatIsNotThereIsReportedPlainly()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        var outcome = await OnboardMemory.Update(dev, "k", "MX Master 3S", new MemorySink(), Now, _ => { });
        Assert.False(outcome.Succeeded);
        Assert.Contains("did not answer", outcome.Lines[0]);
    }

    [Fact]
    public void TheBackupTextListsEverySectorInHex()
    {
        var text = OnboardMemory.BackupText(new byte[] { 1, 2 }, new[] { (7, new byte[] { 0xAB }) });
        Assert.Equal("0000 0102\n0007 AB\n", text);
    }

    /// <summary>A line that forwards to the simulated mouse but loses the answer to one chunk write, after the chunk has landed.</summary>
    private sealed class LossyLine : IHidppLine
    {
        private readonly SimMouse inner; private readonly int dropChunk; private int chunks;
        public LossyLine(SimMouse inner, int dropChunk) { this.inner = inner; this.dropChunk = dropChunk; }
        public async Task<byte[]?> Send(byte featureIndex, byte function, byte[] parameters, int timeoutMs)
        {
            var r = await inner.Send(featureIndex, function, parameters, timeoutMs);
            if (featureIndex == inner.Index[FeatureId.OnboardProfiles] && function == 7 && ++chunks == dropChunk) return null;
            return r;
        }
        public Task Delay(int milliseconds) => Task.CompletedTask;
        public void Log(string text) => inner.Log(text);
    }

    [Fact]
    public async Task ALostAnswerEndsTheWriteAtOnceAndTheOriginalIsPutBack()
    {
        var sim = SimMouse.Superstrike();
        var dev = new HidppDevice(new LossyLine(sim, dropChunk: 3));
        await Discovery.Identify(dev, 1);
        await StatusReader.Read(dev);
        sim.Writes.Clear(); sim.ChunkWrites = 0;
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", new MemorySink(), Now, p => p.ReportRateIndex = 5);
        Assert.False(outcome.Succeeded);
        Assert.Contains(outcome.Lines, l => l.Contains("did not verify") && l.Contains("put back"));
        Assert.Equal(SimMouse.Hex(SimMouse.RealSector1), sim.Memory[1]);
        // three chunks of the new profile (the third landed but was not acknowledged: no repeat), then the 16 chunks of the restore
        Assert.Equal(3 + 16, sim.ChunkWrites);
    }

    [Fact]
    public async Task OnlyTheProfileSectorIsEverWritten()
    {
        var (sim, dev, sink) = await Setup();
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5);
        Assert.True(outcome.Succeeded);
        var addressed = sim.Writes.Where(w => w.Function == 6).Select(w => w.Params[0] << 8 | w.Params[1]).Distinct().ToList();
        Assert.Equal(new[] { 1 }, addressed);
        // the address is set before every chunk
        Assert.Equal(sim.Writes.Count(w => w.Function == 7), sim.Writes.Count(w => w.Function == 6));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(0x100)]
    [InlineData(0x105)]
    [InlineData(-1)]
    public async Task TheDirectoryAndRomSectorsAreNeverWritten(int sector)
    {
        var (sim, dev, _) = await Setup();
        Assert.False(await OnboardMemory.WriteSector(dev, sector, new byte[255]));
        Assert.Empty(sim.Writes);
        Assert.False(OnboardMemory.IsWritableSector(sector));
    }

    [Fact]
    public async Task ADirectoryThatPointsAtARomSectorIsRefused()
    {
        var (sim, dev, sink) = await Setup();
        var dir = sim.Memory[0];
        dir[0] = 0x01; dir[1] = 0x02;                        // sector 0x0102
        var crc = Crc16.Ccitt(dir.Take(253)); dir[253] = (byte)(crc >> 8); dir[254] = (byte)(crc & 0xFF);
        var outcome = await OnboardMemory.Update(dev, "k", "Mouse", sink, Now, p => p.ReportRateIndex = 5);
        Assert.False(outcome.Succeeded);
        Assert.Empty(sim.Writes);
    }
}
