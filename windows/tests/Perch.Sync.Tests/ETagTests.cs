using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class ETagTests
{
    [Fact]
    public void TheSameVersionWrittenTwoWaysIsTheSame()
    {
        Assert.True(WebDavClient.SameETag("\"abc\"", "\"abc\""));
        Assert.True(WebDavClient.SameETag("W/\"abc\"", "\"abc\""));
        Assert.True(WebDavClient.SameETag("abc", "\"abc\""));
        Assert.True(WebDavClient.SameETag("&quot;abc&quot;", "\"abc\""));
        Assert.True(WebDavClient.SameETag(" \"abc\" ", "\"abc\""));
        Assert.True(WebDavClient.SameETag(null, null));
    }

    [Fact]
    public void ADifferentVersionIsNotTheSame()
    {
        Assert.False(WebDavClient.SameETag("\"abc\"", "\"abd\""));
        Assert.False(WebDavClient.SameETag("\"abc\"", null));
        Assert.False(WebDavClient.SameETag(null, "\"abc\""));
    }
}
