using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

public class VialDynamicTests
{
    private static readonly VialDynamicKind[] Kinds = { VialDynamicKind.TapDance, VialDynamicKind.Combo, VialDynamicKind.KeyOverride, VialDynamicKind.AltRepeat };

    [Fact]
    public void RequestsHaveTheDocumentedOpsAndIndex()
    {
        Assert.Equal(new byte[] { 0xFE, 0x0D, 0x01, 5 }, VialDynamic.RequestGet(VialDynamicKind.TapDance, 5).Take(4));
        Assert.Equal(new byte[] { 0xFE, 0x0D, 0x03, 2 }, VialDynamic.RequestGet(VialDynamicKind.Combo, 2).Take(4));
        Assert.Equal(new byte[] { 0xFE, 0x0D, 0x05, 31 }, VialDynamic.RequestGet(VialDynamicKind.KeyOverride, 31).Take(4));
        Assert.Equal(new byte[] { 0xFE, 0x0D, 0x07, 0 }, VialDynamic.RequestGet(VialDynamicKind.AltRepeat, 0).Take(4));
        Assert.Equal(new byte[] { 2, 4, 6, 8 }, Kinds.Select(VialDynamic.SetOp));
    }

    [Fact]
    public void EachEntryEncodesToItsLayoutAndRoundTrips()
    {
        var td = new VialTapDance(0x04, 0x05, 0x06, 0x07, 0x0123);
        Assert.Equal(new byte[] { 4, 0, 5, 0, 6, 0, 7, 0, 0x23, 0x01 }, VialDynamic.Encode(VialDynamicKind.TapDance, td));
        var combo = new VialCombo(0x04, 0x16, 0, 0, 0x29);
        Assert.Equal(new byte[] { 4, 0, 0x16, 0, 0, 0, 0, 0, 0x29, 0 }, VialDynamic.Encode(VialDynamicKind.Combo, combo));
        var ko = new VialKeyOverride(0x0004, 0x0005, 0xFFFF, 0x02, 0x04, 0x08, 0x81);
        Assert.Equal(new byte[] { 4, 0, 5, 0, 0xFF, 0xFF, 2, 4, 8, 0x81 }, VialDynamic.Encode(VialDynamicKind.KeyOverride, ko));
        var ar = new VialAltRepeat(0x04, 0x05, 0x02, 0x08);
        Assert.Equal(new byte[] { 4, 0, 5, 0, 2, 8 }, VialDynamic.Encode(VialDynamicKind.AltRepeat, ar));
        foreach (var (kind, entry) in new (VialDynamicKind, object)[] { (VialDynamicKind.TapDance, td), (VialDynamicKind.Combo, combo), (VialDynamicKind.KeyOverride, ko), (VialDynamicKind.AltRepeat, ar) })
        {
            var reply = new byte[32];
            VialDynamic.Encode(kind, entry).CopyTo(reply, 1);
            Assert.Equal(entry, VialDynamic.Decode(kind, reply));
            Assert.Equal(entry, VialDynamic.Decode(kind, VialDynamic.RequestSet(kind, 3, entry).Skip(3).ToArray().Select((b, i) => i == 0 ? (byte)0 : b).ToArray()));
        }
        Assert.True(ko.Enabled);
        Assert.True(ar.Enabled);
        Assert.False(new VialAltRepeat(1, 2, 0, 0).Enabled);
    }

    [Fact]
    public void ASetCarriesTheEntryFromByteFour()
    {
        var packet = VialDynamic.RequestSet(VialDynamicKind.Combo, 7, new VialCombo(1, 2, 3, 4, 5));
        Assert.Equal(new byte[] { 0xFE, 0x0D, 0x04, 7, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0 }, packet.Take(14));
        Assert.Throws<ArgumentException>(() => VialDynamic.RequestSet(VialDynamicKind.Combo, 0, new VialTapDance(0, 0, 0, 0, 0)));
    }

    [Fact]
    public void AFailedStatusOrShortReplyIsNotAnEntry()
    {
        var bad = new byte[32]; bad[0] = 1;
        Assert.Null(VialDynamic.Decode(VialDynamicKind.Combo, bad));
        Assert.Null(VialDynamic.Decode(VialDynamicKind.Combo, new byte[5]));
        Assert.Null(VialDynamic.Decode(VialDynamicKind.Combo, null));
        Assert.False(VialDynamic.SetAccepted(bad));
        Assert.True(VialDynamic.SetAccepted(new byte[32]));
    }

    [Fact]
    public void SummariesReadLikeTheMac()
    {
        Assert.Equal("A + S -> Esc", VialDynamic.Summary(new VialCombo(0x04, 0x16, 0, 0, 0x29)));
        Assert.Equal("Empty", VialDynamic.Summary(new VialCombo(0, 0, 0, 0, 0)));
        Assert.Equal("tap A, hold Shift", VialDynamic.Summary(new VialTapDance(0x04, 0x00E1, 0, 0, 0)));
        Assert.Equal("Shift + A -> B", VialDynamic.Summary(new VialKeyOverride(0x04, 0x05, 0xFFFF, 0x02, 0, 0, 0x80)));
        Assert.EndsWith("(off)", VialDynamic.Summary(new VialKeyOverride(0x04, 0x05, 0xFFFF, 0, 0, 0, 0)));
        Assert.Equal("A then repeat -> B", VialDynamic.Summary(new VialAltRepeat(0x04, 0x05, 0, 8)));
        Assert.True(VialDynamic.IsEmpty(VialDynamic.Empty(VialDynamicKind.KeyOverride)));
    }

    [Fact]
    public void ReadingAndWritingGoThroughTheKeyboardAndAreReadBack()
    {
        var kb = new FakeVialKeyboard { Unlocked = true };
        var vial = new VialSession(new ViaSession(kb));
        Assert.Equal(new VialCombo(0, 0, 0, 0, 0), vial.ReadEntry(VialDynamicKind.Combo, 3));
        Assert.Empty(kb.Writes);
        var combo = new VialCombo(0x04, 0x16, 0, 0, 0x29);
        Assert.True(vial.WriteEntry(VialDynamicKind.Combo, 3, combo).Ok);
        Assert.Equal(combo, vial.ReadEntry(VialDynamicKind.Combo, 3));
        var ar = new VialAltRepeat(0x04, 0x05, 0, 8);
        Assert.True(vial.WriteEntry(VialDynamicKind.AltRepeat, 0, ar).Ok);
        Assert.Equal(ar, vial.ReadEntry(VialDynamicKind.AltRepeat, 0));
        Assert.Equal(new byte[] { 0x04, 0x08 }, kb.Writes.Select(w => w[2]));
    }

    [Fact]
    public void AnEntryIsNeverWrittenWhileLocked()
    {
        var kb = new FakeVialKeyboard();
        var vial = new VialSession(new ViaSession(kb)) { Refusal = () => Vial.WriteRefusal(true, false) };
        var r = vial.WriteEntry(VialDynamicKind.Combo, 0, new VialCombo(1, 2, 0, 0, 3));
        Assert.False(r.Ok);
        Assert.StartsWith("Unlock the keyboard first", r.Message);
        Assert.Empty(kb.Sent);
    }
}

public class VialSettingsTests
{
    private static List<VialSettingField> Fields() => VialDefinition.Parse(VialFixtures.Bytes("velvet-definition.json")).Extras.Settings.SelectMany(g => g.Fields).ToList();
    private static VialSettingField Field(string title) => Fields().Single(f => f.Title == title);

    [Fact]
    public void WidthsFollowTheField()
    {
        Assert.Equal(1, VialSettings.Width(Field("Scroll sens")));
        Assert.Equal(1, VialSettings.Width(Field("Mode")));
        Assert.Equal(1, VialSettings.Width(Field("Trackball enabled")));
        Assert.Equal(2, VialSettings.Width(new VialSettingField(VialSettingType.Integer, "x", 1, null, null, Array.Empty<string>(), 0, 1000, 2)));
        Assert.Equal(2, VialSettings.Width(new VialSettingField(VialSettingType.Boolean, "x", 1, 9, null, Array.Empty<string>(), null, null, null)));
    }

    [Fact]
    public void ASwitchKeepsTheOtherBitsOfASharedSetting()
    {
        var b0 = new VialSettingField(VialSettingType.Boolean, "a", 7, 0, null, Array.Empty<string>(), null, null, null);
        var b2 = b0 with { Title = "b", Bit = 2 };
        Assert.Equal(0b1011, VialSettings.StoredFor(b0, 0b1010, 1));
        Assert.Equal(0b1010, VialSettings.StoredFor(b0, 0b1011, 0));
        Assert.Equal(0b1110, VialSettings.StoredFor(b2, 0b1010, 1));
        Assert.Equal(1, VialSettings.ValueOf(b2, 0b0100));
        Assert.Equal(0, VialSettings.ValueOf(b2, 0b1011));
    }

    [Fact]
    public void ChoicesAndNumbersAreHeldInsideTheirRange()
    {
        var mode = Field("Mode");
        Assert.Equal(3, VialSettings.StoredFor(mode, 0, 99));
        Assert.Equal(0, VialSettings.StoredFor(mode, 3, -4));
        var sens = Field("Scroll sens");
        Assert.Equal(255, VialSettings.StoredFor(sens, 8, 9999));
        Assert.Equal(1, VialSettings.StoredFor(sens, 8, 0));
        Assert.Equal(16, VialSettings.StoredFor(sens, 8, 16));
    }

    [Fact]
    public void TheVelvetsRealValuesReadBack()
    {
        var kb = new FakeVialKeyboard();
        foreach (var (qsid, v) in new[] { (121, 4u), (135, 0u), (131, 0u), (128, 8u), (127, 4u), (129, 16u), (143, 4u), (324, 1u) }) kb.Settings[qsid] = v;
        var vial = new VialSession(new ViaSession(kb));
        Assert.Equal(4, vial.ReadStored(Field("Ball DPI")));
        Assert.Equal(8, vial.ReadStored(Field("Scroll sens")));
        Assert.Equal(16, vial.ReadStored(Field("Text sens")));
        Assert.Equal(1, vial.ReadStored(Field("Auto layer timeout")));
        Assert.Null(vial.ReadStored(Field("Acceleration")));          // the keyboard has no value for it: status not ok
        Assert.Empty(kb.Writes);
    }

    [Fact]
    public void AWriteReadsFirstWritesTheWholeValueAndReadsBack()
    {
        var kb = new FakeVialKeyboard();
        kb.Settings[138] = 0b110;
        var f = new VialSettingField(VialSettingType.Boolean, "Invert", 138, 0, null, Array.Empty<string>(), null, null, null);
        var vial = new VialSession(new ViaSession(kb));
        var r = vial.WriteSetting(f, 1);
        Assert.True(r.Ok);
        Assert.Equal(1, r.Value);
        Assert.Equal(0b111u, kb.Settings[138]);
        var write = kb.Writes.Single();
        Assert.Equal(new byte[] { 0xFE, 0x0B, 138, 0, 0b111 }, write.Take(5));
        // Setting what it already is sends nothing more.
        Assert.True(vial.WriteSetting(f, 1).Ok);
        Assert.Single(kb.Writes);
    }

    [Fact]
    public void AnIntegerIsWrittenLittleEndian()
    {
        var kb = new FakeVialKeyboard();
        kb.Settings[500] = 100;
        var f = new VialSettingField(VialSettingType.Integer, "Term", 500, null, null, Array.Empty<string>(), 0, 1000, 2);
        var vial = new VialSession(new ViaSession(kb));
        Assert.True(vial.WriteSetting(f, 0x0234).Ok);
        Assert.Equal(new byte[] { 0xFE, 0x0B, 0xF4, 0x01, 0x34, 0x02 }, kb.Writes.Single().Take(6));
        Assert.Equal(0x0234u, kb.Settings[500]);
    }

    [Fact]
    public void AWriteThatDoesNotStickIsAFailure()
    {
        var kb = new FakeVialKeyboard { CorruptSettingWrites = true };
        kb.Settings[128] = 8;
        var vial = new VialSession(new ViaSession(kb));
        var r = vial.WriteSetting(Field("Scroll sens"), 20);
        Assert.False(r.Ok);
        Assert.Contains("did not keep", r.Message);
    }

    [Fact]
    public void NothingIsWrittenWhileLocked()
    {
        var kb = new FakeVialKeyboard();
        kb.Settings[128] = 8;
        var vial = new VialSession(new ViaSession(kb)) { Refusal = () => Vial.WriteRefusal(true, false) };
        var r = vial.WriteSetting(Field("Scroll sens"), 20);
        Assert.False(r.Ok);
        Assert.StartsWith("Unlock the keyboard first", r.Message);
        Assert.Empty(kb.Sent);
    }
}

public class VialErgohavenTests
{
    [Fact]
    public void TheVelvetsBatteryReplyReads()
    {
        var b = VialErgohaven.ParseBattery(new byte[] { 0x08, 0xE8, 0x01, 0x01, 0x03, 0x55, 0x2F });
        Assert.Equal(new ErgohavenBattery(1, 3, 85, 47), b);
        Assert.Equal(new ErgohavenBattery(1, 1, 85, null), VialErgohaven.ParseBattery(new byte[] { 0x08, 0xE8, 0x01, 0x01, 0x01, 0x55, 0x2F }));
        Assert.Equal(new ErgohavenBattery(1, 2, null, 47), VialErgohaven.ParseBattery(new byte[] { 0x08, 0xE8, 0x01, 0x01, 0x02, 0x2F }));
        Assert.Null(VialErgohaven.ParseBattery(new byte[] { 0x08, 0xE8, 0x01, 0x02, 0x03, 0x55, 0x2F }));     // another version
        Assert.Null(VialErgohaven.ParseBattery(new byte[] { 0x08, 0xE8, 0x02, 0x01, 0x03, 0x55, 0x2F }));     // another sub-command
        Assert.Null(VialErgohaven.ParseBattery(new byte[] { 0xFF, 0xE8, 0x01, 0x01, 0x03, 0x55, 0x2F }));
        Assert.Equal(new ErgohavenBattery(1, 3, null, 47), VialErgohaven.ParseBattery(new byte[] { 0x08, 0xE8, 0x01, 0x01, 0x03, 0xFF, 0x2F }));   // 255 is not a percent
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x01 }, VialErgohaven.RequestBattery().Take(3));
    }

    [Fact]
    public void TheCapabilitiesWordReads()
    {
        var c = VialErgohaven.ParseCapabilities(new byte[] { 0x08, 0xE8, 0x02, 0x01, 0xFF, 0x00 });
        Assert.Equal((ErgohavenCapabilities)0xFF, c);
        Assert.True(c!.Value.HasFlag(ErgohavenCapabilities.RepeatKey));
        Assert.Contains("Universal Symbols", VialErgohaven.CapabilityText(c.Value));
        Assert.Equal("none", VialErgohaven.CapabilityText(ErgohavenCapabilities.None));
        Assert.Null(VialErgohaven.ParseCapabilities(new byte[] { 0x08, 0xE8, 0x02, 0x00, 0xFF, 0x00 }));
        Assert.Equal((ErgohavenCapabilities)0x0102, VialErgohaven.ParseCapabilities(new byte[] { 0x08, 0xE8, 0x02, 0x01, 0x02, 0x01 }));
    }

    [Fact]
    public void NativeActionsAreScannedFromTheFirmware()
    {
        var kb = new FakeVialKeyboard();
        kb.NativeActions.Add((8 * 6 * 2 + 3 * 6 + 5, new byte[] { 1, 2, 3 }));
        kb.NativeActions.Add((7, new byte[] { 9 }));
        var vial = new VialSession(new ViaSession(kb));
        var found = vial.ReadNativeActions(8, 6);
        Assert.Equal(2, found.Count);
        Assert.Equal((0, 1, 1), (found[0].Layer, found[0].Row, found[0].Col));
        Assert.Equal((2, 3, 5), (found[1].Layer, found[1].Row, found[1].Col));
        Assert.Equal(new byte[] { 1, 2, 3 }, found[1].Payload);
        Assert.Empty(kb.Writes);
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x04, 0x01, 0x34, 0x12 }, VialErgohaven.RequestKeyActionScan(0x1234).Take(6));      // version in byte 3, cursor from byte 4
        Assert.Equal(new byte[] { 0x08, 0xE8, 0x03, 1, 2, 3, 4 }, VialErgohaven.RequestKeyAction(2, 3, 4).Take(7));
        Assert.Contains("3 bytes", VialErgohaven.Describe(new byte[] { 1, 2, 3 }));
    }

    [Fact]
    public void AKeyActionReplyHasStatusLengthAndPayload()
    {
        var r = new byte[32]; r[0] = 8; r[1] = 0xE8; r[2] = 3; r[3] = 1; r[4] = 0; r[5] = 2; r[6] = 0xAA; r[7] = 0xBB;
        Assert.Equal(new byte[] { 0xAA, 0xBB }, VialErgohaven.ParseKeyAction(r));
        r[4] = 3;
        Assert.Null(VialErgohaven.ParseKeyAction(r));
        r[4] = 0; r[5] = 200;
        Assert.Null(VialErgohaven.ParseKeyAction(r));
    }
}

public class VialReportTests
{
    private static (string Text, ReadOnlyViaTransport Transport, FakeVialKeyboard Keyboard, bool Ok) Run()
    {
        var kb = new FakeVialKeyboard();
        var via = new FakeViaKeyboard(16, 8, 6);
        var codes = VialFixtures.VelvetKeymap().SelectMany(l => l.SelectMany(r => r)).ToArray();
        new ViaKeymap(16, 8, 6, codes).ToBytes().CopyTo(via.Keymap, 0);
        kb.ViaBackend = via;
        kb.Settings[128] = 8;
        var transport = new ReadOnlyViaTransport(kb);
        var session = new ViaSession(transport) { DefaultTimeoutMs = 50 };
        var vial = new VialSession(session);
        var sb = new System.Text.StringBuilder();
        var ok = VialReport.Describe("e126:00be", "Velvet", vial.Probe()!, vial, session, s => sb.AppendLine(s));
        sb.AppendLine(VialReport.Footer(transport));
        return (sb.ToString(), transport, kb, ok);
    }

    [Fact]
    public void TheReportHasEverySectionAndTheVelvetsFacts()
    {
        var (text, _, _, ok) = Run();
        Assert.True(ok);
        foreach (var heading in new[] { "== Definition", "== Lock", "== Dynamic entries", "== QMK settings", "== Ergohaven extras", "== Keymap" })
            Assert.Contains(heading, text);
        Assert.Contains("Vial protocol 6, keyboard id ea4c379db209bcb9", text);
        Assert.Contains("name: Ergohaven Velvet", text);
        Assert.Contains("firmware: RMK 0.2.0", text);
        Assert.Contains("matrix 8 x 6, 46 keys", text);
        Assert.Contains("13 custom keycode(s), 2 settings group(s)", text);
        Assert.Contains("locked, unlock in progress: False, unlock keys: row 1, column 3 and row 1, column 4", text);
        Assert.Contains("tap dance 32, combos 32, key overrides 32, alt repeat 0", text);
        Assert.Contains("battery: left 85%, right 47%", text);
        Assert.Contains("native key actions, Universal Symbols", text);
        Assert.Contains("16 layers of 8 x 6", text);
        Assert.Contains("layer 15:", text);
        Assert.Contains("Every keycode has a name in Perch.", text);
        Assert.Contains("Scroll sens (qsid 128): 8", text);
        Assert.StartsWith("", text);
    }

    [Fact]
    public void TheCheckSendsOnlyReads()
    {
        var (text, transport, keyboard, _) = Run();
        Assert.Equal(0, transport.Refused);
        Assert.Empty(keyboard.Writes);
        Assert.Contains("writes refused by the check's own filter: 0", text);
        Assert.True(transport.Sent > 50);
        Assert.False(transport.ByCommand.ContainsKey("FE 06"));
        Assert.False(transport.ByCommand.ContainsKey("FE 08"));
    }

    [Fact]
    public void TheFilterRefusesEveryKindOfWrite()
    {
        var kb = new FakeVialKeyboard();
        var t = new ReadOnlyViaTransport(kb);
        foreach (var packet in new[]
        {
            Vial.RequestUnlockStart(), Vial.RequestLock(), Vial.RequestSetSetting(1, 1, 1),
            VialDynamic.RequestSet(VialDynamicKind.Combo, 0, VialDynamic.Empty(VialDynamicKind.Combo)),
            Via.SetKeycode(0, 0, 0, 4), Via.SetLayoutOptions(1), Via.WriteMacroBuffer(0, new byte[] { 1 }),
        })
            Assert.Null(t.Transact(packet, 10));
        Assert.Equal(7, t.Refused);
        Assert.Equal(0, t.Sent);
        Assert.Empty(kb.Sent);
        Assert.NotNull(t.Transact(Vial.RequestKeyboardId(), 10));
        Assert.NotNull(t.Transact(VialDynamic.RequestGet(VialDynamicKind.Combo, 0), 10));
        Assert.NotNull(t.Transact(Vial.RequestDynamicCounts(), 10));
    }

    [Fact]
    public void ThePerchRunningNoteAppearsOnlyWhenItIs()
    {
        Assert.DoesNotContain("Perch itself is running", VialReport.Header(new DateTime(2026, 10, 24, 9, 0, 0), false));
        var h = VialReport.Header(new DateTime(2026, 10, 24, 9, 0, 0), true);
        Assert.StartsWith("Perch Vial check   2026-10-24 09:00:00", h);
        Assert.Contains("Quit Perch and run the check again", h);
    }
}

public class HiddenKeyTests
{
    private static VialDefinition Velvet() => VialDefinition.Parse(VialFixtures.Bytes("velvet-definition.json"));

    [Fact]
    public void WithTheTrackballOnTheRightTheVelvetHidesItsTapKey()
    {
        var v = Velvet();
        var hidden = ViaHiddenKeys.Find(v.Via, new[] { 1 }, v.Extras);
        var key = Assert.Single(hidden);
        Assert.Equal((7, 1), (key.Row, key.Col));
        Assert.True(key.IsTrackball);
        Assert.Equal("Trackball tap", key.Title);
        Assert.Equal("Right trackball instead of key", key.OptionName);
        Assert.DoesNotContain(v.Via.VisibleKeys(new[] { 1 }), k => k.Row == 7 && k.Col == 1);
    }

    [Fact]
    public void WithTheKeyDrawnNothingIsHidden()
    {
        var v = Velvet();
        Assert.Empty(ViaHiddenKeys.Find(v.Via, new[] { 0 }, v.Extras));
        Assert.Empty(ViaHiddenKeys.Find(v.Via, new List<int>(), v.Extras));
    }

    [Fact]
    public void AnotherHiddenKeyIsNamedByItsPosition()
    {
        var json = System.Text.Encoding.UTF8.GetBytes("{\"name\":\"X\",\"vendorId\":\"0x1\",\"productId\":\"0x2\",\"matrix\":{\"rows\":2,\"cols\":2},\"layouts\":{\"labels\":[\"Split space\"],\"keymap\":[[\"0,0\",\"0,1\"],[\"1,0\",\"1,1\\n\\n\\n0,0\"]]}}");
        var def = ViaDefinition.Parse(json);
        var hidden = Assert.Single(ViaHiddenKeys.Find(def, new[] { 1 }));
        Assert.False(hidden.IsTrackball);
        Assert.Equal("Row 1, column 1", hidden.Title);
        Assert.Empty(ViaHiddenKeys.Find(def, new[] { 0 }));
    }

    [Fact]
    public void AKeyAnotherChoiceDrawsAtTheSameSpotIsNotHidden()
    {
        // ISO and ANSI Enter share matrix 1,1: whichever is chosen, the position is drawn.
        var json = System.Text.Encoding.UTF8.GetBytes("{\"name\":\"X\",\"vendorId\":\"0x1\",\"productId\":\"0x2\",\"matrix\":{\"rows\":2,\"cols\":2},\"layouts\":{\"labels\":[[\"Enter\",\"ANSI\",\"ISO\"]],\"keymap\":[[\"0,0\"],[\"1,1\\n\\n\\n0,0\",\"1,1\\n\\n\\n0,1\"]]}}");
        var def = ViaDefinition.Parse(json);
        Assert.Empty(ViaHiddenKeys.Find(def, new[] { 0 }));
        Assert.Empty(ViaHiddenKeys.Find(def, new[] { 1 }));
    }

    [Fact]
    public void ASettingLinkedToTheOptionAlsoMakesItTheTrackball()
    {
        var json = System.Text.Encoding.UTF8.GetBytes("{\"name\":\"X\",\"vendorId\":\"0x1\",\"productId\":\"0x2\",\"matrix\":{\"rows\":1,\"cols\":2},\"layouts\":{\"labels\":[\"Ball side\"],\"keymap\":[[\"0,0\",\"0,1\\n\\n\\n0,0\"]]}}");
        var def = ViaDefinition.Parse(json);
        Assert.False(Assert.Single(ViaHiddenKeys.Find(def, new[] { 1 })).IsTrackball);
        var extras = new VialExtras(null, new VialFirmware(null, null), null, null, new VialEntropy(false, Array.Empty<string>(), null),
            new[] { new VialSettingGroup("Ball", new[] { new VialSettingField(VialSettingType.Boolean, "Trackball enabled", 1, 0, 0, Array.Empty<string>(), null, null, null) }) });
        Assert.True(Assert.Single(ViaHiddenKeys.Find(def, new[] { 1 }, extras)).IsTrackball);
    }

    [Fact]
    public void AHiddenKeyIsStillInTheKeymapSoLayersBackupsAndLayoutsCarryIt()
    {
        var layers = VialFixtures.VelvetKeymap();
        var map = new ViaKeymap(16, 8, 6, layers.SelectMany(l => l.SelectMany(r => r)).ToArray());
        Assert.NotNull(map.Code(0, 7, 1));
        map.Set(0x0029, 3, 7, 1);
        var copy = ViaKeymap.FromBytes(16, 8, 6, map.ToBytes())!;
        Assert.Equal((ushort)0x0029, copy.Code(3, 7, 1));
        Assert.Contains((3, 7, 1, (ushort)0x0029), copy.Differences(new ViaKeymap(16, 8, 6, layers.SelectMany(l => l.SelectMany(r => r)).ToArray())));
    }
}

public class VialQmkSettingsTests
{
    [Fact]
    public void TheQueryAsksForIdsGreaterThanAndReadsUntilFFFF()
    {
        Assert.Equal(new byte[] { 0xFE, 0x09, 0x00, 0x00 }, VialQmkSettings.RequestQuery(0).Take(4));
        Assert.Equal(new byte[] { 0xFE, 0x09, 0x34, 0x12 }, VialQmkSettings.RequestQuery(0x1234).Take(4));
        var reply = Enumerable.Repeat((byte)0xFF, 32).ToArray();
        new byte[] { 1, 0, 2, 0, 3, 0, 0x15, 0 }.CopyTo(reply, 0);
        Assert.Equal(new[] { 1, 2, 3, 21 }, VialQmkSettings.ParseQuery(reply));
        Assert.Empty(VialQmkSettings.ParseQuery(Enumerable.Repeat((byte)0xFF, 32).ToArray())!);
        Assert.Null(VialQmkSettings.ParseQuery(null));
        // Ids that do not climb are not a list of ids.
        Assert.Equal(new[] { 5 }, VialQmkSettings.ParseQuery(new byte[] { 5, 0, 3, 0, 0xFF, 0xFF }));
    }

    [Fact]
    public void OnlyWhatTheKeyboardReportsIsDrawnWithVialsOwnNames()
    {
        var groups = VialQmkSettings.ForKeyboard(new[] { 1, 2, 7, 18, 21, 400 });
        Assert.Equal(new[] { "Magic", "Grave Escape", "Tap-Hold", "Combo" }, groups.Select(g => g.Name));
        Assert.Equal(10, groups[0].Fields.Count);
        var tapping = groups.Single(g => g.Name == "Tap-Hold").Fields.Single(f => f.Qsid == 7);
        Assert.Equal(("Tapping Term (ms)", 2, 10000L), (tapping.Title, tapping.Width, tapping.Max));
        Assert.Equal(new[] { 400 }, VialQmkSettings.Unknown(new[] { 1, 2, 7, 400 }));
        // The definition's own page keeps the ones it already draws.
        Assert.DoesNotContain(VialQmkSettings.ForKeyboard(new[] { 2, 7 }, new[] { 7 }).SelectMany(g => g.Fields), f => f.Qsid == 7);
        Assert.Empty(VialQmkSettings.ForKeyboard(new[] { 999 }));
    }

    [Fact]
    public void MagicIsFourBytesWideAndAByteFlagIsOne()
    {
        var table = VialQmkSettings.Table.SelectMany(g => g.Fields).ToList();
        Assert.All(table.Where(f => f.Qsid == 21), f => Assert.Equal(4, VialSettings.Width(f)));
        Assert.All(table.Where(f => f.Qsid is 1 or 3 or 8 or 22), f => Assert.Equal(1, VialSettings.Width(f)));
        Assert.Equal(2, VialSettings.Width(table.Single(f => f.Qsid == 4)));
        Assert.Equal(1, VialSettings.Width(table.Single(f => f.Qsid == 20)));
    }

    [Fact]
    public void TheKeyboardsSupportedIdsAreReadPageByPageAndWritesAreLikeAnyOther()
    {
        var kb = new FakeVialKeyboard();
        kb.SupportedSettings.AddRange(new[] { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20 });
        kb.Settings[3] = 0b0000011;
        var vial = new VialSession(new ViaSession(kb));
        var ids = vial.ReadSupportedSettings();
        Assert.Equal(Enumerable.Range(1, 20), ids);
        Assert.Empty(kb.Writes);
        var autoShift = VialQmkSettings.Table.Single(g => g.Name == "Auto Shift").Fields.Single(f => f.Qsid == 3 && f.Bit == 2);
        Assert.True(vial.WriteSetting(autoShift, 1).Ok);
        Assert.Equal(0b0000111u, kb.Settings[3]);
    }
}
