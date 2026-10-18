using System.Text;
using System.Text.Json;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

/// <summary>
/// The proof that Windows and the Mac can swap files. The fixtures in Fixtures/ were written by the real Mac code (RemapperCore's
/// PerchBundle and SyncDocument, compiled and run on a Mac), not by this project. Fixtures/README.txt says how.
/// </summary>
public class MacCompatibilityTests
{
    private const string Passphrase = "correct horse battery staple \u00e9";
    private static readonly DateTimeOffset Date = DateTimeOffset.FromUnixTimeSeconds(1_790_000_000);

    private static Dictionary<string, JsonElement> MacItems() => new(StringComparer.Ordinal)
    {
        ["global/gate"] = T.J("{\"holdSeconds\":0.35,\"enabled\":true,\"name\":\"caf\\u00e9/path \\\"quoted\\\"\"}"),
        ["global/bindings"] = T.J("[{\"trigger\":{\"kind\":\"hidBit\",\"value\":6},\"action\":{\"kind\":\"none\"}}]"),
        ["device/istPro/settings"] = T.J("{\"dpi\":1200}"),
        ["profile/istPro/com.apple.Safari"] = T.J("{\"device\":\"istPro\",\"app\":\"com.apple.Safari\",\"bindings\":[]}"),
        ["unicode"] = T.S("\u65e5\u672c\u8a9e mouse"),
        ["nothing"] = T.J("null"),
    };

    [Fact]
    public void ABundleTheMacSealedOpensHere_WithTheRealParameters()
    {
        // 600000 PBKDF2 rounds, AES-GCM, a non-ASCII passphrase.
        var bundle = PerchBundle.Read(T.FixtureBytes("sealed.perch"));
        Assert.Equal("Studio", bundle.Host);
        Assert.Equal("1.2.3", bundle.AppVersion);
        Assert.Equal(1_790_000_000, bundle.CreatedAt.ToUnixTimeSeconds());
        Assert.True(bundle.HasMacros);
        Assert.Equal(600_000, bundle.SealedMacros!.Iterations);
        Assert.Equal("pbkdf2-hmac-sha256", bundle.SealedMacros.Kdf);
        Assert.True(PerchJson.SameItems(MacItems(), bundle.Items));

        var macros = bundle.Macros(Passphrase);
        Assert.Equal(2, macros.Count);
        Assert.Equal(new MacroBlob(2, Encoding.UTF8.GetBytes("hunter2 password \U0001F600")), macros["kbd-4f57-4110"]);
        Assert.Equal(new MacroBlob(1, new byte[] { 0, 1, 2, 255 }), macros["kbd-3434-08d0"]);
        Assert.Equal(BackupErrorKind.WrongPassphrase, Assert.Throws<BackupException>(() => bundle.Macros("wrong")).Kind);
    }

    [Fact]
    public void AFastSealedBundleFromTheMacAlsoOpens()
    {
        var bundle = PerchBundle.Read(T.FixtureBytes("sealed-fast.perch"));
        Assert.Equal(1000, bundle.SealedMacros!.Iterations);
        Assert.Equal(2, bundle.Macros("pw").Count);
    }

    [Theory]
    [InlineData("plain.perch")]
    [InlineData("sealed.perch")]
    [InlineData("sealed-fast.perch")]
    public void ReadingAndWritingBackGivesTheMacsBytesExactly(string name)
    {
        // The strongest format check there is: this project's writer reproduces what Swift's JSONEncoder wrote, byte for byte
        // (key order, spacing, "\/" escapes, dates to the second, base64 of the seal).
        var original = T.FixtureBytes(name);
        Assert.Equal(original, PerchBundle.Read(original).ToBytes());
    }

    [Fact]
    public void ABundleBuiltHereHasTheMacsExactBytes()
    {
        var made = PerchBundle.Make(MacItems(), null, null, "1.2.3", "Studio", Date);
        Assert.Equal(Encoding.UTF8.GetString(T.FixtureBytes("plain.perch")), Encoding.UTF8.GetString(made.ToBytes()));
    }

    [Fact]
    public void ABundleSealedHereOpensOnTheMac_ExportedForTheSwiftSideToCheck()
    {
        var macros = new Dictionary<string, MacroBlob>
        {
            ["kbd-4f57-4110"] = new(2, Encoding.UTF8.GetBytes("hunter2 password \U0001F600")), ["kbd-3434-08d0"] = new(1, new byte[] { 0, 1, 2, 255 }),
        };
        var made = PerchBundle.Make(MacItems(), macros, Passphrase, "1.2.3", "Studio", Date);        // default 600000 rounds
        var bytes = made.ToBytes();
        Assert.True(PerchJson.SameItems(macros.Count > 0 ? MacItems() : null!, PerchBundle.Read(bytes).Items));
        Assert.Equal(macros["kbd-3434-08d0"], PerchBundle.Read(bytes).Macros(Passphrase)["kbd-3434-08d0"]);
        // When PERCH_SYNC_EXPORT_DIR is set, write the file for the Swift tool to open (see Fixtures/README.txt). Not set: nothing is written.
        if (Environment.GetEnvironmentVariable("PERCH_SYNC_EXPORT_DIR") is { Length: > 0 } dir)
        {
            Directory.CreateDirectory(dir);
            File.WriteAllBytes(Path.Combine(dir, "from-windows.perch"), bytes);
            File.WriteAllBytes(Path.Combine(dir, "from-windows-plain.perch"), PerchBundle.Make(MacItems(), null, null, "1.2.3", "Studio", Date).ToBytes());
            var doc = new SyncDocument { Revision = 4, UpdatedAt = Date, WriterID = "win-uuid", WriterName = "Windows PC" };
            foreach (var (k, v) in MacItems()) doc.Items[k] = new SyncDocument.Entry { Value = v, ModifiedAt = Date, WriterID = "win-uuid" };
            File.WriteAllBytes(Path.Combine(dir, "from-windows-sync-state.json"), doc.ToBytes());
        }
    }

    [Fact]
    public void ASyncDocumentTheMacWroteIsReadAndWrittenBackIdentically()
    {
        var original = T.FixtureBytes("sync-state.json");
        var doc = SyncDocument.Parse(original);
        Assert.Equal(3, doc.Revision);
        Assert.Equal("Studio", doc.WriterName);
        Assert.Equal("mac-uuid", doc.Items["global/gate"].WriterID);
        Assert.Equal(2, doc.Items["a/b"].Value.GetInt32());
        Assert.Equal(original, doc.ToBytes());
    }

    [Fact]
    public void DatesAreWrittenTheOnlyWayTheMacReadsThem()
    {
        var withFraction = new DateTimeOffset(2026, 10, 17, 9, 30, 42, 987, TimeSpan.FromHours(11));
        Assert.Equal("2026-10-16T22:30:42Z", PerchJson.FormatDate(withFraction));
        Assert.True(PerchJson.TryParseDate("2026-10-16T22:30:42Z", out var d));
        Assert.Equal(withFraction.ToUnixTimeSeconds(), d.ToUnixTimeSeconds());
        Assert.True(PerchJson.TryParseDate("2026-10-16T22:30:42.987Z", out _));       // reading is forgiving, writing is exact
    }

    [Fact]
    public void TheMacsEmptyContainersAndEscapesAreReproduced()
    {
        var text = PerchJson.Write(T.J("{\"b\":[],\"a\":{},\"c\":\"x/y\\n\\u0001\"}"));
        Assert.Equal("{\n  \"a\" : {\n\n  },\n  \"b\" : [\n\n  ],\n  \"c\" : \"x\\/y\\n\\u0001\"\n}", text);
    }
}
