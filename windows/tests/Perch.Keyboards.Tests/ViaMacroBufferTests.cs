using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class ViaMacroBufferTests
{
    private static List<MacroAction> M(params MacroAction[] a) => a.ToList();

    [Fact]
    public void ActionsEncodeTheWayQmkStoresThem()
    {
        // Typed characters are plain bytes; 01 01/02/03 <key> is tap/hold/release; 01 04 <lo+1> <hi+1> is a wait.
        Assert.Equal(new byte[] { 0x68, 0x69 }, ViaMacros.Encode(new[] { MacroAction.TextOf("hi") }));
        Assert.Equal(new byte[] { 1, 1, 0x28 }, ViaMacros.Encode(new[] { MacroAction.Tap(0x28) }));
        Assert.Equal(new byte[] { 1, 2, 0xE1 }, ViaMacros.Encode(new[] { MacroAction.Down(0xE1) }));
        Assert.Equal(new byte[] { 1, 3, 0xE1 }, ViaMacros.Encode(new[] { MacroAction.Up(0xE1) }));
        Assert.Equal(new byte[] { 1, 4, 46, 2 }, ViaMacros.Encode(new[] { MacroAction.Delay(300) }));       // 300 = 1*255 + 45
        Assert.Equal(new byte[] { 1, 5, 0x16, 0x7C }, ViaMacros.Encode(new[] { MacroAction.Tap(0x7C16) }));  // keycodes over 0xFF use two bytes, low first
        Assert.Equal(new byte[] { 1, 6, 0x00, 0x01 }, ViaMacros.Encode(new[] { MacroAction.Down(0x0100) }));
        Assert.Equal(new byte[] { 1, 7, 0x00, 0x01 }, ViaMacros.Encode(new[] { MacroAction.Up(0x0100) }));
    }

    [Fact]
    public void ABufferRoundTrips()
    {
        var macros = new List<List<MacroAction>>
        {
            M(MacroAction.TextOf("perch macro test"), MacroAction.Tap(0x28), MacroAction.Delay(300)),
            M(),
            M(MacroAction.Down(0xE0), MacroAction.Tap(0x06), MacroAction.Up(0xE0), MacroAction.Tap(0x7C16)),
        };
        var buffer = ViaMacros.Buffer(macros, 64)!;
        Assert.Equal(64, buffer.Length);
        var back = ViaMacros.Decode(buffer, 3);
        Assert.True(MacroAction.ListsEqual(macros.Select(m => (IReadOnlyList<MacroAction>)m).ToList(), back.Select(m => (IReadOnlyList<MacroAction>)m).ToList()));
    }

    [Fact]
    public void MissingMacrosAreEmpty()
    {
        var back = ViaMacros.Decode(new byte[] { 0x61, 0 }, 4);
        Assert.Equal(4, back.Count);
        Assert.Single(back[0]);
        Assert.Empty(back[3]);
    }

    [Fact]
    public void SomethingNewerThanWeKnowIsKeptExactly()
    {
        var buffer = new byte[] { 0x61, 1, 0x7F, 9, 9, 0, 0x62, 0 };
        var back = ViaMacros.Decode(buffer, 2);
        Assert.Equal(MacroKind.Raw, back[0][1].Kind);
        Assert.Equal(new byte[] { 1, 0x7F, 9, 9 }, back[0][1].Bytes);
        Assert.Equal("b", back[1][0].Text);
        Assert.Equal(buffer, ViaMacros.Buffer(back.Select(m => (IReadOnlyList<MacroAction>)m).ToList(), 8));
    }

    [Fact]
    public void ABufferIsRefusedWhenItDoesNotFitOrCannotBeStored()
    {
        Assert.Null(ViaMacros.Buffer(new[] { M(MacroAction.TextOf(new string('a', 10))) }, 5));
        Assert.Null(ViaMacros.Buffer(new[] { M(MacroAction.TextOf("café")) }, 50));        // not typable
        Assert.Null(ViaMacros.Buffer(new[] { M(MacroAction.Tap(0)) }, 50));                      // key 0 is not a key
    }

    [Fact]
    public void SizesAreCountedWithTheClosingZero()
    {
        Assert.Equal(6, ViaMacros.BytesUsed(new[] { M(MacroAction.TextOf("ab")), M(MacroAction.TextOf("ab")) }.Select(m => (IEnumerable<MacroAction>)m)));
        Assert.Equal(0, ViaMacros.LastUsedByte(new byte[10]));
        Assert.Equal(3, ViaMacros.LastUsedByte(new byte[] { 0, 5, 7, 0, 0 }));
    }

    [Fact]
    public void AMacroThatDidNotChangeKeepsItsOriginalBytes()
    {
        // M0 is written with a 16-bit tap for a key that fits in 8 bits (equal in meaning to a short tap, but different bytes). Saving a change
        // to M1 must not touch M0's bytes.
        var old = new byte[64];
        var m0 = new byte[] { 1, 5, 0x04, 0x00, 0x61 };
        Array.Copy(m0, old, m0.Length);
        old[m0.Length] = 0;
        var before = ViaMacros.Decode(old, 2).Select(m => (IReadOnlyList<MacroAction>)m).ToList();
        var after = new List<IReadOnlyList<MacroAction>> { before[0], new[] { MacroAction.TextOf("x") } };
        var bytes = ViaMacros.BufferPreserving(after, before, old, 64)!;
        Assert.Equal(old.Take(m0.Length + 1), bytes.Take(m0.Length + 1));
        Assert.Equal((byte)'x', bytes[m0.Length + 1]);
        Assert.Equal(m0.Length + 1, ViaMacros.FirstDifference(old, bytes));
    }

    [Fact]
    public void SegmentsSplitAtTheZeros()
    {
        var segments = ViaMacros.Segments(new byte[] { 1, 2, 0, 0, 3, 0 }, 4);
        Assert.Equal(new byte[] { 1, 2 }, segments[0]);
        Assert.Empty(segments[1]);
        Assert.Equal(new byte[] { 3 }, segments[2]);
        Assert.Empty(segments[3]);
    }
}
