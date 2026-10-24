using System.Text.Json;
using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class RmkSessionTests
{
    private static readonly byte[] Universal = RmkCodec.Encode(RmkUniversalSymbols.ActionFor(RmkUniversalSymbols.Symbols[1]));    // Single(User(0x91))
    private static readonly byte[] LayerOn1 = RmkFixtures.Hex("020401");

    private static (VialSession Vial, FakeVialKeyboard Keyboard) Make(bool unlocked = true)
    {
        var kb = new FakeVialKeyboard();
        var via = new FakeViaKeyboard(16, 8, 6);
        kb.ViaBackend = via;
        var vial = new VialSession(new ViaSession(kb)) { Refusal = () => unlocked ? null : Vial.LockedMessage };
        return (vial, kb);
    }

    [Fact]
    public void ANativeActionIsReadByPosition()
    {
        var (vial, kb) = Make();
        kb.NativeActions.Add((VialErgohaven.FlatIndex(2, 3, 5, 8, 6), Universal));
        Assert.Equal(Universal, vial.ReadNativeAt(2, 3, 5, out var problem));
        Assert.Null(problem);
        Assert.Null(vial.ReadNativeAt(0, 0, 0, out problem));
        Assert.NotNull(problem);
        Assert.Empty(kb.Writes);
    }

    [Fact]
    public void ThePositionsThatHoldOneAreFoundByTheScanAndTheScanKnowsAPlainKey()
    {
        var (vial, kb) = Make();
        var flat = VialErgohaven.FlatIndex(1, 2, 3, 8, 6);
        kb.NativeActions.Add((flat, LayerOn1));
        Assert.True(vial.HasNativeAction(1, 2, 3, 8, 6));
        Assert.False(vial.HasNativeAction(1, 2, 4, 8, 6));          // the next one on is not this one
        Assert.False(vial.HasNativeAction(5, 0, 0, 8, 6));          // none after it
        Assert.Empty(kb.Writes);
    }

    [Fact]
    public void SettingOneIsWrittenThenReadBackAndKept()
    {
        var (vial, kb) = Make();
        var result = vial.WriteNativeAction(2, 3, 5, Universal);
        Assert.True(result.Ok);
        Assert.Equal(Universal, kb.NativeActions.Single().Payload);
        Assert.Equal(VialErgohaven.FlatIndex(2, 3, 5, 8, 6), kb.NativeActions.Single().Flat);
        var set = Assert.Single(kb.Writes);
        Assert.Equal(new byte[] { 0x07, 0xE8, 0x03, 1, 2, 3, 5, (byte)Universal.Length }, set.Take(8));
        Assert.Equal(Universal, set.Skip(8).Take(Universal.Length));
        Assert.Equal(2, kb.Sent.Count(p => p[0] is 0x07 or 0x08));      // the set, then the get that checks it
    }

    [Fact]
    public void ALockedKeyboardIsNeverWrittenTo()
    {
        var (vial, kb) = Make(unlocked: false);
        var result = vial.WriteNativeAction(0, 0, 0, Universal);
        Assert.False(result.Ok);
        Assert.Equal(Vial.LockedMessage, result.Message);
        Assert.Empty(kb.Sent);
        Assert.False(vial.WriteDynamicAction(true, 0, 0, Universal).Ok);
        Assert.False(vial.WriteComboLayer(0, 1).Ok);
        Assert.Empty(kb.Sent);
    }

    [Fact]
    public void AnActionThatDoesNotFitAFrameIsRefusedBeforeAnythingIsSent()
    {
        var (vial, kb) = Make();
        Assert.False(vial.WriteNativeAction(0, 0, 0, new byte[25]).Ok);
        Assert.False(vial.WriteNativeAction(0, 0, 0, Array.Empty<byte>()).Ok);
        Assert.Empty(kb.Sent);
    }

    [Fact]
    public void AFirmwareThatRefusesIsReportedAndOneThatDoesNotKeepItIsCaught()
    {
        var (vial, kb) = Make();
        kb.NativeSetStatus = 4;
        var refused = vial.WriteNativeAction(0, 1, 1, Universal);
        Assert.False(refused.Ok);
        Assert.Contains("did not accept", refused.Message!);
        Assert.Empty(kb.NativeActions);
        kb.NativeSetStatus = 0;
        kb.NativeSetNotKept = true;
        var dropped = vial.WriteNativeAction(0, 1, 1, Universal);
        Assert.False(dropped.Ok);
        Assert.Contains("would not say", dropped.Message!);
    }

    [Fact]
    public void AKeyboardThatKeepsSomethingDifferentIsNotTakenAsDone()
    {
        var (vial, kb) = Make();
        kb.NativeActions.Add((0, LayerOn1));
        // The set is acknowledged but the stored bytes stay as they were: the read back shows the old action.
        kb.NativeSetNotKept = true;
        var r = vial.WriteNativeAction(0, 0, 0, Universal);
        Assert.False(r.Ok);
        Assert.Contains("Layer 1 (hold)", r.Message!);
    }

    [Fact]
    public void DynamicActionsAreScannedAndWrittenByTheirOwnFrames()
    {
        var (vial, kb) = Make();
        kb.DynamicActions[(0, 3, 0)] = Universal;                 // combo 3's output
        kb.DynamicActions[(1, 2, 1)] = LayerOn1;                  // morse entry 2, hold
        var found = vial.ReadDynamicActions(32, 32);
        Assert.Equal(2, found.Count);
        Assert.Equal((true, 3, 0), (found[0].IsCombo, found[0].Index, found[0].Field));
        Assert.Equal((false, 2, 1), (found[1].IsCombo, found[1].Index, found[1].Field));
        Assert.Equal(LayerOn1, found[1].Payload);
        Assert.Empty(kb.Writes);

        Assert.True(vial.WriteDynamicAction(true, 5, 0, LayerOn1).Ok);
        Assert.Equal(LayerOn1, kb.DynamicActions[(0, 5, 0)]);
        Assert.True(vial.WriteDynamicAction(false, 1, VialErgohaven.MorseDoubleTap, Universal).Ok);
        Assert.Equal(Universal, kb.DynamicActions[(1, 1, 2)]);
        Assert.Equal(2, kb.Writes.Count());
        Assert.Equal(Universal, vial.ReadDynamicAction(false, 1, 2, out _));
        Assert.Null(vial.ReadDynamicAction(false, 9, 0, out var problem));
        Assert.NotNull(problem);
    }

    [Fact]
    public void ComboLayersAreReadAndWrittenWithTheEchoCheck()
    {
        var (vial, kb) = Make();
        Assert.Equal((true, (int?)null), vial.ReadComboLayer(4));
        Assert.True(vial.WriteComboLayer(4, 2).Ok);
        Assert.Equal((true, (int?)2), vial.ReadComboLayer(4));
        Assert.True(vial.WriteComboLayer(4, null).Ok);
        Assert.Equal((true, (int?)null), vial.ReadComboLayer(4));
        Assert.Equal(2, kb.Writes.Count());
    }

    [Fact]
    public void TheScanStopsAtTheEndAndOnAStuckCursor()
    {
        var (vial, kb) = Make();
        for (var i = 0; i < 5; i++) kb.NativeActions.Add((i * 7, LayerOn1));
        Assert.Equal(5, vial.ReadNativeActions(8, 6).Count);
        Assert.Equal(3, vial.ReadNativeActions(8, 6, limit: 3).Count);
        Assert.Empty(kb.Writes);
    }

    [Fact]
    public void AVialKeyWriteOverANativeKeyReplacesIt()
    {
        var (vial, kb) = Make();
        var flat = VialErgohaven.FlatIndex(0, 2, 2, 8, 6);
        kb.NativeActions.Add((flat, Universal));
        var via = new ViaSession(kb);
        var state = via.ReadState(8, 6, 0);
        state.LockedReason = null;
        Assert.True(via.SetKey(state, 0, 2, 2, 0x0004).Ok);
        Assert.False(vial.HasNativeAction(0, 2, 2, 8, 6));
        // A firmware that kept it would be seen by the same check.
        kb.ViaWriteKeepsNative = true;
        kb.NativeActions.Add((flat, Universal));
        Assert.True(via.SetKey(state, 0, 2, 2, 0x0005).Ok);
        Assert.True(vial.HasNativeAction(0, 2, 2, 8, 6));
    }
}

public class RmkBackupTests
{
    private static ViaKeymap Map(Action<ViaKeymap>? edit = null)
    {
        var m = new ViaKeymap(2, 2, 3, new ushort[12]);
        edit?.Invoke(m);
        return m;
    }

    private static readonly byte[] A = RmkFixtures.Hex("020401");
    private static readonly byte[] B = RmkFixtures.Hex("021391");

    private static KeyboardBackup Backup(Dictionary<(int Layer, int Row, int Col), byte[]>? native) =>
        KeyboardBackup.From("Velvet", 0xE126, 0x00BE, Map(), new[] { 0 }, new Dictionary<EncoderSlot, ushort>(), 0, new DateTimeOffset(2026, 10, 24, 11, 0, 0, TimeSpan.Zero), native);

    [Fact]
    public void ANativeActionRoundTripsThroughTheBackupFile()
    {
        var native = new Dictionary<(int, int, int), byte[]> { [(1, 0, 2)] = A, [(0, 1, 1)] = B };
        var json = Backup(native).ToJson();
        Assert.Contains("\"nativeActions\"", json);
        Assert.Contains("\"hex\": \"021391\"", json);
        Assert.Contains("\"hex\": \"020401\"", json);
        var back = KeyboardBackup.FromJson(json)!;
        var (actions, bad) = back.NativeKeyActions();
        Assert.Equal(0, bad);
        Assert.Equal(A, actions[(1, 0, 2)]);
        Assert.Equal(B, actions[(0, 1, 1)]);
        Assert.Equal(2, actions.Count);
        Assert.Equal(12, back.Codes.Count);
    }

    [Fact]
    public void WithoutNativeActionsTheFileIsAsItWasBefore()
    {
        var json = Backup(null).ToJson();
        Assert.DoesNotContain("nativeActions", json);
        Assert.DoesNotContain("nativeActions", Backup(new Dictionary<(int, int, int), byte[]>()).ToJson());
        var back = KeyboardBackup.FromJson(json)!;
        Assert.Null(back.NativeActions);
        Assert.Empty(back.NativeKeyActions().Actions);
        Assert.Equal(0, back.NativeKeyActions().Unreadable);
    }

    [Fact]
    public void AnOldBackupWithoutTheFieldStillLoads()
    {
        const string old = "{\"name\":\"Velvet\",\"vendorID\":57638,\"productID\":190,\"date\":\"2026-10-17T11:22:33Z\",\"layers\":1,\"rows\":1,\"cols\":2,\"codes\":[4,5],\"layoutOptions\":[0]}";
        var b = KeyboardBackup.FromJson(old);
        Assert.NotNull(b);
        Assert.Equal(new ushort[] { 4, 5 }, b!.Codes);
        Assert.Empty(b.NativeKeyActions().Actions);
    }

    [Fact]
    public void EntriesThatCannotBeUsedAreCountedNotTrusted()
    {
        var b = Backup(null);
        b.NativeActions = new List<NativeActionEntry>
        {
            new() { Layer = 0, Row = 0, Col = 0, Hex = "020401" },
            new() { Layer = 9, Row = 0, Col = 0, Hex = "020401" },     // no such layer
            new() { Layer = 0, Row = 5, Col = 0, Hex = "020401" },     // no such row
            new() { Layer = 0, Row = 1, Col = 1, Hex = "zz" },         // not hex
            new() { Layer = 0, Row = 1, Col = 2, Hex = "" },           // nothing
            new() { Layer = 1, Row = 1, Col = 1, Hex = new string('0', 52) },   // 26 bytes: too long for a frame
            new() { Layer = 0, Row = 0, Col = 0, Hex = "020402" },     // the same position again
            new() { Layer = 0, Row = 1, Col = 0, Hex = "0204" },       // a whole number of pairs: fine, whatever it says
            new() { Layer = 1, Row = 0, Col = 0, Hex = "02040" },      // half a pair
        };
        var (actions, bad) = b.NativeKeyActions();
        Assert.Equal(2, actions.Count);
        Assert.Equal(7, bad);
        Assert.Equal(new byte[] { 2, 4, 1 }, actions[(0, 0, 0)]);          // the first one for a position is the one kept
        // Upper case hex is read as well.
        b.NativeActions = new List<NativeActionEntry> { new() { Layer = 0, Row = 0, Col = 0, Hex = "02040A" } };
        Assert.Equal(new byte[] { 2, 4, 10 }, b.NativeKeyActions().Actions[(0, 0, 0)]);
    }

    [Fact]
    public void ABackupTheMacWroteIsReadAsItIs()
    {
        // The Mac's NativeActionBackup: layer, row, col and hex, as a list.
        const string mac = "{\"name\":\"Velvet\",\"vendorID\":57638,\"productID\":190,\"date\":\"2026-10-24T11:22:33Z\",\"layers\":2,\"rows\":2,\"cols\":3,\"codes\":[0,0,0,0,0,0,0,0,0,0,0,0],\"layoutOptions\":[0],\"nativeActions\":[{\"layer\":1,\"row\":0,\"col\":2,\"hex\":\"021391\"},{\"layer\":0,\"row\":1,\"col\":1,\"hex\":\"020401\"}]}";
        var b = KeyboardBackup.FromJson(mac)!;
        var (actions, bad) = b.NativeKeyActions();
        Assert.Equal(0, bad);
        Assert.Equal(RmkFixtures.Hex("021391"), actions[(1, 0, 2)]);
        Assert.Equal(RmkFixtures.Hex("020401"), actions[(0, 1, 1)]);
        // And what Windows writes has the same shape.
        using var doc = JsonDocument.Parse(b.ToJson());
        var first = doc.RootElement.GetProperty("nativeActions")[0];
        Assert.Equal((1, 0, 2, "021391"), (first.GetProperty("layer").GetInt32(), first.GetProperty("row").GetInt32(), first.GetProperty("col").GetInt32(), first.GetProperty("hex").GetString()));
    }

    [Fact]
    public void ARestoreWritesTheNativeActionsThatDifferAndLeavesTheirPlainCodesAlone()
    {
        var current = Map(m => m.Set(0x0004, 0, 0, 0));
        var target = Map(m => { m.Set(0x0005, 0, 0, 0); m.Set(0x0007, 1, 1, 1); });
        var plan = RmkBackup.Plan(target, current,
            new Dictionary<(int, int, int), byte[]> { [(0, 0, 0)] = A, [(1, 0, 2)] = B },
            new Dictionary<(int, int, int), byte[]> { [(1, 0, 2)] = B });
        Assert.Equal(new[] { (0, 0, 0) }, plan.NativeSets.Select(s => (s.Layer, s.Row, s.Col)));      // the one that is already there is not written again
        Assert.Equal(A, plan.NativeSets[0].Payload);
        Assert.Equal(new[] { (1, 1, 1, (ushort)0x0007) }, plan.KeyChanges);                          // a plain key that differs; (0,0,0) is native in the backup so its plain code is not touched
        Assert.Equal(0, plan.NativeCleared);
        Assert.Equal(1, plan.NativeChanges);
    }

    [Fact]
    public void ANativeKeyThatTheBackupHoldsPlainIsWrittenEvenWithTheSameCode()
    {
        var map = Map(m => m.Set(0x0004, 0, 1, 2));
        var plan = RmkBackup.Plan(map, map, new Dictionary<(int, int, int), byte[]>(), new Dictionary<(int, int, int), byte[]> { [(0, 1, 2)] = A });
        Assert.Equal(new[] { (0, 1, 2, (ushort)0x0004) }, plan.KeyChanges);
        Assert.Equal(1, plan.NativeCleared);
        Assert.Empty(plan.NativeSets);
        // Nothing to do when the keyboard and the backup agree.
        var none = RmkBackup.Plan(map, map, new Dictionary<(int, int, int), byte[]> { [(0, 1, 2)] = A }, new Dictionary<(int, int, int), byte[]> { [(0, 1, 2)] = A });
        Assert.Equal(0, none.NativeChanges);
        Assert.Empty(none.KeyChanges);
    }

    [Fact]
    public void TheChangeSummaryCountsNativeActions()
    {
        var change = LayoutChange.Between(Map(), Map(), 0) with { NativeChanges = 2 };
        Assert.False(change.IsEmpty);
        Assert.Contains("2 native key actions", change.Describe());
        Assert.True(LayoutChange.Between(Map(), Map(), 0).IsEmpty);
        Assert.Contains("1 native key action will", (LayoutChange.Between(Map(), Map(), 0) with { NativeChanges = 1 }).Describe());
    }

    [Fact]
    public void ARestoreOfAnUnreadableBackupIsRefusedWithAReason()
    {
        var e = ViaLayoutException.NativeUnreadable(2);
        Assert.Equal(ViaLayoutProblem.NativeUnreadable, e.Problem);
        Assert.Contains("2 native key actions", e.Message);
        Assert.Contains("1 native key action that", ViaLayoutException.NativeUnreadable(1).Message);
    }

    [Fact]
    public void TheEntriesAreInPositionOrderWithLowerCaseHex()
    {
        var entries = RmkBackup.ToEntries(new Dictionary<(int Layer, int Row, int Col), byte[]> { [(2, 0, 1)] = new byte[] { 0xAB, 0x01 }, [(0, 3, 0)] = new byte[] { 0x02 } });
        Assert.Equal(new[] { (0, 3, 0, "02"), (2, 0, 1, "ab01") }, entries.Select(e => (e.Layer, e.Row, e.Col, e.Hex)));
        Assert.Equal("3,7,0", RmkBackup.KeyName(3, 7, 0));
        using var doc = JsonDocument.Parse(Backup(new Dictionary<(int, int, int), byte[]> { [(0, 0, 0)] = A }).ToJson());
        Assert.Equal("020401", doc.RootElement.GetProperty("nativeActions")[0].GetProperty("hex").GetString());
    }
}
