using System.Text.Json;
using Perch.Core.Config;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class SnapshotTests
{
    private const string Device = "istPro";

    private static AppConfig Config(int dpi = 800, string action = "none", bool profile = true)
    {
        var json = "{\"bindings\":[],\"profiles\":[" + (profile
            ? "{\"device\":\"istPro\",\"app\":\"chrome.exe\",\"appName\":\"Chrome\",\"bindings\":[{\"trigger\":{\"kind\":\"hidBit\",\"value\":4},\"action\":{\"kind\":\"" + action + "\",\"target\":\"my-password-123\"}}]}"
            : "") + "],\"deviceSettings\":{\"istPro\":{\"dpi\":" + dpi + "},\"huge\":{\"dpi\":5}},\"deviceOverrides\":{}}";
        return ConfigStore.Decode(json);
    }

    private static DeviceSnapshot Snap(AppConfig c, SnapshotReason reason = SnapshotReason.Connected, DateTimeOffset? date = null) => new()
    {
        DeviceID = Device, DeviceName = "IST Pro", Reason = reason, Date = date ?? DateTimeOffset.UtcNow, Mouse = DeviceConfigState.From(c, Device),
    };

    [Fact]
    public void ContentIsComparedWithoutTheLabelOrTime()
    {
        var a = Snap(Config(), SnapshotReason.Connected, DateTimeOffset.FromUnixTimeSeconds(0));
        var b = Snap(Config(), SnapshotReason.Manual, DateTimeOffset.FromUnixTimeSeconds(999));
        Assert.True(a.SameContent(b));
        Assert.False(a.SameContent(Snap(Config(dpi: 1600))));
    }

    [Fact]
    public void TheStoreKeepsSnapshotsNewestFirstAndSkipsRepeats()
    {
        var store = new SnapshotStore(T.TempDir());
        var t = DateTimeOffset.FromUnixTimeSeconds(1_700_000_000);
        Assert.NotNull(store.Record(Snap(Config(), SnapshotReason.Connected, t)));
        Assert.Null(store.Record(Snap(Config(), SnapshotReason.AfterChange, t.AddSeconds(60))));    // nothing changed
        Assert.NotNull(store.Record(Snap(Config(dpi: 900), SnapshotReason.AfterChange, t.AddSeconds(120))));
        var list = store.List(Device);
        Assert.Equal(2, list.Count);
        Assert.Equal(SnapshotReason.AfterChange, list[0].Reason);
        Assert.Equal(SnapshotReason.Connected, list[1].Reason);
        Assert.Equal(900, list[0].Mouse!.Settings!.Value.GetProperty("dpi").GetInt32());
        store.Delete(Device, list[0].Id);
        Assert.Single(store.List(Device));
        Assert.Equal(new[] { Device }, store.Devices());
    }

    [Fact]
    public void AManualSnapshotIsKeptEvenWhenNothingChanged()
    {
        var store = new SnapshotStore(T.TempDir());
        store.Record(Snap(Config()));
        Assert.NotNull(store.Record(Snap(Config(), SnapshotReason.Manual), skipIfUnchanged: false));
        Assert.Equal(2, store.List(Device).Count);
    }

    [Fact]
    public void ASnapshotSurvivesTheFileAndNoteAndOtherDevicesAreUntouched()
    {
        var store = new SnapshotStore(T.TempDir());
        var s = Snap(Config(), SnapshotReason.Manual); s.Note = "before the trip";
        store.Record(s, false);
        var back = store.Latest(Device)!;
        Assert.Equal("before the trip", back.Note);
        Assert.Equal("IST Pro", back.DeviceName);
        Assert.True(back.SameContent(s));
        Assert.Empty(store.List("huge"));
        Assert.Empty(store.List("a/b:c"));                                                          // odd ids are made safe, not a crash
    }

    [Fact]
    public void RetentionThinsOldSnapshotsButNeverTheOnesYouSaved()
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
        DeviceSnapshot At(double days, SnapshotReason reason, string id) => new() { Id = id, DeviceID = Device, Reason = reason, Date = now.AddSeconds(-days * 86_400) };
        var all = new[]
        {
            At(0.1, SnapshotReason.AfterChange, "new"), At(1, SnapshotReason.AfterChange, "recent"), At(10.1, SnapshotReason.AfterChange, "dayA"),
            At(10.2, SnapshotReason.BeforeChange, "dayB"), At(10.3, SnapshotReason.AfterChange, "dayC"), At(30, SnapshotReason.Manual, "mine"),
            At(30.5, SnapshotReason.AfterChange, "old"), At(200, SnapshotReason.AfterChange, "ancient"), At(500, SnapshotReason.AfterChange, "dropped"),
            At(40, SnapshotReason.BeforeRestore, "undo"),
        };
        var keep = SnapshotRetention.IdsToKeep(all, now, TimeZoneInfo.Utc);
        Assert.Contains("new", keep); Assert.Contains("recent", keep);
        Assert.Contains("mine", keep); Assert.Contains("undo", keep);
        Assert.Contains("ancient", keep);                                                           // one for its week
        Assert.DoesNotContain("dropped", keep);                                                     // over a year old
        Assert.Equal(1, new[] { "dayA", "dayB", "dayC" }.Count(keep.Contains));                     // one a day
    }

    [Fact]
    public void PruningRemovesOnlyWhatRetentionDrops()
    {
        var store = new SnapshotStore(T.TempDir());
        var now = DateTimeOffset.UtcNow;
        store.Record(Snap(Config(dpi: 1), SnapshotReason.AfterChange, now.AddDays(-500)), false);
        store.Record(Snap(Config(dpi: 2), SnapshotReason.Manual, now.AddDays(-500)), false);
        store.Record(Snap(Config(dpi: 3), SnapshotReason.AfterChange, now), false);
        Assert.Equal(1, store.Prune(Device, now));
        Assert.Equal(2, store.List(Device).Count);
    }

    [Fact]
    public void AChangeIsDescribedAndTypedTextIsNotRepeated()
    {
        var a = Config(dpi: 800, action: "none");
        var b = Config(dpi: 1600, action: "typeText");
        var changes = SnapshotDiff.Between(Snap(a), Snap(b), Device);
        var text = changes.Select(c => c.Text).ToList();
        Assert.Contains("Resolution (DPI): 800 to 1600", text);
        Assert.Contains(text, t => t.StartsWith("Chrome · ") && t.Contains("nothing") && t.Contains("type text"));
        Assert.DoesNotContain(text, t => t.Contains("my-password-123"));
        Assert.Empty(SnapshotDiff.Between(Snap(a), Snap(a), Device));
    }

    [Fact]
    public void AddedAndRemovedSettingsAndButtonsAreReported()
    {
        var plain = ConfigStore.Decode("{\"deviceSettings\":{}}");
        var withAll = Config();
        var up = SnapshotDiff.Between(Snap(plain), Snap(withAll), Device).Select(c => c.Text).ToList();
        Assert.Contains("Resolution (DPI): not set to 800", up);
        Assert.Contains(up, t => t.Contains("set to nothing"));
        var down = SnapshotDiff.Between(Snap(withAll), Snap(plain), Device).Select(c => c.Text).ToList();
        Assert.Contains(down, t => t.Contains("removed (was nothing)"));
    }

    [Fact]
    public void ADevicesStateRoundTripsThroughTheConfig_AndOtherDevicesAreUntouched()
    {
        var config = Config();
        var saved = DeviceConfigState.From(config, Device);
        Assert.Equal(800, saved.Settings!.Value.GetProperty("dpi").GetInt32());
        Assert.Single(saved.Profiles);
        config = ConfigStore.Decode(ConfigStore.Encode(config));
        // Change it, then put it back.
        config.Extra!["deviceSettings"] = JsonSerializer.SerializeToElement(new Dictionary<string, object> { ["istPro"] = new { dpi = 1600 }, ["huge"] = new { dpi = 5 } }, ConfigJson.Options);
        config.Profiles.Clear();
        saved.Apply(config, Device);
        Assert.Equal(800, config.Extra["deviceSettings"].GetProperty("istPro").GetProperty("dpi").GetInt32());
        Assert.Equal(5, config.Extra["deviceSettings"].GetProperty("huge").GetProperty("dpi").GetInt32());   // another device is untouched
        Assert.Single(config.Profiles, p => p.Device == Device);
        Assert.True(DeviceConfigState.From(config, Device).SameAs(saved));
    }

    [Fact]
    public void RestoringAStateWithNothingRemovesTheDevicesSettings()
    {
        var config = Config();
        new DeviceConfigState().Apply(config, Device);
        Assert.False(config.Extra!["deviceSettings"].TryGetProperty(Device, out _));
        Assert.Empty(config.Profiles);
        Assert.True(DeviceConfigState.From(config, Device).IsEmpty);
    }

    [Fact]
    public void ARestoreReportSaysWhatHappened()
    {
        Assert.Equal("Nothing needed changing. Read back from the config: it matches.", new RestoreReport().Summary);
        Assert.Equal("Restored 1 change. Read back from the config: it matches. Note.", new RestoreReport { Changed = 1, Notes = new[] { "Note." } }.Summary);
        Assert.Equal("Restored 2 changes. 1 difference remains after reading it back.",
                     new RestoreReport { Changed = 2, Remaining = new[] { new SnapshotChange("a", "b") } }.Summary);
        Assert.Equal("No.", RestoreReport.Failed("No.").Summary);
        Assert.False(RestoreReport.Failed("No.").Clean);
    }

    [Fact]
    public void WordsFromSettingNamesAreHumanised()
    {
        Assert.Equal("Pointer speed · factor", SnapshotDiff.Humanise("pointerSpeed.factor"));
        Assert.Equal("Scroll", SnapshotDiff.Humanise("scroll"));
    }
}
