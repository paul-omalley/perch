using System.Text;
using System.Text.Json;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class BackupTests
{
    private static Dictionary<string, JsonElement> Items => T.Items(("global/gate", "x"), ("device/istPro/settings", "a"));
    private static Dictionary<string, MacroBlob> Macros => new() { ["kbd-1"] = new MacroBlob(2, Encoding.UTF8.GetBytes("hunter2 password")) };
    private static readonly DateTimeOffset Date = DateTimeOffset.FromUnixTimeSeconds(1_790_000_000);

    private static PerchBundle Make(string? passphrase, Dictionary<string, MacroBlob>? macros = null) =>
        PerchBundle.Make(Items, macros ?? Macros, passphrase, "1.0", "Studio", Date, 1000);

    private static BackupException Throws(Action a) => Assert.Throws<BackupException>(a);

    [Fact]
    public void ABackupWithoutAPassphraseNeverContainsMacros()
    {
        foreach (var pass in new string?[] { null, "" })
        {
            var bundle = Make(pass);
            Assert.False(bundle.HasMacros);
            var text = Encoding.UTF8.GetString(bundle.ToBytes());
            Assert.DoesNotContain("hunter2", text);
            Assert.DoesNotContain("sealedMacros", text);
        }
    }

    [Fact]
    public void SealedMacrosOpenWithThePassphraseAndOnlyThat()
    {
        var bundle = Make("correct horse");
        var file = bundle.ToBytes();
        Assert.DoesNotContain("hunter2", Encoding.UTF8.GetString(file));                          // not readable in the file
        var reopened = PerchBundle.Read(file);
        Assert.Equal(bundle.CreatedAt, reopened.CreatedAt);
        Assert.True(PerchJson.SameItems(Items, reopened.Items));
        Assert.Equal(Macros["kbd-1"], reopened.Macros("correct horse")["kbd-1"]);
        Assert.Equal(BackupErrorKind.WrongPassphrase, Throws(() => reopened.Macros("wrong")).Kind);
        Assert.Equal(BackupErrorKind.NoMacros, Throws(() => Make(null).Macros("x")).Kind);
    }

    [Fact]
    public void ATamperedSealIsRefusedNotMisread()
    {
        var bundle = Make("pw");
        bundle.SealedMacros!.Box[^3] ^= 0xFF;
        Assert.Equal(BackupErrorKind.WrongPassphrase, Throws(() => bundle.Macros("pw")).Kind);
        bundle.SealedMacros.Iterations = 999_999_999;                                              // a hostile file cannot make Perch spin
        Assert.Equal(BackupErrorKind.Damaged, Throws(() => bundle.Macros("pw")).Kind);
        bundle.SealedMacros.Iterations = 1000; bundle.SealedMacros.Kdf = "scrypt";
        Assert.Equal(BackupErrorKind.Damaged, Throws(() => bundle.Macros("pw")).Kind);
    }

    [Fact]
    public void EachSealUsesFreshRandomness()
    {
        var a = Make("pw"); var b = Make("pw");
        Assert.NotEqual(a.SealedMacros!.Salt, b.SealedMacros!.Salt);
        Assert.NotEqual(a.SealedMacros.Box, b.SealedMacros.Box);
    }

    [Fact]
    public void OnlyRealCompatibleFilesAreRead()
    {
        Assert.Equal(BackupErrorKind.NotABackup, Throws(() => PerchBundle.Read(Encoding.UTF8.GetBytes("{}"))).Kind);
        Assert.Equal(BackupErrorKind.NotABackup, Throws(() => PerchBundle.Read(Encoding.UTF8.GetBytes("nonsense"))).Kind);
        Assert.Equal(BackupErrorKind.NotABackup, Throws(() => PerchBundle.Read(Encoding.UTF8.GetBytes("{\"format\":\"perch-sync\"}"))).Kind);
        var newer = Throws(() => PerchBundle.Read(Encoding.UTF8.GetBytes("{\"format\":\"perch-backup\",\"schemaVersion\":9}")));
        Assert.Equal(BackupErrorKind.NewerFormat, newer.Kind);
        Assert.Equal(9, newer.Version);
        Assert.Equal(BackupErrorKind.TooLarge, Throws(() => PerchBundle.Read(new byte[PerchBundle.MaximumBytes + 1])).Kind);
        Assert.Equal(BackupErrorKind.Damaged, Throws(() => PerchBundle.Read(Encoding.UTF8.GetBytes("{\"format\":\"perch-backup\",\"schemaVersion\":1}"))).Kind);   // right label, missing body
        var file = Encoding.UTF8.GetString(Make(null).ToBytes());
        Assert.Contains("\"format\" : \"perch-backup\"", file);
        Assert.Contains("\"host\" : \"Studio\"", file);                                            // readable, labelled JSON
    }

    // ---- restore preview

    [Fact]
    public void APreviewSaysWhatWouldChangeAndLeavesTheRestAlone()
    {
        var current = T.Items(("global/gate", "old"), ("device/a/settings", "1"), ("profile/any/x", "p"), ("registry/z", "r"), ("same", "s"));
        var incoming = T.Items(("global/gate", "new"), ("device/b/settings", "2"), ("same", "s"));
        var preview = BackupRestore.Preview(incoming, current);
        var kinds = preview.Entries.ToDictionary(e => e.Key, e => e.Kind);
        Assert.Equal(new Dictionary<string, RestorePreview.Kind>
        {
            ["global/gate"] = RestorePreview.Kind.Changed, ["device/b/settings"] = RestorePreview.Kind.Added,
            ["device/a/settings"] = RestorePreview.Kind.Removed, ["profile/any/x"] = RestorePreview.Kind.Removed,
        }, kinds);
        Assert.DoesNotContain(preview.Entries, e => e.Key == "registry/z");                       // kept: restore does not delete these
        Assert.True(BackupRestore.Preview(current, current).IsEmpty);
    }

    [Fact]
    public void AKeyboardChangeIsShownKeyByKeyWithoutMacroText()
    {
        static JsonElement Item(string codes) => T.J("{\"name\":\"Alice\",\"vendorID\":20311,\"productID\":16656,\"protocolVersion\":12,\"layers\":1,\"rows\":1,\"cols\":2,\"codes\":" + codes + ",\"layoutOptions\":[],\"menuValues\":{}}");
        var preview = BackupRestore.Preview(new Dictionary<string, JsonElement> { ["keyboard/k"] = Item("[4,6]") }, new Dictionary<string, JsonElement> { ["keyboard/k"] = Item("[4,5]") });
        var entry = Assert.Single(preview.Entries);
        Assert.Equal(RestorePreview.Kind.Changed, entry.Kind);
        Assert.NotEmpty(entry.Details);
        Assert.Contains("Layer 0, row 0, column 1", entry.Details[0].Text);
    }

    // ---- files

    [Fact]
    public void AutomaticBackupsArePrunedAndManualOnesNeverAre()
    {
        DateTimeOffset Day(int n) => DateTimeOffset.FromUnixTimeSeconds(1_800_000_000 + n * 86_400L);
        var files = Enumerable.Range(0, 5).Select(i => new BackupFiles.Listing($"perch-auto-{i}-studio.perch", Day(i))).ToList();
        files.Add(new BackupFiles.Listing("perch-backup-old-studio.perch", Day(-100)));
        Assert.Equal(new[] { "perch-auto-0-studio.perch", "perch-auto-1-studio.perch", "perch-auto-2-studio.perch" }.OrderBy(x => x), BackupFiles.ToDelete(files, 2).OrderBy(x => x));
        Assert.Empty(BackupFiles.ToDelete(files, 99));
        Assert.Equal(4, BackupFiles.ToDelete(files, 0).Count);                                     // never prunes to nothing
        Assert.True(BackupFiles.HasAutomatic(Day(3), files, TimeZoneInfo.Utc));
        Assert.False(BackupFiles.HasAutomatic(Day(30), files, TimeZoneInfo.Utc));
    }

    [Fact]
    public void ABackupNeverTakesAnotherFilesName()
    {
        var taken = new HashSet<string> { "a.perch", "a-2.perch" };
        Assert.Equal("b.perch", BackupFiles.Unique("b.perch", taken.Contains));
        Assert.Equal("a-3.perch", BackupFiles.Unique("a.perch", taken.Contains));
    }

    [Fact]
    public void FileNamesAreSafeAndSortable()
    {
        var zone = TimeZoneInfo.FindSystemTimeZoneById("Australia/Melbourne");
        var date = new DateTimeOffset(2026, 10, 17, 9, 5, 0, TimeSpan.FromHours(11));
        Assert.Equal("perch-backup-2026-10-17-090500-paul-s-macbook-pro---.perch", BackupFiles.Name(false, date, "Paul's MacBook Pro/..", zone));
        Assert.True(BackupFiles.IsAutomatic(BackupFiles.Name(true, date, "x", zone)));
        Assert.False(BackupFiles.IsAutomatic("perch-backup-2026-10-17-090500-x.perch"));
    }

    [Fact]
    public void TheDefaultFolderIsTheDriveAppsFolderWhenThereIsOne()
    {
        var dirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { @"G:\My Drive\Apps", @"C:\Users\paul\Documents" };
        Assert.Equal(@"G:\My Drive\Apps\Perch", BackupFolders.Suggested(@"C:\Users\paul", @"C:\Users\paul\Documents", new[] { 'D', 'g' }, dirs.Contains));
        Assert.Equal(@"C:\Users\paul\Documents\Perch Backups", BackupFolders.Suggested(@"C:\Users\paul", @"C:\Users\paul\Documents", new[] { 'D' }, d => false));
        Assert.Equal(@"C:\Users\paul\My Drive\Apps\Perch",
                     BackupFolders.Suggested(@"C:\Users\paul", @"C:\Users\paul\Documents", Array.Empty<char>(), d => d == @"C:\Users\paul\My Drive\Apps"));
    }
}
