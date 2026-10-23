using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

/// <summary>Always On Top and Workspaces travel with sync and backup under the Mac's item names (global/windowTools and global/workspaces).</summary>
public class WindowToolsSyncTests
{
    [Fact]
    public void BothAreSharedItemsThisPcReadsItself()
    {
        Assert.True(ConfigItems.IsNative("global/windowTools"));
        Assert.True(ConfigItems.IsNative("global/workspaces"));
        Assert.Contains(ConfigItems.Globals, g => g.ConfigSection == PointerConfig.WindowToolsSection);
        Assert.Contains(ConfigItems.Globals, g => g.ConfigSection == WorkspaceStore.Section && g.Kind == JsonValueKind.Array);
        Assert.Equal("Always On Top", ConfigItems.Title("global/windowTools", k => k));
        Assert.Equal("Workspaces", ConfigItems.Title("global/workspaces", k => k));
        Assert.Contains("global/workspaces", ConfigItems.NativeGlobalKeys());
    }

    [Fact]
    public void TheSettingsRoundTripThroughAnItem()
    {
        var config = new AppConfig();
        PointerConfig.UpdateWindowTools(config, w => { w.AlwaysOnTopKeyCode = 17; w.AlwaysOnTopModifiers.Add("control"); w.PinBorder = false; w.PinOpacity = 0.5; });
        var items = ConfigItems.Items(config);
        Assert.True(items.ContainsKey("global/windowTools"));
        var other = new AppConfig();
        ConfigItems.Apply(items, other);
        Assert.Equal(PointerConfig.WindowTools(config), PointerConfig.WindowTools(other));
    }

    [Fact]
    public void WorkspacesRoundTripThroughAnItemAndKeepWhatTheMacWrote()
    {
        var config = new AppConfig();
        var items = new Dictionary<string, JsonElement> { ["global/workspaces"] = JsonDocument.Parse(WorkspaceJson).RootElement.Clone() };
        ConfigItems.Apply(items, config);
        var read = WorkspaceStore.Read(config);
        Assert.Equal(2, read.Count);
        Assert.Equal("com.apple.Safari", read[0].Items[0].Mac!.BundleID);

        var edited = WorkspaceStore.Edit(config, list => list[1].Name = "Evening");
        var sent = ConfigItems.Items(edited)["global/workspaces"];
        Assert.Equal("Evening", sent[1].GetProperty("name").GetString());
        Assert.Equal("com.apple.Safari", sent[0].GetProperty("items")[0].GetProperty("mac").GetProperty("bundleID").GetString());
        Assert.Equal("2026-10-24T09:00:00Z", sent[0].GetProperty("createdAt").GetString());
    }

    [Fact]
    public void AnEmptyConfigSendsNoWorkspacesAndAnObjectIsNotAnArray()
    {
        Assert.False(ConfigItems.Items(new AppConfig()).ContainsKey("global/workspaces"));
        var config = new AppConfig();
        ConfigItems.Apply(new Dictionary<string, JsonElement> { ["global/workspaces"] = JsonDocument.Parse("{}").RootElement.Clone() }, config);
        Assert.Empty(WorkspaceStore.Read(config));              // the wrong shape is ignored, not stored
        Assert.False(config.Extra!.ContainsKey("workspaces"));
    }

    [Fact]
    public void TheWindowToolsSettingsTheMacWroteAreReadHere()
    {
        var config = new AppConfig();
        ConfigItems.Apply(new Dictionary<string, JsonElement>
        {
            ["global/windowTools"] = JsonDocument.Parse("""{"alwaysOnTopKeyCode":38,"alwaysOnTopModifiers":["command"],"pinOpacity":0.8,"pinSendClicks":true}""").RootElement.Clone(),
        }, config);
        var w = PointerConfig.WindowTools(config);
        Assert.Equal(38, w.AlwaysOnTopKeyCode);
        Assert.Equal(0.8, w.PinOpacity);
        Assert.True(w.PinSendClicks);
        Assert.True(w.PinBorder);                     // not written by the Mac: the default
    }

    private const string WorkspaceJson = """
        [{"id":"A1","name":"Morning setup","items":[{"appName":"Safari","mac":{"bundleID":"com.apple.Safari"},"windows":{"exe":"C:\\edge.exe"},"titleContains":null,
          "display":{"index":0,"name":"Built-in Retina Display"},"frame":{"x":0,"y":0,"w":0.5,"h":1},"launchIfClosed":true,"launchTimeoutSeconds":15,"minimised":false}],"createdAt":"2026-10-24T09:00:00Z"},
         {"id":"B2","name":"Mac only","items":[{"appName":"Xcode","mac":{"bundleID":"com.apple.dt.Xcode"},"frame":{"x":0,"y":0,"w":1,"h":1}}],"createdAt":"2026-10-23T09:00:00Z"}]
        """;
}
