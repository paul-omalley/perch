using Perch.Core.Config;
using Perch.Core.Input;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class CheatSheetTests
{
    private static readonly Trigger Back = Trigger.Button(3), Forward = Trigger.Button(4), Middle = Trigger.Button(2);

    private static readonly CheatSheetDevice[] Devices =
        { new(DeviceKinds.Huge, "HUGE", new ControlInfo[] { new(Back, "Back"), new(Forward, "Forward"), new(Middle, "Middle") }) };

    private static AppConfig Config() => ConfigJson.Deserialize<AppConfig>("""
        { "version": 2, "bindings": [], "profiles": [
          { "device": "huge", "bindings": [
              { "trigger": { "kind": "hidBit", "value": 3 }, "action": { "kind": "typeText", "target": "hunter2" } },
              { "trigger": { "kind": "hidBit", "value": 4 }, "action": { "kind": "shell", "target": "secret-command" } } ] },
          { "device": "huge", "app": "editor.exe", "bindings": [
              { "trigger": { "kind": "hidBit", "value": 3 }, "action": { "kind": "ring", "ring": { "slots": [ { "kind": "none" }, { "kind": "typeText", "target": "hunter2" } ] } } },
              { "trigger": { "kind": "hidBit", "value": 4 }, "action": { "kind": "passthrough" } } ] }
        ] }
        """)!;

    private static IReadOnlyList<CheatSheetSection> Sections(string? app) => CheatSheet.Sections(Config(), app, Devices, a => a.Target ?? a.Kind);

    [Fact]
    public void ShowsOnlyWhatIsBoundAndNeverTypedTextOrCommands()
    {
        var section = Assert.Single(Sections(null));
        Assert.Equal(new[] { new CheatSheetRow("Back", "Type text", false), new CheatSheetRow("Forward", "Run a command", false) }, section.Rows);
        Assert.Empty(section.Rings);
    }

    [Fact]
    public void AnAppOverrideIsMarkedIncludingOneThatTurnsAControlOff()
    {
        var section = Assert.Single(Sections("editor.exe"));
        Assert.Equal(new CheatSheetRow("Forward", "Normal action", true), Assert.Single(section.Rows));
        var ring = Assert.Single(section.Rings);
        Assert.True(ring.FromApp);
        Assert.Equal(new[] { "", "Type text" }, ring.Slots);
    }

    [Fact]
    public void ADeviceWithNothingBoundIsLeftOut() =>
        Assert.Empty(CheatSheet.Sections(new AppConfig(), null, Devices, a => a.Kind));

    [Fact]
    public void LayersThatChangeNothingAreLeftOut()
    {
        var codes = new ushort[] { 4, 1, 5, 6, 7, 8 };
        var layers = CheatSheet.Layers(codes.Length, new[] { new CheatSheetKeyPlace(0, 0, 1, 1, 0, 0) }, (l, _, _) => codes[l], (_, c) => $"k{c}");
        Assert.Equal(new[] { 0, 2, 3, 4 }, layers.Select(l => l.Index));      // layer 1 is all see-through, and no more than four are shown
        Assert.Equal("k5", layers[1].Keys[0].Label);
    }
}
