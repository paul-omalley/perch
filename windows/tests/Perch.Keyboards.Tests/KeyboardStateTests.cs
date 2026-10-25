using System.Text.Json;
using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>A keyboard's whole state as History, backups and sync carry it (the Mac's KeyboardState and KeyboardSyncState JSON), what differs between two, and what putting one back would do.</summary>
public class KeyboardStateTests
{
    private static KeyboardState Sample() => new()
    {
        VendorID = 0x4F57, ProductID = 0x4110, ProtocolVersion = 12, Layers = 2, Rows = 2, Cols = 3,
        Codes = new List<ushort> { 4, 5, 6, 7, 8, 9, 0x0001, 0x0001, 0x0001, 0x0001, 0x0001, 0x0001 },
        LayoutOptions = new List<int> { 1, 0 }, MacroCount = 16,
        Encoders = new List<ushort> { 0x00A9, 0x00AA, 0x00A9, 0x00AA },
        MenuValues = new SortedDictionary<string, int>(StringComparer.Ordinal) { ["id_brightness"] = 120, ["id_effect"] = 3 },
    };

    // ---- JSON (the Mac's shape)

    [Fact]
    public void ItReadsTheMacsSyncItemAndWritesTheSameFields()
    {
        // As Swift's JSONEncoder (sorted keys) writes a KeyboardSyncState with every optional present.
        const string mac = """
        {"codes":[4,5,6,7,8,9,1,1,1,1,1,1],"cols":3,"encoders":[169,170,169,170],"keychron":{"backlightSeconds":30,"debounceMilliseconds":5,"debounceType":1,"sleepSeconds":600,"snapClicks":[[1,4,5]]},
         "layers":2,"layoutOptions":[1,0],"menuValues":{"id_brightness":120,"id_effect":3},"name":"QK Alice Duo","nativeActions":[{"col":1,"hex":"020401","layer":0,"row":0}],
         "productID":16656,"protocolVersion":12,"rows":2,"vendorID":20311}
        """;
        var s = KeyboardState.FromElement(JsonDocument.Parse(mac).RootElement)!;
        Assert.NotNull(s);
        Assert.Equal("QK Alice Duo", s.Name);
        Assert.Equal((0x4F57, 0x4110), (s.VendorID, s.ProductID));
        Assert.Equal(12, s.Codes.Count);
        Assert.Equal(new List<ushort> { 169, 170, 169, 170 }, s.Encoders);
        Assert.Equal(120, s.MenuValues["id_brightness"]);
        Assert.Equal(1, s.Keychron!.DebounceType);
        Assert.Equal(new List<int> { 1, 4, 5 }, s.Keychron.SnapClicks[0]);
        Assert.Equal("020401", s.NativeActions![0].Hex);
        Assert.Null(s.MacroCount);

        // Written back it is the same thing, field for field.
        var again = KeyboardState.FromElement(s.ToSyncElement("QK Alice Duo"))!;
        Assert.True(s.SameAs(again));
        var written = s.ToSyncElement("QK Alice Duo");
        foreach (var name in new[] { "codes", "cols", "encoders", "keychron", "layers", "layoutOptions", "menuValues", "name", "nativeActions", "productID", "protocolVersion", "rows", "vendorID" })
            Assert.True(written.TryGetProperty(name, out _), name);
        Assert.False(written.TryGetProperty("macroCount", out _));
        Assert.False(written.TryGetProperty("macros", out _));
    }

    [Fact]
    public void HistoryStateCarriesTheMacroCountButNeverTheMacros()
    {
        var e = Sample().ToElement();
        Assert.Equal(16, e.GetProperty("macroCount").GetInt32());
        Assert.False(e.TryGetProperty("macros", out _));
        Assert.False(e.TryGetProperty("name", out _));
        Assert.DoesNotContain("macros\"", e.GetRawText());
    }

    [Fact]
    public void ABrokenStateIsNotReadAsAKeyboard()
    {
        Assert.Null(KeyboardState.FromElement(JsonDocument.Parse("[]").RootElement));
        Assert.Null(KeyboardState.FromElement(JsonDocument.Parse("""{"layers":2,"rows":2,"cols":3,"codes":[1,2]}""").RootElement));
        Assert.Null(KeyboardState.FromElement(JsonDocument.Parse("""{"layers":0,"rows":2,"cols":3,"codes":[]}""").RootElement));
        Assert.Null(KeyboardState.FromElement(JsonDocument.Parse("""{"layers":1,"rows":1,"cols":2,"codes":[1,2],"encoders":[1,2,3]}""").RootElement));
    }

    [Fact]
    public void TheNameAndMacroCountDoNotMakeTwoStatesDiffer()
    {
        var a = Sample(); var b = Sample();
        b.Name = "Another name"; b.MacroCount = 3;
        Assert.True(a.SameAs(b));
        b.Codes[2] = 99;
        Assert.False(a.SameAs(b));
        var c = Sample(); c.MenuValues["id_effect"] = 4;
        Assert.False(a.SameAs(c));
        var d = Sample(); d.NativeActions = new List<NativeActionEntry>();
        Assert.False(a.SameAs(d));
        var e = Sample(); e.NativeActions = new List<NativeActionEntry>();
        Assert.True(d.SameAs(e));
    }

    [Fact]
    public void KnobsAndNativeActionsAreListedInTheOrderABackupKeepsThem()
    {
        var knobs = new Dictionary<EncoderSlot, ushort> { [new(0, 0, false)] = 1, [new(0, 0, true)] = 2, [new(1, 0, false)] = 3, [new(1, 0, true)] = 4 };
        Assert.Equal(new List<ushort> { 1, 2, 3, 4 }, KeyboardState.EncoderList(knobs, 1, 2));
        Assert.Null(KeyboardState.EncoderList(knobs, 0, 2));
        var native = new Dictionary<(int, int, int), byte[]> { [(1, 0, 0)] = new byte[] { 2, 4, 1 }, [(0, 1, 2)] = new byte[] { 2, 5, 1 } };
        var list = KeyboardState.NativeList(native, true)!;
        Assert.Equal(new[] { (0, 1, 2), (1, 0, 0) }, list.Select(n => (n.Layer, n.Row, n.Col)).ToArray());
        Assert.Equal("020501", list[0].Hex);
        Assert.Null(KeyboardState.NativeList(native, supported: false));
        Assert.Empty(KeyboardState.NativeList(new Dictionary<(int, int, int), byte[]>(), true)!);
    }

    // ---- what differs

    [Fact]
    public void ADifferenceIsNamedByKeyAndPlace()
    {
        var a = Sample(); var b = Sample();
        b.Codes[0] = 0x0005;                       // A to B on layer 0, row 0, column 0
        b.Encoders![1] = 0x00A8;
        b.MenuValues["id_brightness"] = 80;
        b.LayoutOptions = new List<int> { 0, 0 };
        var list = KeyboardStateDiff.Between(a, b, new KeyboardDiffNaming { MenuTitles = new Dictionary<string, string> { ["id_brightness"] = "Brightness" } });
        Assert.Contains(list, c => c.Area == "Keys" && c.Text == "Layer 0, row 0, column 0: A to B");
        Assert.Contains(list, c => c.Area == "Knob" && c.Text.StartsWith("Layer 0, knob 1 turn right:", StringComparison.Ordinal));
        Assert.Contains(list, c => c.Area == "Lighting and settings" && c.Text == "Brightness: 120 to 80");
        Assert.Contains(list, c => c.Area == "Layout");
        Assert.Empty(KeyboardStateDiff.Between(a, Sample()));
    }

    [Fact]
    public void ADifferentShapeIsSaidNotCompared()
    {
        var a = Sample(); var b = Sample();
        b.Layers = 3; b.Codes.AddRange(new ushort[6]);
        var list = KeyboardStateDiff.Between(a, b);
        var only = Assert.Single(list);
        Assert.Contains("shape changed", only.Text);
    }

    [Fact]
    public void NativeActionsAndKeychronSettingsAreDescribedInWords()
    {
        var a = Sample(); var b = Sample();
        a.NativeActions = new List<NativeActionEntry>();
        b.NativeActions = new List<NativeActionEntry> { new() { Layer = 0, Row = 1, Col = 2, Hex = "7777777777" } };
        a.Keychron = new KeychronSnapshot { DebounceType = 1, DebounceMilliseconds = 5, BacklightSeconds = 30, SleepSeconds = 600 };
        b.Keychron = new KeychronSnapshot { DebounceType = 2, DebounceMilliseconds = 8, BacklightSeconds = 30, SleepSeconds = 900 };
        var list = KeyboardStateDiff.Between(a, b);
        Assert.Contains(list, c => c.Area == "Native actions" && c.Text.StartsWith("Layer 0, row 1, column 2: a normal key to a native action (5 bytes)", StringComparison.Ordinal));
        Assert.Contains(list, c => c.Area == "Keychron" && c.Text == "Debounce: Defer, per row, 5 ms to Defer, per key, 8 ms");
        Assert.Contains(list, c => c.Area == "Keychron" && c.Text.StartsWith("Wireless power saving", StringComparison.Ordinal));
        // No text of any macro can appear: a state has none.
        Assert.DoesNotContain(list, c => c.Area == "Macros");
    }

    // ---- putting one back

    [Fact]
    public void AStateForAnotherKeyboardOrShapeIsRefused()
    {
        var current = Sample();
        Assert.Null(KeyboardRestorePlan.Refusal(Sample(), current));
        var other = Sample(); other.ProductID = 1;
        Assert.Contains("different keyboard", KeyboardRestorePlan.Refusal(other, current));
        var shape = Sample(); shape.Rows = 3; shape.Codes.AddRange(new ushort[6]);
        Assert.Contains("different number of layers or keys", KeyboardRestorePlan.Refusal(shape, current));
    }

    [Fact]
    public void ThePlanListsOnlyWhatDiffersAndOnlyForControlsTheKeyboardHas()
    {
        var current = Sample();
        var target = Sample();
        target.MenuValues["id_brightness"] = 80;          // differs
        target.MenuValues["id_effect"] = 3;               // the same
        target.MenuValues["id_not_here"] = 9;             // a control this keyboard's definition does not have
        target.LayoutOptions = new List<int> { 0, 0 };
        target.Codes[3] = 0x0010;
        current.Keychron = new KeychronSnapshot { DebounceType = 1, DebounceMilliseconds = 5, SnapClicks = new() { new() { 1, 4, 5 }, new() { 0, 0, 0 } }, BacklightSeconds = 30, SleepSeconds = 600 };
        target.Keychron = new KeychronSnapshot { DebounceType = 1, DebounceMilliseconds = 5, SnapClicks = new() { new() { 1, 4, 5 }, new() { 2, 6, 7 } }, BacklightSeconds = 30, SleepSeconds = 900 };
        var plan = KeyboardRestorePlan.Make(target, current, new[] { "id_brightness", "id_effect" }, DateTimeOffset.UtcNow);
        Assert.Equal(new[] { ("id_brightness", 80) }, plan.MenuChanges.ToArray());
        Assert.Equal(new[] { 0, 0 }, plan.LayoutOptions);
        Assert.Equal(2, plan.KeychronChanges.Count);
        Assert.Contains(new KeychronChange.SnapClick(1, 2, 6, 7), plan.KeychronChanges);
        Assert.Contains(new KeychronChange.LowPower(30, 900), plan.KeychronChanges);
        Assert.False(plan.MacrosToWrite);
        // The keys go through the same checked path a keys backup uses.
        Assert.Equal(target.Codes, plan.Keys.Codes);
        Assert.Equal(0x4F57, plan.Keys.VendorID);
        var nothing = KeyboardRestorePlan.Make(Sample(), Sample(), new[] { "id_brightness", "id_effect" }, DateTimeOffset.UtcNow);
        Assert.False(nothing.HasOtherChanges);
    }

    [Fact]
    public void ALightingValueTheKeyboardRoundedStillCountsAsRestored()
    {
        var target = Sample(); target.MenuValues["id_brightness"] = 100;
        var after = Sample(); after.MenuValues["id_brightness"] = 97;          // the keyboard rescaled it by 3
        var left = KeyboardRestorePlan.Remaining(after, target, null, out var rounded);
        Assert.Empty(left);
        Assert.Equal(1, rounded);
        var far = Sample(); far.MenuValues["id_brightness"] = 80;
        Assert.Single(KeyboardRestorePlan.Remaining(far, target, null, out _));
        // A value the keyboard did not report this time is not claimed about.
        var unread = Sample(); unread.MenuValues.Remove("id_brightness");
        Assert.Empty(KeyboardRestorePlan.Remaining(unread, target, null, out _));
    }

    [Fact]
    public void TheReportSaysWhatHappenedInWords()
    {
        Assert.Equal("Nothing needed changing. Read back from the keyboard: it matches.", new KeyboardRestoreReport(0, Array.Empty<StateChange>(), Array.Empty<string>(), null).Summary);
        Assert.StartsWith("Restored 2 changes.", new KeyboardRestoreReport(2, Array.Empty<StateChange>(), Array.Empty<string>(), null).Summary);
        Assert.Contains("1 difference remains", new KeyboardRestoreReport(1, new[] { new StateChange("Keys", "x") }, Array.Empty<string>(), null).Summary);
        Assert.Equal("Plug it in", KeyboardRestoreReport.Failed("Plug it in").Summary);
    }

    [Fact]
    public void ASwitchThatSitsAtADifferentPlaceIsNotADifferentKeyboard()
    {
        var a = Sample(); var b = Sample();
        a.MenuValues[KeyboardState.SwitchSetting] = 0;
        b.MenuValues[KeyboardState.SwitchSetting] = 1;
        Assert.True(a.SameAs(b));
        Assert.Empty(KeyboardStateDiff.Between(a, b));
        var c = Sample();            // one that never had the setting at all
        Assert.True(a.SameAs(c));
    }

    [Fact]
    public void TheSwitchSettingIsLeftOutOfARestore()
    {
        var s = Sample(); s.MenuValues["id_cp_magic_alt_gui"] = 1;
        var without = s.WithoutMenuValues("id_cp_magic_alt_gui");
        Assert.False(without.MenuValues.ContainsKey("id_cp_magic_alt_gui"));
        Assert.True(s.MenuValues.ContainsKey("id_cp_magic_alt_gui"));
        Assert.Equal(s.Codes, without.Codes);
    }

    // ---- writing the lighting values of a restore (against a simulated keyboard)

    private const string MenuDefinition = """
    {"name": "T", "vendorProductId": 1, "matrix": {"rows": 1, "cols": 1}, "layouts": {"keys": []},
     "menus": [{"label": "Lighting", "content": [{"label": "Underglow", "content": [
        {"label": "Brightness", "type": "range", "options": [0, 255], "content": ["id_brightness", 21, 1]},
        {"label": "Effect", "type": "dropdown", "options": ["Off", "Solid", "Breathing"], "content": ["id_effect", 21, 2]},
        {"label": "Restart", "type": "toggle", "content": ["id_cp_kbd_reboot", 20, 1]},
        {"label": "Something harmless", "type": "toggle", "content": ["id_disguised", 16, 1]}]}]}]}
    """;

    private static KeyboardRestorePlan PlanFor(params (string, int)[] changes) =>
        new(Sample().ToBackup("t", DateTimeOffset.UtcNow), null, changes, Array.Empty<KeychronChange>(), false);

    /// <summary>A keyboard that stores a range one step lower than asked, the way a real one rescales some values.</summary>
    private sealed class RoundsDown : IViaTransport
    {
        private readonly FakeViaKeyboard inner;
        public RoundsDown(FakeViaKeyboard inner) { this.inner = inner; }
        public byte[]? Transact(byte[] packet, int timeoutMs)
        {
            var p = (byte[])packet.Clone();
            if (p[0] == 0x07 && p[1] == 21 && p[2] == 1 && p[3] > 0) p[3]--;
            return inner.Transact(p, timeoutMs);
        }
    }

    [Fact]
    public void LightingValuesAreWrittenReadBackAndStoredOnce()
    {
        var k = new FakeViaKeyboard();
        k.Custom["21:1"] = new byte[] { 120 }; k.Custom["21:2"] = new byte[] { 1 };
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        var (written, problems) = KeyboardRestoreWriter.WriteValues(s, ViaDefinition.Parse(MenuDefinition), PlanFor(("id_brightness", 80), ("id_effect", 2)));
        Assert.Equal((2, 0), (written, problems));
        Assert.Equal(80, k.Custom["21:1"][0]);
        Assert.Equal(2, k.Custom["21:2"][0]);
        Assert.Equal(new byte[] { 21 }, k.SavedChannels.Distinct().ToArray());      // both are in channel 21: stored once it is all written
        Assert.Single(k.SavedChannels);
    }

    [Fact]
    public void ARangeTheKeyboardRoundsIsNudgedUntilItReadsBackAsAsked()
    {
        var fake = new FakeViaKeyboard();
        fake.Custom["21:1"] = new byte[] { 50 };
        var s = new ViaSession(new RoundsDown(fake)) { DefaultTimeoutMs = 20 };
        var (written, problems) = KeyboardRestoreWriter.WriteValues(s, ViaDefinition.Parse(MenuDefinition), PlanFor(("id_brightness", 100)));
        Assert.Equal((1, 0), (written, problems));
        Assert.Equal(100, s.ReadMenuValue(ViaMenuModel.SettingControls(ViaDefinition.Parse(MenuDefinition)).First(c => c.Address!.Name == "id_brightness")));
    }

    [Fact]
    public void AFirmwareActionIsNeverWrittenByARestoreWhateverTheStateSays()
    {
        var k = new FakeViaKeyboard();
        var s = new ViaSession(k) { DefaultTimeoutMs = 20 };
        k.Sent.Clear();
        var (written, _) = KeyboardRestoreWriter.WriteValues(s, ViaDefinition.Parse(MenuDefinition), PlanFor(("id_cp_kbd_reboot", 1), ("id_disguised", 1)));
        Assert.Equal(0, written);
        Assert.Empty(k.Writes);
    }

    [Fact]
    public void AKeyboardThatStopsAnsweringIsReportedNotWaitedOn()
    {
        var k = new FakeViaKeyboard { DropEverything = true };
        var s = new ViaSession(k) { DefaultTimeoutMs = 5 };
        var (written, problems) = KeyboardRestoreWriter.WriteValues(s, ViaDefinition.Parse(MenuDefinition), PlanFor(("id_effect", 2)));
        Assert.Equal((0, 1), (written, problems));
    }
}
