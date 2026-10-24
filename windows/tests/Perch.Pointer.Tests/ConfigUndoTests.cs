using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>
/// The undo cases of the Mac's DesignSystemTests (delete, then Undo, and the whole config is as it was), for the Windows config model. The whole
/// config is compared as the text it would be saved as.
/// </summary>
public class ConfigUndoTests
{
    private static WorkspaceItem Item(string name) => new() { Id = "item-" + name, AppName = name, Mac = new MacTarget { BundleID = "com.example." + name } };

    private static JsonElement Json(string text) { using var d = JsonDocument.Parse(text); return d.RootElement.Clone(); }

    private static AppConfig Sample()
    {
        var c = new AppConfig();
        WorkspaceStore.Write(c, new[]
        {
            new Workspace { Id = "w1", Name = "Talk", Items = { Item("Keynote"), Item("Slack"), Item("Notes") } },
            new Workspace { Id = "w2", Name = "Code", Items = { Item("Xcode") } },
            new Workspace { Id = "w3", Name = "Call" },
        });
        c.SetSection("macros", new List<JsonElement>
        {
            Json("""{"id":"m1","name":"One","mode":"once","repeatCount":1,"gapMs":0,"ifRunning":"ignore","steps":[{"key":4}]}"""),
            Json("""{"id":"m2","name":"Two","mode":"once","repeatCount":1,"gapMs":0,"ifRunning":"ignore","steps":[{"key":5}],"future":true}"""),
        });
        c.Profiles = new List<BindingProfile>
        {
            new() { Device = DeviceKinds.IstPro, App = "com.apple.Safari", AppName = "Safari" },
            new() { Device = DeviceKinds.MxMaster3S, App = "com.apple.Safari", AppName = "Safari" },
            new() { Device = DeviceKinds.IstPro, App = "com.apple.Notes", AppName = "Notes" },
        };
        PointerConfig.UpdateKeepAwake(c, k =>
        {
            k.Schedules.Add(new KeepAwakeSchedule(new[] { "monday" }, "09:00", "17:00"));
            k.Schedules.Add(new KeepAwakeSchedule(new[] { "friday" }, "08:00", "12:00"));
        });
        PointerConfig.UpdateHome(c, h => h.QuickActions = new List<string> { "keep-awake", "zoom", "workspace:w1" });
        return c;
    }

    private static void Raw(AppConfig c, string section, string json) { c.Extra ??= new Dictionary<string, JsonElement>(); c.Extra[section] = Json(json); }

    private static string Text(AppConfig c) => ConfigStore.Encode(c);

    [Fact]
    public void DeletingAWorkspaceAndUndoingRestoresTheConfigExactly()
    {
        var c = Sample(); var before = Text(c);
        var undo = ConfigEdits.DeleteWorkspace("w2", c);
        Assert.NotNull(undo);
        Assert.Equal(new[] { "w1", "w3" }, WorkspaceStore.Read(c).Select(w => w.Id).ToArray());
        undo!.Restore(c);
        Assert.Equal(before, Text(c));       // the order too: w2 is back in the middle
    }

    [Fact]
    public void RemovingWorkspaceItemsAndUndoingRestoresTheirOrder()
    {
        var c = Sample(); var before = Text(c);
        var undo = ConfigEdits.RemoveWorkspaceItems(new[] { "item-Keynote", "item-Notes" }, "w1", c);
        Assert.NotNull(undo);
        Assert.Equal(new[] { "Slack" }, WorkspaceStore.Read(c)[0].Items.Select(i => i.AppName).ToArray());
        undo!.Restore(c);
        Assert.Equal(before, Text(c));
    }

    [Fact]
    public void DeletingAMacroAndUndoingRestoresIt()
    {
        var c = Sample(); var before = Text(c);
        var undo = ConfigEdits.DeleteMacro("m1", c);
        Assert.NotNull(undo);
        Assert.Equal(new[] { "m2" }, c.Extra!["macros"].EnumerateArray().Select(m => m.GetProperty("id").GetString()).ToArray());
        undo!.Restore(c);
        Assert.Equal(before, Text(c));
    }

    [Fact]
    public void AMacroIsFoundByItsIdInAnyCase()
    {
        var c = Sample();
        Assert.NotNull(ConfigEdits.DeleteMacro("M2", c));
        Assert.Single(c.Extra!["macros"].EnumerateArray());
        // Deleting the last one leaves an empty list, as the Windows macro store writes it.
        Assert.NotNull(ConfigEdits.DeleteMacro("m1", c));
        Assert.Equal(JsonValueKind.Array, c.Extra["macros"].ValueKind);
        Assert.Empty(c.Extra["macros"].EnumerateArray());
    }

    [Fact]
    public void RemovingAnAppProfileAndUndoingRestoresEveryDevicesCopy()
    {
        var c = Sample(); var before = Text(c);
        var undo = ConfigEdits.RemoveAppProfiles("com.apple.Safari", c);
        Assert.NotNull(undo);
        Assert.Equal(new[] { "com.apple.Notes" }, c.Profiles.Select(p => p.App).ToArray());
        undo!.Restore(c);
        Assert.Equal(before, Text(c));
    }

    [Fact]
    public void ForgettingADevicesSettingsAndUndoingRestoresThem()
    {
        var c = Sample();
        Raw(c, "deviceSettings", """{"istPro":{"dpi":1500},"mxMaster3S":{"dpi":2000}}""");
        Raw(c, "deviceOverrides", """{"istPro":{"gate":{"x":1}}}""");
        var before = Text(c);
        var undo = ConfigEdits.ForgetDevice(DeviceKinds.IstPro, c);
        Assert.False(c.Extra!["deviceSettings"].TryGetProperty("istPro", out _));
        Assert.True(c.Extra["deviceSettings"].TryGetProperty("mxMaster3S", out _));
        Assert.False(c.Extra["deviceOverrides"].TryGetProperty("istPro", out _));
        Assert.All(c.Profiles, p => Assert.NotEqual(DeviceKinds.IstPro, p.Device));
        undo.Restore(c);
        Assert.Equal(before, Text(c));
    }

    [Fact]
    public void DeletingAKeepAwakeScheduleAndUndoingRestoresIt()
    {
        var c = Sample(); var before = Text(c);
        var undo = ConfigEdits.DeleteKeepAwakeSchedule(0, c);
        Assert.NotNull(undo);
        Assert.Single(PointerConfig.KeepAwake(c).Schedules);
        undo!.Restore(c);
        Assert.Equal(before, Text(c));
        Assert.Equal(2, PointerConfig.KeepAwake(c).Schedules.Count);
    }

    [Fact]
    public void ResettingAndRemovingQuickActionsAreUndoable()
    {
        var c = Sample(); var before = Text(c);
        var reset = ConfigEdits.ResetQuickActions(c);
        Assert.NotNull(reset);
        Assert.Equal(new HomeSettings(), PointerConfig.Home(c));
        reset!.Restore(c);
        Assert.Equal(before, Text(c));
        var removed = ConfigEdits.RemoveQuickAction("zoom", c);
        Assert.NotNull(removed);
        Assert.Equal(new[] { "keep-awake", "workspace:w1" }, PointerConfig.Home(c).QuickActions);
        removed!.Restore(c);
        Assert.Equal(before, Text(c));
    }

    [Fact]
    public void ANewPcWithNoHomeSectionUndoesBackToNoHomeSection()
    {
        // Windows only writes "home" once something is chosen: an undo of the first change takes the section out again.
        var c = new AppConfig(); var before = Text(c);
        var undo = ConfigEdits.RemoveQuickAction("keep-awake", c);
        Assert.NotNull(undo);
        Assert.DoesNotContain("keep-awake", PointerConfig.Home(c).QuickActions);
        undo!.Restore(c);
        Assert.Equal(before, Text(c));
        Assert.Null(ConfigEdits.ResetQuickActions(c));        // already the usual set
    }

    [Fact]
    public void NothingToDeleteGivesNoUndo()
    {
        var c = Sample(); var before = Text(c);
        Assert.Null(ConfigEdits.DeleteWorkspace("missing", c));
        Assert.Null(ConfigEdits.RemoveWorkspaceItems(new[] { "nope" }, "w1", c));
        Assert.Null(ConfigEdits.RemoveWorkspaceItems(new[] { "item-Xcode" }, "w1", c));     // an item of another workspace is not in this one
        Assert.Null(ConfigEdits.DeleteMacro("missing", c));
        Assert.Null(ConfigEdits.RemoveAppProfiles("com.example.none", c));
        Assert.Null(ConfigEdits.DeleteKeepAwakeSchedule(9, c));
        Assert.Null(ConfigEdits.RemoveQuickAction("nothing", c));
        Assert.Equal(before, Text(c));
    }

    [Fact]
    public void UndoOnlyPutsBackWhatTheEditTouched()
    {
        // Something else changed after the delete: the undo brings the workspace back and leaves that change alone.
        var c = Sample();
        var undo = ConfigEdits.DeleteWorkspace("w3", c);
        Assert.NotNull(undo);
        PointerConfig.UpdateHome(c, h => h.QuickActions.Add("draw"));
        PointerConfig.UpdateRing(c, r => r.AlwaysOn = !r.AlwaysOn);
        var ring = PointerConfig.Ring(c).AlwaysOn;
        undo!.Restore(c);
        Assert.Equal(new[] { "w1", "w2", "w3" }, WorkspaceStore.Read(c).Select(w => w.Id).ToArray());
        Assert.Equal("draw", PointerConfig.Home(c).QuickActions.Last());
        Assert.Equal(ring, PointerConfig.Ring(c).AlwaysOn);
        Assert.True(ring);
    }

    [Fact]
    public void AnAbsentMacroListSurvivesTheRoundTrip()
    {
        // macros is optional in the file: a capture of "absent" must put "absent" back, not an empty list.
        var c = new AppConfig();
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Macros }, c);
        c.SetSection("macros", new List<JsonElement>());
        undo.Restore(c);
        Assert.False(c.Extra?.ContainsKey("macros") ?? false);
        Assert.False(undo.IsEmpty);
        Assert.True(ConfigUndo.Capture(Array.Empty<ConfigUndo.Slice>(), c).IsEmpty);
    }

    [Fact]
    public void UnreadableWorkspacesAndTheirNeighboursAreLeftAlone()
    {
        // A workspace the Mac added in a shape Windows does not know stays exactly as it was through a delete and an undo.
        var c = new AppConfig();
        c.SetSection("workspaces", new List<JsonElement>
        {
            Json("""{"id":"a","name":"A","items":[],"someNewKey":{"x":[1,2]}}"""),
            Json("""{"id":"b","name":"B","items":[]}"""),
            Json("\"not a workspace\""),
        });
        var before = Text(c);
        var undo = ConfigEdits.DeleteWorkspace("b", c);
        Assert.NotNull(undo);
        var left = c.Extra!["workspaces"].EnumerateArray().ToList();
        Assert.Equal(2, left.Count);
        Assert.Equal(1, left[0].GetProperty("someNewKey").GetProperty("x")[0].GetInt32());
        Assert.Equal(JsonValueKind.String, left[1].ValueKind);
        undo!.Restore(c);
        Assert.Equal(before, Text(c));
    }
}
