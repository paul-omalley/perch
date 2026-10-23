using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The workspace model: the Mac's JSON read tolerantly and written back with everything the Mac put in it.</summary>
public class WorkspaceModelTests
{
    // The example from docs/workspaces.md, as the Mac writes it.
    public const string MacSample = """
        [{"id":"7B0F9F8E-0000-4000-8000-000000000001","name":"Morning setup",
          "items":[{"appName":"Safari","mac":{"bundleID":"com.apple.Safari"},"windows":{"exe":"C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe"},
                    "titleContains":null,"display":{"index":0,"name":"Built-in Retina Display"},"frame":{"x":0.0,"y":0.0,"w":0.5,"h":1.0},
                    "launchIfClosed":true,"launchTimeoutSeconds":15,"minimised":false}],
          "createdAt":"2026-10-24T09:00:00Z"}]
        """;

    [Fact]
    public void TheMacExampleIsRead()
    {
        var ws = WorkspaceStore.Parse(MacSample);
        var w = Assert.Single(ws);
        Assert.Equal("Morning setup", w.Name);
        Assert.Equal("7B0F9F8E-0000-4000-8000-000000000001", w.Id);
        Assert.Equal("2026-10-24T09:00:00Z", w.CreatedText);
        var i = Assert.Single(w.Items);
        Assert.Equal("Safari", i.AppName);
        Assert.Equal("com.apple.Safari", i.Mac!.BundleID);
        Assert.EndsWith("msedge.exe", i.Windows!.Exe);
        Assert.Null(i.TitleContains);
        Assert.Equal(0, i.Display!.Index);
        Assert.Equal("Built-in Retina Display", i.Display.Name);
        Assert.Equal(new FrameFraction(0, 0, 0.5, 1), i.Frame);
        Assert.True(i.LaunchIfClosed);
        Assert.Equal(15, i.LaunchTimeoutSeconds);
        Assert.False(i.Minimised);
    }

    [Fact]
    public void WrittenBackItIsTheSameData()
    {
        var once = WorkspaceStore.Parse(MacSample);
        var twice = WorkspaceStore.Parse(WorkspaceStore.ToJson(once));
        Assert.Equal(WorkspaceStore.ToJson(once), WorkspaceStore.ToJson(twice));
        var node = System.Text.Json.Nodes.JsonNode.Parse(WorkspaceStore.ToJson(once))![0]!;
        Assert.Equal("com.apple.Safari", node["items"]![0]!["mac"]!["bundleID"]!.GetValue<string>());
        Assert.Equal("2026-10-24T09:00:00Z", node["createdAt"]!.GetValue<string>());
        Assert.Equal(0.5, node["items"]![0]!["frame"]!["w"]!.GetValue<double>());
    }

    [Fact]
    public void KeysThisVersionDoesNotKnowAreKeptAtEveryLevel()
    {
        const string json = """[{"id":"A","name":"X","color":"red","items":[{"appName":"Foo","windows":{"exe":"C:\\foo.exe","hash":"abc"},"mac":{"bundleID":"b","path":"/Applications/Foo.app"},"display":{"index":1,"name":"D","uuid":"U"},"frame":{"x":0,"y":0,"w":1,"h":1,"z":3},"spaces":[1,2]}],"createdAt":"2026-01-01T00:00:00Z"}]""";
        var back = JsonDocument.Parse(WorkspaceStore.ToJson(WorkspaceStore.Parse(json))).RootElement[0];
        Assert.Equal("red", back.GetProperty("color").GetString());
        var item = back.GetProperty("items")[0];
        Assert.Equal("abc", item.GetProperty("windows").GetProperty("hash").GetString());
        Assert.Equal("/Applications/Foo.app", item.GetProperty("mac").GetProperty("path").GetString());
        Assert.Equal("U", item.GetProperty("display").GetProperty("uuid").GetString());
        Assert.Equal(3, item.GetProperty("frame").GetProperty("z").GetInt32());
        Assert.Equal(2, item.GetProperty("spaces")[1].GetInt32());
    }

    [Fact]
    public void WrongTypesTakeDefaultsOneKeyAtATime()
    {
        var w = WorkspaceStore.Parse("""[{"id":"A","name":"X","items":[{"appName":"Foo","windows":{"exe":"C:\\foo.exe"},"frame":{"x":"left","y":0.25,"w":0.5,"h":0.5},"launchIfClosed":"no","launchTimeoutSeconds":"slow","minimised":1}]}]""")[0];
        var i = w.Items[0];
        Assert.Equal(0, i.Frame.X);
        Assert.Equal(0.25, i.Frame.Y);
        Assert.True(i.LaunchIfClosed);
        Assert.Equal(15, i.LaunchTimeoutSeconds);
        Assert.False(i.Minimised);
    }

    [Fact]
    public void MissingKeysTakeTheContractsDefaults()
    {
        var i = WorkspaceStore.Parse("""[{"id":"A","name":"X","items":[{"appName":"Foo"}]}]""")[0].Items[0];
        Assert.True(i.LaunchIfClosed);
        Assert.Equal(15, i.LaunchTimeoutSeconds);
        Assert.False(i.Minimised);
        Assert.Null(i.Frame);                      // no place saved: the app is only started
        Assert.Null(i.Id);
        Assert.Null(i.Display);
        Assert.Null(i.Windows);
    }

    [Fact]
    public void AnItemThatIsNotAnObjectIsLeftOutAndTheRestKept()
    {
        var w = Workspace.FromJson(JsonDocument.Parse("""{"id":"A","name":"X","items":[7,{"appName":"Good"},"junk",null]}""").RootElement, out var skipped);
        Assert.Equal(new[] { "Good" }, w.Items.Select(i => i.AppName));
        Assert.Equal(3, skipped);
    }

    [Fact]
    public void AnItemKeepsTheIdTheMacGaveIt()
    {
        var w = WorkspaceStore.Parse("""[{"id":"A","name":"X","items":[{"id":"ITEM-1","appName":"Foo","windows":{"exe":"C:\\foo.exe"},"titleContains":"  "}]}]""")[0];
        Assert.Equal("ITEM-1", w.Items[0].Id);
        Assert.Null(w.Items[0].TitleContains);                      // a blank filter is no filter, as on the Mac
        Assert.Contains("\"id\":\"ITEM-1\"", w.ToJson());
        Assert.DoesNotContain("\"id\"", new WorkspaceItem { AppName = "x" }.Clone() is { } c ? WriteItem(c) : "");
    }

    private static string WriteItem(WorkspaceItem i)
    {
        using var stream = new MemoryStream();
        using (var w = new Utf8JsonWriter(stream)) i.WriteTo(w);
        return System.Text.Encoding.UTF8.GetString(stream.ToArray());
    }

    [Fact]
    public void AWorkspaceWithoutAnIdGetsTheSameMadeUpIdEveryTime()
    {
        var a = WorkspaceStore.Parse("""[{"name":"Same"}]""")[0].Id;
        var b = WorkspaceStore.Parse("""[{"name":"Same"}]""")[0].Id;
        Assert.NotEmpty(a);
        Assert.Equal(a, b);
        Assert.NotEqual(a, WorkspaceStore.Parse("""[{"name":"Other"}]""")[0].Id);
    }

    [Fact]
    public void ACreationTimeThatIsANumberIsKeptAsItWas()
    {
        var w = WorkspaceStore.Parse("""[{"id":"A","name":"X","createdAt":782000000.5}]""")[0];
        Assert.Null(w.CreatedText);
        Assert.Contains("782000000.5", w.ToJson());
    }

    [Fact]
    public void TimeoutsAreHeldToOneToOneTwentySeconds()
    {
        Assert.Equal(1, new WorkspaceItem { LaunchTimeoutSeconds = 0 }.TimeoutSeconds);
        Assert.Equal(120, new WorkspaceItem { LaunchTimeoutSeconds = 9000 }.TimeoutSeconds);
        Assert.Equal(15, new WorkspaceItem().TimeoutSeconds);
    }

    [Fact]
    public void AnItemIsNamedByItsAppThenItsProgram()
    {
        Assert.Equal("Safari", new WorkspaceItem { AppName = " Safari " }.DisplayName);
        Assert.Equal("code", new WorkspaceItem { Windows = new WindowsTarget { Exe = @"C:\Apps\code.exe" } }.DisplayName);
        Assert.Equal("An app", new WorkspaceItem().DisplayName);
    }

    // ---- in the config

    [Fact]
    public void ThereAreNoWorkspacesToBeginWith()
    {
        Assert.Empty(WorkspaceStore.Read(new AppConfig()));
        Assert.False(WorkspaceStore.SectionIsUnreadable(new AppConfig()));
    }

    [Fact]
    public void WorkspacesGoInAndOutOfTheConfig()
    {
        var config = new AppConfig();
        var w = WorkspaceEdit.NewWorkspace("Demo", Array.Empty<string>(), new[] { new WorkspaceItem { AppName = "Foo", Windows = new WindowsTarget { Exe = @"C:\foo.exe" } } });
        WorkspaceStore.Write(config, new[] { w });
        var copy = PointerConfig.Copy(config);
        var back = Assert.Single(WorkspaceStore.Read(copy));
        Assert.Equal(w.Id, back.Id);
        Assert.Equal("Demo", back.Name);
        Assert.Equal(@"C:\foo.exe", back.Items[0].Windows!.Exe);
        Assert.NotNull(back.CreatedText);
        Assert.True(copy.Extra!.ContainsKey("workspaces"));
    }

    [Fact]
    public void EditChangesACopyAndKeepsEntriesItCouldNotRead()
    {
        var config = new AppConfig();
        config.Extra = new Dictionary<string, JsonElement>
        {
            ["workspaces"] = JsonDocument.Parse("""[{"id":"A","name":"One"},"not a workspace",{"id":"B","name":"Two"}]""").RootElement.Clone(),
        };
        var edited = WorkspaceStore.Edit(config, list => list.RemoveAll(w => w.Id == "A"));
        Assert.Equal(new[] { "Two" }, WorkspaceStore.Read(edited).Select(w => w.Name));
        Assert.Contains("not a workspace", edited.Extra!["workspaces"].GetRawText());
        Assert.Equal(2, WorkspaceStore.Read(config).Count);                       // the original is untouched
    }

    [Fact]
    public void ASectionThatIsNotAnArrayIsReportedAndReadAsEmpty()
    {
        var config = new AppConfig { Extra = new Dictionary<string, JsonElement> { ["workspaces"] = JsonDocument.Parse("{}").RootElement.Clone() } };
        Assert.True(WorkspaceStore.SectionIsUnreadable(config));
        Assert.Empty(WorkspaceStore.Read(config));
    }

    [Fact]
    public void AWorkspaceIsFoundByIdThenByAnUnambiguousName()
    {
        var list = new List<Workspace>
        {
            new() { Id = "AAA", Name = "Morning setup" }, new() { Id = "BBB", Name = "Demo" }, new() { Id = "CCC", Name = "demo" },
        };
        Assert.Equal("AAA", WorkspaceStore.FindByIdOrName(list, "aaa")!.Id);
        Assert.Equal("AAA", WorkspaceStore.FindByIdOrName(list, "  morning SETUP ")!.Id);
        Assert.Null(WorkspaceStore.FindByIdOrName(list, "Demo"));              // two workspaces have that name
        Assert.Equal("CCC", WorkspaceStore.FindByIdOrName(list, "ccc")!.Id);
        Assert.Null(WorkspaceStore.FindByIdOrName(list, "nothing"));
        Assert.Null(WorkspaceStore.FindByIdOrName(list, " "));
    }

    // ---- naming and editing

    [Fact]
    public void NamesAreUnique()
    {
        Assert.Equal("Workspace", WorkspaceEdit.UniqueName(null, Array.Empty<string>()));
        Assert.Equal("Workspace", WorkspaceEdit.UniqueName("  ", new[] { "Other" }));
        Assert.Equal("Workspace 2", WorkspaceEdit.UniqueName("Workspace", new[] { "Workspace" }));
        Assert.Equal("workspace 3", WorkspaceEdit.UniqueName("workspace", new[] { "Workspace", "WORKSPACE 2" }));
        Assert.Equal("Demo", WorkspaceEdit.UniqueName(" Demo ", new[] { "Other" }));
        Assert.Equal("Demo", WorkspaceEdit.UniqueName("Demo", new[] { "Demo" }, exceptName: "demo"));
    }

    [Fact]
    public void RenamingKeepsNamesUniqueButNotAgainstItself()
    {
        var a = new Workspace { Id = "1", Name = "A" }; var b = new Workspace { Id = "2", Name = "B" };
        var all = new List<Workspace> { a, b };
        Assert.Equal("A 2", WorkspaceEdit.Rename(all, b, "A"));
        Assert.Equal("A", WorkspaceEdit.Rename(all, a, "A"));
        Assert.Equal("Workspace", WorkspaceEdit.Rename(all, a, ""));
    }

    [Fact]
    public void ItemsMoveAndAreRemovedAndSwitched()
    {
        var w = new Workspace { Items = { new() { AppName = "A" }, new() { AppName = "B" }, new() { AppName = "C" } } };
        Assert.True(WorkspaceEdit.MoveItem(w, 2, -1));
        Assert.Equal("ACB", string.Concat(w.Items.Select(i => i.AppName)));
        Assert.False(WorkspaceEdit.MoveItem(w, 0, -1));
        Assert.False(WorkspaceEdit.MoveItem(w, 2, 1));
        Assert.False(WorkspaceEdit.MoveItem(w, 9, -1));
        Assert.True(WorkspaceEdit.SetLaunch(w, 1, false));
        Assert.False(w.Items[1].LaunchIfClosed);
        Assert.True(WorkspaceEdit.SetMinimised(w, 0, true));
        Assert.True(w.Items[0].Minimised);
        Assert.False(WorkspaceEdit.SetLaunch(w, 7, false));
        Assert.True(WorkspaceEdit.RemoveItem(w, 0));
        Assert.Equal("CB", string.Concat(w.Items.Select(i => i.AppName)));
        Assert.False(WorkspaceEdit.RemoveItem(w, 5));
    }

    [Fact]
    public void ADuplicateHasItsOwnIdAndNameButTheSameItems()
    {
        var src = WorkspaceStore.Parse(MacSample)[0];
        var copy = WorkspaceEdit.Duplicate(src, new[] { src.Name });
        Assert.NotEqual(src.Id, copy.Id);
        Assert.Equal("Morning setup copy", copy.Name);
        Assert.Equal(src.Items[0].Mac!.BundleID, copy.Items[0].Mac!.BundleID);
        copy.Items[0].Frame.W = 0.2;
        Assert.Equal(0.5, src.Items[0].Frame.W);                              // a real copy
    }
}
