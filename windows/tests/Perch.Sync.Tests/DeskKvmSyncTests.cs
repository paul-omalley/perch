using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public sealed class DeskKvmSyncTests
{
    [Fact]
    public void DeskKvmIsNativeAndRoundTrips()
    {
        Assert.True(ConfigItems.IsNative("global/deskKvm"));

        var cfg = AppConfig.Starter();
        PointerConfig.SetDeskKvm(cfg, new DeskKvmSettings
        {
            AllowHostSwitch = true,
            Presets = new List<DeskKvmPreset>
            {
                new()
                {
                    Id = "mac",
                    Name = "Switch to Mac",
                    Icon = "display.2",
                    Monitors = new List<DeskKvmMonitorAction> { new() { Display = "all", Input = "usbc", Brightness = 80 } },
                    EasySwitchHost = 1,
                },
            },
        });

        var items = ConfigItems.Items(cfg);
        Assert.True(items.ContainsKey("global/deskKvm"));

        var target = AppConfig.Starter();
        ConfigItems.Apply(new Dictionary<string, System.Text.Json.JsonElement> { ["global/deskKvm"] = items["global/deskKvm"] }, target);
        var restored = PointerConfig.DeskKvm(target);
        Assert.True(restored.AllowHostSwitch);
        Assert.Single(restored.Presets);
        Assert.Equal("Switch to Mac", restored.Presets[0].Name);
        Assert.Equal(1, restored.Presets[0].EasySwitchHost);
    }
}
