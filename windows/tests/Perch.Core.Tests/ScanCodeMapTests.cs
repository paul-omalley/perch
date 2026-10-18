using Perch.Core.Input;
using Xunit;

namespace Perch.Core.Tests;

public class ScanCodeMapTests
{
    [Theory]
    [InlineData(0x1E, false, 0x04)]   // A
    [InlineData(0x30, false, 0x05)]   // B
    [InlineData(0x2C, false, 0x1D)]   // Z
    [InlineData(0x02, false, 0x1E)]   // 1
    [InlineData(0x0B, false, 0x27)]   // 0
    [InlineData(0x10, false, 0x14)]   // Q
    [InlineData(0x19, false, 0x13)]   // P
    [InlineData(0x39, false, 0x2C)]   // Space
    [InlineData(0x1C, false, 0x28)]   // Enter
    [InlineData(0x01, false, 0x29)]   // Esc
    [InlineData(0x3B, false, 0x3A)]   // F1
    [InlineData(0x58, false, 0x45)]   // F12
    [InlineData(0x1D, false, 0xE0)]   // left Ctrl
    [InlineData(0x1D, true, 0xE4)]    // right Ctrl
    [InlineData(0x38, true, 0xE6)]    // right Alt
    [InlineData(0x5B, true, 0xE3)]    // left Windows
    [InlineData(0x48, true, 0x52)]    // Up
    [InlineData(0x53, true, 0x4C)]    // Delete
    [InlineData(0x1C, true, 0x58)]    // keypad Enter
    public void KnownKeys(int make, bool e0, int usage) => Assert.Equal(usage, ScanCodeMap.Usage(make, e0));

    [Fact]
    public void FakeShiftsAreIgnored()
    {
        Assert.Null(ScanCodeMap.Usage(0x2A, true));
        Assert.Null(ScanCodeMap.Usage(0x36, true));
    }

    [Fact]
    public void PauseComesFromTheVirtualKey() => Assert.Equal(0x48, ScanCodeMap.Usage(0, false, 0x13));

    [Fact]
    public void EveryLetterIsDistinct()
    {
        var seen = new HashSet<int>();
        for (var make = 0x10; make <= 0x32; make++)
        {
            var u = ScanCodeMap.Usage(make, false);
            if (u is >= 0x04 and <= 0x1D) Assert.True(seen.Add(u.Value));
        }
        Assert.Equal(26, seen.Count);
    }

    [Fact]
    public void UnknownKeyIsNull() => Assert.Null(ScanCodeMap.Usage(0x7F, false));
}
