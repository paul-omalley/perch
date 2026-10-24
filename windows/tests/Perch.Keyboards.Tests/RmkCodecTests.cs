using System.Reflection;
using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

internal static class RmkFixtures
{
    /// <summary>Every line of the golden file: the Rust name of a key action and the bytes the real rmk-types crate printed for it.</summary>
    public static List<(string Name, byte[] Bytes)> Golden()
    {
        var assembly = typeof(RmkFixtures).Assembly;
        using var stream = assembly.GetManifestResourceStream("Fixtures/rmk/keyaction-golden.tsv") ?? throw new InvalidOperationException("Missing the golden file");
        using var reader = new StreamReader(stream);
        var list = new List<(string, byte[])>();
        string? line;
        while ((line = reader.ReadLine()) != null)
        {
            if (line.Trim().Length == 0 || line.StartsWith('#')) continue;
            var parts = line.Split('\t');
            list.Add((parts[0], Convert.FromHexString(parts[1].Trim())));
        }
        return list;
    }

    public static byte[] Hex(string hex) => Convert.FromHexString(hex.Replace(" ", ""));
}

public class RmkGoldenTests
{
    [Fact]
    public void TheGoldenFileIsThereAndBigEnough()
    {
        var golden = RmkFixtures.Golden();
        Assert.True(golden.Count >= 500, $"only {golden.Count} vectors");
        Assert.Equal(golden.Count, golden.Select(g => g.Name).Distinct().Count());
        // The first twelve are the ones the contract names; they keep their bytes.
        Assert.Contains(golden, g => g.Name == "Single(LayerOn(1))" && Convert.ToHexString(g.Bytes) == "020401");
        Assert.Contains(golden, g => g.Name == "Morse(4)" && Convert.ToHexString(g.Bytes) == "0504");
        Assert.Contains(golden, g => g.Name == "Single(KeyWithModifier(A, LCtrl))" && Convert.ToHexString(g.Bytes) == "02030401");
    }

    [Fact]
    public void EveryVectorEncodesToTheCratesBytesFromItsName()
    {
        var bad = new List<string>();
        foreach (var (name, bytes) in RmkFixtures.Golden())
        {
            var parsed = RmkNotation.Parse(name);
            if (parsed == null) { bad.Add("cannot read the name " + name); continue; }
            var encoded = RmkCodec.Encode(parsed);
            if (!encoded.AsSpan().SequenceEqual(bytes)) bad.Add($"{name}: made {Convert.ToHexString(encoded)}, the crate made {Convert.ToHexString(bytes)}");
        }
        Assert.True(bad.Count == 0, string.Join("\n", bad.Take(10)));
    }

    [Fact]
    public void EveryVectorDecodesToItsNameAndBackToTheSameBytes()
    {
        var bad = new List<string>();
        foreach (var (name, bytes) in RmkFixtures.Golden())
        {
            var decoded = RmkCodec.Decode(bytes);
            if (decoded == null) { bad.Add("not decoded: " + name); continue; }
            if (RmkNotation.Format(decoded) != name) bad.Add($"{name}: read as {RmkNotation.Format(decoded)}");
            if (!RmkCodec.Encode(decoded).AsSpan().SequenceEqual(bytes)) bad.Add("round trip: " + name);
        }
        Assert.True(bad.Count == 0, string.Join("\n", bad.Take(10)));
    }

    [Fact]
    public void EveryVectorHasAReadableNameAndSentence()
    {
        var empties = new[] { "No", "Transparent", "Hid(No)", "Consumer(No)", "SystemControl(No)", "Modifier(none)", "OneShotModifier(none)" };
        foreach (var (name, bytes) in RmkFixtures.Golden())
        {
            var a = RmkCodec.Decode(bytes)!;
            Assert.False(string.IsNullOrWhiteSpace(RmkLabels.Name(a)), name);
            Assert.False(string.IsNullOrWhiteSpace(RmkLabels.Describe(a)), name);
            var cap = RmkLabels.Cap(a);
            // Every key that does something has something to draw (a main line, or at least the small one), and no plain key shows a raw number.
            if (!empties.Any(e => name.Contains(e) || name == e)) Assert.True(cap.Main.Length > 0 || cap.Sub is { Length: > 0 }, "no cap for " + name);
            Assert.False(cap.Main.StartsWith("0x", StringComparison.Ordinal), name);
        }
    }
}

public class RmkCodecTests
{
    [Fact]
    public void TheContractsExamplesDecode()
    {
        Assert.Equal(RmkKeyAction.Single(RmkAction.PressHid(0x04)), RmkCodec.Decode(RmkFixtures.Hex("02010004")));
        Assert.Equal(RmkKeyAction.Single(RmkAction.Layer(RmkActionKind.LayerOn, 1)), RmkCodec.Decode(RmkFixtures.Hex("020401")));
        Assert.Equal(RmkKeyAction.Morse(4), RmkCodec.Decode(RmkFixtures.Hex("0504")));
        Assert.Equal(RmkKeyAction.Single(RmkAction.KeyWithMods(0x04, RmkMods.LCtrl)), RmkCodec.Decode(RmkFixtures.Hex("02030401")));
        Assert.Equal(RmkKeyAction.Single(RmkAction.Special(RmkAction.SpecialRepeat)), RmkCodec.Decode(RmkFixtures.Hex("021201")));
        Assert.Equal(RmkKeyAction.None, RmkCodec.Decode(RmkFixtures.Hex("00")));
        Assert.Equal(RmkKeyAction.Transparent, RmkCodec.Decode(RmkFixtures.Hex("01")));
    }

    [Fact]
    public void AHidKeyAboveOneHundredAndTwentySevenTakesTwoWireBytes()
    {
        // Postcard writes an enum as its position in the declaration, and the mouse and modifier keys sit past 127 in RMK's list: LCtrl (usage 0xE0) is position 214, "d6 01".
        var lctrl = RmkKeyAction.Single(RmkAction.PressHid(0xE0));
        Assert.Equal("020100D601", Convert.ToHexString(RmkCodec.Encode(lctrl)));
        Assert.Equal(lctrl, RmkCodec.Decode(RmkFixtures.Hex("020100d601")));
        // A usage that is not in RMK's list (0xC5 sits in a gap of the list) cannot be encoded, and is refused rather than guessed.
        Assert.False(RmkCodec.IsHid(0xC5));
        Assert.Throws<ArgumentException>(() => RmkCodec.Encode(RmkKeyAction.Single(RmkAction.PressHid(0xC5))));
    }

    [Fact]
    public void TheMorseProfileTakesFiveBytesWhenItUsesTheTopBits()
    {
        var all = RmkKeyAction.TapHold(RmkAction.PressHid(4), RmkAction.Modifier(RmkMods.LShift), 0xFFFFFFFF);
        Assert.Equal("040100040202FFFFFFFF0F", Convert.ToHexString(RmkCodec.Encode(all)));
        Assert.Equal(all, RmkCodec.Decode(RmkCodec.Encode(all)));
    }

    [Theory]
    [InlineData("06")]
    [InlineData("0215")]
    [InlineData("0201ff7f")]
    [InlineData("00ff")]
    [InlineData("0214")]
    [InlineData("")]
    [InlineData("0201")]
    public void IncompleteOrUnknownBytesAreNeverDecoded(string hex) => Assert.Null(RmkCodec.Decode(RmkFixtures.Hex(hex)));

    [Fact]
    public void ANumberWrittenInALongerFormThanNeededIsNotRewritten()
    {
        // Morse(4) is "05 04". A TapHold profile of 0 written as "80 00" (a varint with a redundant byte) means the same number, but encoding it again would change the bytes, so Perch keeps the original.
        Assert.NotNull(RmkCodec.Decode(RmkFixtures.Hex("040100040202" + "00")));
        Assert.Null(RmkCodec.Decode(RmkFixtures.Hex("040100040202" + "8000")));
        // A fifth varint byte may only use four bits.
        Assert.Null(RmkCodec.Decode(RmkFixtures.Hex("040100040202" + "ffffffff1f")));
    }

    [Fact]
    public void TheWholeKeyTableRoundTripsThroughTheWire()
    {
        for (var i = 0; i < RmkTables.Hid.Length; i++)
        {
            var value = RmkTables.Hid[i].Value;
            var bytes = RmkCodec.Encode(RmkKeyAction.Single(RmkAction.PressHid(value)));
            Assert.Equal(RmkKeyAction.Single(RmkAction.PressHid(value)), RmkCodec.Decode(bytes));
        }
        foreach (var (value, _) in RmkTables.Consumer)
        {
            var a = RmkKeyAction.Single(RmkAction.Press(new RmkKey(RmkKeyKind.Consumer, value)));
            Assert.Equal(a, RmkCodec.Decode(RmkCodec.Encode(a)));
        }
        foreach (var (value, _) in RmkTables.System)
        {
            var a = RmkKeyAction.Single(RmkAction.Press(new RmkKey(RmkKeyKind.SystemControl, value)));
            Assert.Equal(a, RmkCodec.Decode(RmkCodec.Encode(a)));
        }
    }

    [Fact]
    public void ANativeActionNeverFitsMoreThanTwentyFourBytes()
    {
        // The longest thing Perch builds: a tap-hold with two key-with-modifier actions and the biggest profile.
        var big = RmkKeyAction.TapHold(RmkAction.KeyWithMods(0xE7, 0xFF), RmkAction.KeyWithMods(0xE7, 0xFF), 0xFFFFFFFF);
        Assert.True(RmkCodec.Encode(big).Length <= VialErgohaven.MaxPayload);
    }
}

public class RmkProfileTests
{
    [Fact]
    public void TheFieldsPackAsTheCrateDoes()
    {
        // The crate's own value for hold 200, gap 150, mode normal, unilateral tap on, flow tap unset: 0xC12D80C8 (golden file line "uni=T,flow=-,mode=Normal,hold=200,gap=150").
        var p = RmkProfile.Make(RmkMorseMode.Normal, 200, 150, unilateralTap: true);
        Assert.Equal(0xC12D80C8u, p.Bits);
        Assert.Equal(RmkMorseMode.Normal, p.Mode);
        Assert.Equal(200, p.HoldMs);
        Assert.Equal(150, p.GapMs);
        Assert.True(p.UnilateralTap);
        Assert.Null(p.FlowTap);
        Assert.False(p.IsDefault);
    }

    [Fact]
    public void AllFieldsAndTheDefault()
    {
        var all = new RmkProfile(0xFFFFFFFF);
        Assert.Equal(8191, all.HoldMs);
        Assert.Equal(8191, all.GapMs);
        Assert.True(all.FlowTap);
        Assert.True(all.UnilateralTap);
        Assert.Equal(RmkMorseMode.Normal, all.Mode);
        var none = new RmkProfile(0);
        Assert.True(none.IsDefault);
        Assert.Null(none.HoldMs); Assert.Null(none.GapMs); Assert.Null(none.Mode); Assert.Null(none.FlowTap); Assert.Null(none.UnilateralTap);
        Assert.Equal("default timing", none.Summary());
        Assert.Equal(RmkProfile.Make(null, 8191, 8191).Bits, RmkProfile.Make(null, 99999, 99999).Bits);        // clamped
        Assert.False(RmkProfile.Make(null, null, null, false, false).FlowTap == true);
        Assert.Equal(false, RmkProfile.Make(null, null, null, false, false).UnilateralTap);
    }
}

public class RmkNotationTests
{
    [Theory]
    [InlineData("TapHold(Key(Hid(A)), Modifier(LShift), P(uni=T,flow=-,mode=Normal,hold=200,gap=150))")]
    [InlineData("Single(KeyWithModifier(A, LCtrl+LShift))")]
    [InlineData("Single(OneShotModifier(none))")]
    [InlineData("Morse(255)")]
    public void ANameParsesAndPrintsBack(string name)
    {
        var a = RmkNotation.Parse(name);
        Assert.NotNull(a);
        Assert.Equal(name, RmkNotation.Format(a!));
    }

    [Theory]
    [InlineData("Single(Key(Hid(Banana)))")]
    [InlineData("Single(")]
    [InlineData("Wobble(1)")]
    [InlineData("Morse(256)")]
    [InlineData("")]
    public void ANameItDoesNotKnowIsNull(string name) => Assert.Null(RmkNotation.Parse(name));
}
