using Perch.Core.Tray;
using Xunit;

namespace Perch.Core.Tests;

public class TrayPictureTests
{
    [Fact]
    public void ThereAreTheMacsEightInTheMacsOrderAndTheDefaultIsTheBird()
    {
        Assert.Equal(new[] { "Bird", "Bird on mouse", "Colour bird", "Zip bag", "Zip bag (colour)", "Mouse", "Trackball", "Keyboard" }, TrayPictures.All.Select(TrayPictures.Title));
        Assert.Equal(new[] { "bird", "birdOnMouse", "birdColour", "bag", "bagColour", "mouse", "trackball", "keyboard" }, TrayPictures.All.Select(TrayPictures.Id));
        Assert.Equal(TrayPicture.Bird, TrayPictures.Default);
        Assert.Equal(TrayPicture.Bird, TrayPictures.Parse(null));
    }

    [Fact]
    public void EveryIdAndTitleReadsBackAsItself()
    {
        foreach (var p in TrayPictures.All)
        {
            Assert.Equal(p, TrayPictures.Parse(TrayPictures.Id(p)));
            Assert.Equal(p, TrayPictures.Parse(TrayPictures.Title(p)));
            Assert.True(TrayPictures.TryParse(TrayPictures.Id(p), out var back) && back == p);
        }
    }

    [Theory]
    [InlineData("BIRD", TrayPicture.Bird)]
    [InlineData("  bird  ", TrayPicture.Bird)]
    [InlineData("bird-on-mouse", TrayPicture.BirdOnMouse)]
    [InlineData("Bird_On_Mouse", TrayPicture.BirdOnMouse)]
    [InlineData("birdonmouse", TrayPicture.BirdOnMouse)]
    [InlineData("colorbird", TrayPicture.ColourBird)]
    [InlineData("Color Bird", TrayPicture.ColourBird)]
    [InlineData("birdColor", TrayPicture.ColourBird)]
    [InlineData("Colour bird", TrayPicture.ColourBird)]
    [InlineData("zip-bag", TrayPicture.Bag)]
    [InlineData("BAG", TrayPicture.Bag)]
    [InlineData("bagColor", TrayPicture.BagColour)]
    [InlineData("Zip bag (colour)", TrayPicture.BagColour)]
    [InlineData("MOUSE", TrayPicture.Mouse)]
    [InlineData("Trackball", TrayPicture.Trackball)]
    [InlineData("keyboard", TrayPicture.Keyboard)]
    public void TheSavedValueIsReadForgivingly(string text, TrayPicture expected)
    {
        Assert.Equal(expected, TrayPictures.Parse(text));
        Assert.True(TrayPictures.TryParse(text, out var p) && p == expected);
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("pigeon")]
    [InlineData("3")]
    [InlineData("P")]
    public void AnythingElseIsTheBirdAndSaysItWasNotRecognised(string text)
    {
        Assert.Equal(TrayPicture.Bird, TrayPictures.Parse(text));
        Assert.False(TrayPictures.TryParse(text, out _));
    }

    [Fact]
    public void OnlyTheColourBirdAndTheColourBagKeepTheirColours()
    {
        foreach (var p in TrayPictures.All) Assert.Equal(p is not (TrayPicture.ColourBird or TrayPicture.BagColour), TrayPictures.IsMonochrome(p));
        Assert.Equal(new[] { TrayPicture.Bird, TrayPicture.BirdOnMouse, TrayPicture.ColourBird, TrayPicture.Bag, TrayPicture.BagColour }, TrayPictures.All.Where(TrayPictures.UsesBirdArt));
        Assert.Equal(new[] { TrayPicture.Bag, TrayPicture.BagColour }, TrayPictures.All.Where(TrayPictures.IsBag));
    }

    [Fact]
    public void AZipBagOffersOnlyCoffeeBeansAndNoChangeAndReadsAnyOtherStyleAsBeans()
    {
        foreach (var p in TrayPictures.All)
        {
            var offered = TrayAwakeStyles.Offered(p);
            if (TrayPictures.IsBag(p)) Assert.Equal(new[] { TrayAwakeStyle.Beans, TrayAwakeStyle.None }, offered);
            else Assert.Equal(Enum.GetValues<TrayAwakeStyle>(), offered);
            foreach (var style in Enum.GetValues<TrayAwakeStyle>())
            {
                var shown = TrayAwakeStyles.Effective(p, style);
                Assert.Contains(shown, offered);
                Assert.Equal(TrayPictures.IsBag(p) && style != TrayAwakeStyle.None ? TrayAwakeStyle.Beans : style, shown);
            }
        }
        Assert.Equal("Coffee beans", TrayAwakeStyles.Title(TrayAwakeStyle.Beans));
    }

    [Theory]
    [InlineData("OnCup", TrayAwakeStyle.OnCup)]
    [InlineData("cup-badge", TrayAwakeStyle.CupBadge)]
    [InlineData("Cup badge", TrayAwakeStyle.CupBadge)]
    [InlineData("SOLID", TrayAwakeStyle.Solid)]
    [InlineData("filled", TrayAwakeStyle.Solid)]
    [InlineData("beans", TrayAwakeStyle.Beans)]
    [InlineData("Coffee beans", TrayAwakeStyle.Beans)]
    [InlineData("None", TrayAwakeStyle.None)]
    [InlineData("No change", TrayAwakeStyle.None)]
    [InlineData("nonsense", TrayAwakeStyle.OnCup)]
    [InlineData(null, TrayAwakeStyle.OnCup)]
    public void TheKeepAwakeStyleIsReadForgivingly(string? text, TrayAwakeStyle expected) => Assert.Equal(expected, TrayAwakeStyles.Parse(text));

    [Fact]
    public void TheTaskbarIsLightOnlyWhenWindowsSaysSo()
    {
        Assert.False(TrayInk.TaskbarIsLight(null));       // older Windows 10 has no value: dark
        Assert.False(TrayInk.TaskbarIsLight(0));
        Assert.True(TrayInk.TaskbarIsLight(1));
        Assert.Equal(TrayInk.White, TrayInk.For(false));
        Assert.Equal(TrayInk.NearBlack, TrayInk.For(true));
        Assert.True(TrayInk.NearBlack.R < 0x40 && TrayInk.NearBlack.R == TrayInk.NearBlack.G && TrayInk.NearBlack.G == TrayInk.NearBlack.B);
    }

    [Fact]
    public void TheIconSizesFollowTheScaling()
    {
        Assert.Equal(new[] { 16, 20, 24, 32 }, TrayIconSizes.Standard);
        Assert.Equal(16, TrayIconSizes.For(0));
        Assert.Equal(16, TrayIconSizes.For(-5));
        foreach (var s in TrayIconSizes.Standard) Assert.Equal(s, TrayIconSizes.For(s));
        Assert.Equal(40, TrayIconSizes.For(40));
        Assert.Equal(128, TrayIconSizes.For(10_000));
        Assert.Equal(new[] { 16, 20, 24, 32 }, TrayIconSizes.Set(20));
        Assert.Equal(new[] { 16, 20, 24, 32, 40 }, TrayIconSizes.Set(40));
    }
}

public class TrayIconComposerTests
{
    /// <summary>A stand-in for the bird art: a disc, as a one-colour mask (black with alpha) or in red.</summary>
    private static Pixmap Disc(int n, bool red)
    {
        var p = new Pixmap(n, n);
        for (var y = 0; y < n; y++)
            for (var x = 0; x < n; x++)
            {
                var dx = x + 0.5 - n / 2.0; var dy = y + 0.5 - n / 2.0;
                if (dx * dx + dy * dy > n * n * 0.2) continue;
                var i = (y * n + x) * 4;
                p.Data[i] = red ? 1 : 0; p.Data[i + 3] = 1;
            }
        return p;
    }

    /// <summary>A stand-in for a full bag of beans: a solid square, so it can be told from the empty bag's disc.</summary>
    private static Pixmap Square(int n, bool red)
    {
        var p = new Pixmap(n, n);
        for (var y = n / 8; y < n - n / 8; y++) for (var x = n / 8; x < n - n / 8; x++) { var i = (y * n + x) * 4; p.Data[i] = red ? 1 : 0; p.Data[i + 3] = 1; }
        return p;
    }

    private static readonly TrayArtSet Art = new(Disc(256, false), Disc(256, false), Disc(256, true), Disc(144, false), Square(144, false), Disc(144, true), Square(144, true));

    private static (float R, float G, float B, float A) At(Pixmap p, int x, int y)
    {
        var i = (y * p.Width + x) * 4; var a = p.Data[i + 3];
        return a <= 0 ? (0, 0, 0, 0) : (p.Data[i] / a, p.Data[i + 1] / a, p.Data[i + 2] / a, a);
    }

    private static double Opaque(Pixmap p) { double t = 0; for (var i = 3; i < p.Data.Length; i += 4) t += p.Data[i]; return t; }

    private static int AmberPixels(Pixmap p)
    {
        var n = 0;
        for (var y = 0; y < p.Height; y++)
            for (var x = 0; x < p.Width; x++)
            {
                var (r, g, b, a) = At(p, x, y);
                if (a > 0.9f && Math.Abs(r - 0xEE / 255f) < 0.05f && Math.Abs(g - 0x8C / 255f) < 0.05f && Math.Abs(b - 0x24 / 255f) < 0.05f) n++;
            }
        return n;
    }

    public static IEnumerable<object[]> Everything() =>
        from p in TrayPictures.All from s in Enum.GetValues<TrayAwakeStyle>() from size in new[] { 16, 20, 24, 32, 48 } select new object[] { p, s, size };

    [Theory]
    [MemberData(nameof(Everything))]
    public void EveryPictureAtEveryStyleAndSizeDrawsSomethingInsideTheIcon(TrayPicture picture, TrayAwakeStyle style, int size)
    {
        var icon = TrayIconComposer.Compose(picture, style, size, TrayInk.White, Art);
        Assert.Equal(size, icon.Width); Assert.Equal(size, icon.Height);
        Assert.True(Opaque(icon) > size * size * 0.05, $"{picture} {style} {size} is nearly blank");
        Assert.True(Opaque(icon) < size * size * 0.98);
        foreach (var v in icon.Data) Assert.InRange(v, 0f, 1.0001f);
        // Premultiplied: no colour channel above alpha.
        for (var i = 0; i < size * size; i++) for (var c = 0; c < 3; c++) Assert.True(icon.Data[i * 4 + c] <= icon.Data[i * 4 + 3] + 1e-4f);
    }

    [Fact]
    public void AOneColourPictureIsInkedWhiteOrNearBlackToSuitTheTaskbar()
    {
        foreach (var picture in TrayPictures.All.Where(TrayPictures.IsMonochrome))
            foreach (var light in new[] { false, true })
            {
                var ink = TrayInk.For(light);
                var icon = TrayIconComposer.Compose(picture, TrayAwakeStyle.None, 32, ink, Art);
                var seen = 0;
                for (var y = 0; y < 32; y++)
                    for (var x = 0; x < 32; x++)
                    {
                        var (r, g, b, a) = At(icon, x, y);
                        if (a < 0.99f) continue;
                        seen++;
                        Assert.True(Math.Abs(r - ink.R / 255f) < 0.01f && Math.Abs(g - ink.G / 255f) < 0.01f && Math.Abs(b - ink.B / 255f) < 0.01f, $"{picture} light={light}");
                    }
                Assert.True(seen > 20);
            }
    }

    [Fact]
    public void TheColourBirdKeepsItsOwnColoursWhateverTheTaskbar()
    {
        var dark = TrayIconComposer.Compose(TrayPicture.ColourBird, TrayAwakeStyle.None, 32, TrayInk.White, Art);
        var light = TrayIconComposer.Compose(TrayPicture.ColourBird, TrayAwakeStyle.None, 32, TrayInk.NearBlack, Art);
        Assert.Equal(dark.Data, light.Data);
        var (r, g, b, a) = At(dark, 16, 16);
        Assert.True(a > 0.99f && r > 0.99f && g < 0.01f && b < 0.01f);
    }

    [Fact]
    public void WithoutKeepAwakeThereIsNoAmber()
    {
        foreach (var p in TrayPictures.All) Assert.Equal(0, AmberPixels(TrayIconComposer.Compose(p, TrayAwakeStyle.None, 32, TrayInk.White, Art)));
    }

    [Fact]
    public void OnACupTheCupIsAmberAtTheBottomAndThePictureSitsAboveIt()
    {
        var icon = TrayIconComposer.Compose(TrayPicture.Bird, TrayAwakeStyle.OnCup, 32, TrayInk.White, Art);
        var top = 0; var bottom = 0;
        for (var y = 0; y < 32; y++)
            for (var x = 0; x < 32; x++)
            {
                var (r, g, b, a) = At(icon, x, y);
                if (a < 0.9f) continue;
                if (Math.Abs(r - 0xEE / 255f) < 0.05f && Math.Abs(g - 0x8C / 255f) < 0.05f) { if (y < 12) top++; else bottom++; }
            }
        Assert.Equal(0, top);
        Assert.True(bottom > 100);
        Assert.True(At(icon, 16, 8).A > 0.9f && At(icon, 16, 8).R > 0.99f);    // the bird, in white ink
    }

    [Fact]
    public void ACupBadgeSitsInTheBottomRightOfAFullSizePicture()
    {
        var icon = TrayIconComposer.Compose(TrayPicture.Bird, TrayAwakeStyle.CupBadge, 32, TrayInk.White, Art);
        var plain = TrayIconComposer.Compose(TrayPicture.Bird, TrayAwakeStyle.None, 32, TrayInk.White, Art);
        var amber = 0;
        for (var y = 0; y < 32; y++) for (var x = 0; x < 32; x++) { var (r, g, _, a) = At(icon, x, y); if (a > 0.9f && Math.Abs(r - 0xEE / 255f) < 0.05f && Math.Abs(g - 0x8C / 255f) < 0.05f) { amber++; Assert.True(x >= 14 && y >= 18); } }
        Assert.True(amber > 40);
        Assert.Equal(plain.AlphaAt(8, 16), icon.AlphaAt(8, 16));               // the far side of the picture is untouched
    }

    [Fact]
    public void SolidIsAnAmberSquareWithThePictureCutOutOfIt()
    {
        foreach (var picture in TrayPictures.All.Where(p => !TrayPictures.IsBag(p)))
        {
            var icon = TrayIconComposer.Compose(picture, TrayAwakeStyle.Solid, 32, TrayInk.White, Art);
            Assert.True(AmberPixels(icon) > 400, picture.ToString());
            Assert.True(At(icon, 16, 1).A > 0.9f);                              // the square fills the icon
            Assert.True(At(icon, 0, 0).A < 0.05f);                              // with rounded corners
        }
        var bird = TrayIconComposer.Compose(TrayPicture.Bird, TrayAwakeStyle.Solid, 32, TrayInk.White, Art);
        Assert.True(bird.AlphaAt(16, 16) < 0.05f);                              // the bird is a hole in it
    }

    [Fact]
    public void ABeanBadgeSitsInTheBottomRightAndLeavesTheFarSideAlone()
    {
        var icon = TrayIconComposer.Compose(TrayPicture.Bird, TrayAwakeStyle.Beans, 32, TrayInk.White, Art);
        var plain = TrayIconComposer.Compose(TrayPicture.Bird, TrayAwakeStyle.None, 32, TrayInk.White, Art);
        var amber = 0;
        for (var y = 0; y < 32; y++) for (var x = 0; x < 32; x++) { var (r, g, _, a) = At(icon, x, y); if (a > 0.9f && Math.Abs(r - 0xEE / 255f) < 0.05f && Math.Abs(g - 0x8C / 255f) < 0.05f) { amber++; Assert.True(x >= 13 && y >= 17, $"{x},{y}"); } }
        Assert.True(amber > 40);
        Assert.Equal(plain.AlphaAt(8, 16), icon.AlphaAt(8, 16));
    }

    [Fact]
    public void AZipBagFillsWithBeansForKeepAwakeWhateverStyleIsSaved()
    {
        foreach (var bag in new[] { TrayPicture.Bag, TrayPicture.BagColour })
        {
            var empty = TrayIconComposer.Compose(bag, TrayAwakeStyle.None, 32, TrayInk.White, Art);
            var full = TrayIconComposer.Compose(bag, TrayAwakeStyle.Beans, 32, TrayInk.White, Art);
            Assert.NotEqual(empty.Data, full.Data);
            Assert.True(full.AlphaAt(5, 5) > 0.9f && empty.AlphaAt(5, 5) < 0.05f);   // the square stand-in reaches a corner the disc does not
            Assert.Equal(0, AmberPixels(full));
            foreach (var style in new[] { TrayAwakeStyle.OnCup, TrayAwakeStyle.CupBadge, TrayAwakeStyle.Solid })
                Assert.Equal(full.Data, TrayIconComposer.Compose(bag, style, 32, TrayInk.White, Art).Data);
        }
        // The colour bag keeps its colours; the one-colour bag takes the taskbar's ink.
        var colour = TrayIconComposer.Compose(TrayPicture.BagColour, TrayAwakeStyle.Beans, 32, TrayInk.NearBlack, Art);
        Assert.True(At(colour, 16, 16).R > 0.99f);
        var mono = TrayIconComposer.Compose(TrayPicture.Bag, TrayAwakeStyle.Beans, 32, TrayInk.NearBlack, Art);
        Assert.True(At(mono, 16, 16).R < 0.15f && At(mono, 16, 16).A > 0.99f);
    }

    [Fact]
    public void AMissingFullBagShowsTheEmptyBagRatherThanNothing()
    {
        var art = new TrayArtSet(Disc(256, false), Disc(256, false), Disc(256, true), Disc(144, false), null, Disc(144, true), null);
        foreach (var bag in new[] { TrayPicture.Bag, TrayPicture.BagColour })
            Assert.Equal(TrayIconComposer.Compose(bag, TrayAwakeStyle.None, 24, TrayInk.White, art).Data, TrayIconComposer.Compose(bag, TrayAwakeStyle.Beans, 24, TrayInk.White, art).Data);
    }

    [Fact]
    public void AMissingBirdFallsBackToADrawnPictureRatherThanABlankIcon()
    {
        foreach (var picture in TrayPictures.All.Where(TrayPictures.UsesBirdArt))
            Assert.True(Opaque(TrayIconComposer.Compose(picture, TrayAwakeStyle.None, 24, TrayInk.White, TrayArtSet.Empty)) > 40, picture.ToString());
    }

    [Fact]
    public void AverageDownKeepsTheTotalAmountOfInk()
    {
        var src = new Pixmap(64, 64);
        for (var i = 0; i < 64 * 64; i++) { var y = i / 64; if (y < 32) { src.Data[i * 4] = 1; src.Data[i * 4 + 3] = 1; } }   // the top half white
        var small = Pixmap.Scaled(src, new RectF(0, 0, 16, 16), 16, 16);
        Assert.Equal(1, small.AlphaAt(3, 3), 3);
        Assert.Equal(0, small.AlphaAt(3, 12), 3);
        Assert.Equal(16 * 8, Opaque(small), 2);
        // An edge pixel the rectangle only half covers is half as strong, and a corner one a quarter.
        var inset = Pixmap.Scaled(src, new RectF(0.5, 0.5, 8, 8), 16, 16);
        Assert.Equal(0.5, inset.AlphaAt(1, 0), 2);
        Assert.Equal(0.25, inset.AlphaAt(0, 0), 2);
    }
}

public class IcoWriterTests
{
    private static Pixmap Square(int n, float a)
    {
        var p = new Pixmap(n, n);
        for (var i = 0; i < n * n; i++) { p.Data[i * 4] = 0.2f * a; p.Data[i * 4 + 1] = 0.4f * a; p.Data[i * 4 + 2] = 0.6f * a; p.Data[i * 4 + 3] = a; }
        return p;
    }

    [Fact]
    public void TheFileHasOneEntryPerSizeAndEachEntryPointsAtItsBitmap()
    {
        var bytes = IcoWriter.Write(new[] { Square(16, 1), Square(24, 1), Square(32, 0.5f) });
        Assert.Equal(0, BitConverter.ToUInt16(bytes, 0));
        Assert.Equal(1, BitConverter.ToUInt16(bytes, 2));                       // an icon, not a cursor
        Assert.Equal(3, BitConverter.ToUInt16(bytes, 4));
        var sizes = new[] { 16, 24, 32 };
        for (var i = 0; i < 3; i++)
        {
            var e = 6 + i * 16;
            Assert.Equal(sizes[i], bytes[e]); Assert.Equal(sizes[i], bytes[e + 1]);
            Assert.Equal(32, BitConverter.ToUInt16(bytes, e + 6));
            var length = (int)BitConverter.ToUInt32(bytes, e + 8); var offset = (int)BitConverter.ToUInt32(bytes, e + 12);
            Assert.Equal(40u, BitConverter.ToUInt32(bytes, offset));            // BITMAPINFOHEADER
            Assert.Equal(sizes[i], BitConverter.ToInt32(bytes, offset + 4));
            Assert.Equal(sizes[i] * 2, BitConverter.ToInt32(bytes, offset + 8)); // the picture and its mask
            var maskStride = (sizes[i] + 31) / 32 * 4;
            Assert.Equal(40 + sizes[i] * sizes[i] * 4 + maskStride * sizes[i], length);
            Assert.True(offset + length <= bytes.Length);
        }
    }

    [Fact]
    public void PixelsAreStraightAlphaBgraWithTheBottomRowFirst()
    {
        var p = new Pixmap(16, 16);
        // The top-left pixel is half-transparent red; the bottom-left one opaque blue.
        p.Data[0] = 0.5f; p.Data[3] = 0.5f;
        var bl = (15 * 16) * 4; p.Data[bl + 2] = 1; p.Data[bl + 3] = 1;
        var bytes = IcoWriter.Write(new[] { p });
        var offset = (int)BitConverter.ToUInt32(bytes, 6 + 12) + 40;
        Assert.Equal(new byte[] { 255, 0, 0, 255 }, bytes[offset..(offset + 4)]);                       // first stored row = bottom row: blue, opaque
        var last = offset + 15 * 16 * 4;
        Assert.Equal(new byte[] { 0, 0, 255, 128 }, bytes[last..(last + 4)]);                           // last stored row = top row: red, half alpha (straight)
    }

    [Fact]
    public void AnIconNeedsAPicture() => Assert.Throws<ArgumentException>(() => IcoWriter.Write(Array.Empty<Pixmap>()));
}
