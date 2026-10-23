using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

/// <summary>The pointer tools settings travel with sync and backup under the Mac's item name (global/pointerTools).</summary>
public class PointerToolsSyncTests
{
    [Fact]
    public void PointerToolsIsASharedItemThisPcReadsItself()
    {
        Assert.True(ConfigItems.IsNative("global/pointerTools"));
        Assert.Contains(ConfigItems.Globals, g => g.ConfigSection == PointerConfig.PointerToolsSection);
    }

    [Fact]
    public void SyncItemRoundTrip()
    {
        var config = new AppConfig();
        PointerConfig.UpdatePointerTools(config, p => { p.WrapEnabled = true; p.HideAfterSeconds = 9; p.JumpKeyCode = 38; p.JumpModifiers.Add("control"); });
        var items = ConfigItems.Items(config);
        Assert.True(items.ContainsKey("global/pointerTools"));
        var other = new AppConfig();
        ConfigItems.Apply(items, other);
        Assert.Equal(PointerConfig.PointerTools(config), PointerConfig.PointerTools(other));
    }

    [Fact]
    public void ASettingWrittenByTheMacIsReadHere()
    {
        var items = new Dictionary<string, System.Text.Json.JsonElement>
        {
            ["global/pointerTools"] = T.J("""{"wrapEnabled":true,"spotlightKey":"option","jumpKeyCode":38,"jumpModifiers":["control","option"],"hideAfterSeconds":4.5}"""),
        };
        var config = new AppConfig();
        ConfigItems.Apply(items, config);
        var p = PointerConfig.PointerTools(config);
        Assert.True(p.WrapEnabled);
        Assert.Equal(SpotlightKey.Option, p.SpotlightKey);
        Assert.Equal(38, p.JumpKeyCode);
        Assert.Equal(4.5, p.HideAfterSeconds);
    }
}
