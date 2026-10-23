using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class MirrorQualityTests
{
    private static CameraFormat F(int w, int h, double fps, string subtype = "NV12") => new(w, h, fps, subtype);

    // ---- camera fixtures

    /// <summary>A plain webcam: 480p and 720p at 30.</summary>
    private static readonly List<CameraFormat> Basic = new()
    {
        F(640, 480, 30, "YUY2"), F(640, 480, 30, "NV12"), F(1280, 720, 30, "YUY2"), F(1280, 720, 30, "NV12"), F(1280, 720, 15, "NV12"),
    };

    /// <summary>A Brio-like camera: everything up to 4K, with 60 at 1080p and 720p, and 4K only at 30 and 24.</summary>
    private static readonly List<CameraFormat> Brio = new()
    {
        F(640, 480, 30), F(640, 480, 15), F(1280, 720, 60), F(1280, 720, 30), F(1280, 720, 24), F(1920, 1080, 60), F(1920, 1080, 30), F(1920, 1080, 24),
        F(3840, 2160, 30, "MJPG"), F(3840, 2160, 24, "MJPG"), F(3840, 2160, 5, "YUY2"),
    };

    /// <summary>The Insta360 Link: it lists portrait formats too, which must never be chosen.</summary>
    private static readonly List<CameraFormat> Link = new()
    {
        F(1080, 1920, 30, "MJPG"), F(2160, 3840, 30, "MJPG"), F(720, 1280, 60, "MJPG"),
        F(1280, 720, 30, "MJPG"), F(1920, 1080, 30, "MJPG"), F(3840, 2160, 30, "MJPG"), F(1920, 1080, 60, "MJPG"), F(1280, 720, 60, "MJPG"),
    };

    /// <summary>A camera that makes odd sizes, and rates that are a hair off the round number.</summary>
    private static readonly List<CameraFormat> Odd = new()
    {
        F(960, 540, 29.97), F(1280, 720, 29.97), F(1440, 1080, 29.97), F(1920, 1088, 59.94), F(2560, 1440, 30),
    };

    /// <summary>A camera whose best is 1440p: no 1080p and no 4K.</summary>
    private static readonly List<CameraFormat> OnlyBig = new() { F(2560, 1440, 30), F(2560, 1440, 60), F(3200, 1800, 30) };

    private static readonly List<List<CameraFormat>> All = new() { Basic, Brio, Link, Odd, OnlyBig };

    // ---- auto keeps today's rule exactly

    /// <summary>What WinRtCameraSource did before there was a quality setting.</summary>
    private static CameraFormat? OldRule(IEnumerable<CameraFormat> formats) => formats
        .Where(f => f.Width <= 1920 && f.Width > f.Height && f.FrameRate > 0)
        .OrderBy(f => Math.Abs(f.Height - 720))
        .ThenByDescending(f => f.FrameRate)
        .FirstOrDefault();

    [Fact]
    public void AutomaticIsExactlyWhatMirrorAlwaysDid()
    {
        foreach (var formats in All)
        {
            var old = OldRule(formats);
            var pick = CameraFormatChoice.Pick(formats, MirrorQuality.Auto, 0);
            if (old == null) { Assert.Null(pick); continue; }
            Assert.NotNull(pick);
            Assert.Equal(old.Width, pick!.Format.Width);
            Assert.Equal(old.Height, pick.Format.Height);
            Assert.Equal(old.FrameRate, pick.Format.FrameRate);
            Assert.False(pick.Adjusted);
        }
    }

    [Fact]
    public void AutomaticOnABrioIsSeventyTwentyAtSixty()
    {
        var pick = CameraFormatChoice.Pick(Brio, MirrorQuality.Auto, 0)!;
        Assert.Equal(720, pick.Format.Height);
        Assert.Equal(60, pick.Format.FrameRate);
        Assert.Equal("Using 720p at 60 fps (automatic)", pick.Description);
    }

    [Fact]
    public void AutomaticWithAFrameRateKeepsTheSizeAndFollowsTheRate()
    {
        var pick = CameraFormatChoice.Pick(Brio, MirrorQuality.Auto, 24)!;
        Assert.Equal(720, pick.Format.Height);
        Assert.Equal(24, pick.Format.FrameRate);
    }

    [Fact]
    public void NoUsableFormatMeansTheCameraKeepsItsOwnChoice()
    {
        Assert.Null(CameraFormatChoice.Pick(new List<CameraFormat>(), MirrorQuality.P1080, 30));
        Assert.Null(CameraFormatChoice.Pick(new List<CameraFormat> { F(1080, 1920, 30) }, MirrorQuality.Auto, 0));
        Assert.Null(CameraFormatChoice.Pick(new List<CameraFormat> { F(1080, 1920, 30) }, MirrorQuality.P720, 0));
        Assert.Null(CameraFormatChoice.Pick(new List<CameraFormat> { F(3840, 2160, 30) }, MirrorQuality.Auto, 0));           // too big for the automatic rule
    }

    // ---- landscape only

    [Fact]
    public void ThePortraitFormatsOfAnInstaLinkAreNeverChosen()
    {
        foreach (var q in Enum.GetValues<MirrorQuality>())
            foreach (var rate in new[] { 0, 24, 25, 30, 60 })
            {
                var pick = CameraFormatChoice.Pick(Link, q, rate)!;
                Assert.True(pick.Format.Width > pick.Format.Height, $"{q} {rate}: {pick.Format.Width}x{pick.Format.Height}");
            }
        Assert.Equal(2160, CameraFormatChoice.Pick(Link, MirrorQuality.P2160, 30)!.Format.Height);
        Assert.Equal(3840, CameraFormatChoice.Pick(Link, MirrorQuality.P2160, 30)!.Format.Width);
        Assert.DoesNotContain(CameraFormatChoice.AvailableQualities(Link), q => q == MirrorQuality.P480);
    }

    // ---- the height: exact, then the nearest lower, then the nearest higher

    [Theory]
    [InlineData(MirrorQuality.P480, 480)]
    [InlineData(MirrorQuality.P720, 720)]
    [InlineData(MirrorQuality.P1080, 1080)]
    [InlineData(MirrorQuality.P2160, 2160)]
    public void ASupportedQualityIsUsedAsAsked(MirrorQuality quality, int height)
    {
        var pick = CameraFormatChoice.Pick(Brio, quality, 30)!;
        Assert.Equal(height, pick.Format.Height);
        Assert.False(pick.Adjusted);
        Assert.StartsWith("Using ", pick.Description);
    }

    [Fact]
    public void AQualityTheCameraLacksFallsToTheNearestLowerAndSaysSo()
    {
        var pick = CameraFormatChoice.Pick(Basic, MirrorQuality.P2160, 0)!;
        Assert.Equal(720, pick.Format.Height);
        Assert.True(pick.Adjusted);
        Assert.Equal("This camera has no 4K: using 720p at 30 fps", pick.Description);
        var odd = CameraFormatChoice.Pick(Odd, MirrorQuality.P2160, 0)!;                    // tops out at 1440
        Assert.Equal(1440, odd.Format.Height);
        Assert.Equal("This camera has no 4K: using 1440p at 30 fps", odd.Description);
    }

    [Fact]
    public void WithNothingLowerTheNearestHigherIsUsed()
    {
        var pick = CameraFormatChoice.Pick(OnlyBig, MirrorQuality.P480, 0)!;
        Assert.Equal(1440, pick.Format.Height);                                              // the nearest higher of 1440 and 1800
        Assert.True(pick.Adjusted);
        Assert.StartsWith("This camera has no 480p: using 1440p", pick.Description);
    }

    [Fact]
    public void ALowerOneBeatsAHigherOne()
    {
        // 1080p wanted; the camera has 720 and 1440 only: 720 is lower, so it wins even though 1440 is nearer.
        var formats = new List<CameraFormat> { F(1280, 720, 30), F(2560, 1440, 30) };
        Assert.Equal(720, CameraFormatChoice.Pick(formats, MirrorQuality.P1080, 0)!.Format.Height);
    }

    // ---- the frame rate: exact, then the nearest lower, then the nearest higher

    [Fact]
    public void ASupportedRateIsUsed()
    {
        var pick = CameraFormatChoice.Pick(Brio, MirrorQuality.P1080, 60)!;
        Assert.Equal(60, pick.Format.FrameRate);
        Assert.Equal("Using 1080p at 60 fps", pick.Description);
    }

    [Fact]
    public void ARateTheSizeLacksFallsToTheNearestLower()
    {
        var pick = CameraFormatChoice.Pick(Brio, MirrorQuality.P2160, 60)!;
        Assert.Equal(30, pick.Format.FrameRate);                                              // 4K has 30 and 24 (and 5): the nearest below 60
        Assert.True(pick.Adjusted);
        Assert.Equal("This camera cannot do 60 fps at 4K: using 30 fps", pick.Description);
    }

    [Fact]
    public void WithNoLowerRateTheNearestHigherIsUsed()
    {
        var formats = new List<CameraFormat> { F(1920, 1080, 30), F(1920, 1080, 60) };
        var pick = CameraFormatChoice.Pick(formats, MirrorQuality.P1080, 24)!;
        Assert.Equal(30, pick.Format.FrameRate);
        Assert.Equal("This camera cannot do 24 fps at 1080p: using 30 fps", pick.Description);
    }

    [Fact]
    public void ARateAHairOffTheRoundNumberCounts()
    {
        var pick = CameraFormatChoice.Pick(Odd, MirrorQuality.P720, 30)!;
        Assert.False(pick.Adjusted);
        Assert.Equal("Using 720p at 30 fps", pick.Description);
        Assert.Equal(720, CameraFormatChoice.Pick(Odd, MirrorQuality.Auto, 0)!.Format.Height);
    }

    [Fact]
    public void TheFormatsMirrorReadsItselfWinTies()
    {
        var formats = new List<CameraFormat> { F(1920, 1080, 30, "MJPG"), F(1920, 1080, 30, "YUY2"), F(1920, 1080, 30, "NV12") };
        Assert.Equal("NV12", CameraFormatChoice.Pick(formats, MirrorQuality.P1080, 30)!.Format.Subtype);
        formats.RemoveAt(2);
        Assert.Equal("YUY2", CameraFormatChoice.Pick(formats, MirrorQuality.P1080, 30)!.Format.Subtype);
    }

    // ---- what the pickers list

    [Fact]
    public void OnlyAutomaticIsListedUntilACameraIsKnown()
    {
        Assert.Equal(new[] { MirrorQuality.Auto }, CameraFormatChoice.AvailableQualities(null));
        Assert.Empty(CameraFormatChoice.AvailableFrameRates(null, MirrorQuality.Auto));
    }

    [Fact]
    public void OnlyWhatTheCameraMakesIsListed()
    {
        Assert.Equal(new[] { MirrorQuality.Auto, MirrorQuality.P480, MirrorQuality.P720 }, CameraFormatChoice.AvailableQualities(Basic));
        Assert.Equal(new[] { MirrorQuality.Auto, MirrorQuality.P480, MirrorQuality.P720, MirrorQuality.P1080, MirrorQuality.P2160 }, CameraFormatChoice.AvailableQualities(Brio));
        Assert.Equal(new[] { MirrorQuality.Auto }, CameraFormatChoice.AvailableQualities(OnlyBig));
    }

    [Fact]
    public void TheRatesListedAreThoseOfTheChosenSize()
    {
        Assert.Equal(new[] { 30 }, CameraFormatChoice.AvailableFrameRates(Basic, MirrorQuality.P720));          // 15 is not one of the four
        Assert.Equal(new[] { 24, 30, 60 }, CameraFormatChoice.AvailableFrameRates(Brio, MirrorQuality.P1080));
        Assert.Equal(new[] { 24, 30 }, CameraFormatChoice.AvailableFrameRates(Brio, MirrorQuality.P2160));      // the 5 fps YUY2 mode is not a choice
        Assert.Equal(new[] { 24, 30, 60 }, CameraFormatChoice.AvailableFrameRates(Brio, MirrorQuality.Auto));    // automatic means 720p here
        Assert.Equal(new[] { 30, 60 }, CameraFormatChoice.AvailableFrameRates(Link, MirrorQuality.P1080));
    }

    [Fact]
    public void TheWordsForTheQualities()
    {
        Assert.Equal("Automatic", CameraFormatChoice.Title(MirrorQuality.Auto));
        Assert.Equal("480p", CameraFormatChoice.Title(MirrorQuality.P480));
        Assert.Equal("1080p", CameraFormatChoice.Title(MirrorQuality.P1080));
        Assert.Equal("4K", CameraFormatChoice.Title(MirrorQuality.P2160));
        Assert.Equal("30", CameraFormatChoice.RateText(29.97));
        Assert.Equal("24", CameraFormatChoice.RateText(23.976));
        Assert.Equal("7.5", CameraFormatChoice.RateText(7.5));
    }

    // ---- the settings

    [Fact]
    public void TheDefaultsAreAutomatic()
    {
        var m = new MirrorSettings();
        Assert.Equal(MirrorQuality.Auto, m.Quality);
        Assert.Equal(0, m.FrameRate);
        var json = ConfigStore.Encode(MakeConfig(m));
        Assert.Contains("\"quality\": \"auto\"", json.Replace("\":\"", "\": \""));
        Assert.Contains("\"frameRate\"", json);
    }

    private static AppConfig MakeConfig(MirrorSettings m) { var c = new AppConfig(); c.SetSection(PointerConfig.MirrorSection, m); return c; }

    [Theory]
    [InlineData("\"480p\"", MirrorQuality.P480)]
    [InlineData("\"720p\"", MirrorQuality.P720)]
    [InlineData("\"1080p\"", MirrorQuality.P1080)]
    [InlineData("\"2160p\"", MirrorQuality.P2160)]
    [InlineData("\"auto\"", MirrorQuality.Auto)]
    [InlineData("\"4K\"", MirrorQuality.P2160)]
    [InlineData("\" 1080P \"", MirrorQuality.P1080)]
    [InlineData("\"8k\"", MirrorQuality.Auto)]
    [InlineData("\"\"", MirrorQuality.Auto)]
    [InlineData("1080", MirrorQuality.Auto)]
    [InlineData("null", MirrorQuality.Auto)]
    [InlineData("{\"a\":1}", MirrorQuality.Auto)]
    [InlineData("[1,2]", MirrorQuality.Auto)]
    public void QualityIsReadLeniently(string json, MirrorQuality expected)
    {
        var c = ConfigStore.Decode("{\"version\":2,\"bindings\":[],\"mirror\":{\"size\":300,\"quality\":" + json + "}}");
        var m = PointerConfig.Mirror(c);
        Assert.Equal(expected, m.Quality);
        Assert.Equal(300, m.Size);                                          // the rest of the section survived
    }

    [Theory]
    [InlineData("30", 30)]
    [InlineData("30.0", 30)]
    [InlineData("29.97", 30)]
    [InlineData("\"60\"", 60)]
    [InlineData("\"fast\"", 0)]
    [InlineData("null", 0)]
    [InlineData("true", 0)]
    [InlineData("{\"x\":1}", 0)]
    [InlineData("-5", 0)]
    [InlineData("0", 0)]
    public void FrameRateIsReadLeniently(string json, int expected)
    {
        var c = ConfigStore.Decode("{\"version\":2,\"bindings\":[],\"mirror\":{\"size\":300,\"frameRate\":" + json + "}}");
        var m = PointerConfig.Mirror(c);
        Assert.Equal(expected, m.FrameRate);
        Assert.Equal(300, m.Size);
    }

    [Theory]
    [InlineData(0, 0)] [InlineData(-3, 0)] [InlineData(24, 24)] [InlineData(25, 25)] [InlineData(30, 30)] [InlineData(60, 60)]
    [InlineData(1, 24)] [InlineData(28, 30)] [InlineData(50, 60)] [InlineData(240, 60)] [InlineData(45, 30)]
    public void ClampingSnapsToAnAllowedRate(int given, int expected)
    {
        Assert.Equal(expected, new MirrorSettings { FrameRate = given }.Clamped().FrameRate);
    }

    [Fact]
    public void QualityAndRateSurviveASaveAndUnknownKeysAreKept()
    {
        var c = ConfigStore.Decode("{\"version\":2,\"bindings\":[],\"mirror\":{\"quality\":\"1080p\",\"frameRate\":60,\"fromTheFuture\":{\"a\":1}}}");
        PointerConfig.UpdateMirror(c, x => x.Size = 333);
        var back = ConfigStore.Encode(c);
        Assert.Contains("fromTheFuture", back);
        var again = PointerConfig.Mirror(ConfigStore.Decode(back));
        Assert.Equal(MirrorQuality.P1080, again.Quality);
        Assert.Equal(60, again.FrameRate);
        Assert.Equal(333, again.Size);
        Assert.Contains("\"1080p\"", back.Replace("\": \"", "\":\""));
    }

    // ---- the saved camera formats

    [Fact]
    public void TheCameraFormatsRoundTripThroughTheFile()
    {
        var cameras = new Dictionary<string, IReadOnlyList<CameraFormat>> { [""] = Brio, ["usb#1"] = Basic };
        var back = CameraFormatCache.Decode(CameraFormatCache.Encode(cameras));
        Assert.Equal(2, back.Count);
        Assert.Equal(Brio, back[""]);
        Assert.Equal(Basic, back["usb#1"]);
    }

    [Theory]
    [InlineData(null)] [InlineData("")] [InlineData("   ")] [InlineData("not json")] [InlineData("[1,2]")] [InlineData("{\"a\":5}")] [InlineData("{\"a\":[null,{\"width\":-1}]}")]
    public void AMissingOrDamagedFileIsNoCameras(string? text)
    {
        var read = CameraFormatCache.Decode(text);
        Assert.All(read.Values, v => Assert.Empty(v));
    }

    [Fact]
    public void ImpossibleFormatsInTheFileAreDropped()
    {
        var text = "{\"cam\":[{\"Width\":1920,\"Height\":1080,\"FrameRate\":30,\"Subtype\":\"NV12\"},{\"Width\":0,\"Height\":1080,\"FrameRate\":30,\"Subtype\":\"\"},{\"Width\":1280,\"Height\":720,\"FrameRate\":-1,\"Subtype\":\"\"}]}";
        var read = CameraFormatCache.Decode(text);
        Assert.Single(read["cam"]);
    }
}
