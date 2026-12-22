using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class ScenesSyncTests
{
    private static AppConfig Fresh() => ConfigStore.Decode(ConfigStore.Encode(new AppConfig()));

    [Fact]
    public void ScenesAreSyncedAsGlobalScenesArrayAndPreserveUnknownFields()
    {
        const string payload = """[{"id":"s1","name":"Live Demo","icon":"play.rectangle","keepAwake":true,"triggerApps":["Zoom"],"autoActivate":false,"futureKey":123}]""";
        var empty = Fresh();
        Assert.DoesNotContain("global/scenes", ConfigItems.Items(empty).Keys);

        using var doc = JsonDocument.Parse(payload);
        var incoming = new Dictionary<string, JsonElement> { ["global/scenes"] = doc.RootElement.Clone() };
        ConfigItems.Apply(incoming, empty);

        var loaded = SceneStore.Read(empty);
        Assert.Single(loaded);
        Assert.Equal("s1", loaded[0].Id);
        Assert.Equal("Live Demo", loaded[0].Name);
        Assert.Equal(123, loaded[0].Extra!["futureKey"].GetInt32());

        var exported = ConfigItems.Items(empty);
        Assert.True(exported.ContainsKey("global/scenes"));
        Assert.Equal(JsonValueKind.Array, exported["global/scenes"].ValueKind);
        Assert.Equal(123, exported["global/scenes"][0].GetProperty("futureKey").GetInt32());
    }
}
