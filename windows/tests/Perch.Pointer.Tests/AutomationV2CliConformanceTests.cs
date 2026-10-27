using System.Net;
using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Cli;
using Xunit;
using Xunit.Abstractions;

namespace Perch.Pointer.Tests;

/// <summary>
/// Runs the CLI conformance cases in docs/conformance/cli (contract section 16): the tool's arguments go in, a scripted server answers each HTTP request in turn, and the exit code,
/// stdout, stderr and the requests it sent are compared with what the case expects. Every case file is one test; a missing or empty folder is one placeholder.
/// </summary>
public class AutomationV2CliConformanceTests
{
    private readonly ITestOutputHelper log;
    public AutomationV2CliConformanceTests(ITestOutputHelper log) { this.log = log; }

    private static string? Root()
    {
        var dir = AppContext.BaseDirectory;
        while (dir != null && !File.Exists(Path.Combine(dir, "docs", "cli-api-v2.md"))) dir = Path.GetDirectoryName(dir);
        return dir == null ? null : Path.Combine(dir, "docs", "conformance");
    }

    public static IEnumerable<object[]> Cases()
    {
        var root = Root();
        var dir = root == null ? null : Path.Combine(root, "cli");
        var files = dir != null && Directory.Exists(dir)
            ? Directory.EnumerateFiles(dir, "*.json", SearchOption.AllDirectories).OrderBy(f => f, StringComparer.Ordinal).Select(f => Path.GetRelativePath(root!, f).Replace('\\', '/')).ToList()
            : new List<string>();
        if (files.Count == 0) yield return new object[] { "(none)" };
        foreach (var f in files) yield return new object[] { f };
    }

    /// <summary>
    /// Steps where the case pins something this tool deliberately does differently, or the contract leaves to each platform. Reported in the test output, not failed.
    /// Delete an entry when the tool or the case is reconciled.
    /// </summary>
    private static readonly Dictionary<string, string> KnownDivergences = new();

    [Theory]
    [MemberData(nameof(Cases))]
    public async Task Case(string relative)
    {
        if (relative == "(none)") { log.WriteLine("No CLI conformance cases found in docs/conformance/cli yet: nothing to run."); return; }
        var root = Root()!;
        JsonObject c;
        try { c = (JsonObject)JsonNode.Parse(File.ReadAllText(Path.Combine(root, relative)))!; }
        catch (Exception e) { log.WriteLine($"Skipped {relative}: not readable yet ({e.Message})."); return; }
        var id = c["id"]?.GetValue<string>() ?? relative;
        if (c["platforms"] is JsonArray pl && !pl.Any(p => p?.GetValue<string>() == "windows")) { log.WriteLine($"Skipped {id}: not for Windows."); return; }

        JsonObject fixture = new();
        if (c["host"]?.GetValue<string>() is { } hostName)
        {
            var hostFile = Path.Combine(root, "hosts", hostName + ".json");
            if (!File.Exists(hostFile)) { log.WriteLine($"Skipped {id}: host fixture {hostName} does not exist yet."); return; }
            fixture = (JsonObject)JsonNode.Parse(File.ReadAllText(hostFile))!;
            if (c["hostPatch"] is JsonObject patch) fixture = AutomationV2ConformanceTests.MergePatch(fixture, patch);
        }

        var steps = (JsonArray)c["steps"]!;
        for (var i = 0; i < steps.Count; i++)
        {
            var step = (JsonObject)steps[i]!;
            var where = $"{id} step {i + 1}{(step["name"] != null ? " (" + step["name"] + ")" : "")}";
            if (step["argv"] is not JsonArray argv) { log.WriteLine($"Skipped {where}: a router step."); continue; }
            var problems = await RunStep(fixture, argv.Select(a => a!.GetValue<string>()).ToArray(), step["stdin"]?.GetValue<string>(), (JsonObject)step["expect"]!);
            if (problems.Count > 0 && KnownDivergences.TryGetValue($"{id}#{i + 1}", out var why)) { log.WriteLine($"KNOWN DIVERGENCE, not failed: {where}: {why}\n  {string.Join("\n  ", problems)}"); continue; }
            Assert.True(problems.Count == 0, where + ":\n  " + string.Join("\n  ", problems));
        }
    }

    private sealed class Scripted : HttpMessageHandler
    {
        private readonly List<JsonObject> calls;
        public readonly List<string> Problems = new();
        public int Used;
        public Scripted(JsonArray expected) { calls = expected.OfType<JsonObject>().ToList(); }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var method = request.Method.Method; var path = request.RequestUri!.PathAndQuery;
            if (Used >= calls.Count) { Problems.Add($"call {Used + 1}: {method} {path} was not expected (the case lists {calls.Count} calls)."); throw new HttpRequestException("unscripted"); }
            var call = calls[Used++];
            if (call["method"]?.GetValue<string>() != method) Problems.Add($"call {Used}: expected {call["method"]}, got {method} {path}.");
            if (AutomationV2ConformanceTests.Mismatch(call["path"], JsonValue.Create(path), $"call {Used}.path") is { } pm) Problems.Add(pm);
            if (call["body"] != null)
            {
                JsonNode? actual = null;
                try { var text = request.Content?.ReadAsStringAsync(ct).GetAwaiter().GetResult(); if (!string.IsNullOrEmpty(text)) actual = JsonNode.Parse(text); } catch (Exception) { }
                if (AutomationV2ConformanceTests.Mismatch(call["body"], actual, $"call {Used}.body") is { } bm) Problems.Add(bm);
            }
            var reply = call["reply"] as JsonObject;
            if (reply?["error"]?.GetValue<string>() == "timed-out") throw new TaskCanceledException("timed out");
            if (reply?["error"] != null) throw new HttpRequestException(reply["error"]!.GetValue<string>());
            var status = reply?["status"]?.GetValue<int>() ?? 200;
            HttpContent content;
            if (call["stream"] is JsonArray stream) content = new StringContent(string.Concat(stream.Select(l => l!.GetValue<string>() + "\n")), Encoding.UTF8, "text/event-stream");
            else content = new StringContent(reply?["body"] is { } b ? (b is JsonValue v && v.TryGetValue<string>(out var s) ? s : b.ToJsonString()) : "", Encoding.UTF8, "application/json");
            return Task.FromResult(new HttpResponseMessage((HttpStatusCode)status) { Content = content });
        }
    }

    private static async Task<List<string>> RunStep(JsonObject fixture, string[] argv, string? stdin, JsonObject expect)
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-cli-case-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var disc = fixture["discovery"] as JsonObject;
            var state = disc?["state"]?.GetValue<string>() ?? "found";
            if (state == "unreadable") File.WriteAllText(AutomationFiles.DiscoveryPath(dir), "not json {");
            if (state is "found" or "stale")
                AutomationFiles.WriteDiscovery(dir, disc?["port"]?.GetValue<int>() ?? 47615, disc?["token"]?.GetValue<string>() ?? new string('a', 64), disc?["pid"]?.GetValue<int>() ?? 4242, "9.9.9", "mac");
            var tty = fixture["tty"] as JsonObject;
            var env = (fixture["env"] as JsonObject)?.ToDictionary(kv => kv.Key, kv => kv.Value!.GetValue<string>()) ?? new Dictionary<string, string>();
            var input = new StringReader(stdin ?? "");
            var options = new AutomationCliOptions(dir, ProcessAlive: _ => state != "stale", Interactive: () => tty?["stdin"]?.GetValue<bool>() == true && tty["stderr"]?.GetValue<bool>() == true,
                StderrIsTty: () => tty?["stderr"]?.GetValue<bool>() == true, ReadLine: input.ReadLine, Env: n => env.TryGetValue(n, out var v) ? v : null,
                ToolVersion: fixture["toolVersion"]?.GetValue<string>() ?? "9.9.9", ReadStdin: input.ReadToEnd);
            var handler = new Scripted(expect["calls"] as JsonArray ?? new JsonArray());
            var o = new StringWriter(); var e = new StringWriter();
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            var exit = await new CliRun(o, e, options, handler, cts.Token).RunAsync(argv);
            var problems = new List<string>(handler.Problems);
            string Norm(string s) => s.Replace("\r\n", "\n");
            if (expect["exit"] is { } ex && ex.GetValue<int>() != exit) problems.Add($"exit: expected {ex}, got {exit}. stdout: {Norm(o.ToString())} stderr: {Norm(e.ToString())}");
            foreach (var (name, text) in new[] { ("stdout", Norm(o.ToString())), ("stderr", Norm(e.ToString())) })
                if (expect[name] is JsonValue ev && ev.TryGetValue<string>(out var want))
                {
                    if (want.StartsWith('$')) { if (AutomationV2ConformanceTests.Mismatch(ev, JsonValue.Create(text), name) is { } m) problems.Add(m + $" Got: {text}"); }
                    else if (want != text) problems.Add($"{name}: expected {want.Replace("\n", "\\n")}, got {text.Replace("\n", "\\n")}");
                }
            if (expect["calls"] is JsonArray calls && handler.Used < calls.Count) problems.Add($"calls: the case lists {calls.Count}, the tool made {handler.Used}.");
            return problems;
        }
        finally { try { Directory.Delete(dir, true); } catch (Exception) { } }
    }
}
