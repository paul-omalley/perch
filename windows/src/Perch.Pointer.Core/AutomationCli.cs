using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core;

/// <summary>What the perch tool needs from its surroundings, so the whole tool can be tested against a real server in a test run.</summary>
public sealed record AutomationCliOptions(string DataDir, Func<bool>? Launch = null, TimeSpan? LaunchWait = null, Func<int, bool>? ProcessAlive = null,
    Func<bool>? Interactive = null, Func<bool>? StderrIsTty = null, Func<string?>? ReadLine = null, Func<string, string?>? Env = null, string? ToolVersion = null,
    Func<string, string>? ReadFile = null, Func<string>? ReadStdin = null, Action<string, string>? WriteFile = null,
    Func<string, bool>? RemoveFile = null, TextReader? Input = null);

/// <summary>
/// The perch command-line tool: <c>perch keep-awake on --minutes 30</c>, <c>perch set scroll.direction natural</c>, <c>perch get scroll.smooth</c>,
/// <c>perch action snapLeft</c>, <c>perch state</c>, and since API v2 the noun-verb commands (<c>perch doctor</c>, <c>perch job wait</c>, <c>perch events</c>). Exit codes: 0 ok, 1 failed, 2 bad usage,
/// 3 Perch is not running, 4 not authorised, 5 to 13 as in docs/cli-api-v2.md section 3.4.
/// </summary>
public static class AutomationCli
{
    public const int Ok = 0, Failed = 1, Usage = 2, NotRunning = 3, NotAuthorised = 4;

    /// <summary>The short usage (the old text). The full help is generated from the command table: <c>perch --help</c>, <c>perch help &lt;command&gt;</c>.</summary>
    public static string UsageText => Cli.Help.Global(Cli.CliTable.Default());

    /// <summary>Run the tool. All the work is in <see cref="Cli.CliRun"/>; this keeps the signature the tool and the tests have always used.</summary>
    public static Task<int> RunAsync(string[] args, TextWriter output, TextWriter error, AutomationCliOptions options, HttpMessageHandler? handler = null, CancellationToken ct = default) =>
        new Cli.CliRun(output, error, options, handler, ct).RunAsync(args);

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
}
