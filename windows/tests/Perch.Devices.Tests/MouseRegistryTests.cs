using System.Text.Json;
using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

public class MouseRegistryTests
{
    private static MouseTraits Traits(string name = "Wired Gaming Mouse") => new() { Name = name, Maker = "SINO WEALTH", VendorID = 0x258A, ProductID = 0x0033, ButtonCount = 6 };

    [Fact]
    public void ARegisteredMouseSurvivesASaveAndLoad()
    {
        var r = new MouseRegistry();
        Assert.True(r.Register("usb-258a-0033", Traits()));
        var back = MouseRegistry.Load(r.ToJson());
        Assert.Equal(new[] { "usb-258a-0033" }, back.Order.ToArray());
        var t = back.Get("usb-258a-0033")!;
        Assert.Equal("Wired Gaming Mouse", t.Name);
        Assert.Equal(0x258A, t.VendorID);
        Assert.Equal(6, t.ButtonCount);
    }

    [Fact]
    public void TheFileUsesTheMacsKeys()
    {
        var r = new MouseRegistry();
        r.Register("usb-258a-0033", Traits());
        r.Ignore("usb-0001-0002");
        using var doc = JsonDocument.Parse(r.ToJson());
        var root = doc.RootElement;
        Assert.Equal("usb-258a-0033", root.GetProperty("order")[0].GetString());
        var dev = root.GetProperty("devices").GetProperty("usb-258a-0033");
        Assert.Equal(0x258A, dev.GetProperty("vendorID").GetInt32());
        Assert.Equal(0x0033, dev.GetProperty("productID").GetInt32());
        Assert.Equal("other", dev.GetProperty("family").GetString());
        Assert.Equal(6, dev.GetProperty("buttonCount").GetInt32());
        Assert.True(dev.GetProperty("hasScrollWheel").GetBoolean());
        Assert.Equal("usb-0001-0002", root.GetProperty("ignored")[0].GetString());
    }

    [Fact]
    public void AFileTheMacWroteIsRead()
    {
        const string json = """
        {"order":["usb-258a-0033"],"devices":{"usb-258a-0033":{"name":"Wired Gaming Mouse","maker":"SINO WEALTH","vendorID":9610,"productID":51,
          "family":"other","buttonCount":6,"hasScrollWheel":true,"isTrackball":false,"buttonNames":["","","","Back","Forward","DPI"],"source":"USB",
          "pins":{"hidBit-3":[0.2,0.4]}}},"ignored":["usb-1234-5678"]}
        """;
        var r = MouseRegistry.Load(json);
        var t = r.Get("usb-258a-0033")!;
        Assert.Equal("DPI", t.ButtonNames[5]);
        Assert.Equal(new[] { 0.2, 0.4 }, t.Pins!["hidBit-3"]);
        Assert.True(r.IsIgnored("usb-1234-5678"));
        Assert.False(r.Damaged);
    }

    [Fact]
    public void FieldsWeDoNotKnowAreKept()
    {
        var r = MouseRegistry.Load("""{"order":["k"],"devices":{"k":{"name":"A","vendorID":1,"productID":2,"future":{"x":1}}},"later":true}""");
        var again = r.ToJson();
        Assert.Contains("\"future\"", again);
        Assert.Contains("\"later\"", again);
    }

    [Fact]
    public void ADamagedFileStartsEmptyAndSaysSo()
    {
        var r = MouseRegistry.Load("{ nope");
        Assert.True(r.Damaged);
        Assert.Empty(r.Order);
        Assert.False(MouseRegistry.Load("").Damaged);
        Assert.False(MouseRegistry.Load(null).Damaged);
    }

    [Fact]
    public void ForgetAndIgnoreAndUnignore()
    {
        var r = new MouseRegistry();
        r.Register("a", Traits("A"));
        r.Register("b", Traits("B"));
        Assert.True(r.Ignore("a"));
        Assert.False(r.Ignore("a"));
        Assert.True(r.IsIgnored("a"));
        Assert.True(r.Unignore("a"));
        Assert.False(r.Unignore("a"));
        Assert.True(r.Forget("a"));
        Assert.False(r.Forget("a"));
        Assert.Equal(new[] { "b" }, r.Order.ToArray());
    }

    [Fact]
    public void RegisteringTheSameThingTwiceChangesNothing()
    {
        var r = new MouseRegistry();
        Assert.True(r.Register("a", Traits()));
        Assert.False(r.Register("a", Traits()));
        Assert.True(r.Register("a", Traits("Renamed")));
        Assert.Single(r.Order);
    }

    [Fact]
    public void ADeviceMissingFromTheOrderListStillCounts()
    {
        var r = MouseRegistry.Load("""{"order":[],"devices":{"z":{"name":"Z","vendorID":1,"productID":2},"y":{"name":"Y","vendorID":1,"productID":3}}}""");
        Assert.Equal(new[] { "y", "z" }, r.Order.ToArray());
    }
}
