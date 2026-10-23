using System.Diagnostics;
using System.Globalization;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core;

/// <summary>What the perch tool needs from its surroundings, so the whole tool can be tested against a real server in a test run.</summary>
public sealed record AutomationCliOptions(string DataDir, Func<bool>? Launch = null, TimeSpan? LaunchWait = null, Func<int, bool>? ProcessAlive = null);

/// <summary>
/// The perch command-line tool: <c>perch keep-awake on --minutes 30</c>, <c>perch set scroll.direction natural</c>, <c>perch get scroll.smooth</c>,
/// <c>perch action snapLeft</c>, <c>perch state</c>. Exit codes: 0 ok, 1 refused or failed, 2 bad usage, 3 Perch is not running, 4 not authorised.
/// </summary>
public static class AutomationCli
{
    public const int Ok = 0, Failed = 1, Usage = 2, NotRunning = 3, NotAuthorised = 4;

    public const string UsageText =
        "perch: control Perch from a command line.\n\n" +
        "  perch keep-awake on [--minutes N | --until 5pm | --app Keynote]\n" +
        "  perch keep-awake off | toggle\n" +
        "  perch focus-dim | hide-desktop | mirror | keystrokes | cursor-ring  on | off | toggle\n" +
        "  perch cursor-wrap | auto-hide-cursor | spotlight  on | off | toggle\n" +
        "  perch always-on-top on | off | toggle       (on pins the front window, off unpins every window)\n" +
        "  perch workspace run \"Morning setup\"       (or --name / --id)\n" +
        "  perch spotlight show             perch mouse-jump show\n" +
        "  perch zoom show                  perch draw show\n" +
        "  perch break start [--minutes 5]  perch break stop\n" +
        "  perch perch pause | resume | toggle\n" +
        "  perch set <setting> <value>      perch get <setting>\n" +
        "  perch action <id>                perch macro <name>\n" +
        "  perch state | commands | ping\n\n" +
        "  --json    print the raw reply          --launch    start Perch first if it is not running\n";

    public static async Task<int> RunAsync(string[] args, TextWriter output, TextWriter error, AutomationCliOptions options, HttpMessageHandler? handler = null)
    {
        var json = args.Contains("--json");
        var launch = args.Contains("--launch");
        var words = args.Where(a => a != "--json" && a != "--launch").ToArray();
        if (words.Length == 0 || words[0] is "help" or "--help" or "-h" or "/?") { error.Write(UsageText); return Usage; }

        var verb = words[0].ToLowerInvariant();
        using var http = handler == null ? new HttpClient() : new HttpClient(handler, disposeHandler: false);
        http.Timeout = TimeSpan.FromSeconds(10);

        AutomationInvocation? invocation = null;
        if (verb is not ("ping" or "state" or "commands"))
        {
            invocation = Automation.FromArguments(words);
            if (invocation == null) { error.WriteLine("perch: I did not understand that. Try: perch keep-awake on --minutes 30"); error.Write(UsageText); return Usage; }
            if (Automation.Problem(invocation) is { } problem) { error.WriteLine("perch: " + problem); return Usage; }
        }

        var link = await Connect(http, options, launch).ConfigureAwait(false);
        if (link == null) { error.WriteLine("perch: Perch is not running" + (launch ? " and could not be started." : ". Start it, or use --launch.")); return NotRunning; }
        var (baseUri, token) = link.Value;

        try
        {
            switch (verb)
            {
                case "ping":
                {
                    var (status, body) = await Send(http, HttpMethod.Get, baseUri + "/ping", null, null).ConfigureAwait(false);
                    if (status != 200) { error.WriteLine("perch: Perch did not answer properly."); return Failed; }
                    if (json) { output.WriteLine(body); return Ok; }
                    var node = JsonNode.Parse(body);
                    output.WriteLine($"{node?["app"]} {node?["version"]} ({node?["platform"]})");
                    return Ok;
                }
                case "state":
                case "commands":
                {
                    var path = verb == "state" ? "/v1/state" : "/v1/commands";
                    var (status, body) = await SendAuthed(http, options, baseUri, token, HttpMethod.Get, path, null).ConfigureAwait(false);
                    if (status == 401) { error.WriteLine("perch: Perch did not accept the token (it may have restarted). Try again."); return NotAuthorised; }
                    if (status != 200) { error.WriteLine("perch: " + ErrorOf(body)); return Failed; }
                    if (json || verb == "state") { output.WriteLine(json ? body : Pretty(body)); return Ok; }
                    foreach (var c in (JsonNode.Parse(body) as JsonArray) ?? new JsonArray())
                        output.WriteLine($"{c?["id"],-24} {c?["safety"],-8} {c?["summary"]}");
                    return Ok;
                }
            }

            var payload = new JsonObject { ["command"] = invocation!.Command, ["args"] = new JsonObject(invocation.Args.Select(kv => KeyValuePair.Create(kv.Key, kv.Value?.DeepClone())).ToArray()) }.ToJsonString();
            var (code, reply) = await SendAuthed(http, options, baseUri, token, HttpMethod.Post, "/v1/command", payload).ConfigureAwait(false);
            if (json) { output.WriteLine(reply); return code == 200 ? Ok : code == 401 ? NotAuthorised : Failed; }
            if (code == 401) { error.WriteLine("perch: Perch did not accept the token (it may have restarted). Try again."); return NotAuthorised; }
            if (code != 200) { error.WriteLine("perch: " + ErrorOf(reply)); return Failed; }
            var ok = JsonNode.Parse(reply);
            if (invocation.Command == "setting.get" && ok?["value"] is { } value) output.WriteLine(ValueText(value));
            else output.WriteLine(ok?["message"]?.GetValue<string>() ?? "Done.");
            return Ok;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or IOException)
        {
            error.WriteLine("perch: could not talk to Perch: " + e.Message);
            return NotRunning;
        }
    }

    /// <summary>
    /// Where Perch.exe is, for --launch. The tool lives in the <c>cli</c> folder inside Perch's install folder (it cannot sit beside Perch.exe: Windows
    /// file names are not case sensitive, so perch.exe would replace Perch.exe), so Perch.exe is one folder up. If it is not there, the program the
    /// perch:// protocol runs is used (<paramref name="protocolCommand"/>, the text of its registry command, for example <c>"C:\...\Perch.exe" --link "%1"</c>).
    /// Never returns the tool itself.
    /// </summary>
    public static string? FindPerchExe(string toolFolder, string? protocolCommand, Func<string, bool> exists)
    {
        var self = Path.GetFullPath(Path.Combine(toolFolder, "perch.exe"));
        bool IsSelf(string path) => string.Equals(Path.GetFullPath(path), self, StringComparison.OrdinalIgnoreCase);
        var sibling = Path.GetFullPath(Path.Combine(toolFolder, "..", "Perch.exe"));
        if (!IsSelf(sibling) && exists(sibling)) return sibling;
        var fromProtocol = ExeOfCommand(protocolCommand);
        if (fromProtocol != null && !IsSelf(fromProtocol) && exists(fromProtocol)) return fromProtocol;
        return null;
    }

    /// <summary>The program in a registry command line: the quoted path, or the first word.</summary>
    public static string? ExeOfCommand(string? command)
    {
        if (string.IsNullOrWhiteSpace(command)) return null;
        var c = command.Trim();
        if (c[0] == '"') { var end = c.IndexOf('"', 1); return end > 1 ? c[1..end] : null; }
        var space = c.IndexOf(' ');
        return space > 0 ? c[..space] : c;
    }

    /// <summary>A value as one line of text: text as it is, true and false, numbers without a trailing .0.</summary>
    public static string ValueText(JsonNode value)
    {
        if (value is JsonValue v)
        {
            if (v.TryGetValue<string>(out var s)) return s;
            if (v.TryGetValue<bool>(out var b)) return b ? "true" : "false";
            if (v.TryGetValue<double>(out var n)) return n.ToString("R", CultureInfo.InvariantCulture);
        }
        return value.ToJsonString();
    }

    private static string Pretty(string body) =>
        JsonNode.Parse(body)?.ToJsonString(new System.Text.Json.JsonSerializerOptions { WriteIndented = true }) ?? body;

    private static string ErrorOf(string body)
    {
        try { return JsonNode.Parse(body)?["error"]?.GetValue<string>() ?? "That did not work."; }
        catch (Exception) { return "That did not work."; }
    }

    // ---- reaching Perch

    private static async Task<(string BaseUri, string Token)?> Connect(HttpClient http, AutomationCliOptions options, bool launch)
    {
        var found = await TryConnect(http, options).ConfigureAwait(false);
        if (found != null || !launch || options.Launch == null) return found;
        if (!options.Launch()) return null;
        var deadline = DateTime.UtcNow + (options.LaunchWait ?? TimeSpan.FromSeconds(10));
        while (DateTime.UtcNow < deadline)
        {
            await Task.Delay(250).ConfigureAwait(false);
            found = await TryConnect(http, options).ConfigureAwait(false);
            if (found != null) return found;
        }
        return null;
    }

    private static async Task<(string BaseUri, string Token)?> TryConnect(HttpClient http, AutomationCliOptions options)
    {
        var d = AutomationFiles.ReadDiscovery(options.DataDir);
        if (d == null) return null;
        var alive = options.ProcessAlive ?? DefaultAlive;
        if (d.Value.Pid > 0 && !alive(d.Value.Pid)) return null;              // a file left behind by a Perch that is gone
        var baseUri = $"http://127.0.0.1:{d.Value.Port}";
        try
        {
            var (status, _) = await Send(http, HttpMethod.Get, baseUri + "/ping", null, null).ConfigureAwait(false);
            return status == 200 ? (baseUri, d.Value.Token) : null;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { return null; }
    }

    private static bool DefaultAlive(int pid)
    {
        try { using var p = Process.GetProcessById(pid); return !p.HasExited; }
        catch (Exception) { return false; }
    }

    /// <summary>Send with the token. A 401 means Perch restarted with a new token: read automation.json again and try once more.</summary>
    private static async Task<(int Status, string Body)> SendAuthed(HttpClient http, AutomationCliOptions options, string baseUri, string token, HttpMethod method, string path, string? body)
    {
        var result = await Send(http, method, baseUri + path, token, body).ConfigureAwait(false);
        if (result.Status != 401) return result;
        var fresh = AutomationFiles.ReadDiscovery(options.DataDir);
        if (fresh == null) return result;
        return await Send(http, method, $"http://127.0.0.1:{fresh.Value.Port}{path}", fresh.Value.Token, body).ConfigureAwait(false);
    }

    private static async Task<(int Status, string Body)> Send(HttpClient http, HttpMethod method, string url, string? token, string? body)
    {
        using var request = new HttpRequestMessage(method, url);
        if (token != null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        if (body != null) request.Content = new StringContent(body, Encoding.UTF8, "application/json");
        using var response = await http.SendAsync(request).ConfigureAwait(false);
        return ((int)response.StatusCode, await response.Content.ReadAsStringAsync().ConfigureAwait(false));
    }
}
