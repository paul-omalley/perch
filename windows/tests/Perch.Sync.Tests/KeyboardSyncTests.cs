using System.Text.Json;
using Perch.Keyboards.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

/// <summary>
/// Keyboards in History, backups and sync: what is reported, what arrives and waits, and that a macro never reaches a file in the clear. Nothing here touches a keyboard: the
/// keyboards feature is reached through functions, and the real hardware path is the keyboards project's own (tested against a simulated keyboard).
/// </summary>
public class KeyboardSyncTests
{
    private const string Kind = "kbd-4f57-4110";

    private static KeyboardState State(Action<KeyboardState>? change = null)
    {
        var s = new KeyboardState
        {
            VendorID = 0x4F57, ProductID = 0x4110, ProtocolVersion = 12, Layers = 1, Rows = 2, Cols = 2, Codes = new List<ushort> { 4, 5, 6, 7 }, LayoutOptions = new List<int> { 0 },
            MacroCount = 16, MenuValues = new SortedDictionary<string, int>(StringComparer.Ordinal) { ["id_effect"] = 3 },
        };
        change?.Invoke(s);
        return s;
    }

    private sealed class Vault : IMacroVault
    {
        public Dictionary<string, MacroBlob> Kept { get; } = new();
        public MacroBlob? Load(string kind) => Kept.GetValueOrDefault(kind);
        public void Save(string kind, MacroBlob? macros) { if (macros == null) Kept.Remove(kind); else Kept[kind] = macros; }
    }

    // ---- what this PC reports

    [Fact]
    public void AKeyboardThatWasReadIsReportedWithItsNameAndNeverItsMacros()
    {
        var pending = new PendingKeyboardStore();
        var items = KeyboardItems.Local(pending, new[] { Kind }, k => State(), k => "QK Alice Duo", new Dictionary<string, JsonElement>());
        var item = items["keyboard/" + Kind];
        Assert.Equal("QK Alice Duo", item.Str("name"));
        Assert.Null(item.Prop("macroCount"));
        Assert.Null(item.Prop("macros"));
        Assert.True(KeyboardState.FromElement(item)!.SameAs(State()));
    }

    [Fact]
    public void AKeyboardNeverReadHereIsNotReportedSoNothingOfAMacsIsDeleted()
    {
        var held = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State().ToSyncElement("From the Mac") };
        var items = KeyboardItems.Local(new PendingKeyboardStore(), new[] { Kind }, k => null, k => "x", held);
        Assert.Empty(items);          // the held copy is carried by the foreign store, not made up here
    }

    [Fact]
    public void ACopyAnotherMachineHoldsIsReusedWhenItSaysTheSameThing()
    {
        // The Mac's title for the board differs from this PC's, and the Mac's copy is byte-for-byte what it sent.
        var theirs = State().ToSyncElement("QK Alice Duo (Mac)");
        var held = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = theirs };
        var same = KeyboardItems.Local(new PendingKeyboardStore(), new[] { Kind }, k => State(), k => "Alice", held);
        Assert.True(PerchJson.DeepEquals(theirs, same["keyboard/" + Kind]));

        // A real difference is reported, but under the name the other machine already uses.
        var changed = KeyboardItems.Local(new PendingKeyboardStore(), new[] { Kind }, k => State(s => s.Codes[0] = 9), k => "Alice", held);
        Assert.Equal("QK Alice Duo (Mac)", changed["keyboard/" + Kind].Str("name"));
        Assert.Equal((ushort)9, KeyboardState.FromElement(changed["keyboard/" + Kind])!.Codes[0]);
    }

    [Fact]
    public void ALightingValueTheKeyboardRoundedByAFewStepsIsNotTakenForAChange()
    {
        // The Mac sent one value; this keyboard, when it was put back, reads a few steps off. Reporting that would send it back and the Mac would put it back again, for ever.
        var theirs = State().ToSyncElement("Mac");
        var held = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = theirs };
        var rounded = KeyboardItems.Local(new PendingKeyboardStore(), new[] { Kind }, k => State(s => s.MenuValues["id_effect"] = 30), k => "x", held);
        Assert.False(PerchJson.DeepEquals(theirs, rounded["keyboard/" + Kind]));        // 3 to 30 is a real change
        var near = KeyboardItems.Local(new PendingKeyboardStore(), new[] { Kind }, k => State(s => s.MenuValues["id_effect"] = 5), k => "x", held);
        Assert.True(PerchJson.DeepEquals(theirs, near["keyboard/" + Kind]));            // 3 to 5 is within the rounding the keyboard does
        var pending = new PendingKeyboardStore();
        var arrived = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State(s => s.MenuValues["id_effect"] = 5).ToSyncElement("Mac") };
        Assert.Empty(KeyboardItems.SetAside(arrived, pending, k => State(), "the synced copy", null, DateTimeOffset.UtcNow));
        Assert.Empty(pending.Items);
    }

    [Fact]
    public void AWaitingCopyIsReportedInPlaceOfTheKeyboardsOwnSoNotDecidingNeverSendsTheOldStateBack()
    {
        var pending = new PendingKeyboardStore();
        var waiting = State(s => s.Codes[1] = 30).ToSyncElement("Waiting");
        pending.Set(Kind, new PendingKeyboard(waiting, "the backup", DateTimeOffset.UtcNow, false), null);
        var items = KeyboardItems.Local(pending, new[] { Kind }, k => State(), k => "x", new Dictionary<string, JsonElement>());
        Assert.True(PerchJson.DeepEquals(waiting, items["keyboard/" + Kind]));
        // And one for a keyboard this PC has never seen is reported too.
        pending.Set("kbd-e126-00be", new PendingKeyboard(State().ToSyncElement("Velvet"), "the synced copy", DateTimeOffset.UtcNow, false), null);
        Assert.Contains("keyboard/kbd-e126-00be", KeyboardItems.Local(pending, Array.Empty<string>(), k => null, k => "x", new Dictionary<string, JsonElement>()).Keys);
    }

    // ---- what arrives

    [Fact]
    public void AKeyboardThatArrivesDifferentWaitsAndNothingIsWrittenToIt()
    {
        var pending = new PendingKeyboardStore();
        var arrived = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State(s => s.Codes[0] = 40).ToSyncElement("Mac") };
        var waiting = KeyboardItems.SetAside(arrived, pending, k => State(), "the backup", null, DateTimeOffset.UtcNow);
        Assert.Equal(new[] { Kind }, waiting);
        Assert.Equal("the backup", pending.Items[Kind].Source);
        Assert.Equal((ushort)40, pending.Items[Kind].State!.Codes[0]);
        // The same thing arriving again does not make it wait a second time.
        Assert.Empty(KeyboardItems.SetAside(arrived, pending, k => State(), "the synced copy", null, DateTimeOffset.UtcNow));
        Assert.Equal("the backup", pending.Items[Kind].Source);
    }

    [Fact]
    public void AKeyboardThatArrivesSayingWhatItAlreadyHoldsClearsWhatWaited()
    {
        var pending = new PendingKeyboardStore();
        pending.Set(Kind, new PendingKeyboard(State(s => s.Codes[0] = 40).ToSyncElement("Old"), "the backup", DateTimeOffset.UtcNow, false), null);
        var arrived = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State().ToSyncElement("Mac") };
        Assert.Empty(KeyboardItems.SetAside(arrived, pending, k => State(), "the synced copy", null, DateTimeOffset.UtcNow));
        Assert.Empty(pending.Items);
    }

    [Fact]
    public void AKeyboardThisPcHasNeverSeenWaitsToo()
    {
        var pending = new PendingKeyboardStore();
        var arrived = new Dictionary<string, JsonElement> { ["keyboard/kbd-e126-00be"] = State().ToSyncElement("Velvet") };
        Assert.Equal(new[] { "kbd-e126-00be" }, KeyboardItems.SetAside(arrived, pending, k => null, "the backup", null, DateTimeOffset.UtcNow));
        Assert.Equal("Velvet", pending.Items["kbd-e126-00be"].Name);
    }

    [Fact]
    public void AnItemThatIsNotAKeyboardStateIsLeftToTheForeignStore()
    {
        var pending = new PendingKeyboardStore();
        var arrived = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = T.J("""{"name":"Newer shape","layers":"many"}"""), ["global/gate"] = T.J("{}") };
        Assert.Empty(KeyboardItems.SetAside(arrived, pending, k => State(), "the backup", null, DateTimeOffset.UtcNow));
        Assert.Empty(pending.Items);
    }

    // ---- macros

    [Fact]
    public void MacrosThatCameWithAKeyboardWaitWithItAndNotInTheFile()
    {
        var dir = T.TempDir();
        var file = Path.Combine(dir, "pending.json");
        var vault = new Vault();
        var pending = new PendingKeyboardStore(file, vault);
        var macros = new Dictionary<string, MacroBlob> { [Kind] = new MacroBlob(16, System.Text.Encoding.ASCII.GetBytes("hunter2 is my password\0")) };
        var arrived = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State(s => s.Codes[0] = 40).ToSyncElement("Mac") };
        KeyboardItems.SetAside(arrived, pending, k => State(), "the backup", macros, DateTimeOffset.UtcNow);

        Assert.True(pending.Items[Kind].HasMacros);
        Assert.Equal(16, pending.Macros(Kind)!.Count);
        Assert.DoesNotContain("hunter2", File.ReadAllText(file));
        Assert.Contains("hasMacros", File.ReadAllText(file));
        Assert.True(vault.Kept.ContainsKey(Kind));

        // A new run of Perch finds them again, from the vault.
        var next = new PendingKeyboardStore(file, vault);
        Assert.True(next.Items[Kind].HasMacros);
        Assert.Equal(macros[Kind], next.Macros(Kind));

        // Deciding gets rid of both.
        Assert.True(next.Remove(Kind));
        Assert.Empty(vault.Kept);
        Assert.False(File.Exists(file));
    }

    [Fact]
    public void WaitingMacrosSurviveTheKeyboardsStateArrivingAgainWithoutThem()
    {
        var pending = new PendingKeyboardStore(null, new Vault());
        var macros = new Dictionary<string, MacroBlob> { [Kind] = new MacroBlob(2, new byte[] { 65, 0, 66, 0 }) };
        var first = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State(s => s.Codes[0] = 40).ToSyncElement("Mac") };
        KeyboardItems.SetAside(first, pending, k => State(), "the backup", macros, DateTimeOffset.UtcNow);
        var second = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State(s => s.Codes[0] = 41).ToSyncElement("Mac") };
        Assert.Equal(new[] { Kind }, KeyboardItems.SetAside(second, pending, k => State(), "the synced copy", null, DateTimeOffset.UtcNow));
        Assert.Equal(41, pending.Items[Kind].State!.Codes[0]);
        Assert.Equal(macros[Kind], pending.Macros(Kind));
    }

    [Fact]
    public void ABrokenWaitingFileIsStartedFresh()
    {
        var dir = T.TempDir();
        var file = Path.Combine(dir, "pending.json");
        File.WriteAllText(file, "{ not json");
        Assert.Empty(new PendingKeyboardStore(file).Items);
    }

    // ---- a mouse's name

    [Fact]
    public void ANameThatArrivesIsAppliedToAMouseThisPcKnowsAndOnlyThen()
    {
        var items = new Dictionary<string, JsonElement>
        {
            ["registry/usb-258a-0033"] = T.J("""{"buttonNames":["Left","Right","Middle"],"maker":"Glorious","name":"Model D"}"""),
            ["registry/usb-1111-2222"] = T.J("""{"buttonNames":[],"maker":"","name":"Unknown here"}"""),
            ["registry/usb-3333-4444"] = T.J("""{"buttonNames":[],"maker":"","name":"Same"}"""),
        };
        var mine = new Dictionary<string, RegistryItems.Names>
        {
            ["usb-258a-0033"] = new("Wired Gaming Mouse", "", new List<string>()),
            ["usb-3333-4444"] = new("Same", "", new List<string>()),
        };
        var due = RegistryItems.ToApply(items, k => mine.GetValueOrDefault(k));
        var one = Assert.Single(due);
        Assert.Equal("usb-258a-0033", one.Kind);
        Assert.Equal("Model D", one.Names.Name);
        Assert.Equal(new[] { "Left", "Right", "Middle" }, one.Names.ButtonNames);
    }

    [Fact]
    public void ANameGivenHereGoesBackOnlyForAMouseTheOtherMachineHasNamed()
    {
        var held = new Dictionary<string, JsonElement>
        {
            ["registry/usb-258a-0033"] = T.J("""{"buttonNames":["Left"],"maker":"Glorious","name":"Model D","extra":1}"""),
            ["registry/usb-9999-0001"] = T.J("""{"buttonNames":[],"maker":"","name":"Not known here"}"""),
            ["global/gate"] = T.J("{}"),
        };
        var mine = new Dictionary<string, RegistryItems.Names> { ["usb-258a-0033"] = new("My mouse", "Glorious", new List<string> { "Left" }), ["usb-5555-6666"] = new("Only here", "", new List<string>()) };
        var items = RegistryItems.Local(held, k => mine.GetValueOrDefault(k));
        var item = Assert.Single(items);
        Assert.Equal("registry/usb-258a-0033", item.Key);
        Assert.Equal("My mouse", item.Value.Str("name"));
        Assert.Equal(1, item.Value.Int("extra"));          // what the other machine keeps in it is kept
        // Unchanged, it is reported exactly as it arrived.
        mine["usb-258a-0033"] = new("Model D", "Glorious", new List<string> { "Left" });
        Assert.True(PerchJson.DeepEquals(held["registry/usb-258a-0033"], RegistryItems.Local(held, k => mine.GetValueOrDefault(k))["registry/usb-258a-0033"]));
    }

    // ---- History

    [Fact]
    public void AKeyboardSnapshotIsDescribedWithTheKeysOwnNamesAndSavedOnlyAsTheStateAlone()
    {
        var older = new DeviceSnapshot { DeviceID = Kind, DeviceName = "Alice", Reason = SnapshotReason.AfterChange, Keyboard = State().ToElement() };
        var newer = new DeviceSnapshot { DeviceID = Kind, DeviceName = "Alice", Reason = SnapshotReason.AfterChange, Keyboard = State(s => { s.Codes[0] = 5; s.MenuValues["id_effect"] = 4; }).ToElement() };
        var list = SnapshotDiff.Between(older, newer, Kind, new KeyboardDiffNaming { MenuTitles = new Dictionary<string, string> { ["id_effect"] = "Effect" } });
        Assert.Contains(list, c => c.Area == "Keys" && c.Text == "Layer 0, row 0, column 0: A to B");
        Assert.Contains(list, c => c.Area == "Lighting and settings" && c.Text == "Effect: 3 to 4");
        Assert.DoesNotContain(list, c => c.Text.Contains("no settings"));
        Assert.Empty(SnapshotDiff.Between(older, older, Kind));

        // It survives the file it is kept in, and carries no macros.
        var back = DeviceSnapshot.TryParse(newer.ToBytes())!;
        Assert.True(back.KeyboardState!.SameAs(newer.KeyboardState));
        Assert.DoesNotContain("\"macros\"", System.Text.Encoding.UTF8.GetString(newer.ToBytes()));
    }

    [Fact]
    public void AKeyboardsSnapshotAndItsConfigAreComparedSeparately()
    {
        var withKeys = new DeviceSnapshot { DeviceID = Kind, DeviceName = "A", Reason = SnapshotReason.Manual, Keyboard = State().ToElement() };
        var noConfig = new DeviceSnapshot { DeviceID = Kind, DeviceName = "A", Reason = SnapshotReason.Manual, Keyboard = State().ToElement(), Mouse = new DeviceConfigState() };
        Assert.Empty(SnapshotDiff.Between(withKeys, noConfig, Kind));          // settings that are not set count as none
        var unread = new DeviceSnapshot { DeviceID = Kind, DeviceName = "A", Reason = SnapshotReason.Manual };
        Assert.Contains(SnapshotDiff.Between(unread, withKeys, Kind), c => c.Text.Contains("no keyboard settings"));
    }

    [Fact]
    public void AKeyboardSnapshotIsNotThinnedOrDuplicatedWhenNothingChanged()
    {
        var store = new SnapshotStore(T.TempDir());
        var now = DateTimeOffset.UtcNow;
        var a = new DeviceSnapshot { DeviceID = Kind, DeviceName = "A", Reason = SnapshotReason.Connected, Date = now.AddMinutes(-10), Keyboard = State().ToElement() };
        Assert.NotNull(store.Record(a));
        Assert.Null(store.Record(new DeviceSnapshot { DeviceID = Kind, DeviceName = "A", Reason = SnapshotReason.AfterChange, Date = now.AddMinutes(-5), Keyboard = State().ToElement() }));
        Assert.NotNull(store.Record(new DeviceSnapshot { DeviceID = Kind, DeviceName = "A", Reason = SnapshotReason.AfterChange, Date = now, Keyboard = State(s => s.Codes[2] = 99).ToElement() }));
        Assert.Equal(2, store.List(Kind).Count);
        Assert.Equal((ushort)99, store.Latest(Kind)!.KeyboardState!.Codes[2]);
    }

    [Fact]
    public void ARestoreReportSaysWhereItWasReadBackFrom()
    {
        Assert.Equal("Nothing needed changing. Read back from the config: it matches.", new RestoreReport().Summary);
        Assert.Equal("Nothing needed changing. Read back from the keyboard: it matches.", new RestoreReport { ReadBackFrom = "keyboard" }.Summary);
    }

    // ---- the restore preview

    [Fact]
    public void ABackupsKeyboardChangeIsDescribedWithKeyNames()
    {
        var current = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State().ToSyncElement("Alice") };
        var incoming = new Dictionary<string, JsonElement> { ["keyboard/" + Kind] = State(s => s.Codes[3] = 8).ToSyncElement("Alice") };
        var preview = BackupRestore.Preview(incoming, current);
        var entry = Assert.Single(preview.Entries);
        Assert.Equal(RestorePreview.Kind.Changed, entry.Kind);
        Assert.Contains(entry.Details, d => d.Text == "Layer 0, row 1, column 1: 7 to 8" || d.Text.StartsWith("Layer 0, row 1, column 1:", StringComparison.Ordinal));
        Assert.DoesNotContain(entry.Details, d => d.Text.Contains("0x"));
    }
}
