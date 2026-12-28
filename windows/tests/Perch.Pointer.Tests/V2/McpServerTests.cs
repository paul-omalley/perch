using System.Text.Json.Nodes;
using Perch.Pointer.Core.Cli;
using Xunit;

namespace Perch.Pointer.Tests.V2;

public class McpServerTests
{
    private readonly List<(string Method, string Path, string? Body)> calls = new();

    private McpServer Server(string[]? deny = null, bool readOnly = false) => new(
        (method, path, body, _) => { calls.Add((method, path, body)); return Task.FromResult(new McpReply(true, new JsonObject { ["message"] = "Muted", ["state"] = new JsonObject() })); },
        CliTable.Default(), "9.9.9", deny, readOnly);

    private static async Task<JsonObject> Ask(McpServer server, string method, JsonObject? parameters = null) =>
        (await server.HandleAsync(new JsonObject { ["jsonrpc"] = "2.0", ["id"] = 1, ["method"] = method, ["params"] = parameters }.ToJsonString()))!;

    private static Task<JsonObject> Call(McpServer server, string tool, JsonObject? args = null) =>
        Ask(server, "tools/call", new JsonObject { ["name"] = tool, ["arguments"] = args });

    private static async Task<List<string>> Names(McpServer server) =>
        (await Ask(server, "tools/list"))["result"]!["tools"]!.AsArray().Select(t => t!["name"]!.GetValue<string>()).ToList();

    [Fact]
    public async Task ItOffersEveryCommandAndTheApiAndTalksTheProtocol()
    {
        var server = Server();
        var hello = await Ask(server, "initialize", new JsonObject { ["protocolVersion"] = "2025-03-26" });
        Assert.Equal("2025-03-26", hello["result"]!["protocolVersion"]!.GetValue<string>());
        var names = await Names(server);
        Assert.All(Perch.Pointer.Core.Automation.Commands, c => Assert.Contains(McpServer.ToolName(c.Id), names));
        Assert.Equal(names.Count, names.Distinct().Count());
        Assert.Contains("perch_api_delete", names);
        Assert.Null(await server.HandleAsync("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"));
        Assert.Equal(-32700, (await server.HandleAsync("nonsense"))!["error"]!["code"]!.GetValue<int>());
        Assert.Equal(-32601, (await Ask(server, "resources/list"))["error"]!["code"]!.GetValue<int>());
        var output = new StringWriter();
        await server.RunAsync(new StringReader("\n{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ping\"}\n"), output, default);
        Assert.Equal("{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{}}\n", output.ToString());
    }

    [Fact]
    public async Task ACommandToolRunsTheCommandWithoutSendingBackTheState()
    {
        var reply = await Call(Server(), "audio_mute", new JsonObject { ["scope"] = "output" });
        Assert.False(reply["result"]!["isError"]!.GetValue<bool>());
        Assert.Equal("{\"message\":\"Muted\"}", reply["result"]!["content"]![0]!["text"]!.GetValue<string>());
        Assert.Equal(("POST", "/v2/command", "{\"command\":\"audio.mute\",\"args\":{\"scope\":\"output\"}}"), calls.Single());
    }

    [Fact]
    public async Task DeniedAndReadOnlyToolsCannotBeListedOrCalled()
    {
        var server = Server(new[] { "audio.*", "perch_api_delete" });
        var names = await Names(server);
        Assert.DoesNotContain("audio_mute", names);
        Assert.DoesNotContain("perch_api_delete", names);
        Assert.NotNull((await Call(server, "audio_mute"))["error"]);
        var readOnly = await Names(Server(readOnly: true));
        Assert.Equal(new[] { "desk-kvm_read", "setting_get", "audio_list", "perch_state", "perch_routes", "perch_api_read" }, readOnly);
        Assert.Empty(calls);
    }

    [Fact]
    public void AMistypedDenialIsReportedNotIgnored() =>
        Assert.Equal(new[] { "perch-api-delete" }, Server(new[] { "perch-api-delete", "desk-kvm.*" }).UnknownDenials);

    [Fact]
    public async Task ReadingTheMonitorsGivesTheirReadings()
    {
        var server = new McpServer((_, _, _, _) => Task.FromResult(new McpReply(true, JsonNode.Parse("{\"message\":\"1 monitor\",\"state\":{\"paused\":false,\"deskKvm\":{\"monitors\":[{\"brightness\":100}]}}}"))),
            CliTable.Default(), "9.9.9");
        var reply = await Call(server, "desk-kvm_read");
        Assert.Equal("{\"message\":\"1 monitor\",\"deskKvm\":{\"monitors\":[{\"brightness\":100}]}}", reply["result"]!["content"]![0]!["text"]!.GetValue<string>());
    }

    [Fact]
    public async Task OnlyTheConfirmArgumentConfirms()
    {
        var server = Server();
        await Call(server, "perch_api_delete", new JsonObject { ["path"] = "/v2/workspaces/a?confirm=true" });
        await Call(server, "perch_api_delete", new JsonObject { ["path"] = "/v2/workspaces/a", ["confirm"] = true });
        await Call(server, "perch_api_change", new JsonObject { ["method"] = "post", ["path"] = "/v2/backups", ["body"] = new JsonObject { ["confirm"] = true } });
        Assert.Equal("/v2/workspaces/a", calls[0].Path);
        Assert.Equal("/v2/workspaces/a?confirm=true", calls[1].Path);
        Assert.Equal(("POST", "/v2/backups", "{}"), calls[2]);
    }

    [Theory]
    [InlineData("/v1/command")]
    [InlineData("/v2/command")]
    [InlineData("/v2/%63ommand/")]
    [InlineData("/v2/COMMAND?x=1")]
    [InlineData("/v2/../v1/command")]
    [InlineData("http://example.com/v2/state")]
    [InlineData("/v2/events")]
    [InlineData("/v2/command ")]
    [InlineData("/v2/command%20")]
    [InlineData("/v2/./command")]
    [InlineData("/v2/%2E/command")]
    public async Task TheApiToolsDoNotReachCommandsOrLeaveTheApi(string path)
    {
        var reply = await Call(Server(), "perch_api_change", new JsonObject { ["method"] = "POST", ["path"] = path });
        Assert.True(reply["result"]!["isError"]!.GetValue<bool>());
        Assert.Empty(calls);
    }

    [Fact]
    public async Task TheRoutesCanBeSearched()
    {
        var text = (await Call(Server(), "perch_routes", new JsonObject { ["search"] = "workspace" }))["result"]!["content"]![0]!["text"]!.GetValue<string>();
        Assert.Contains("GET /v2/workspaces", text);
        Assert.DoesNotContain("/v2/macros ", text);
    }
}
