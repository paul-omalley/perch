using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

public class IstProRoutesTests
{
    private static HidInterface Hid(ushort pid, ushort page, ushort usage, int feature = 0, int[]? ids = null, ushort vid = 0x056E) =>
        new(vid, pid, page, usage, FeatureLength: feature, FeatureReportIds: ids, Path: $"{pid:x4}/{page:x4}/{usage}");

    // What the spike saw on the dongle: mouse and keyboard collections, vendor FF00 usage 1 and 2 (feature length 64), usage 3 (29-byte input).
    private static IEnumerable<HidInterface> Dongle() => new[]
    {
        Hid(0x01A9, 1, 2), Hid(0x01A9, 1, 6), Hid(0x01A9, 0xFF00, 1, 64), Hid(0x01A9, 0xFF00, 2, 64), Hid(0x01A9, 0xFF00, 3),
    };

    [Fact]
    public void WithoutKnownReportIdsNothingIsACandidate()
    {
        // Report ids that could not be read: Perch does not guess, it writes nowhere.
        var route = Assert.Single(IstProRoutes.Find(Dongle()));
        Assert.True(route.Bridged);
        Assert.Equal("dongle", route.Name);
        Assert.Empty(route.Candidates);
    }

    [Fact]
    public void OnlyVendorChannelsKnownToCarryReportFiveAreCandidates()
    {
        var hid = new[]
        {
            Hid(0x01A9, 1, 2), Hid(0x01A9, 1, 6, 64, new[] { 5 }),                       // mouse and keyboard: never
            Hid(0x01A9, 0xFF00, 1, 64, new[] { 3 }), Hid(0x01A9, 0xFF00, 2, 64, new[] { 5 }), Hid(0x01A9, 0xFF00, 3, 0, new[] { 5 }),
        };
        var c = Assert.Single(Assert.Single(IstProRoutes.Find(hid)).Candidates);
        Assert.Equal(2, c.Usage);
    }

    [Fact]
    public void BothRoutesAreFoundWhenTheDongleAndTheCableArePresent()
    {
        var hid = Dongle().Concat(new[] { Hid(0x018A, 0xFF00, 1, 64, new[] { 5 }), Hid(0x018A, 1, 2) }).ToList();
        var routes = IstProRoutes.Find(hid);
        Assert.Equal(new[] { "dongle", "cable" }, routes.Select(r => r.Name).ToArray());
        Assert.False(routes[1].Bridged);
    }

    [Fact]
    public void ARouteWithNothingToTalkToIsStillListedWithNoCandidates()
    {
        var route = Assert.Single(IstProRoutes.Find(new[] { Hid(0x018A, 1, 2) }));
        Assert.Empty(route.Candidates);
    }

    [Fact]
    public void OtherDevicesAreIgnored()
    {
        Assert.Empty(IstProRoutes.Find(new[] { Hid(0x010C, 0xFF00, 1, 64), Hid(0x01A9, 0xFF00, 1, 64, vid: 0x046D) }));
    }
}
