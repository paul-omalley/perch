using System.Text;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>Reading the tail of the log while the logger still has it open, and finding the lines that say a device could not be opened.</summary>
public sealed class DiagnosticsLogTests : IDisposable
{
    private readonly string dir = Path.Combine(Path.GetTempPath(), "perch-log-" + Guid.NewGuid().ToString("N"));
    public DiagnosticsLogTests() { Directory.CreateDirectory(dir); }
    public void Dispose() { try { Directory.Delete(dir, true); } catch (Exception) { } }

    [Fact]
    public void TheLastLinesComeBackOldestFirstWhileTheFileIsOpenForAppend()
    {
        var path = Path.Combine(dir, "perch.log");
        using var writer = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.Read);               // as Log.cs holds it
        writer.Write(Encoding.UTF8.GetBytes("one\r\ntwo\r\nthree\r\nfour\r\n")); writer.Flush();
        Assert.Equal(new[] { "three", "four" }, LogTail.ReadLines(path, 2));
        Assert.Equal(new[] { "one", "two", "three", "four" }, LogTail.ReadLines(path, 100));
        writer.Write(Encoding.UTF8.GetBytes("five\r\n")); writer.Flush();
        Assert.Equal("five", LogTail.ReadLines(path, 1)![0]);
    }

    [Fact]
    public void AMissingFileOrAZeroCountIsNull()
    {
        Assert.Null(LogTail.ReadLines(Path.Combine(dir, "none.log"), 10));
        Assert.Null(LogTail.ReadLines(null, 10));
        File.WriteAllText(Path.Combine(dir, "a.log"), "x\n");
        Assert.Null(LogTail.ReadLines(Path.Combine(dir, "a.log"), 0));
        Assert.Null(LogTail.SizeOf(Path.Combine(dir, "none.log")));
        Assert.Equal(2, LogTail.SizeOf(Path.Combine(dir, "a.log")));
    }

    [Fact]
    public void ALongFileIsReadFromTheEndAndTheCutFirstLineIsDropped()
    {
        var path = Path.Combine(dir, "big.log");
        File.WriteAllLines(path, Enumerable.Range(1, 1000).Select(i => $"line number {i}"));
        var lines = LogTail.ReadLines(path, 5, maxBytes: 200)!;
        Assert.Equal(5, lines.Count);
        Assert.Equal("line number 1000", lines[^1]);
        var all = LogTail.ReadLines(path, 100000, maxBytes: 200)!;
        Assert.All(all, l => Assert.StartsWith("line number ", l));                            // no half line at the start
        Assert.True(all.Count < 1000);
    }

    [Fact]
    public void RefusedOpensAreFoundInEachShapeTheAppLogsAndAnEarlierRunIsIgnored()
    {
        var lines = new[]
        {
            "2026-10-26 18:00:00.000 WARN  Keyboard Old Board: could not open the VIA channel, error 5",
            "2026-10-27 09:00:01.000 INFO  Perch is running",
            "2026-10-27 09:00:02.123 WARN  Keyboard Keychron Q1: could not open the VIA channel, error 5",
            @"2026-10-27 09:00:03.000 WARN  IST Pro channel \\?\hid#vid_056e&pid_0123#7&1 ELECOM ISTPRO: Windows would not open it (error 32)",
            "2026-10-27 09:00:04.000 WARN  logitech: could not open the HID++ channel of MX Master 3S (hid#vid_046d): Access is denied",
            "2026-10-27 09:00:05.000 WARN  Keyboard Keychron Q1: could not open the VIA channel, error 5",
            "something else entirely",
        };
        var found = DeviceAccessLog.Find(lines, new DateTime(2026, 10, 27, 8, 0, 0));
        Assert.Equal(new[] { "Keychron Q1", "ELECOM ISTPRO", "MX Master 3S" }, found.Select(f => f.Name).ToArray());
        Assert.Equal("Windows error 5", found[0].Cause);
        Assert.Equal("Windows error 32", found[1].Cause);
        Assert.Equal("Access is denied", found[2].Cause);
        Assert.Equal(4, DeviceAccessLog.Find(lines).Count);                                      // with no start time, the older run counts too
        Assert.Empty(DeviceAccessLog.Find(new[] { "2026-10-27 09:00:01.000 INFO  Perch is running" }, null));
    }
}
