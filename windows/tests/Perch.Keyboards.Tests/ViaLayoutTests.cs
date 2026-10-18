using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>A port of the Mac app's VIALayoutTests.</summary>
public class ViaKeycodeNameTests
{
    [Fact]
    public void PlainKeysUseViasNames()
    {
        Assert.Equal("KC_A", ViaKeycodeNames.Name(0x0004));
        Assert.Equal("KC_NO", ViaKeycodeNames.Name(0x0000));
        Assert.Equal("KC_TRNS", ViaKeycodeNames.Name(0x0001));
        Assert.Equal("KC_MUTE", ViaKeycodeNames.Name(0x00A8));
        Assert.Equal("KC_LSFT", ViaKeycodeNames.Name(0x00E1));
    }

    [Fact]
    public void LayerMacroAndKeyboardCodesAreWrittenWithTheirNumber()
    {
        Assert.Equal("MO(1)", ViaKeycodeNames.Name(0x5221));
        Assert.Equal("TO(3)", ViaKeycodeNames.Name(0x5203));
        Assert.Equal("TG(2)", ViaKeycodeNames.Name(0x5262));
        Assert.Equal("MACRO(3)", ViaKeycodeNames.Name(0x7703));
        Assert.Equal("CUSTOM(11)", ViaKeycodeNames.Name(0x7E0B));
    }

    [Fact]
    public void CompositeCodesFollowViasForms()
    {
        Assert.Equal("LT(1,KC_A)", ViaKeycodeNames.Name(0x4104));
        Assert.Equal("S(KC_A)", ViaKeycodeNames.Name(0x0204));
        Assert.Equal("C(KC_A)", ViaKeycodeNames.Name(0x0104));
        Assert.Equal("HYPR(KC_A)", ViaKeycodeNames.Name(0x0F04));
        Assert.Equal("C(S(KC_A))", ViaKeycodeNames.Name(0x0304));
        Assert.Equal("MT(MOD_LCTL,KC_A)", ViaKeycodeNames.Name(0x2104));
        Assert.Equal("MT(MOD_LCTL | MOD_LSFT,KC_A)", ViaKeycodeNames.Name(0x2304));
        Assert.Equal("OSM(MOD_LSFT)", ViaKeycodeNames.Name(0x52A2));
    }

    [Fact]
    public void AnUnnamedCodeIsWrittenAsHex()
    {
        Assert.Equal("0x7c73", ViaKeycodeNames.Name(0x7C73));        // Caps Word: newer than VIA's tables
        Assert.Equal("0x5701", ViaKeycodeNames.Name(0x5701));
        Assert.Equal((ushort)0x5701, ViaKeycodeNames.Code("0x5701"));
    }

    [Fact]
    public void NamesReadBackToTheirCodes()
    {
        Assert.Equal((ushort)0x04, ViaKeycodeNames.Code("KC_A"));
        Assert.Equal((ushort)0x04, ViaKeycodeNames.Code("kc_a"));
        Assert.Equal((ushort)0x5221, ViaKeycodeNames.Code("MO(1)"));
        Assert.Equal((ushort)0x4104, ViaKeycodeNames.Code("LT(1, KC_A)"));
        Assert.Equal((ushort)0x0104, ViaKeycodeNames.Code("LCTL(KC_A)"));
        Assert.Equal((ushort)0x2304, ViaKeycodeNames.Code("MT(MOD_LCTL | MOD_LSFT, KC_A)"));
        Assert.Equal((ushort)0x0235, ViaKeycodeNames.Code("KC_TILD"));         // an old name: S(KC_GRV)
        Assert.Null(ViaKeycodeNames.Code("NOT_A_KEY"));
        Assert.Null(ViaKeycodeNames.Code("MO(99)"));
        Assert.Null(ViaKeycodeNames.Code(""));
    }

    [Fact]
    public void Protocol13RenamesTheLightingKeys()
    {
        Assert.Equal("RGB_TOG", ViaKeycodeNames.Name(0x7820, 12));
        Assert.Equal("UG_TOGG", ViaKeycodeNames.Name(0x7820, 13));
        Assert.Equal((ushort)0x7820, ViaKeycodeNames.Code("UG_TOGG"));
        Assert.Equal((ushort)0x7820, ViaKeycodeNames.Code("RGB_TOG"));
    }

    /// <summary>Saving and loading must never change a key, whatever it is.</summary>
    [Fact]
    public void EveryCodeSurvivesAWriteAndRead()
    {
        foreach (var version in new[] { 12, 13 })
        {
            var failures = new List<string>();
            for (var raw = 0; raw <= 0xFFFF; raw++)
            {
                var code = (ushort)raw;
                var name = ViaKeycodeNames.Name(code, version);
                if (ViaKeycodeNames.Code(name) != code) failures.Add($"{code:x} -> {name}");
            }
            Assert.True(failures.Count == 0, $"protocol {version}: {string.Join("; ", failures.Take(8))}");
        }
    }
}

public class ViaMacroTextTests
{
    private static MacroAction[] Sample() => new[] { MacroAction.TextOf("hi "), MacroAction.Tap(0x28), MacroAction.Down(0xE1), MacroAction.Tap(0x04), MacroAction.Up(0xE1), MacroAction.Delay(250) };

    [Fact]
    public void AMacroBecomesViasExpression() =>
        Assert.Equal("hi {KC_ENT}{+KC_LSFT}{KC_A}{-KC_LSFT}{250}", ViaMacroText.Expression(Sample()));

    [Fact]
    public void AnExpressionBecomesActions() =>
        Assert.True(MacroAction.ListEquals(Sample(), ViaMacroText.Actions("hi {KC_ENT}{+KC_LSFT}{KC_A}{-KC_LSFT}{250}")!));

    [Fact]
    public void AChordPressesInOrderAndReleasesInReverse() =>
        Assert.True(MacroAction.ListEquals(new[] { MacroAction.Down(0xE0), MacroAction.Down(0x06), MacroAction.Up(0x06), MacroAction.Up(0xE0) }, ViaMacroText.Actions("{KC_LCTL,KC_C}")!));

    [Fact]
    public void BracesInTextAreEscaped()
    {
        Assert.Equal("a\\{b", ViaMacroText.Expression(new[] { MacroAction.TextOf("a{b") }));
        Assert.True(MacroAction.ListEquals(new[] { MacroAction.TextOf("a{b") }, ViaMacroText.Actions("a\\{b")!));
    }

    [Fact]
    public void SomethingUnreadableIsRefused()
    {
        Assert.Null(ViaMacroText.Actions("{NOT_A_KEY}"));
        Assert.Null(ViaMacroText.Actions("{KC_A"));
        Assert.Null(ViaMacroText.Actions("café"));
        Assert.Null(ViaMacroText.Expression(new[] { MacroAction.Raw(new byte[] { 1, 9 }) }));
    }

    [Fact]
    public void TextSurvivesTheRoundTrip()
    {
        var actions = new[] { MacroAction.TextOf("Hello, {world}!\tTab\nLine"), MacroAction.Delay(30), MacroAction.Tap(0x2B) };
        var text = ViaMacroText.Expression(actions)!;
        Assert.True(MacroAction.ListEquals(actions, ViaMacroText.Actions(text)!));
    }
}

public class ViaLayoutFileTests
{
    private static readonly ViaKeymap Map = new(2, 2, 3, new ushort[] { 0x04, 0x05, 0x06, 0x07, 0x5221, 0x00, 0x01, 0x4104, 0x7E00, 0x7701, 0x0204, 0x0000 });

    private static ViaLayoutFile File(IReadOnlyList<IReadOnlyList<MacroAction>>? macros = null, (ushort, ushort)[][]? encoders = null)
    {
        macros ??= new IReadOnlyList<MacroAction>[] { new[] { MacroAction.TextOf("ab") }, Array.Empty<MacroAction>() };
        encoders ??= new[] { new (ushort, ushort)[] { (0xA9, 0xAA), (0x04, 0x05) } };
        return new ViaLayoutFile("Test Board", 0x3434, 0x08D0, Map, macros, encoders, 12);
    }

    private static ViaKeymap Blank(int layers = 2, int rows = 2, int cols = 3) => new(layers, rows, cols);

    [Fact]
    public void ALayoutRoundTripsThroughItsText()
    {
        var original = File();
        var text = original.Text(3);
        var read = ViaLayoutFile.Read(text);
        Assert.Equal(original, read);
        Assert.Equal(new[] { "KC_A", "KC_B", "KC_C", "KC_D", "MO(1)", "KC_NO" }, read.Layers[0]);
        Assert.Equal(0x3434_08D0L, read.VendorProductId);
        Assert.Equal(new[] { "ab", "" }, read.Macros);
        Assert.Equal(new[] { "KC_VOLU", "KC_VOLD" }, read.Encoders![0][0]);
        Assert.Equal(new[] { "KC_A", "KC_B" }, read.Encoders[0][1]);
    }

    [Fact]
    public void TheTextIsLaidOutOneRowToALine()
    {
        var text = File().Text(3);
        Assert.Contains("      \"KC_A\", \"KC_B\", \"KC_C\",\n      \"KC_D\", \"MO(1)\", \"KC_NO\"", text);
    }

    [Fact]
    public void ResolvingGivesBackTheOriginalKeys()
    {
        var read = ViaLayoutFile.Read(File().Text(3));
        var resolved = read.Resolve(0x3434, 0x08D0, Blank(), 2, 1, true);
        Assert.Equal(Map, resolved.Keymap);
        Assert.True(MacroAction.ListsEqual(new IReadOnlyList<MacroAction>[] { new[] { MacroAction.TextOf("ab") }, Array.Empty<MacroAction>() }, resolved.Macros!.Select(m => (IReadOnlyList<MacroAction>)m).ToList()));
        Assert.Equal(new (ushort, ushort)[] { (0xA9, 0xAA), (0x04, 0x05) }, resolved.Encoders![0]);
    }

    [Fact]
    public void MacrosAreLeftAloneUnlessAskedFor() =>
        Assert.Null(File().Resolve(0x3434, 0x08D0, Blank(), 2, 1, false).Macros);

    [Fact]
    public void AFileForAnotherKeyboardIsRefused()
    {
        var e = Assert.Throws<ViaLayoutException>(() => File().Resolve(0x4F57, 0x4110, Blank(), 2, 1, true));
        Assert.Equal(ViaLayoutProblem.DifferentKeyboard, e.Problem);
        Assert.Equal("Test Board", e.KeyboardName);
    }

    [Fact]
    public void TheShapeMustMatchTheKeyboard()
    {
        var f = File();
        var layers = Assert.Throws<ViaLayoutException>(() => f.Resolve(0x3434, 0x08D0, Blank(4), 2, 1, true));
        Assert.Equal((ViaLayoutProblem.LayerCount, 2, 4), (layers.Problem, layers.A, layers.B));
        var keys = Assert.Throws<ViaLayoutException>(() => f.Resolve(0x3434, 0x08D0, Blank(2, 2, 4), 2, 1, true));
        Assert.Equal(ViaLayoutProblem.KeyCount, keys.Problem);
        var macros = Assert.Throws<ViaLayoutException>(() => f.Resolve(0x3434, 0x08D0, Blank(), 16, 1, true));
        Assert.Equal((ViaLayoutProblem.MacroCount, 2, 16), (macros.Problem, macros.A, macros.B));
    }

    [Fact]
    public void UnknownKeysAreReportedAndNothingIsApplied()
    {
        var f = File();
        f.Layers[1][2] = "KC_MADE_UP";
        var e = Assert.Throws<ViaLayoutException>(() => f.Resolve(0x3434, 0x08D0, Blank(), 2, 1, true));
        Assert.Equal(ViaLayoutProblem.UnknownKeycodes, e.Problem);
        Assert.Equal(new[] { "KC_MADE_UP" }, e.Names);
    }

    [Fact]
    public void AMacroPerchCannotWriteAsTextStopsTheExport()
    {
        var e = Assert.Throws<ViaLayoutException>(() => new ViaLayoutFile("x", 1, 2, Map, new IReadOnlyList<MacroAction>[] { new[] { MacroAction.Raw(new byte[] { 1, 9 }) } }, Array.Empty<(ushort, ushort)[]>(), 12));
        Assert.Equal((ViaLayoutProblem.MacroUnstorable, 0), (e.Problem, e.A));
    }

    [Fact]
    public void SomethingThatIsNotALayoutIsRefused()
    {
        Assert.Equal(ViaLayoutProblem.NotALayout, Assert.Throws<ViaLayoutException>(() => ViaLayoutFile.Read("nope")).Problem);
        Assert.Equal(ViaLayoutProblem.NotALayout, Assert.Throws<ViaLayoutException>(() => ViaLayoutFile.Read("{\"name\": \"x\"}")).Problem);
    }

    /// <summary>The structure VIA's own app writes, as seen in its save-load source.</summary>
    [Fact]
    public void AFileInViasOwnShapeIsRead()
    {
        const string json = """
        {"name": "Q1", "vendorProductId": 875823360, "macros": ["{KC_A}"], "layers": [["KC_A", "MO(1)"]], "encoders": [[["KC_VOLD", "KC_VOLU"]]]}
        """;
        var f = ViaLayoutFile.Read(json);
        var r = f.Resolve(0x3434, 0x0100, Blank(1, 1, 2), 1, 1, true);
        Assert.Equal(new ushort[] { 0x04, 0x5221 }, r.Keymap.Codes);
        Assert.True(MacroAction.ListEquals(new[] { MacroAction.Tap(0x04) }, r.Macros![0]));
        Assert.Equal(((ushort)0xAA, (ushort)0xA9), r.Encoders![0][0]);
    }

    [Fact]
    public void ThePrintedFormNeverShowsMacroText()
    {
        var f = File(new IReadOnlyList<MacroAction>[] { new[] { MacroAction.TextOf("hunter2") }, Array.Empty<MacroAction>() });
        Assert.DoesNotContain("hunter2", f.ToString());
        Assert.DoesNotContain("hunter2", MacroAction.TextOf("hunter2").ToString());
        Assert.DoesNotContain("hunter2", MacroAction.Raw(new byte[] { 1, 2 }).ToString());
    }
}
