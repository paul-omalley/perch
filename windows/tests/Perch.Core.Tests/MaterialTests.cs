using Perch.Core.Design;
using Perch.Core.Design.Material;
using Xunit;

namespace Perch.Core.Tests;

public class MaterialTests
{
    private static string HexList(MaterialScheme s) =>
        string.Join(" ", MaterialScheme.AllRoles.Select(r => s[r].ToHex().TrimStart('#').ToLowerInvariant()));

    private static readonly (uint Seed, bool Dark, MaterialContrast Contrast, string Expected)[] VividRefs =
    {
        (0x4BB04A, false, MaterialContrast.Standard, "006e16 ffffff 92fa89 00530e 53634e ffffff d6e8ce 3c4b38 38656a ffffff bcebf0 1e4d52 ba1a1a ffffff ffdad6 93000a f9faf3 1a1c19 dee5d8 42493f dadad4 f9faf3 ffffff f3f4ee eeeee8 e8e9e2 e2e3dd 73796f c2c8bd 2f312d f1f1eb 77dd70 000000 000000"),
        (0x4BB04A, false, MaterialContrast.Medium, "004009 ffffff 0d7f1e ffffff 2b3a28 ffffff 61725c ffffff 073c41 ffffff 477479 ffffff 740006 ffffff cf2c27 ffffff f9faf3 0f120e dee5d8 32382f c6c7c1 f9faf3 ffffff f3f4ee e8e9e2 dcddd7 d1d2cc 4e544b 696f65 2f312d f1f1eb 77dd70 000000 000000"),
        (0x4BB04A, false, MaterialContrast.High, "003506 ffffff 00560f ffffff 21301f ffffff 3e4d3a ffffff 003236 ffffff 215054 ffffff 600004 ffffff 98000a ffffff f9faf3 000000 dee5d8 000000 b8b9b3 f9faf3 ffffff f1f1eb e2e3dd d4d5cf c6c7c1 282e26 454b42 2f312d ffffff 77dd70 000000 000000"),
        (0x4BB04A, true, MaterialContrast.Standard, "77dd70 003907 00530e 92fa89 baccb3 263423 3c4b38 d6e8ce a0cfd3 00363b 1e4d52 bcebf0 ffb4ab 690005 93000a ffdad6 121411 e2e3dd 42493f c2c8bd 121411 383a36 0c0f0c 1a1c19 1e201d 282b27 333531 8c9388 42493f e2e3dd 2f312d 006e16 000000 000000"),
        (0x4BB04A, true, MaterialContrast.Medium, "8cf484 002d04 3fa440 000000 d0e2c8 1b2919 85957f 000000 b6e5ea 002b2e 6b989d 000000 ffd2cc 540003 ff5449 000000 121411 ffffff 42493f d8ded2 121411 434541 060805 1c1e1b 262925 31332f 3c3e3a aeb4a8 8c9287 e2e3dd 282b27 00540e 000000 000000"),
        (0x4BB04A, true, MaterialContrast.High, "c5ffba 000000 73d96d 000f01 e3f5db 000000 b6c8af 030e03 c9f8fd 000000 9ccbcf 000e0f ffece9 000000 ffaea4 220001 121411 ffffff 42493f ffffff 121411 4f514c 000000 1e201d 2f312d 3a3c38 454743 ecf2e5 bec5b9 e2e3dd 000000 00540e 000000 000000"),
        (0x006494, false, MaterialContrast.Standard, "006494 ffffff cbe6ff 004b71 50606f ffffff d3e4f6 394956 65587b ffffff ebdcff 4d4162 ba1a1a ffffff ffdad6 93000a f9f9fc 1a1c1e dde3ea 41474d d9dadd f9f9fc ffffff f3f3f6 edeef1 e8e8eb e2e2e5 72787e c1c7ce 2e3133 f0f0f3 8ecdff 000000 000000"),
        (0x006494, true, MaterialContrast.Standard, "8ecdff 00344f 004b71 cbe6ff b8c8d9 22323f 394956 d3e4f6 d0c0e8 362b4a 4d4162 ebdcff ffb4ab 690005 93000a ffdad6 111416 e2e2e5 41474d c1c7ce 111416 37393c 0c0e11 1a1c1e 1e2022 282a2d 333537 8b9198 41474d e2e2e5 2e3133 006494 000000 000000"),
        (0x6750A4, false, MaterialContrast.Standard, "6750a4 ffffff e9ddff 4f378a 625b71 ffffff e8def8 4a4458 7e5260 ffffff ffd9e3 633b48 ba1a1a ffffff ffdad6 93000a fdf8fd 1c1b1e e7e0eb 49454e ddd8dd fdf8fd ffffff f7f2f7 f2ecf1 ece7eb e6e1e6 7a757f cac4cf 313033 f4eff4 cfbcff 000000 000000"),
        (0x6750A4, true, MaterialContrast.Standard, "cfbcff 381e72 4f378a e9ddff cbc2db 332d41 4a4458 e8def8 efb8c8 4a2532 633b48 ffd9e3 ffb4ab 690005 93000a ffdad6 141316 e6e1e6 49454e cac4cf 141316 3a383c 0f0e11 1c1b1e 201f22 2b292d 363438 948f99 49454e e6e1e6 313033 6750a4 000000 000000"),
    };

    private static readonly (uint Seed, bool Dark, MaterialContrast Contrast, string Expected)[] TonalSpotRefs =
    {
        (0x4BB04A, false, MaterialContrast.Standard, "3d6838 ffffff bdf0b3 255023 53634e ffffff d6e8ce 3c4b38 38656a ffffff bcebf0 1e4d52 ba1a1a ffffff ffdad6 93000a f7fbf1 191d17 dee5d8 42493f d8dbd2 f7fbf1 ffffff f2f5eb ecefe6 e6e9e0 e0e4da 73796f c2c8bd 2d322b eff2e8 a2d399 000000 000000"),
        (0x4BB04A, true, MaterialContrast.Standard, "a2d399 0c390e 255023 bdf0b3 baccb3 263423 3c4b38 d6e8ce a0cfd3 00363b 1e4d52 bcebf0 ffb4ab 690005 93000a ffdad6 10140f e0e4da 42493f c2c8bd 10140f 363a34 0b0f0a 191d17 1d211b 272b25 323630 8c9388 42493f e0e4da 2d322b 3d6838 000000 000000"),
        (0xFFC107, false, MaterialContrast.Standard, "775a0b ffffff ffdf9e 5b4300 6b5d3f ffffff f5e0bb 52452a 4a6547 ffffff ccebc4 334d31 ba1a1a ffffff ffdad6 93000a fff8f2 1f1b13 ede1cf 4d4639 e2d9cc fff8f2 ffffff fcf2e5 f6ecdf f1e7d9 ebe1d4 7f7667 d0c5b4 353027 f9efe2 e9c16c 000000 000000"),
        (0x984061, true, MaterialContrast.Standard, "ffb0c8 541d32 703349 ffd9e2 e2bdc6 422931 5a3f47 ffd9e2 efbd94 48290c 623f20 ffdcc2 ffb4ab 690005 93000a ffdad6 191113 efdfe1 514347 d5c2c6 191113 413739 140c0e 22191c 261d20 31282a 3c3235 9e8c90 514347 efdfe1 372e30 8c4a60 000000 000000"),
        (0x6750A4, false, MaterialContrast.Standard, "65558f ffffff e9ddff 4d3d75 625b71 ffffff e8def8 4a4458 7e5260 ffffff ffd9e3 633b48 ba1a1a ffffff ffdad6 93000a fdf7ff 1d1b20 e7e0eb 49454e ded8e0 fdf7ff ffffff f8f2fa f2ecf4 ece6ee e6e0e9 7a757f cac4cf 322f35 f5eff7 cfbdfe 000000 000000"),
    };

    [Fact]
    public void VividAndTonalSpotSchemesMatchGoogleReferenceHexes()
    {
        foreach (var (seed, dark, contrast, expected) in VividRefs)
            Assert.Equal(expected, HexList(MaterialScheme.Make(DesignColour.FromHex(seed), dark, contrast, MaterialVariant.Vivid)));
        foreach (var (seed, dark, contrast, expected) in TonalSpotRefs)
            Assert.Equal(expected, HexList(MaterialScheme.Make(DesignColour.FromHex(seed), dark, contrast, MaterialVariant.TonalSpot)));
    }

    [Fact]
    public void AllFixedSeedsMeetWcagContrastAcrossAllSchemes()
    {
        var pairs = new[]
        {
            (MaterialRole.OnPrimary, MaterialRole.Primary),
            (MaterialRole.OnPrimaryContainer, MaterialRole.PrimaryContainer),
            (MaterialRole.OnSecondary, MaterialRole.Secondary),
            (MaterialRole.OnSecondaryContainer, MaterialRole.SecondaryContainer),
            (MaterialRole.OnTertiary, MaterialRole.Tertiary),
            (MaterialRole.OnTertiaryContainer, MaterialRole.TertiaryContainer),
            (MaterialRole.OnError, MaterialRole.Error),
            (MaterialRole.OnErrorContainer, MaterialRole.ErrorContainer),
            (MaterialRole.OnSurface, MaterialRole.Surface),
            (MaterialRole.OnSurface, MaterialRole.SurfaceContainer),
            (MaterialRole.OnSurfaceVariant, MaterialRole.SurfaceContainer),
            (MaterialRole.OnSurfaceVariant, MaterialRole.SurfaceContainerHigh),
            (MaterialRole.InverseOnSurface, MaterialRole.InverseSurface),
        };
        foreach (var seed in ColourSeeds.PresetSeedHexes)
        foreach (var dark in new[] { false, true })
        foreach (var contrast in new[] { MaterialContrast.Standard, MaterialContrast.Medium, MaterialContrast.High })
        foreach (var variant in new[] { MaterialVariant.Vivid, MaterialVariant.TonalSpot })
        {
            var s = MaterialScheme.Make(DesignColour.FromHex(seed), dark, contrast, variant);
            foreach (var (fg, bg) in pairs)
                Assert.True(Contrast.Ratio(s[fg], s[bg]) >= Contrast.MinimumText, $"{seed:X6} dark={dark} {contrast} {variant}: {fg} on {bg}");
            Assert.True(Contrast.Ratio(s[MaterialRole.Outline], s[MaterialRole.Surface]) >= 3.0);
        }
    }

    [Fact]
    public void HomeTilesUseModestCornerNeverPill()
    {
        Assert.Equal(16, HomeTileMetrics.Corner(HomeTileKind.Off, false, false));
        Assert.Equal(16, HomeTileMetrics.Corner(HomeTileKind.On, false, false));
        Assert.Equal(12, HomeTileMetrics.Corner(HomeTileKind.Off, true, false));
        Assert.Equal(16, HomeTileMetrics.Corner(HomeTileKind.Off, true, true));
        Assert.Equal(86, HomeTileMetrics.MinHeight);
    }

    [Fact]
    public void TrayPlacementRespectsAllTaskbarEdges()
    {
        var screen = new RectD(0, 0, 1920, 1080);
        var (l1, t1) = WindowsTrayPlacement.Place(340, 400, new RectD(1700, 1040, 24, 24), screen, new RectD(0, 0, 1920, 1032));
        Assert.Equal(1542, l1);
        Assert.Equal(1032 - 4 - 400, t1);

        var (_, t2) = WindowsTrayPlacement.Place(340, 400, new RectD(1700, 10, 24, 24), screen, new RectD(0, 48, 1920, 1032));
        Assert.Equal(52, t2);
    }

    [Fact]
    public void MenuPanelNavigationAndFocusBehaveCleanly()
    {
        var nav = new MenuPanelNavigation();
        nav.Open("keepAwake");
        nav.Open("apps");
        nav.Reconcile(new HashSet<string> { "keepAwake" });
        Assert.Equal("keepAwake", nav.Current);
        Assert.True(nav.Back());
        Assert.Null(nav.Current);
        Assert.Equal(0, MenuPanelFocus.Move(2, 1, 3));
        Assert.Equal(2, MenuPanelFocus.Move(0, -1, 3));
        Assert.Equal("b", MenuPanelFocus.Survivor("b", new[] { "a", "b", "c" }));
        Assert.Equal("a", MenuPanelFocus.Survivor("gone", new[] { "a", "c" }));
    }
}
