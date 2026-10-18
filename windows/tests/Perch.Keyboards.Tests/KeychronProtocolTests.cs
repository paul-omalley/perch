using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>A port of the Mac app's KeychronProtocolTests. The packets follow Keychron's open firmware.</summary>
public class KeychronProtocolTests
{
    private static byte[] P(params byte[] bytes) => Via.Pad(bytes);

    [Fact]
    public void RequestsAreAddressedToTheMiscCommand()
    {
        Assert.Equal(new byte[] { 0xA2, 0 }, Keychron.RequestFeatures().Take(2));
        Assert.Equal(new byte[] { 0xA7, 0x01, 0 }, Keychron.RequestMiscVersion().Take(3));
        Assert.Equal(new byte[] { 0xA7, 0x05 }, Keychron.RequestDebounce().Take(2));
        Assert.Equal(new byte[] { 0xA7, 0x06, 4, 7 }, Keychron.SetDebounce(4, 7).Take(4));
        Assert.Equal(new byte[] { 0xA7, 0x08, 1, 2 }, Keychron.RequestSnapClick(1, 2).Take(4));
        Assert.Equal(new byte[] { 0xA7, 0x0A }, Keychron.SaveSnapClick().Take(2));
        Assert.Equal(new byte[] { 0xA7, 0x0B }, Keychron.RequestLowPower().Take(2));
        Assert.Equal(32, Keychron.RequestFeatures().Length);
    }

    [Fact]
    public void FeatureBitsAreReadFromTheThirdByte()
    {
        // get_support_feature writes a zero then the bits after the command.
        var f = Keychron.ParseFeatures(P(0xA2, 0, 0b1110_0110));
        Assert.Equal(Keychron.Features.Bluetooth | Keychron.Features.Receiver24G | Keychron.Features.DynamicDebounce | Keychron.Features.SnapClick | Keychron.Features.KeychronRgb, f);
        Assert.False(f!.Value.HasFlag(Keychron.Features.AnalogMatrix));
        Assert.Null(Keychron.ParseFeatures(P(0xFF, 0, 1)));
    }

    [Fact]
    public void MiscVersionAndFeaturesAreRead()
    {
        var misc = Keychron.ParseMiscFeatures(P(0xA7, 0x01, 0, 0x02, 0x00, 0b0001_1111));
        Assert.Equal(2, misc!.Value.Version);
        Assert.Equal(Keychron.MiscFeatures.DfuInfo | Keychron.MiscFeatures.Language | Keychron.MiscFeatures.Debounce | Keychron.MiscFeatures.SnapClick | Keychron.MiscFeatures.WirelessLowPower, misc.Value.Features);
        Assert.Null(Keychron.ParseMiscFeatures(P(0xA7, 0x01, 1, 2, 0, 0)));          // status 1 is a refusal
        Assert.Null(Keychron.ParseMiscFeatures(P(0xFF, 0x01)));                      // an unsupported command comes back as 0xFF
    }

    [Fact]
    public void TheFirmwareVersionIsText()
    {
        var text = System.Text.Encoding.UTF8.GetBytes("v1.0.5 2025-01-02");
        Assert.Equal("v1.0.5 2025-01-02", Keychron.ParseFirmwareVersion(P(new byte[] { 0xA1 }.Concat(text).ToArray())));
        Assert.Null(Keychron.ParseFirmwareVersion(P(0xA1)));
    }

    [Fact]
    public void DebounceIsTypeThenMilliseconds()
    {
        // debounce_rx: status, a zero, the type, the time.
        Assert.Equal(new Keychron.Debounce(Keychron.DebounceType.SymmetricEagerPerKey, 5), Keychron.ParseDebounce(P(0xA7, 0x05, 0, 0, 4, 5)));
        Assert.Null(Keychron.ParseDebounce(P(0xA7, 0x05, 0, 0, 99, 5)));
        Assert.Equal(7, Enum.GetValues<Keychron.DebounceType>().Length);
    }

    [Fact]
    public void SnapClickPairsAreThreeBytesEach()
    {
        Assert.Equal(4, Keychron.ParseSnapClickCount(P(0xA7, 0x07, 0, 4)));
        var reply = P(0xA7, 0x08, 0, 1, 0x1A, 0x16, 0, 0, 0);
        Assert.Equal(new[] { new Keychron.SnapClick(Keychron.SnapClickType.Regular, 0x1A, 0x16), new Keychron.SnapClick(Keychron.SnapClickType.Off, 0, 0) }, Keychron.ParseSnapClicks(reply, 2));
        var set = Keychron.SetSnapClick(2, new[] { new Keychron.SnapClick(Keychron.SnapClickType.FirstKey, 4, 7) });
        Assert.Equal(new byte[] { 0xA7, 0x09, 2, 1, 3, 4, 7 }, set.Take(7));
    }

    [Fact]
    public void PowerSavingTimesAreLittleEndianSeconds()
    {
        var reply = P(0xA7, 0x0B, 0, 0x2C, 0x01, 0x20, 0x1C);          // 300 s and 7200 s
        Assert.Equal(new Keychron.LowPower(300, 7200), Keychron.ParseLowPower(reply));
        var set = Keychron.SetLowPower(new Keychron.LowPower(300, 7200));
        Assert.Equal(new byte[] { 0xA7, 0x0C, 0x2C, 0x01, 0x20, 0x1C }, set.Take(6));
    }

    [Fact]
    public void TheFirmwaresMinimumsAreEnforcedBeforeSending()
    {
        Assert.True(new Keychron.LowPower(5, 60).IsAcceptable);
        Assert.False(new Keychron.LowPower(4, 7200).IsAcceptable);
        Assert.False(new Keychron.LowPower(30, 59).IsAcceptable);
    }

    [Fact]
    public void AStatusOfZeroMeansAccepted()
    {
        Assert.True(Keychron.Accepted(P(0xA7, 0x06, 0), Keychron.SetDebounceSub));
        Assert.False(Keychron.Accepted(P(0xA7, 0x06, 1), Keychron.SetDebounceSub));
    }

    [Fact]
    public void TheChipAndBootloaderAreReadFromDfuInfo()
    {
        var chip = System.Text.Encoding.ASCII.GetBytes("STM32L432xx");
        var reply = P(new byte[] { 0xA7, 0x02, 0, 1, (byte)chip.Length }.Concat(chip).Concat(new byte[] { 2, 0, 1 }).ToArray());
        var info = Keychron.ParseDfuInfo(reply);
        Assert.Equal(("STM32L432xx", Keychron.Bootloader.Stm32), info);
        Assert.Null(Keychron.ParseDfuInfo(P(0xA7, 0x02, 1, 1, 0)));
    }

    [Fact]
    public void TheAliceAndStandardFirmwareVersionsAreRead()
    {
        // Three chips: host 1.0.6, left half 1.0.6, right half 1.0.5.
        var alice = P(0x08, 66, 100, 3, 0, 0, 0x01, 0x06, 0, 0, 0x01, 0x06, 0, 0, 0x01, 0x05);
        var chips = QmkFirmwareVersions.Alice(alice);
        Assert.Equal(new[] { "1.0.6", "1.0.6", "1.0.5" }, chips);
        Assert.Equal("Host v1.0.6 · Left half v1.0.6 · Right half v1.0.5", QmkFirmwareVersions.Describe(chips!));
        Assert.Null(QmkFirmwareVersions.Alice(P(0x08, 66, 99, 3)));
        Assert.Equal("1.0.5", QmkFirmwareVersions.Standard(P(0x02, 0x04, 0, 0, 0x01, 0x05)));
        Assert.Null(QmkFirmwareVersions.Standard(P(0x02, 0x04, 0, 0, 0, 0)));
        Assert.Equal(new byte[] { 0x08, 66, 100, 0 }, QmkFirmwareVersions.AlicePacket.Take(4));
    }
}
