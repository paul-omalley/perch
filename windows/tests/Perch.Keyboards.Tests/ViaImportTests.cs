using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>A port of the Mac app's VIAImportTests.</summary>
public class ViaImportTests
{
    /// <summary>A small board in the form VIA's public repository uses: a keymap, with the USB ids as hex strings.</summary>
    private const string Raw = """
    {"name": "TEST BOARD", "vendorId": "0x1234", "productId": "0xABCD", "matrix": {"rows": 5, "cols": 16},
     "layouts": {"labels": [["Split", "Off", "On"]], "keymap": [
       ["0,0", "0,1", {"w": 2}, "0,2"],
       [{"x": 0.25}, "1,0", {"d": true}, "1,1"],
       [{"r": 12, "rx": 4, "ry": 2}, "2,0", "2,1"],
       ["3,0", "0,15\n\n\n\n\n\n\n\n\ne0"],
       ["4,0\n\n\n\n\n\n\n\n0,0", "4,1\n\n\n\n\n\n\n\n0,1", "4,2\n\n\n\n\n\n\n\n0,1"]
     ]}}
    """;

    private static ViaKey? Key(ViaDefinition d, int r, int c) => d.Keys.FirstOrDefault(k => k.Row == r && k.Col == c);

    [Fact]
    public void TheRepositoryFormBecomesAKeyList()
    {
        var def = ViaDefinition.Parse(Raw);
        Assert.Equal(5, def.MatrixRows);
        Assert.Equal(16, def.MatrixCols);
        // The cursor runs along the row, a width moves the next key on, and each row is one unit down.
        Assert.Equal((0, 0), (Key(def, 0, 0)!.X, Key(def, 0, 0)!.Y));
        Assert.Equal(2, Key(def, 0, 2)!.X);
        Assert.Equal(2, Key(def, 0, 2)!.W);
        Assert.Equal(0.25, Key(def, 1, 0)!.X);
        Assert.Equal(1, Key(def, 1, 0)!.Y);
        // Rotation is about (rx, ry); the cursor starts there, and the next row starts under it.
        var k = Key(def, 2, 0)!;
        Assert.Equal((4.0, 2.0, 12.0, 4.0, 2.0), (k.X, k.Y, k.R, k.Rx, k.Ry));
        Assert.Equal(5, Key(def, 2, 1)!.X);
        Assert.Equal((4.0, 3.0), (Key(def, 3, 0)!.X, Key(def, 3, 0)!.Y));
    }

    [Fact]
    public void ADecalIsMarkedAndAKnobKeepsItsPush()
    {
        var def = ViaDefinition.Parse(Raw);
        Assert.True(Key(def, 1, 1)!.Decal);
        // The knob is drawn as the key it pushes as, and says which encoder it turns.
        Assert.Equal(0, Key(def, 0, 15)!.Ei);
        Assert.Equal(1, def.EncoderCount);
        Assert.Null(Key(def, 0, 0)!.Ei);
    }

    [Fact]
    public void LayoutOptionKeysAreSeparatedFromTheBase()
    {
        var def = ViaDefinition.Parse(Raw);
        Assert.DoesNotContain(def.Keys, k => k.Row == 4);
        Assert.Equal(new[] { 0 }, def.VisibleKeys(new[] { 0 }).Where(k => k.Row == 4).Select(k => k.Col));
        Assert.Equal(new[] { 1, 2 }, def.VisibleKeys(new[] { 1 }).Where(k => k.Row == 4).Select(k => k.Col));
    }

    [Fact]
    public void HexIdsBecomeTheVendorProductId()
    {
        var ids = ViaDefinitionImport.UsbIds(System.Text.Encoding.UTF8.GetBytes(Raw));
        Assert.Equal((0x1234, 0xABCD), ids);
        Assert.Equal(0x1234_ABCDL, ViaDefinition.Parse(Raw).VendorProductId);
    }

    [Fact]
    public void ADefinitionAlreadyInKeyListFormPassesThrough()
    {
        const string processed = """
        {"name": "X", "vendorProductId": 1331118352, "matrix": {"rows": 1, "cols": 1},
         "layouts": {"keys": [{"row": 0, "col": 0, "x": 1, "y": 2}]}}
        """;
        var def = ViaDefinition.Parse(processed);
        Assert.Single(def.Keys);
        Assert.Equal(1, def.Keys[0].X);
        var ids = ViaDefinitionImport.UsbIds(System.Text.Encoding.UTF8.GetBytes(processed));
        Assert.Equal((0x4F57, 0x4110), ids);
        Assert.Equal(0x4F57, def.VendorId);
        Assert.Equal(0x4110, def.ProductId);
    }

    [Fact]
    public void SomethingThatIsNotADefinitionIsRefused()
    {
        Assert.Equal(ViaDefinitionProblem.NotJson, Assert.Throws<ViaDefinitionException>(() => ViaDefinition.Parse("nope")).Problem);
        Assert.Equal(ViaDefinitionProblem.NoLayout, Assert.Throws<ViaDefinitionException>(() => ViaDefinition.Parse("{\"name\": \"x\"}")).Problem);
        Assert.Null(ViaDefinition.TryParse(System.Text.Encoding.UTF8.GetBytes("[1,2]")));
    }

    [Fact]
    public void KeyboardNamesAreTidied()
    {
        Assert.Equal("QK Alice Duo", ViaDefinitionImport.DisplayName(0x4F57, 0x4110, "QK ALICE"));
        Assert.Equal("Keychron Q1 Pro", ViaDefinitionImport.DisplayName(1, 2, "KEYCHRON Q1 PRO"));
        Assert.Equal("Keychron Q1 Pro", ViaDefinitionImport.DisplayName(1, 2, "Keychron Q1 Pro"));
        Assert.Equal("Keychron Q1 Pro", ViaDefinitionImport.DisplayName(0x3434, 0x1234, "Keychron Q1 Pro ISO Knob"));
        Assert.Equal("Keychron Q13 Max", ViaDefinitionImport.DisplayName(0x3434, 0x08D0, "Keychron Q13 Max ANSI Knob"));
        Assert.Equal("Keychron Q0 Max", ViaDefinitionImport.DisplayName(0x3434, 0x0800, "whatever"));
        Assert.True(ViaDefinitionImport.LooksUnchosen("QK ALICE"));
        Assert.False(ViaDefinitionImport.LooksUnchosen("QK Alice Duo"));
        Assert.False(ViaDefinitionImport.LooksUnchosen("My board"));
    }

    [Fact]
    public void TheRepositoryListIsNarrowedByName()
    {
        var paths = new[] { "v3/keychron/q1/v2/ansi.json", "v3/keychron/k8/ansi.json", "v3/qwertykeys/qk65/qk65_hotswap.json",
                            "v3/cipulot/ec_alice/ec_alice.json", "README.md", "via_json/foo.json" };
        var found = ViaRepository.Candidates(paths, new[] { "Keychron Q1 Pro", "Keychron" });
        Assert.Equal("v3/keychron/q1/v2/ansi.json", found.First());
        Assert.DoesNotContain("v3/qwertykeys/qk65/qk65_hotswap.json", found);
        Assert.DoesNotContain("README.md", found);
        Assert.DoesNotContain("via_json/foo.json", found);
        Assert.Empty(ViaRepository.Candidates(paths, new[] { "", "" }));
    }

    [Fact]
    public void KeychronFoldersAreRankedByName()
    {
        var dirs = new[] { "q13_max", "q13_pro", "q0_max", "q0_plus", "k8_pro", "v1_max", "common" };
        Assert.Equal("q13_max", ViaRepository.RankDirectories(dirs, new[] { "Keychron Q13 Max", "Keychron" }).First());
        Assert.Equal("q0_max", ViaRepository.RankDirectories(dirs, new[] { "Q0 Max" }).First());
        Assert.DoesNotContain("common", ViaRepository.RankDirectories(dirs, new[] { "Q0 Max" }));
        Assert.Empty(ViaRepository.RankDirectories(dirs, new[] { "", "" }));
    }

    [Fact]
    public void KindsAndFileKeysFollowTheMac()
    {
        Assert.Equal("kbd-4f57-4110", ViaDefinitionImport.Kind(0x4F57, 0x4110));
        Assert.Equal("4f57-4110", ViaDefinitionImport.FileKey(0x4F57, 0x4110));
        Assert.Equal((0x3434, 0x08D0), ViaDefinitionImport.IdsOfKind("kbd-3434-08d0"));
        Assert.Null(ViaDefinitionImport.IdsOfKind("istPro"));
        Assert.Null(ViaDefinitionImport.IdsOfKind("kbd-zz-1"));
    }
}
