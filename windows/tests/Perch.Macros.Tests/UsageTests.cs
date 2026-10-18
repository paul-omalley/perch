using Perch.Core.Input;
using Perch.Macros.Core;
using Xunit;

namespace Perch.Macros.Tests;

public class UsageTests
{
    /// <summary>Every (scan code, extended) pair the forward table knows, with the usage it gives.</summary>
    private static List<(int Scan, bool Ext, int Usage)> Forward()
    {
        var list = new List<(int, bool, int)>();
        foreach (var ext in new[] { false, true })
            for (var scan = 0; scan <= 0xFF; scan++)
                if (ScanCodeMap.Usage(scan, ext) is { } u) list.Add((scan, ext, u));
        return list;
    }

    [Fact]
    public void TheForwardTableIsNotEmpty() => Assert.True(Forward().Count > 100);

    [Fact]
    public void EveryUsageInTheForwardTableCanBePlayedAndComesBackAsItself()
    {
        foreach (var (scan, ext, usage) in Forward())
        {
            var key = UsageKeys.Resolve(usage);
            Assert.True(key.HasValue, $"usage 0x{usage:X2} (scan 0x{scan:X2}, extended {ext}) has no way back");
            Assert.Equal(usage, ScanCodeMap.Usage(key!.Value.Scan, key.Value.Extended, key.Value.VirtualKey));
        }
    }

    [Fact]
    public void EveryResolvedUsageComesFromTheForwardTable()
    {
        var known = Forward().Select(f => f.Usage).ToHashSet();
        foreach (var usage in UsageKeys.SupportedUsages.Where(u => u != UsageKeys.PauseUsage))
            Assert.Contains(usage, known);
    }

    [Fact]
    public void NoTwoScanCodesShareAUsage()
    {
        var all = Forward();
        Assert.Equal(all.Count, all.Select(f => f.Usage).Distinct().Count());
    }

    [Fact]
    public void ThereIsOneResolvedKeyPerForwardKeyPlusPause()
    {
        Assert.Equal(Forward().Select(f => f.Usage).Distinct().Count() + 1, UsageKeys.SupportedUsages.Count);
    }

    [Fact]
    public void TheCommonKeysHaveTheScanCodesAKeyboardSends()
    {
        Assert.Equal(new ScanKey(0x1E, false, 0), UsageKeys.Resolve(0x04));     // A
        Assert.Equal(new ScanKey(0x02, false, 0), UsageKeys.Resolve(0x1E));     // 1
        Assert.Equal(new ScanKey(0x0B, false, 0), UsageKeys.Resolve(0x27));     // 0
        Assert.Equal(new ScanKey(0x1C, false, 0), UsageKeys.Resolve(0x28));     // Enter
        Assert.Equal(new ScanKey(0x01, false, 0), UsageKeys.Resolve(0x29));     // Esc
        Assert.Equal(new ScanKey(0x39, false, 0), UsageKeys.Resolve(0x2C));     // Space
        Assert.Equal(new ScanKey(0x3B, false, 0), UsageKeys.Resolve(0x3A));     // F1
        Assert.Equal(new ScanKey(0x1D, false, 0), UsageKeys.Resolve(0xE0));     // Left Ctrl
        Assert.Equal(new ScanKey(0x2A, false, 0), UsageKeys.Resolve(0xE1));     // Left Shift
        Assert.Equal(new ScanKey(0x36, false, 0), UsageKeys.Resolve(0xE5));     // Right Shift
    }

    [Fact]
    public void ExtendedKeysCarryTheExtendedFlag()
    {
        Assert.Equal(new ScanKey(0x1D, true, 0), UsageKeys.Resolve(0xE4));      // Right Ctrl
        Assert.Equal(new ScanKey(0x38, true, 0), UsageKeys.Resolve(0xE6));      // Right Alt
        Assert.Equal(new ScanKey(0x5B, true, 0), UsageKeys.Resolve(0xE3));      // Left Win
        Assert.Equal(new ScanKey(0x5C, true, 0), UsageKeys.Resolve(0xE7));      // Right Win
        Assert.Equal(new ScanKey(0x48, true, 0), UsageKeys.Resolve(0x52));      // Up arrow
        Assert.Equal(new ScanKey(0x53, true, 0), UsageKeys.Resolve(0x4C));      // Delete
        Assert.Equal(new ScanKey(0x1C, true, 0), UsageKeys.Resolve(0x58));      // Numpad Enter
    }

    [Fact]
    public void TheNumpadAndTheMainBlockDoNotCollide()
    {
        Assert.NotEqual(UsageKeys.Resolve(0x28), UsageKeys.Resolve(0x58));       // Enter and Numpad Enter
        Assert.NotEqual(UsageKeys.Resolve(0x38), UsageKeys.Resolve(0x54));       // / and Numpad /
        Assert.NotEqual(UsageKeys.Resolve(0xE0), UsageKeys.Resolve(0xE4));       // left and right Ctrl
    }

    [Fact]
    public void PauseIsSentByVirtualKey()
    {
        var pause = UsageKeys.Resolve(UsageKeys.PauseUsage)!.Value;
        Assert.True(pause.UsesVirtualKey);
        Assert.Equal(0x13, pause.VirtualKey);
        Assert.False(UsageKeys.Resolve(0x04)!.Value.UsesVirtualKey);
    }

    [Theory]
    [InlineData(0x00)]
    [InlineData(0x03)]
    [InlineData(0x66)]     // Power
    [InlineData(0xE8)]
    [InlineData(0x1000)]
    public void KeysThatHaveNoScanCodeAreNotSupported(int usage)
    {
        Assert.False(UsageKeys.IsSupported(usage));
        Assert.Null(UsageKeys.Resolve(usage));
    }

    [Fact]
    public void EverySupportedUsageIsAKeyboardUsage()
    {
        Assert.All(UsageKeys.SupportedUsages, u => Assert.True(UsageKeys.IsKeyboardUsage(u)));
    }

    [Fact]
    public void LettersAndDigitsAreAllPlayable()
    {
        for (var u = 0x04; u <= 0x27; u++) Assert.True(UsageKeys.IsSupported(u), $"0x{u:X2}");
        for (var u = 0x3A; u <= 0x45; u++) Assert.True(UsageKeys.IsSupported(u), $"F key 0x{u:X2}");
        for (var u = 0xE0; u <= 0xE7; u++) Assert.True(UsageKeys.IsSupported(u), $"modifier 0x{u:X2}");
    }

    [Theory]
    [InlineData(0x04, "A")]
    [InlineData(0x1D, "Z")]
    [InlineData(0x1E, "1")]
    [InlineData(0x26, "9")]
    [InlineData(0x27, "0")]
    [InlineData(0x28, "Enter")]
    [InlineData(0x29, "Esc")]
    [InlineData(0x2C, "Space")]
    [InlineData(0x3A, "F1")]
    [InlineData(0x45, "F12")]
    [InlineData(0x68, "F13")]
    [InlineData(0x73, "F24")]
    [InlineData(0x59, "Numpad 1")]
    [InlineData(0x62, "Numpad 0")]
    [InlineData(0x52, "Up")]
    [InlineData(0xE0, "Left Ctrl")]
    [InlineData(0xE3, "Left Win")]
    [InlineData(0xE7, "Right Win")]
    [InlineData(0xAB, "Key 0xAB")]
    public void KeysHaveReadableNames(int usage, string name) => Assert.Equal(name, UsageNames.Name(usage));

    [Fact]
    public void EverySupportedKeyHasAName()
    {
        Assert.All(UsageKeys.SupportedUsages, u => Assert.DoesNotContain("Key 0x", UsageNames.Name(u)));
    }

    [Fact]
    public void ModifiersAreRecognised()
    {
        Assert.True(UsageNames.IsModifier(0xE0));
        Assert.True(UsageNames.IsModifier(0xE7));
        Assert.False(UsageNames.IsModifier(0x04));
    }

    [Fact]
    public void FromScanMatchesTheForwardTable()
    {
        Assert.Equal(0x04, UsageKeys.FromScan(0x1E, false));
        Assert.Equal(0xE4, UsageKeys.FromScan(0x1D, true));
        Assert.Equal(0x48, UsageKeys.FromScan(0, false, 0x13));
        Assert.Null(UsageKeys.FromScan(0x7F, false));
    }
}
