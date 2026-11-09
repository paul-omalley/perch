using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// Diagnostics area: <c>GET /v2/doctor</c> and the server checks of contract section 11.1. The first checks live here; every other module adds its own
/// with <c>b.DoctorChecks(...)</c>, and the doctor merges them. Checks that do not apply to this platform are <c>skip</c>, so the output is the same shape on both.
/// Doctor never asks for a permission and never changes anything.
/// </summary>
public sealed class DiagnosticsModule : IAutomationModule
{
    public string Id => "diagnostics";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(true));
        b.Get("/v2/doctor", Doctor, "Health checks run by Perch", query: new[] { "check" });
        b.Get("/v2/log", Log, "The tail of Perch's own log, with secrets taken out", query: new[] { "lines", "grep" });
        b.DoctorChecks(BaseChecks, -100);
        b.DoctorChecks(StaleFile, 100);
        // The checks that read facts from the app (docs/cli-api-v2.md section 9.1), after config.staleAutomationFile; each is skip ("Could not tell.") when the app does not know.
        var more = new (string Id, Func<DoctorContext, DoctorCheck> Run)[]
        {
            ("token.file", DiagnosticsMoreChecks.TokenFile), ("engine.eventTap", DiagnosticsMoreChecks.EventTap), ("device.access", DiagnosticsMoreChecks.DeviceAccess),
            ("display.layout", DiagnosticsMoreChecks.DisplayLayout), ("sync.reachable", DiagnosticsMoreChecks.SyncReachable), ("backup.folder", DiagnosticsMoreChecks.BackupFolder),
            ("disk.logs", DiagnosticsMoreChecks.DiskLogs),
        };
        var order = 101;
        foreach (var (id, run) in more) b.DoctorChecks(d => Task.FromResult<IEnumerable<DoctorCheck>>(new[] { run(d) }), order++, new[] { id });
    }

    /// <summary>Whether a check id is one the caller asked for with <c>?check=</c>: the id itself, or a prefix before a dot (<c>perm</c> is every <c>perm.*</c>).</summary>
    public static bool Wanted(IReadOnlyCollection<string> wanted, string id) => wanted.Count == 0 || wanted.Any(w => id == w || id.StartsWith(w + ".", StringComparison.Ordinal));

    private static async Task<RouteResult> Doctor(RouteContext ctx)
    {
        var wanted = (ctx.Q("check") ?? "").Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        var dctx = new DoctorContext(ctx.Host, ctx.S);
        var checks = new List<DoctorCheck>();
        var known = new List<string>();
        foreach (var (run, area, _) in ctx.S.Catalog.DoctorChecks.Select((c, i) => (c, i)).OrderBy(x => x.c.Order).ThenBy(x => x.i).Select(x => x.c))
        {
            // a runner that declared its ids is not run when none of them was asked for (the sync check opens a connection)
            if (wanted.Length > 0 && ctx.S.Catalog.DoctorCheckIds.TryGetValue(run, out var ids))
            {
                known.AddRange(ids);
                if (!ids.Any(id => Wanted(wanted, id))) continue;
            }
            try { checks.AddRange(await run(dctx).ConfigureAwait(false)); }
            catch (Exception e) { checks.Add(DoctorCheck.Warn($"{area}.checks", "Checks of " + area, "Some checks could not run: " + e.GetType().Name)); }
        }
        if (wanted.Length > 0)
        {
            known.AddRange(checks.Select(c => c.Id));
            if (wanted.FirstOrDefault(w => !known.Any(id => id == w || id.StartsWith(w + ".", StringComparison.Ordinal))) is { } unknown)
                return RouteResult.Fail(Failure.NotFound("check", unknown, hint: "perch doctor lists the check ids."));
            checks = checks.Where(c => Wanted(wanted, c.Id)).ToList();
        }
        return RouteResult.Ok(Render(checks));
    }

    private const int MaxLogLines = 1000;
    /// <summary>How far back the host is asked to read (the filter and the tail work on this much).</summary>
    private const int LogWindow = 5000;

    /// <summary><c>GET /v2/log</c>: the last lines of the app's own log, with secrets taken out (<see cref="SecretFilter"/>).</summary>
    private static Task<RouteResult> Log(RouteContext ctx)
    {
        var lines = 100;
        if (ctx.Q("lines") is { } l)
        {
            if (!int.TryParse(l, System.Globalization.NumberStyles.Integer, System.Globalization.CultureInfo.InvariantCulture, out var n) || n < 1 || n > MaxLogLines)
                return RouteResult.Fail(Failure.Invalid($"lines is a whole number from 1 to {MaxLogLines}.", "out-of-range", member: "lines"));
            lines = n;
        }
        var grep = (ctx.Q("grep") ?? "").Trim();
        if (ctx.Host is not IDiagnosticsFacts facts)
            return RouteResult.Fail(Failure.Unsupported("log", ctx.Host.Platform, "This build cannot read its own log."));
        if (facts.LogLines(LogWindow) is not { } raw)
            return RouteResult.Fail(new Failure(ErrorCode.NotFound, "There is no log yet.", new JsonObject { ["kind"] = "log", ["ref"] = facts.LogPath() ?? "" }, "Perch writes its log as it runs."));
        var token = ctx.S.TokenProvider?.Invoke();
        var known = token == null ? Array.Empty<string>() : new[] { token };
        var redactions = 0;
        var kept = new List<string>();
        foreach (var line in raw)
        {
            var r = SecretFilter.Redact(line, known);
            if (grep.Length > 0 && r.Text.IndexOf(grep, StringComparison.OrdinalIgnoreCase) < 0) continue;
            redactions += r.Redactions;
            kept.Add(r.Text);
        }
        var tail = kept.Skip(Math.Max(kept.Count - lines, 0)).ToList();
        var o = new JsonObject { ["lines"] = new JsonArray(tail.Select(t => (JsonNode?)JsonValue.Create(t)).ToArray()), ["total"] = kept.Count, ["redactions"] = redactions };
        if (facts.LogPath() is { } path) o["path"] = path;
        return RouteResult.Ok(o);
    }

    public static JsonObject Render(IEnumerable<DoctorCheck> checks, string origin = "server")
    {
        var list = checks.ToList();
        int Count(string s) => list.Count(c => c.Status == s);
        return new JsonObject
        {
            ["healthy"] = Count("fail") == 0,
            ["summary"] = new JsonObject { ["pass"] = Count("pass"), ["warn"] = Count("warn"), ["fail"] = Count("fail"), ["skip"] = Count("skip") },
            ["checks"] = new JsonArray(list.Select(c => (JsonNode?)c.ToJson(origin)).ToArray()),
        };
    }

    /// <summary>The same ids, order and wording as the Mac app's server checks (the Mac ones that cannot apply here are <c>skip</c>, as these are there).</summary>
    private static Task<IEnumerable<DoctorCheck>> BaseChecks(DoctorContext d)
    {
        var host = d.Host; var f = host.Facts(); var sw = host.Switches;
        var win = host.Platform == "windows";
        var list = new List<DoctorCheck>();

        if (!sw.Enabled) list.Add(DoctorCheck.Warn("automation.switches", "Automation switches", "Allow automation is off (shortcuts and links are refused).", new DoctorRemediation("Turn it on in Settings, Automation.", null, "perch:Automation")));
        else if (sw.LinksRunAny) list.Add(DoctorCheck.Warn("automation.switches", "Automation switches", "Let links run any command is on: a web link can run guarded commands.", new DoctorRemediation("Turn it off in Settings, Automation unless you need it.", null, "perch:Automation")));
        else list.Add(DoctorCheck.Pass("automation.switches", "Automation switches", sw.LinksEnabled ? "Automation and safe links are on." : "Automation is on; links are off."));

        foreach (var (id, title) in new[] { ("perm.accessibility", "Accessibility"), ("perm.inputMonitoring", "Input Monitoring"), ("perm.screenRecording", "Screen Recording") })
            list.Add(DoctorCheck.Skip(id, title, "Not applicable on this platform."));

        if (win)
        {
            list.Add(f.Elevated switch
            {
                true => DoctorCheck.Pass("win.elevation", "Elevation", "Perch is running elevated (as administrator), so it can move elevated windows."),
                false => DoctorCheck.Pass("win.elevation", "Elevation", "Perch is not elevated. An elevated window (one run as administrator) cannot be moved or controlled by an unelevated Perch."),
                _ => DoctorCheck.Skip("win.elevation", "Elevation", "Could not tell."),
            });
            list.Add(f.LogiOptionsRunning switch
            {
                true => DoctorCheck.Warn("win.logiOptions", "Logi Options+", "Logi Options+ is running. It manages the same Logitech buttons, so button presses may do two things and settings may be overwritten.", new DoctorRemediation("Quit Logi Options+ to let Perch run the buttons.")),
                false => DoctorCheck.Pass("win.logiOptions", "Logi Options+", "Logi Options+ is not running."),
                _ => DoctorCheck.Skip("win.logiOptions", "Logi Options+", "Could not tell."),
            });
            list.Add(f.MouseAssistantRunning switch
            {
                true => DoctorCheck.Warn("win.mouseAssistant", "ELECOM Mouse Assistant", "The ELECOM Mouse Assistant is running. Perch needs its service for ELECOM route devices, but a running window can fight over the same buttons.", new DoctorRemediation("Quit the Mouse Assistant window (leave its service alone).")),
                false => DoctorCheck.Pass("win.mouseAssistant", "ELECOM Mouse Assistant", "The Mouse Assistant is not running."),
                _ => DoctorCheck.Skip("win.mouseAssistant", "ELECOM Mouse Assistant", "Could not tell."),
            });
        }
        else
        {
            list.Add(DoctorCheck.Skip("win.elevation", "Elevation", "Not applicable on this platform."));
            list.Add(DoctorCheck.Skip("win.logiOptions", "Logi Options+", "Not applicable on this platform."));
            list.Add(DoctorCheck.Skip("win.mouseAssistant", "ELECOM Mouse Assistant", "Not applicable on this platform."));
        }

        // config.valid: the file reads, its version is known and no value is out of range (ConfigHealth). The message names the file.
        if (f.ConfigValid == null) list.Add(DoctorCheck.Skip("config.valid", "Config file", "Could not check."));
        else if (f.ConfigValid == true) list.Add(DoctorCheck.Pass("config.valid", "Config file", f.ConfigPath));
        else
        {
            var problems = f.ConfigProblems?.Count > 0 ? f.ConfigProblems : new[] { f.ConfigProblem ?? "The config could not be read." };
            var details = new JsonObject { ["problems"] = new JsonArray(problems.Select(p => (JsonNode?)JsonValue.Create(p)).ToArray()) };
            if (f.ConfigPath != null) details["path"] = f.ConfigPath;
            list.Add(DoctorCheck.Fail("config.valid", "Config file", problems[0] + (f.ConfigPath != null ? " (" + f.ConfigPath + ")" : ""),
                new DoctorRemediation("Fix the file, or move it aside: Perch keeps a backup next to it when it saves.")) with { Details = details });
        }

        list.Add(f.DisplayCount is { } n ? (n > 0 ? DoctorCheck.Pass("display.count", "Displays", n + (n == 1 ? " display" : " displays")) with { Details = new JsonObject { ["count"] = n } }
                                                : DoctorCheck.Warn("display.count", "Displays", "No display found.") with { Details = new JsonObject { ["count"] = n } })
                                         : DoctorCheck.Skip("display.count", "Displays", "Could not tell."));
        list.Add(f.ConnectedDevices is { } c ? (c > 0 ? DoctorCheck.Pass("device.connected", "Devices", c + (c == 1 ? " device connected" : " devices connected")) with { Details = new JsonObject { ["count"] = c } }
                                                  : DoctorCheck.Warn("device.connected", "Devices", "No device Perch knows is connected.") with { Details = new JsonObject { ["count"] = c } })
                                             : DoctorCheck.Skip("device.connected", "Devices", "Could not tell."));
        return Task.FromResult<IEnumerable<DoctorCheck>>(list);
    }

    private static Task<IEnumerable<DoctorCheck>> StaleFile(DoctorContext d) =>
        Task.FromResult<IEnumerable<DoctorCheck>>(new[]
        {
            d.Services.StaleDiscoveryFile is { } stale
                ? DoctorCheck.Warn("config.staleAutomationFile", "automation.json", "An automation.json from a Perch that is gone was found and replaced: " + stale)
                : DoctorCheck.Pass("config.staleAutomationFile", "automation.json", "No stale automation.json."),
        });
}
