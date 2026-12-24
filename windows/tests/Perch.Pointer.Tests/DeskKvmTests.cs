using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public sealed class DeskKvmTests
{
    private sealed class FakeBridge : IDdcMonitorBridge
    {
        public readonly List<string> Log = new();
        public List<DeskKvmMonitorSnapshot> Monitors = new()
        {
            new("win-mon-1", "Dell U2723QE", IsPrimary: true, DdcSupported: true, Brightness: 60, Contrast: 70, InputCode: 0x11, InputName: "HDMI 1"),
            new("win-mon-2", "Built-in Display", IsPrimary: false, DdcSupported: false),
        };

        public IReadOnlyList<DeskKvmMonitorSnapshot> ReadMonitors() => Monitors;
        public bool SetBrightness(string displayId, int percent) { Log.Add($"brightness:{displayId}:{percent}"); return true; }
        public bool SetContrast(string displayId, int percent) { Log.Add($"contrast:{displayId}:{percent}"); return true; }
        public bool SetInput(string displayId, int inputCode) { Log.Add($"input:{displayId}:0x{inputCode:X2}"); return true; }
    }

    [Fact]
    public void DdcPacketsAndRepliesMatchSpec()
    {
        var write = DdcPacket.BuildWrite(DdcVcp.Brightness, 75);
        Assert.Equal(6, write.Length);
        Assert.Equal(new byte[] { 0x84, 0x03, 0x10, 0x00, 0x4B }, write[..5]);
        Assert.Equal((byte)(0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x10 ^ 0x00 ^ 0x4B), write[5]);

        var read = DdcPacket.BuildRead(DdcVcp.InputSource);
        Assert.Equal(4, read.Length);
        Assert.Equal(new byte[] { 0x82, 0x01, 0x60 }, read[..3]);
        Assert.Equal((byte)(0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x60), read[3]);

        // Valid 0x60 reply with high flag byte 0x0F00 + 0x1B (USB-C) masked to 0x1B.
        var reply = new byte[] { 0x6E, 0x88, 0x02, 0x00, 0x60, 0x00, 0x00, 0x1B, 0x0F, 0x1B, 0x00 };
        byte xor = 0x50;
        for (var i = 0; i < 10; i++) xor ^= reply[i];
        reply[10] = xor;

        var parsed = DdcPacket.ParseReadReply(reply, DdcVcp.InputSource);
        Assert.NotNull(parsed);
        Assert.Equal(0x1B, parsed!.Value.Current);
        Assert.Equal(0x1B, parsed.Value.Max);

        // Corrupted checksum is rejected.
        reply[10] ^= 0xFF;
        Assert.Null(DdcPacket.ParseReadReply(reply, DdcVcp.InputSource));
    }

    [Fact]
    public void InputParsingAndScalingWork()
    {
        Assert.Equal(0x11, DdcInputs.Parse("hdmi1"));
        Assert.Equal(0x11, DdcInputs.Parse("HDMI-1"));
        Assert.Equal(0x11, DdcInputs.Parse("0x11"));
        Assert.Equal(0x11, DdcInputs.Parse(17));
        Assert.Equal(0x1B, DdcInputs.Parse("USB-C"));
        Assert.Equal(0x0F, DdcInputs.Parse("displayport"));
        Assert.Null(DdcInputs.Parse("vga99"));
        Assert.Null(DdcInputs.Parse(999));
        Assert.Equal("HDMI 1", DdcInputs.Label(0x11));
        Assert.Equal("Input 0x99", DdcInputs.Label(0x99));

        Assert.Equal(120, DdcInputs.ScalePercentToRaw(60, 200));
        Assert.Equal(60, DdcInputs.ScaleRawToPercent(120, 200));
        Assert.Equal(100, DdcInputs.ScalePercentToRaw(150, 100));
        Assert.Equal(0, DdcInputs.ScaleRawToPercent(-5, 100));
    }

    [Fact]
    public void SettingsRoundTripPreservesUnknownFieldsAndDefaultsOptInFalse()
    {
        var raw = """
        {
          "presets": [
            { "id": "mac", "name": "Switch to Mac", "icon": "display.2", "monitors": [{ "display": "all", "input": "usbc", "brightness": 80 }], "easySwitchHost": 1 }
          ],
          "futureField": 42
        }
        """;
        var parsed = JsonSerializer.Deserialize<DeskKvmSettings>(raw, ConfigJson.Options)!;
        Assert.False(parsed.AllowHostSwitch);
        Assert.Single(parsed.Presets);
        Assert.Equal("mac", parsed.Presets[0].Id);
        Assert.NotNull(parsed.Extra);
        Assert.Equal(42, parsed.Extra!["futureField"].GetInt32());

        var encoded = JsonSerializer.Serialize(parsed, ConfigJson.Options);
        var reparsed = JsonSerializer.Deserialize<DeskKvmSettings>(encoded, ConfigJson.Options)!;
        Assert.Equal(parsed, reparsed);
    }

    [Fact]
    public async Task ExecutorRunsDdcBeforeEasySwitchAndRespectsOptIn()
    {
        var bridge = new FakeBridge();
        var executor = new DeskKvmExecutor(bridge, (hostIdx, _, allow) =>
        {
            bridge.Log.Add($"host:{hostIdx}:allow={allow}");
            return Task.FromResult((allow, allow ? "ok" : "refused"));
        });

        var preset = new DeskKvmPreset
        {
            Id = "mac",
            Name = "Switch to Mac",
            Monitors = new List<DeskKvmMonitorAction> { new() { Display = "dell", Brightness = 85, Contrast = 75, Input = "usbc" } },
            EasySwitchHost = 2,
        };

        // Opt-in disabled: DDC still runs, Easy-Switch is skipped.
        var skipped = await executor.RunPresetAsync(preset, bridge.Monitors, allowHostSwitch: false);
        Assert.True(skipped.Ok);
        Assert.Equal(new[] { "brightness:win-mon-1:85", "contrast:win-mon-1:75", "input:win-mon-1:0x1B" }, bridge.Log);
        Assert.Contains("turned off", skipped.Message);

        // Opt-in enabled: all DDC commands execute strictly before Easy-Switch (0-based index 1 for channel 2).
        bridge.Log.Clear();
        var full = await executor.RunPresetAsync(preset, bridge.Monitors, allowHostSwitch: true);
        Assert.True(full.Ok);
        Assert.Equal(new[] { "brightness:win-mon-1:85", "contrast:win-mon-1:75", "input:win-mon-1:0x1B", "host:1:allow=True" }, bridge.Log);
    }

    [Fact]
    public void DeletePresetUndoRestoresConfigByteForByte()
    {
        var cfg = AppConfig.Starter();
        PointerConfig.SetDeskKvm(cfg, new DeskKvmSettings
        {
            AllowHostSwitch = true,
            Presets = new List<DeskKvmPreset> { DeskKvmPresets.SwitchToMac(Array.Empty<DeskKvmPreset>()) },
        });
        var before = ConfigStore.Encode(cfg);
        var id = PointerConfig.DeskKvm(cfg).Presets[0].Id;

        var undo = ConfigEdits.DeleteDeskKvmPreset(id, cfg);
        Assert.NotNull(undo);
        Assert.Empty(PointerConfig.DeskKvm(cfg).Presets);

        undo!.Restore(cfg);
        Assert.Equal(before, ConfigStore.Encode(cfg));
    }

    [Fact]
    public void HomeSearchAndAutomationIntegrateDeskKvm()
    {
        var preset = new DeskKvmPreset { Id = "p1", Name = "Switch to Mac", Icon = "display.2" };
        var tile = HomeCatalog.Action("desk-kvm:p1", Array.Empty<Workspace>(), null, new[] { preset });
        Assert.NotNull(tile);
        Assert.Equal(HomeActionKind.Act, tile!.Kind);
        Assert.Equal("desk-kvm.preset", tile.Command);
        Assert.Equal("Run preset", HomeCatalog.State(tile, null).Line);

        var entries = SearchCatalog.DeskKvmEntries(new[] { preset });
        Assert.Equal(2, entries.Count);
        Assert.Contains(entries, e => e.Id == "desk-kvm.preset:p1");
        Assert.Contains(entries, e => e.Id == "desk-kvm:p1");
        Assert.DoesNotContain(SearchCatalog.RunnableCommands(), c => c.Id is "desk-kvm.brightness" or "desk-kvm.contrast");
        Assert.Contains(SearchCatalog.RunnableCommands(), c => c.Id == "desk-kvm.read");

        Assert.Null(Automation.Problem(new AutomationInvocation("desk-kvm.brightness", new Dictionary<string, JsonNode?> { ["value"] = JsonValue.Create(50) })));
        Assert.NotNull(Automation.Problem(new AutomationInvocation("desk-kvm.brightness", new Dictionary<string, JsonNode?> { ["value"] = JsonValue.Create(101) })));
        Assert.Null(Automation.Problem(new AutomationInvocation("desk-kvm.input", new Dictionary<string, JsonNode?> { ["source"] = JsonValue.Create("usbc") })));
        Assert.Null(Automation.Problem(new AutomationInvocation("desk-kvm.input", new Dictionary<string, JsonNode?> { ["source"] = JsonValue.Create(0x11) })));
        Assert.NotNull(Automation.Problem(new AutomationInvocation("desk-kvm.input", new Dictionary<string, JsonNode?> { ["source"] = JsonValue.Create("bad-input") })));
        Assert.Null(Automation.Problem(new AutomationInvocation("desk-kvm.host", new Dictionary<string, JsonNode?> { ["channel"] = JsonValue.Create(2) })));
        Assert.NotNull(Automation.Problem(new AutomationInvocation("desk-kvm.host", new Dictionary<string, JsonNode?> { ["channel"] = JsonValue.Create(4) })));
        Assert.NotNull(Automation.Problem(new AutomationInvocation("desk-kvm.preset")));
        Assert.Null(Automation.Problem(new AutomationInvocation("desk-kvm.preset", new Dictionary<string, JsonNode?> { ["name"] = JsonValue.Create("Switch to Mac") })));
    }

    [Fact]
    public void ANumberPicksAMonitorByPositionBeforeItsName()
    {
        var monitors = new[]
        {
            new DeskKvmMonitorSnapshot("m0", "DELL U2723QE", true, true),
            new DeskKvmMonitorSnapshot("m1", "BenQ", false, true),
        };
        Assert.Equal("BenQ", Assert.Single(DeskKvmPlanner.ResolveMonitors("2", monitors)).Name);
        Assert.Equal("DELL U2723QE", Assert.Single(DeskKvmPlanner.ResolveMonitors("2723", monitors)).Name);
    }
}
