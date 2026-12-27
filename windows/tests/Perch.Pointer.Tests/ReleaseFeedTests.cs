using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class ReleaseFeedTests
{
    [Fact]
    public void PicksTheNewestPublishedWindowsRelease()
    {
        const string json = """
        [{"tag_name":"v3.0.0","assets":[]},
         {"tag_name":"v2.30.0-windows","draft":true,"assets":[]},
         {"tag_name":"v2.29.0-windows","prerelease":true,"assets":[]},
         {"tag_name":"v2.9.0-windows","assets":[]},
         {"tag_name":"v2.24.0-windows","assets":[{"name":"releases.win.json","browser_download_url":"https://x/releases.win.json"}]}]
        """;
        var found = ReleaseFeed.LatestWindows(json)!;
        Assert.Equal(new Version(2, 24, 0), found.Version);
        Assert.Equal("https://x/releases.win.json", found.Assets["releases.win.json"]);
        Assert.Null(ReleaseFeed.LatestWindows("[]"));
        Assert.Null(ReleaseFeed.LatestWindows("{}"));
    }
}
