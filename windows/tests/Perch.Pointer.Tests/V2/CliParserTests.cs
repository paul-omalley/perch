using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Cli;
using Xunit;

namespace Perch.Pointer.Tests.V2;

public class CliParserTests
{
    private static readonly CliTable Table = CliTable.Default();
    private static ParsedCommand P(params string[] args) => Parser.Parse(args, Table);

    [Fact]
    public void LegacyFormsParseAsTheyAlwaysDid()
    {
        var p = P("keep-awake", "on", "--minutes", "30");
        Assert.Equal("keep-awake on", p.Command!.Name); Assert.True(p.Command.Legacy); Assert.Null(p.Error);
        Assert.Equal("30", p.Options["minutes"]!.GetValue<string>());
        var eq = P("keep-awake", "on", "--minutes=45");
        Assert.Equal("45", eq.Options["minutes"]!.GetValue<string>());
        var set = P("set", "scroll.direction", "natural");
        Assert.Equal("set", set.Command!.Name); Assert.Equal("natural", set.Positionals["value"]);
        Assert.Equal("Morning setup", P("macro", "Morning", "setup").Positionals["name"]);
        var ws = P("workspace", "run", "Morning", "setup");
        Assert.Equal("workspace run", ws.Command!.Name); Assert.Equal("Morning setup", ws.Positionals["name"]);
        Assert.Equal("30", P("workspace", "run", "--name", "X").Options["name"]!.GetValue<string>() == "X" ? "30" : "no");
        Assert.Equal("action", P("action", "snapLeft").Command!.Name);
        Assert.Equal("5", P("break", "start", "--minutes", "5").Options["minutes"]!.GetValue<string>());
    }

    [Fact]
    public void EveryLegacyToggleIdIsReachable()
    {
        foreach (var info in Automation.Commands.Where(c => c.Id is not ("setting.get" or "setting.set" or "action.run" or "macro.run" or "workspace.run")))
        {
            var parts = info.Id.Split('.');
            var p = info.Id == "teleprompter.speed" ? P(parts[0], parts[1], "--wpm", "150") : info.Id is "audio.output" or "audio.input" ? P(parts[0], parts[1], "Speakers") : P(parts[0], parts[1]);
            Assert.Null(p.Error); Assert.Equal(info.Id, p.Command!.Request!.RpcCommand);
        }
    }

    [Fact]
    public void ASingleArgumentWithSeveralWordsIsSplitLikeAShell()
    {
        var p = P("focus-dim toggle");
        Assert.Equal("focus-dim toggle", p.Command!.Name);
        Assert.Equal(new[] { "macro", "Morning setup" }, Parser.ShellSplit("macro \"Morning setup\""));
    }

    [Fact]
    public void GlobalFlagsComeBeforeOrAfterTheCommandWords()
    {
        foreach (var args in new[] { new[] { "--json", "--timeout", "5s", "job", "list" }, new[] { "job", "list", "--json", "--timeout=5s" }, new[] { "job", "--timeout", "5", "list", "--json" } })
        {
            var p = P(args);
            Assert.Equal("job list", p.Command!.Name);
            Assert.True(p.Flags.Json); Assert.Equal(TimeSpan.FromSeconds(5), p.Flags.Timeout);
        }
        var all = P("--quiet", "--yes", "--wait", "--envelope", "--fuzzy", "--exact", "--lenient", "--no-color", "--launch", "--port", "1234", "--host-file", "/x/automation.json", "-q", "ping");
        Assert.True(all.Flags.Quiet && all.Flags.Yes && all.Flags.Wait && all.Flags.Envelope && all.Flags.Fuzzy && all.Flags.Exact && all.Flags.Lenient && all.Flags.NoColor && all.Flags.Launch);
        Assert.Equal(1234, all.Flags.Port); Assert.Equal("/x/automation.json", all.Flags.HostFile);
    }

    [Fact]
    public void ShortFlags()
    {
        var p = P("-q", "-y", "-w", "ping");
        Assert.True(p.Flags.Quiet && p.Flags.Yes && p.Flags.Wait);
        Assert.True(P("-h").Flags.Help); Assert.True(P("-V").Flags.Version); Assert.True(P("--version").Flags.Version);
    }

    [Fact]
    public void ABadTimeoutOrPortIsAUsageError()
    {
        Assert.NotNull(P("--timeout", "soon", "ping").Error);
        Assert.NotNull(P("--port", "99999", "ping").Error);
        Assert.NotNull(P("--timeout").Error);
    }

    [Fact]
    public void UnknownOptionsOnNewCommandsFailAtOnceWithADidYouMean()
    {
        var p = P("events", "--coutn", "3");
        Assert.NotNull(p.Error);
        Assert.Contains("unknown option --coutn", p.Error!.Message);
        Assert.Contains("did you mean --count?", p.Error.Message);
        Assert.Equal("events", p.Error.Usage!.Name);
    }

    [Fact]
    public void UnknownOptionsOnTheOldFormsWarnAndAreDropped()
    {
        var p = P("keep-awake", "on", "--minuts", "30");
        Assert.Null(p.Error);
        Assert.Contains("--minuts", Assert.Single(p.Warnings));
        Assert.Equal("keep-awake on", p.Command!.Name);
        Assert.Contains("did you mean --minutes?", p.Warnings[0]);
        Assert.False(p.Options.ContainsKey("minuts"));
        var extra = P("focus-dim", "toggle", "now");
        Assert.Null(extra.Error); Assert.Contains("ignoring the extra word", Assert.Single(extra.Warnings));
        var lenient = P("events", "--lenient", "--bogus");
        Assert.Null(lenient.Error); Assert.Empty(lenient.Warnings);                   // --lenient is silent
        var quiet = P("keep-awake", "on", "--minuts", "3", "--lenient");
        Assert.Null(quiet.Error); Assert.Empty(quiet.Warnings);
    }

    [Fact]
    public void TypedOptionsAreConvertedAndChecked()
    {
        var ok = P("events", "--count", "3", "--since", "10", "--filter", "job.updated,device.*");
        Assert.Null(ok.Error);
        Assert.Equal(3, ok.Options["count"]!.GetValue<long>()); Assert.Equal(10, ok.Options["since"]!.GetValue<long>());
        Assert.Contains("--count is a whole number", P("events", "--count", "x").Error!.Message);
        Assert.Contains("--count must be at least 1", P("events", "--count", "0").Error!.Message);
        Assert.NotNull(P("job", "list", "--state", "sleeping").Error);
        Assert.Equal("running", P("job", "list", "--state", "running").Options["state"]!.GetValue<string>());
        Assert.Contains("Did you mean running?", P("job", "list", "--state", "runing").Error!.Message);
        Assert.Contains("needs a value", P("events", "--count").Error!.Message);
    }

    [Fact]
    public void BoolAndDurationConversions()
    {
        var bo = new CliOption("x", "bool"); var du = new CliOption("x", "duration");
        foreach (var t in new[] { "true", "on", "yes", "1" }) Assert.True(Parser.Convert(bo, t).Value!.GetValue<bool>());
        foreach (var t in new[] { "false", "off", "no", "0" }) Assert.False(Parser.Convert(bo, t).Value!.GetValue<bool>());
        Assert.NotNull(Parser.Convert(bo, "maybe").Error);
        Assert.Equal(30000, Parser.Convert(du, "30").Value!.GetValue<long>());
        Assert.Equal(30000, Parser.Convert(du, "30s").Value!.GetValue<long>());
        Assert.Equal(120000, Parser.Convert(du, "2m").Value!.GetValue<long>());
        Assert.Equal(500, Parser.Convert(du, "500ms").Value!.GetValue<long>());
        Assert.NotNull(Parser.Convert(du, "soon").Error); Assert.NotNull(Parser.Convert(du, "-5").Error);
    }

    [Fact]
    public void MissingAndExtraPositionals()
    {
        var missing = P("job", "show");
        Assert.Equal("missing <id>.", missing.Error!.Message); Assert.Equal("job show", missing.Error.Usage!.Name); Assert.Equal("perch job show [options] <id>", Help.UsageLine(missing.Error.Usage));
        var extra = P("job", "show", "j_1", "j_2");
        Assert.Contains("unexpected argument", extra.Error!.Message);
        Assert.NotNull(P("completion").Error);
        Assert.Contains("one of bash, zsh, fish", P("completion", "tcsh").Error!.Message);
        Assert.Equal("powershell", P("completion", "powershell").Positionals["shell"]);
        Assert.Contains("one of bash, zsh, fish, powershell", P("completion", "PowerShell").Error!.Message);
    }

    [Fact]
    public void DoubleDashEndsFlags()
    {
        var p = P("macro", "--", "--weird", "name");
        Assert.Null(p.Error); Assert.Equal("--weird name", p.Positionals["name"]);
    }

    [Fact]
    public void UnknownCommandsSuggestTheClosest()
    {
        var p = P("keepawake", "on");
        Assert.Contains("unknown command \"keepawake\"", p.Error!.Message);
        Assert.Equal("keep-awake", p.Error.Suggestion);
        var sub = P("job", "shwo", "x");
        Assert.Contains("did you mean job show?", sub.Error!.Message);
        Assert.Equal("job", sub.Words[0]);
    }

    [Fact]
    public void GroupsAndBareArgvHaveNoCommandButNoError()
    {
        Assert.Null(P().Command); Assert.Null(P().Error);
        var g = P("job");
        Assert.Null(g.Command); Assert.Equal("job needs a command.", g.Error!.Message); Assert.Equal(new[] { "job" }, g.Words);
        var h = P("workspace", "--help");
        Assert.Null(h.Command); Assert.True(h.Flags.Help); Assert.Equal(new[] { "workspace" }, h.Words);
    }

    [Fact]
    public void OptionsMayBeBetweenTheCommandWords()
    {
        var p = P("keep-awake", "--minutes", "10", "on");
        Assert.Null(p.Error); Assert.Equal("keep-awake on", p.Command!.Name); Assert.Equal("10", p.Options["minutes"]!.GetValue<string>());
        var j = P("--timeout", "5", "job", "--json", "list");
        Assert.Equal("job list", j.Command!.Name);
    }

    [Fact]
    public void WorkspaceRunKeepsItsOldNameAndIdOptionsThoughTheSharedTableDoesNotListThem()
    {
        var byName = P("workspace", "run", "--name", "Morning setup");
        Assert.Null(byName.Error); Assert.Equal("Morning setup", byName.Options["name"]!.GetValue<string>());
        var byId = P("workspace", "run", "--id", "3F2A");
        Assert.Null(byId.Error);
        Assert.NotNull(P("workspace", "run").Error);                                   // neither the words nor an option
        Assert.DoesNotContain("--name", Help.ForCommand(Table, Table.Find(new[] { "workspace", "run" })!));
    }

    [Fact]
    public void DryRunOnACommandThatCannotPreviewIsAUsageError() =>
        Assert.Contains("--dry-run", P("job", "list", "--dry-run").Error!.Message);
}

public class CliHelpTests
{
    private static readonly CliTable Table = CliTable.Default();

    private static async Task<(int Code, string Out, string Err)> Run(params string[] args)
    {
        var o = new StringWriter(); var e = new StringWriter();
        var code = await AutomationCli.RunAsync(args, o, e, new AutomationCliOptions(Path.Combine(Path.GetTempPath(), "perch-nothing-" + Guid.NewGuid().ToString("N"))));
        return (code, o.ToString(), e.ToString());
    }

    [Fact]
    public async Task BareAndHelpPrintToStdoutAndExitZero()
    {
        foreach (var args in new[] { Array.Empty<string>(), new[] { "--help" }, new[] { "-h" }, new[] { "help" } })
        {
            var (code, output, err) = await Run(args);
            Assert.Equal(0, code); Assert.Equal("", err);
            Assert.StartsWith("perch: control a running Perch from a terminal", output);
            Assert.Contains("perch help <command or topic>", output);
        }
    }

    [Fact]
    public async Task HelpWorksAtEveryLevelWithoutAConnection()
    {
        foreach (var c in Table.Commands)
        {
            var viaFlag = await Run(c.Path.Append("--help").ToArray());
            if (c.Path.Count == 1 && Help.Topic(c.Path[0]) != null) { Assert.Equal(0, (await Run("help", c.Path[0])).Code); continue; }      // a word that is both a topic and a command: `perch help profile` is the topic, `perch profile --help` the command
            var viaHelp = await Run(new[] { "help" }.Concat(c.Path).ToArray());
            Assert.Equal(0, viaFlag.Code); Assert.Equal("", viaFlag.Err); Assert.Equal(0, viaHelp.Code);
            Assert.Equal(viaFlag.Out, viaHelp.Out);
            Assert.Contains("perch " + c.Name, viaFlag.Out);
            Assert.Contains("Usage:", viaFlag.Out);
        }
    }

    [Fact]
    public void HelpIsPlainTextAtEightyColumnsWithoutEmDashes()
    {
        var texts = new List<string> { Help.Global(Table) };
        texts.AddRange(Help.TopicNames.Select(t => Help.Topic(t)!));
        foreach (var c in Table.Commands) texts.Add(Table.HasChildren(c.Path) && c.Request == null ? Help.ForGroup(Table, c.Path) : Help.ForCommand(Table, c));
        foreach (var t in texts)
        {
            Assert.False(t.Contains((char)0x2014) || t.Contains((char)0x2013) || t.Contains((char)27));
            foreach (var line in t.Split('\n')) Assert.True(line.Length <= 80 || line.StartsWith("Also: "), $"over 80 columns: {line}");   // the Mac renderer does not wrap the "Also:" line
        }
    }

    [Fact]
    public void EveryCommandHasASummaryUnderEightyCharactersAndNoFullStop()
    {
        foreach (var c in Table.Commands)
        {
            Assert.False(string.IsNullOrWhiteSpace(c.Summary), c.Name);
            Assert.True(c.Summary.Length <= 80, c.Name);
            Assert.False(c.Summary.EndsWith('.'), c.Name + ": " + c.Summary);
        }
    }

    [Fact]
    public void TheEmbeddedCoreTableMatchesTheCommandSchemaShape()
    {
        var schema = JsonNode.Parse(File.ReadAllText(Path.Combine(RepoRoot(), "docs", "schemas", "cli-command.schema.json")))!;
        var allowed = schema["properties"]!.AsObject().Select(kv => kv.Key).ToHashSet();
        var asm = typeof(CliTable).Assembly;
        using var s = asm.GetManifestResourceStream("cli/core.json")!;
        var arr = JsonNode.Parse(new StreamReader(s).ReadToEnd())!.AsArray();
        Assert.NotEmpty(arr);
        foreach (var n in arr.OfType<JsonObject>())
        {
            foreach (var kv in n) Assert.Contains(kv.Key, allowed);
            foreach (var req in schema["required"]!.AsArray()) Assert.NotNull(n[req!.GetValue<string>()]);
            Assert.Matches("^[a-z][a-z0-9-]*$", n["path"]![0]!.GetValue<string>());
        }
    }

    internal static string RepoRoot()
    {
        var dir = AppContext.BaseDirectory;
        while (dir != null && !File.Exists(Path.Combine(dir, "docs", "cli-api-v2.md"))) dir = Path.GetDirectoryName(dir);
        return dir ?? throw new InvalidOperationException("The repository root (docs/cli-api-v2.md) was not found above " + AppContext.BaseDirectory);
    }

    [Fact]
    public async Task ATopicPrintsAndAnUnknownOneIsAUsageError()
    {
        var (code, output, _) = await Run("help", "exit-codes");
        Assert.Equal(0, code);
        foreach (var n in Enumerable.Range(0, 14)) Assert.Contains($"{n,2} ", output);
        Assert.Equal(0, (await Run("help", "tiers")).Code);
        Assert.Contains("no profile switching", (await Run("help", "profile")).Out);
        Assert.Equal(2, (await Run("help", "no-such-thing")).Code);
    }

    [Fact]
    public async Task UsageErrorsGoToStderrWithTheUsageLineAndExitTwo()
    {
        var (code, output, err) = await Run("job", "show");
        Assert.Equal(2, code); Assert.Equal("", output);
        Assert.Contains("perch: missing <id>.", err); Assert.Contains("usage: perch job show [options] <id>", err);
        var (code2, _, err2) = await Run("events", "--coutn", "3");
        Assert.Equal(2, code2); Assert.Contains("did you mean --count?", err2); Assert.Contains("usage: perch events [options]", err2);
    }

    [Fact]
    public async Task CommandHelpShowsTierPlatformAndExitCodes()
    {
        var (_, output, _) = await Run("action", "--help");
        Assert.Contains("[guarded]", output);
        Assert.Contains("Exit codes:", output); Assert.Contains("Examples:", output);
        Assert.Contains("perch action snapLeft", output);
    }

    [Fact]
    public async Task SchemaPrintsTheCommandTreeWithoutAConnection()
    {
        var (code, output, _) = await Run("schema");
        Assert.Equal(0, code);
        var doc = JsonNode.Parse(output)!;
        Assert.Equal("2.0", doc["apiVersion"]!.GetValue<string>());
        Assert.Contains(doc["commands"]!.AsArray(), c => c!["path"]!.AsArray().Select(x => x!.GetValue<string>()).SequenceEqual(new[] { "job", "wait" }));
    }

    [Theory] [InlineData("bash", "complete -F _perch perch")] [InlineData("zsh", "compdef _perch perch")] [InlineData("fish", "complete -c perch")] [InlineData("powershell", "Register-ArgumentCompleter")]
    public async Task CompletionScriptsAreGeneratedFromTheTable(string shell, string marker)
    {
        var (code, output, _) = await Run("completion", shell);
        Assert.Equal(0, code); Assert.Contains(marker, output);
        Assert.Contains("keep-awake", output); Assert.Contains(shell == "fish" ? "-l minutes" : "--minutes", output); Assert.Contains("workspace", output);
        Assert.Contains("running", output);                       // the enum values of job list --state
    }

    [Fact]
    public async Task ANotRunningPerchIsExitThreeForEveryCommandThatNeedsIt()
    {
        foreach (var args in new[] { new[] { "ping" }, new[] { "state" }, new[] { "job", "list" }, new[] { "keep-awake", "on" }, new[] { "capabilities" } })
        {
            var (code, _, err) = await Run(args);
            Assert.Equal(3, code); Assert.Contains("not running", err);
        }
        var (vcode, vout, _) = await Run("version");
        Assert.Equal(0, vcode); Assert.Contains("(api 2.0), Perch is not running", vout);
    }

    [Fact]
    public async Task TheOldFormsAreCheckedByPerchNotByTheTool()
    {
        // A bad value is sent and Perch says no (exit 5), so the rules live in one place; with no Perch it is simply exit 3.
        Assert.Equal(3, (await Run("keep-awake", "on", "--minutes", "0")).Code);
        Assert.Equal(2, (await Run("set", "scroll.direction")).Code);                // a missing word is still the tool's to say
    }
}
