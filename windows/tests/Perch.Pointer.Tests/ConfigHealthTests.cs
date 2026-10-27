using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The checks behind <c>doctor</c>'s config.valid, with the wording the Mac app uses (ConfigHealthTests.swift).</summary>
public class ConfigHealthTests
{
    private static string Config(Action<JsonObject> edit)
    {
        var o = (JsonObject)JsonNode.Parse(ConfigStore.Encode(AppConfig.Starter()))!;
        edit(o);
        return o.ToJsonString();
    }

    [Fact]
    public void NoFileAndAGoodFileAreFine()
    {
        Assert.Empty(ConfigHealth.Problems(null));
        Assert.Empty(ConfigHealth.Problems(ConfigStore.Encode(AppConfig.Starter())));
    }

    [Fact]
    public void AnEmptyOrBrokenFileIsReported()
    {
        Assert.Equal(new[] { "The config file is empty." }, ConfigHealth.Problems("  \n"));
        var broken = Assert.Single(ConfigHealth.Problems("{ not json"));
        Assert.StartsWith("The config file could not be read: ", broken);
    }

    [Fact]
    public void AVersionThisPerchDoesNotKnowIsReported()
    {
        Assert.Equal(new[] { "The config file is from a newer Perch (version 9; this one reads up to 2)." }, ConfigHealth.Problems(Config(o => o["version"] = 9)));
        Assert.Equal(new[] { "The config file has an unknown version (0)." }, ConfigHealth.Problems(Config(o => o["version"] = 0)));
    }

    [Fact]
    public void AValueOutOfRangeIsReportedByName()
    {
        var text = Config(o => o["ring"] = new JsonObject { ["diameter"] = 9000 });
        Assert.Equal(new[] { "The \"ring\" settings have a value out of range. Perch holds it inside the limit when it uses it." }, ConfigHealth.Problems(text));
    }
}

/// <summary>The contract's list order for the candidates of an ambiguous reference (the Mac app sorts the same way).</summary>
public class LookupOrderTests
{
    [Fact]
    public void AmbiguousCandidatesAreListedByNameCaseInsensitiveOrdinalThenId()
    {
        var list = new[] { ("3", "a_b one"), ("2", "aB two"), ("1", "AB two") };
        var e = Assert.Throws<Perch.Pointer.Core.V2.ApiFailure>(() => Perch.Pointer.Core.V2.Ref.Resolve(list, "a", "thing", i => i.Item1, i => i.Item2));
        var ids = e.Failure.Details!["candidates"]!.AsArray().Select(c => c!["id"]!.GetValue<string>()).ToArray();
        Assert.Equal(new[] { "1", "2", "3" }, ids);
    }
}
