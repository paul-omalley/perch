using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class GeometryTests
{
    [Fact]
    public void TheUnitIsLimitedByHeightAndByTheMinimumAndMaximum()
    {
        var keys = new[] { new ViaKey { X = 0, Y = 0, W = 10, H = 1 }, new ViaKey { X = 0, Y = 4, W = 10, H = 1 } };
        var wide = KeyboardGeometry.Fit(keys, 1000, 0, padding: 0);
        Assert.Equal(64, wide.Unit);                                 // capped at the maximum
        var short_ = KeyboardGeometry.Fit(keys, 1000, 100, padding: 0);
        Assert.Equal(20, short_.Unit);                               // five units tall in 100 px
        var tiny = KeyboardGeometry.Fit(keys, 20, 0, padding: 0);
        Assert.Equal(8, tiny.Unit);                                  // never smaller than the minimum
    }

    [Fact]
    public void ShapesSitAtTheirCentresWithTheGapTakenOut()
    {
        var keys = new[] { new ViaKey { X = 0, Y = 0 }, new ViaKey { X = 2, Y = 0, W = 2 } };
        var p = KeyboardGeometry.Fit(keys, 8 + 4 * 32 + 8, 0, padding: 8, minUnit: 1, maxUnit: 32);
        Assert.Equal(32, p.Unit);
        var a = p.Shapes[0];
        var b = p.Shapes[1];
        Assert.Equal(8 + 16, a.CenterX, 6);
        Assert.Equal(8 + 16, a.CenterY, 6);
        Assert.Equal((1 - KeyboardGeometry.Gap) * 32, a.Width, 6);
        Assert.Equal(8 + 3 * 32, b.CenterX, 6);
        Assert.Equal((2 - KeyboardGeometry.Gap) * 32, b.Width, 6);
        Assert.Equal(8 + 4 * 32 + 8, p.Width, 6);
        Assert.Equal(32 + 16, p.Height, 6);
    }

    [Fact]
    public void ARotatedKeyKeepsItsAngle()
    {
        var keys = new[] { new ViaKey { X = 0, Y = 0 }, new ViaKey { X = 3, Y = 0, R = 15, Rx = 3, Ry = 0 } };
        var p = KeyboardGeometry.Fit(keys, 400, 0);
        Assert.Equal(15, p.Shapes[1].Angle);
        Assert.Equal(0, p.Shapes[0].Angle);
    }

    [Fact]
    public void NoKeysIsAnEmptyPicture()
    {
        var p = KeyboardGeometry.Fit(Array.Empty<ViaKey>(), 300);
        Assert.Empty(p.Shapes);
    }

    [Fact]
    public void TheAliceFitsIntoItsHalvesAndAPod()
    {
        var def = ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);
        var keys = def.VisibleKeys(new[] { 0, 0, 0, 0 });
        var p = KeyboardGeometry.Fit(keys, 900, 340);
        Assert.Equal(keys.Count, p.Shapes.Count);
        Assert.All(p.Shapes, s => { Assert.InRange(s.CenterX, 0, p.Width); Assert.InRange(s.CenterY, 0, p.Height); });
        Assert.True(p.Width <= 900 + 0.001);
        Assert.True(p.Height <= 340 + 0.001);
        var groups = KeyboardGeometry.Groups(keys);
        Assert.InRange(groups.Count, 2, 4);
        Assert.Equal(keys.Count, groups.Sum(g => g.Count));
    }
}

public class ViaColorTests
{
    [Fact]
    public void HueAndSaturationBecomeAColour()
    {
        Assert.Equal(((byte)255, (byte)0, (byte)0), ViaColor.ToRgb(0x00FF));          // hue 0, full saturation: red
        Assert.Equal(((byte)255, (byte)255, (byte)255), ViaColor.ToRgb(0x0000));      // no saturation: white
        var green = ViaColor.ToRgb(0x55FF);                                          // hue 85 of 255 is a third of the way round
        Assert.True(green.G > 250 && green.R < 5 && green.B < 5);
    }

    [Fact]
    public void AColourComesBackAsHueAndSaturation()
    {
        Assert.Equal(0x00FF, ViaColor.FromRgb(255, 0, 0));
        Assert.Equal(0x0000, ViaColor.FromRgb(255, 255, 255));
        Assert.Equal(0x55FF, ViaColor.FromRgb(0, 255, 0));
        // A colour picked at any brightness gives the same word: the brightness is a separate control.
        Assert.Equal(ViaColor.FromRgb(255, 0, 0), ViaColor.FromRgb(128, 0, 0));
    }

    [Fact]
    public void EveryWordSurvivesTheTripThroughRgb()
    {
        var wrong = 0;
        for (var hue = 0; hue < 256; hue += 5)
            for (var sat = 40; sat < 256; sat += 15)
            {
                var word = hue << 8 | sat;
                var (r, g, b) = ViaColor.ToRgb(word);
                var back = ViaColor.FromRgb(r, g, b);
                if (Math.Abs((back >> 8) - hue) > 2 && Math.Abs((back >> 8) - hue) < 254 || Math.Abs((back & 0xFF) - sat) > 3) wrong++;
            }
        Assert.Equal(0, wrong);
    }
}

public class BackupAndLayoutChangeTests
{
    [Fact]
    public void ABackupHoldsKeysAndKnobsButNeverMacros()
    {
        var map = new ViaKeymap(2, 1, 2, new ushort[] { 4, 5, 6, 7 });
        var knobs = new Dictionary<EncoderSlot, ushort> { [new EncoderSlot(0, 0, false)] = 0xAA, [new EncoderSlot(0, 0, true)] = 0xA9, [new EncoderSlot(1, 0, true)] = 0x04 };
        var b = KeyboardBackup.From("Test", 0x3434, 0x08D0, map, new[] { 1, 0 }, knobs, 1, new DateTimeOffset(2026, 10, 17, 11, 22, 33, TimeSpan.Zero));
        var json = b.ToJson();
        Assert.DoesNotContain("macros", json);
        Assert.Contains("\"vendorID\": 13364", json);
        Assert.Contains("2026-10-17T11:22:33Z", json);
        var back = KeyboardBackup.FromJson(json)!;
        Assert.Equal(map, back.ToKeymap());
        Assert.Equal(new[] { 1, 0 }, back.LayoutOptions);
        var turns = back.KnobTurns(1)!;
        Assert.Equal((ushort)0xA9, turns[new EncoderSlot(0, 0, true)]);
        Assert.Equal((ushort)0, turns[new EncoderSlot(1, 0, false)]);
        Assert.Null(back.KnobTurns(2));
    }

    [Fact]
    public void ABackupFromTheMacIsReadAndItsMacrosAreLeftBehind()
    {
        const string mac = """
        {"name":"QK ALICE","vendorID":20311,"productID":16656,"date":"2026-10-17T11:22:33Z","layers":1,"rows":1,"cols":2,"codes":[4,5],"layoutOptions":[0,0],"macros":"AAEC"}
        """;
        var b = KeyboardBackup.FromJson(mac)!;
        Assert.Equal(20311, b.VendorID);
        Assert.DoesNotContain("macros", b.ToJson());
    }

    [Fact]
    public void ABackupThatDoesNotAddUpIsRefused()
    {
        Assert.Null(KeyboardBackup.FromJson("nope"));
        Assert.Null(KeyboardBackup.FromJson("{\"layers\":1,\"rows\":1,\"cols\":2,\"codes\":[4]}"));
        Assert.Null(KeyboardBackup.FromJson("{}"));
    }

    [Fact]
    public void ALayoutChangeIsDescribedPerLayer()
    {
        var a = new ViaKeymap(3, 1, 3, new ushort[] { 1, 2, 3, 4, 5, 6, 7, 8, 9 });
        var b = a.Clone();
        b.Set(99, 0, 0, 1);
        b.Set(98, 2, 0, 0);
        b.Set(97, 2, 0, 2);
        var change = LayoutChange.Between(a, b, 1);
        Assert.Equal(3, change.KeyChanges);
        Assert.True(change.TouchesLayerZero);
        Assert.Equal("3 keys will change (layer 0: 1, layer 2: 2); 1 knob setting will change.", change.Describe());
        var same = LayoutChange.Between(a, a);
        Assert.True(same.IsEmpty);
        Assert.False(same.TouchesLayerZero);
        Assert.Equal("Nothing would change: the keyboard already matches that layout.", same.Describe());
    }
}

public class MacroRecordingTests
{
    [Fact]
    public void WindowsKeysMapToUsbUsages()
    {
        Assert.Equal((ushort)0x04, WinKeys.UsageForVirtualKey(0x41));      // A
        Assert.Equal((ushort)0x1E, WinKeys.UsageForVirtualKey(0x31));      // 1
        Assert.Equal((ushort)0x27, WinKeys.UsageForVirtualKey(0x30));      // 0
        Assert.Equal((ushort)0x28, WinKeys.UsageForVirtualKey(0x0D));      // Enter
        Assert.Equal((ushort)0x2C, WinKeys.UsageForVirtualKey(0x20));      // Space
        Assert.Equal((ushort)0x3A, WinKeys.UsageForVirtualKey(0x70));      // F1
        Assert.Equal((ushort)0x68, WinKeys.UsageForVirtualKey(0x7C));      // F13
        Assert.Equal((ushort)0x52, WinKeys.UsageForVirtualKey(0x26));      // Up
        Assert.Equal((ushort)0xE0, WinKeys.UsageForVirtualKey(0xA2));      // left Ctrl
        Assert.Equal((ushort)0xE5, WinKeys.UsageForVirtualKey(0xA1));      // right Shift
        Assert.Equal((ushort)0xE3, WinKeys.UsageForVirtualKey(0x5B));      // left Win
        Assert.Equal((ushort)0x35, WinKeys.UsageForVirtualKey(0xC0));      // `
        Assert.Null(WinKeys.UsageForVirtualKey(0x07));
        Assert.Null(WinKeys.UsageForVirtualKey(0x10));                     // the generic Shift: the left and right ones are told apart
    }

    [Fact]
    public void EveryMappedUsageIsOneTheBoardCanHold()
    {
        for (var vk = 0; vk < 256; vk++)
            if (WinKeys.UsageForVirtualKey(vk) is ushort u) Assert.InRange(u, 4, 0xE7);
    }

    [Fact]
    public void TypingBecomesTextAndASingleKeyBecomesATap()
    {
        var r = new MacroRecorder();
        r.Record(0x0B, true, 0.0); r.Record(0x0B, false, 0.05);       // h
        r.Record(0x0C, true, 0.1); r.Record(0x0C, false, 0.15);       // i
        r.Record(0x28, true, 0.2); r.Record(0x28, false, 0.25);       // Enter
        var actions = r.Actions();
        Assert.True(MacroAction.ListEquals(new[] { MacroAction.TextOf("hi"), MacroAction.Tap(0x28) }, actions));
    }

    [Fact]
    public void AModifierHeldAroundAKeyKeepsItAsKeys()
    {
        var r = new MacroRecorder();
        r.Record(0xE0, true, 0); r.Record(0x06, true, 0.1); r.Record(0x06, false, 0.15); r.Record(0xE0, false, 0.2);   // Ctrl+C
        Assert.True(MacroAction.ListEquals(new[] { MacroAction.Down(0xE0), MacroAction.Tap(0x06), MacroAction.Up(0xE0) }, r.Actions()));
    }

    [Fact]
    public void RepeatsFromHoldingAKeyAreIgnoredAndStuckKeysAreLetGo()
    {
        var r = new MacroRecorder();
        r.Record(0xE1, true, 0); r.Record(0xE1, true, 0.1); r.Record(0xE1, true, 0.2);
        Assert.Equal(1, r.Count);
        Assert.True(MacroAction.ListEquals(new[] { MacroAction.Down(0xE1), MacroAction.Up(0xE1) }, r.Actions()));
        r.Record(0x04, false, 0.3);          // a release without a press is ignored
        Assert.Equal(1, r.Count);
    }

    [Fact]
    public void TimingIsKeptOnlyWhenAsked()
    {
        var r = new MacroRecorder();
        r.Record(0x04, true, 0); r.Record(0x04, false, 0.05);
        r.Record(0x05, true, 1.05); r.Record(0x05, false, 1.1);
        Assert.Single(r.Actions());
        var timed = r.Actions(keepTiming: true);
        Assert.Equal(new[] { MacroKind.Text, MacroKind.Delay, MacroKind.Text }, timed.Select(a => a.Kind));
        Assert.Equal(1000, timed[1].Milliseconds);
    }
}

public class HullTests
{
    [Fact]
    public void TheHullOfASquareWithAPointInsideIsTheSquare()
    {
        var hull = KeyboardGeometry.ConvexHull(new[] { (0.0, 0.0), (4.0, 0.0), (4.0, 4.0), (0.0, 4.0), (2.0, 2.0), (1.0, 3.0), (4.0, 2.0) });
        Assert.Equal(4, hull.Count);
        Assert.DoesNotContain((2.0, 2.0), hull);
        Assert.Equal(new[] { 0.0, 0.0, 4.0, 4.0 }, hull.Select(p => p.X).OrderBy(x => x));
    }

    [Fact]
    public void TheAliceDrawsAsSeveralBodyPlates()
    {
        var def = ViaDefinition.Parse(DefinitionLocator.Bundled(0x4F57, 0x4110)!);
        var groups = KeyboardGeometry.Groups(def.VisibleKeys(new[] { 0, 0, 0, 0 }));
        Assert.All(groups, g => Assert.True(KeyboardGeometry.ConvexHull(g.SelectMany(k => k.Corners())).Count >= 3));
        Assert.Empty(KeyboardGeometry.ConvexHull(Array.Empty<(double, double)>()));
    }
}
