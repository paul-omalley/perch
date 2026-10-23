using System.Text.Json;
using Perch.Core.Config;
using Perch.Macros.Core;
using Perch.Pointer.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

/// <summary>Every shared setting is an item, a change to it is something to send, and what arrives is applied to the section the feature reads.</summary>
public class SettingsSyncTests
{
    private static readonly Uri Folder = new("https://sync.example.com/perch-sync");

    private static AppConfig Fresh() => ConfigStore.Decode(ConfigStore.Encode(new AppConfig()));

    // ---- the registry

    [Fact]
    public void EverySectionAFeatureDeclaresIsRegisteredOrDeliberatelyLeftOut()
    {
        // When a feature adds a "...Section" constant this fails until the section is added to ConfigItems.Globals (it syncs and is backed up)
        // or to PerComputerSections (it never travels).
        var declared = new List<string>();
        foreach (var field in typeof(PointerConfig).GetFields().Where(f => f.IsLiteral && f.Name.EndsWith("Section", StringComparison.Ordinal)))
            declared.Add((string)field.GetRawConstantValue()!);
        declared.Add(MacroStore.Section);
        var known = ConfigItems.Globals.Select(g => g.ConfigSection)
            .Concat(ConfigItems.StructuralSections).Concat(ConfigItems.PerComputerSections).ToHashSet();
        Assert.True(declared.All(known.Contains), "Not registered for sync or marked per-computer: " + string.Join(", ", declared.Where(d => !known.Contains(d))));
    }

    [Fact]
    public void EveryRegisteredItemHasATitleANativeKeyAndAUniqueName()
    {
        Assert.Equal(ConfigItems.Globals.Count, ConfigItems.Globals.Select(g => g.Name).Distinct().Count());
        foreach (var g in ConfigItems.Globals)
        {
            Assert.True(ConfigItems.IsNative(g.Key), g.Key);
            Assert.Equal(g.Title, ConfigItems.Title(g.Key, k => k));
            Assert.Contains(g.Key, ConfigItems.NativeGlobalKeys());
        }
        Assert.Contains("global/bindings", ConfigItems.NativeGlobalKeys());
    }

    [Fact]
    public void TheItemsThePcAlwaysReadAreStillTheSameNamesAsTheMac()
    {
        // These names are on servers already: never rename one.
        foreach (var key in ConfigItems.OriginalNative) Assert.True(ConfigItems.IsNative(key), key);
        Assert.Equal("Macros (all devices)", ConfigItems.Title("global/macros", k => k));
    }

    // ---- macros

    private const string TwoMacros = """[{"id":"A","name":"Sign off","steps":[{"kind":"text","text":"Cheers"}],"futureField":true},{"id":"B","name":"Two","steps":[]}]""";

    [Fact]
    public void MacrosAreAnArrayItemNamedLikeTheMacs()
    {
        var config = Fresh();
        Assert.DoesNotContain("global/macros", ConfigItems.Items(config).Keys);                   // none yet: nothing to send
        config.Extra ??= new(); config.Extra["macros"] = T.J(TwoMacros);
        var items = ConfigItems.Items(config);
        Assert.Equal(JsonValueKind.Array, items["global/macros"].ValueKind);
        Assert.Equal(2, items["global/macros"].GetArrayLength());
        Assert.False(ConfigItems.IsForeign("global/macros"));
    }

    [Fact]
    public void MacrosFromTheMacLandWhereThisPcsMacroPageReadsThemAndLoseNothing()
    {
        var items = new Dictionary<string, JsonElement> { ["global/macros"] = T.J(TwoMacros) };
        var config = Fresh();
        ConfigItems.Apply(items, config);
        var macros = MacroStore.Read(config);
        Assert.Equal(new[] { "A", "B" }, macros.Select(m => m.Id));
        Assert.Contains("futureField", config.Extra!["macros"].GetRawText());
        Assert.True(PerchJson.SameItems(items, ConfigItems.Items(config).Where(i => i.Key == "global/macros").ToDictionary(i => i.Key, i => i.Value)));
    }

    [Fact]
    public void AMacroEditedHereBecomesAChangeToSend()
    {
        var config = Fresh();
        MacroStore.Write(config, new[] { new Macro { Id = "X", Name = "Mine" } });
        var items = ConfigItems.Items(config);
        Assert.Equal("Mine", items["global/macros"][0].GetProperty("name").GetString());
    }

    [Fact]
    public void AMacroSectionThatIsNotAnArrayIsNotSentAndNotOverwritten()
    {
        var config = Fresh();
        config.Extra ??= new(); config.Extra["macros"] = T.J("""{"odd":1}""");
        Assert.DoesNotContain("global/macros", ConfigItems.Items(config).Keys);
        ConfigItems.Apply(new Dictionary<string, JsonElement> { ["global/macros"] = T.J("""{"odd":2}""") }, config);
        Assert.Equal(1, config.Extra["macros"].GetProperty("odd").GetInt32());
    }

    // ---- the cursor ring, end to end

    [Fact]
    public async Task ARingColourChosenHereReachesAnotherPcAndIsInForceThereWithoutARestart()
    {
        var dav = new FakeDav();
        var a = Fresh(); var b = Fresh();
        PointerConfig.UpdateRing(a, r => { r.UseAccent = false; r.Color.TrySetHex("#112233"); });
        var engineA = new SyncEngine(new WebDavClient(new WebDavConfig(Folder, "paul", "secret"), dav), "A", "A");
        var engineB = new SyncEngine(new WebDavClient(new WebDavConfig(Folder, "paul", "secret"), dav), "B", "B");
        var created = await engineA.SyncAsync(ConfigItems.Items(a), null);
        Assert.Equal(SyncResult.Kinds.Created, created.Kind);

        // B meets the copy and takes it.
        var firstB = await engineB.SyncAsync(ConfigItems.Items(b), null, FirstSyncChoice.UseSyncedCopy);
        ConfigItems.Apply(firstB.Items, b);
        Assert.Equal("#112233", PointerConfig.Ring(b).Color.ToHex());
        var baseA = created.Base; var baseB = firstB.Base;

        // A changes only the colour (and the left button's), and that is the only thing sent.
        PointerConfig.UpdateRing(a, r => { r.Color.TrySetHex("#FF8800"); r.LeftClickColorEnabled = true; r.LeftClickColor.TrySetHex("#0000FF"); });
        var push = await engineA.SyncAsync(ConfigItems.Items(a), baseA);
        Assert.Equal(SyncResult.Kinds.Pushed, push.Kind);
        Assert.Equal(new[] { "global/ring" }, push.Sent);

        // B's next round hands the new ring to the config; the pointer feature reads it with PointerConfig.Ring, as it does on every ConfigChanged.
        var pull = await engineB.SyncAsync(ConfigItems.Items(b), baseB);
        Assert.Equal(SyncResult.Kinds.Pulled, pull.Kind);
        ConfigItems.Apply(pull.Items, b);
        var ring = PointerConfig.Ring(b);
        Assert.Equal("#FF8800", ring.Color.ToHex());
        Assert.True(ring.LeftClickColorEnabled);
        Assert.Equal("#0000FF", ring.LeftClickColor.ToHex());
        Assert.Equal(SyncResult.Kinds.UpToDate, (await engineB.SyncAsync(ConfigItems.Items(b), pull.Base)).Kind);
    }

    [Fact]
    public void EachPresentingAndPointerSettingMakesItsOwnItemWhenItIsChanged()
    {
        var c = Fresh();
        PointerConfig.UpdateKeystrokes(c, k => k.Enabled = true);
        PointerConfig.UpdateKeepAwake(c, k => { });
        PointerConfig.UpdateDesktop(c, d => { });
        PointerConfig.UpdateMirror(c, m => { });
        PointerConfig.UpdateRing(c, r => r.AlwaysOn = true);
        PointerConfig.UpdateEffects(c, null, e => e.FadeDuration = 0.25);
        PointerConfig.UpdatePointerSpeed(c, null, s => { });
        PointerConfig.UpdateScroll(c, null, s => { });
        PointerConfig.UpdateGate(c, null, g => { });
        PointerConfig.UpdateSharedWheel(c, w => { });
        var keys = ConfigItems.Items(c).Keys.ToHashSet();
        foreach (var name in new[] { "keystrokes", "keepAwake", "desktop", "mirror", "ring", "effects", "pointerSpeed", "scroll", "gate" })
            Assert.Contains("global/" + name, keys);
    }

    // ---- when to send and look

    [Fact]
    public void AnEditIsSentTenSecondsAfterTheLastOneButNeverMoreThanAMinuteAfterTheFirst()
    {
        var t0 = DateTimeOffset.Parse("2026-10-23T10:00:00Z");
        Assert.Equal(TimeSpan.FromSeconds(10), SyncPolicy.EditDelayFor(t0, null));
        Assert.Equal(TimeSpan.FromSeconds(10), SyncPolicy.EditDelayFor(t0.AddSeconds(20), t0));
        Assert.Equal(TimeSpan.FromSeconds(5), SyncPolicy.EditDelayFor(t0.AddSeconds(55), t0));
        Assert.Equal(TimeSpan.Zero, SyncPolicy.EditDelayFor(t0.AddSeconds(61), t0));
    }

    [Fact]
    public void AHeldBackRoundIsRetriedWhenTheHoldEndsAndComingToTheFrontLooksUnlessJustRun()
    {
        var now = DateTimeOffset.Parse("2026-10-23T10:00:00Z");
        Assert.Null(SyncPolicy.RetryWhenUnblocked(now, null));
        Assert.Null(SyncPolicy.RetryWhenUnblocked(now, now.AddSeconds(-1)));
        Assert.Equal(TimeSpan.FromSeconds(91), SyncPolicy.RetryWhenUnblocked(now, now.AddSeconds(90)));
        Assert.True(SyncPolicy.ShouldCheckOnActivate(now, null));
        Assert.False(SyncPolicy.ShouldCheckOnActivate(now, now.AddSeconds(-10)));
        Assert.True(SyncPolicy.ShouldCheckOnActivate(now, now.AddSeconds(-31)));
        Assert.True(SyncPolicy.PollInterval <= TimeSpan.FromMinutes(2));
    }

    // ---- items that used to be carried through

    private static SyncBase BaseWith(params (string, string)[] items) =>
        new(items.ToDictionary(i => i.Item1, i => T.J(i.Item2), StringComparer.Ordinal), "e", 3, DateTimeOffset.Parse("2026-10-23T10:00:00Z"));

    [Fact]
    public void AnItemThatBecameNativeIsForgottenFromTheRecordOnce()
    {
        var b = BaseWith(("global/macros", TwoMacros), ("global/ring", "{}"));
        var now = ConfigItems.NativeGlobalKeys().ToList();
        var migrated = NativeItemMigration.Reconcile(b, null, now, out var forgotten);
        Assert.Equal(new[] { "global/macros" }, forgotten);
        Assert.DoesNotContain("global/macros", migrated!.Items.Keys);
        Assert.Contains("global/ring", migrated.Items.Keys);
        Assert.Equal("e", migrated.ETag);
        // With the list kept from last time there is nothing more to forget.
        NativeItemMigration.Reconcile(migrated, now, now, out var again);
        Assert.Empty(again);
        Assert.Null(NativeItemMigration.Reconcile(null, null, now, out _));
    }

    [Fact]
    public async Task AfterTheChangeAPcWithNoMacrosTakesTheMacsAndAPcWithDifferentOnesAsksFirst()
    {
        var dav = new FakeDav();
        var mac = new SyncEngine(new WebDavClient(new WebDavConfig(Folder, "paul", "secret"), dav), "MAC", "Mac");
        var macItems = new Dictionary<string, JsonElement> { ["global/macros"] = T.J(TwoMacros), ["global/bindings"] = T.J("[]") };
        var created = await mac.SyncAsync(macItems, null);

        // This PC synced before macros were its own: it held the Mac's macros aside, so its record has them.
        var oldBase = BaseWith(("global/macros", TwoMacros), ("global/bindings", "[]"));
        var record = NativeItemMigration.Reconcile(oldBase, null, ConfigItems.NativeGlobalKeys(), out _);
        var win = new SyncEngine(new WebDavClient(new WebDavConfig(Folder, "paul", "secret"), dav), "WIN", "PC");

        // No macros of its own: it simply takes the Mac's, and sends nothing.
        var noMacros = Fresh();
        var pull = await win.SyncAsync(ConfigItems.Items(noMacros), record);
        Assert.Equal(SyncResult.Kinds.Pulled, pull.Kind);
        ConfigItems.Apply(pull.Items, noMacros);
        Assert.Equal(2, MacroStore.Read(noMacros).Count);

        // Macros of its own that differ: a choice, never a quiet overwrite of the Mac's.
        var own = Fresh();
        MacroStore.Write(own, new[] { new Macro { Id = "W", Name = "Windows only" } });
        var conflict = await win.SyncAsync(ConfigItems.Items(own), record);
        Assert.Equal(SyncResult.Kinds.Conflicts, conflict.Kind);
        Assert.Equal("global/macros", Assert.Single(conflict.Conflicts).Key);
        Assert.NotNull(created.Base);
    }
}
