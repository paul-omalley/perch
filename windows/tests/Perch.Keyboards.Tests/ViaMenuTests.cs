using Perch.Keyboards.Core;
using Xunit;

namespace Perch.Keyboards.Tests;

/// <summary>A port of the Mac app's VIAMenuTests.</summary>
public class ViaMenuTests
{
    /// <summary>The shape of the QK Alice Duo's own menus: groups inside a menu, each control addressed by channel and value.</summary>
    private const string Definition = """
    {"name": "T", "vendorProductId": 1, "matrix": {"rows": 1, "cols": 1}, "layouts": {"keys": []},
     "menus": ["qmk_lighting", {"label": "Lighting", "content": [
        {"label": "Underglow", "content": [
          {"label": "Brightness", "type": "range", "options": [0, 255], "content": ["id_brightness", 21, 1]},
          {"label": "Effect", "type": "dropdown", "options": ["All Off", "Solid", "Breathing"], "content": ["id_effect", 21, 2]},
          {"label": "Colour", "type": "color", "showIf": "{id_effect} != 0 && {id_effect} != 2", "content": ["id_color", 21, 4]}]}]},
      {"label": "Config", "content": [
        {"label": "Features", "content": [
          {"label": "Delay", "type": "range", "options": [1, 500], "content": ["id_delay", 17, 7]},
          {"label": "Mode", "type": "dropdown", "options": [["Default", 0], ["Eager", 3]], "content": ["id_mode", 17, 6]},
          {"label": "NKRO", "type": "toggle", "content": ["id_nkro", 19, 1]},
          {"label": "Key", "type": "keycode", "content": ["id_key", 23, 5]},
          {"label": "Mystery", "type": "wobble", "content": ["id_mystery", 23, 9]}]}]}]}
    """;

    private static IReadOnlyList<ViaMenu> Menus() => ViaDefinition.Parse(Definition).Menus;

    private static Dictionary<string, ViaMenu> Controls() => Menus().SelectMany(m => m.Controls).Where(m => m.Address != null).ToDictionary(m => m.Address!.Name);

    [Fact]
    public void MenusAreReadAndAnUnreadableEntryIsSkipped()
    {
        var m = Menus();
        Assert.Equal(new[] { "Lighting", "Config" }, m.Select(x => x.Label));      // the built-in menu name was skipped, not fatal
        var controls = m.SelectMany(x => x.Controls).ToList();
        Assert.Equal(8, controls.Count);
        Assert.Equal(new ViaMenuAddress("id_brightness", 21, new byte[] { 1 }), controls[0].Address);
    }

    [Fact]
    public void ControlKindsAndSizes()
    {
        var c = Controls();
        Assert.Equal(ViaMenuKind.Range, c["id_brightness"].Kind);
        Assert.Equal((0, 255, 1), (c["id_brightness"].RangeLow, c["id_brightness"].RangeHigh, c["id_brightness"].ValueSize));
        Assert.Equal((1, 500, 2), (c["id_delay"].RangeLow, c["id_delay"].RangeHigh, c["id_delay"].ValueSize));
        Assert.Equal(new[] { ("All Off", 0), ("Solid", 1), ("Breathing", 2) }, c["id_effect"].Choices.Select(x => (x.Label, x.Value)));
        Assert.Equal(new[] { ("Default", 0), ("Eager", 3) }, c["id_mode"].Choices.Select(x => (x.Label, x.Value)));
        Assert.Equal((ViaMenuKind.Color, 2), (c["id_color"].Kind, c["id_color"].ValueSize));
        Assert.Equal(ViaMenuKind.Toggle, c["id_nkro"].Kind);
        Assert.Equal((ViaMenuKind.Keycode, 2), (c["id_key"].Kind, c["id_key"].ValueSize));
        Assert.Equal(ViaMenuKind.Unsupported, c["id_mystery"].Kind);
    }

    [Fact]
    public void ValuesAreStoredBigEndianWhenTheyNeedTwoBytes()
    {
        var c = Controls();
        Assert.Equal(new byte[] { 0x01, 0x2C }, c["id_delay"].Encode(300));
        Assert.Equal(300, c["id_delay"].Decode(new byte[] { 0x01, 0x2C }));
        Assert.Equal(new byte[] { 200 }, c["id_brightness"].Encode(200));
        Assert.Equal(200, c["id_brightness"].Decode(new byte[] { 200, 99 }));
        Assert.Equal(new byte[] { 0x80, 0xC8 }, c["id_color"].Encode(0x80C8));
        Assert.Null(c["id_delay"].Decode(new byte[] { 0x01 }));
    }

    [Fact]
    public void MenuPacketsFollowVia()
    {
        var a = new ViaMenuAddress("x", 21, new byte[] { 2 });
        Assert.Equal(new byte[] { 0x08, 21, 2 }, Via.RequestMenuValue(a).Take(3));
        Assert.Equal(new byte[] { 0x07, 21, 2, 5 }, Via.SetMenuValue(a, new byte[] { 5 }).Take(4));
        Assert.Equal(new byte[] { 7 }, Via.MenuValueBytes(Via.Pad(0x08, 21, 2, 7), a, 1));
        Assert.Null(Via.MenuValueBytes(Via.Pad(0x08, 22, 2, 7), a, 1));        // another channel
        Assert.Equal(32, Via.RequestMenuValue(a).Length);
    }

    [Fact]
    public void ConditionsAreEvaluated()
    {
        var v = new Dictionary<string, int> { ["a"] = 0, ["b"] = 2, ["c"] = 35 };
        Assert.False(ViaMenuCondition.IsShown("{a} != 0", v));
        Assert.True(ViaMenuCondition.IsShown("{b} != 0 && {b} != 35", v));
        Assert.False(ViaMenuCondition.IsShown("{c} != 0 && {c} != 35", v));
        Assert.True(ViaMenuCondition.IsShown("{a} == 0 || {b} > 5", v));
        Assert.True(ViaMenuCondition.IsShown("({b} + 1) >= 3 && !{a}", v));
        Assert.False(ViaMenuCondition.IsShown("{missing} > 0", v));                  // an unread value counts as 0
        Assert.True(ViaMenuCondition.IsShown(null, v));
        Assert.True(ViaMenuCondition.IsShown("", v));
        Assert.True(ViaMenuCondition.IsShown("{b} ??? 3", v));                       // unreadable: shown
    }

    [Fact]
    public void ConditionsNameTheControlsTheyDependOn()
    {
        Assert.Equal(new[] { "id_effect" }, ViaMenuCondition.Names("{id_effect} != 0 && {id_effect} != 35").Distinct());
        Assert.Empty(ViaMenuCondition.Names(null));
    }
}
