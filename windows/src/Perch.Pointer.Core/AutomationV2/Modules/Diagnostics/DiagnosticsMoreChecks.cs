using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The doctor checks that read facts from the app (docs/cli-api-v2.md section 9.1), after the base checks: <c>token.file</c>, <c>engine.eventTap</c>, <c>device.access</c>, <c>display.layout</c>,
/// <c>sync.reachable</c>, <c>backup.folder</c>, <c>disk.logs</c>. The wording is the same on both platforms (the conformance cases pin it). Mirrors DiagnosticsMoreChecks.swift.
/// </summary>
public static class DiagnosticsMoreChecks
{
    public static readonly string[] Ids = { "token.file", "engine.eventTap", "device.access", "display.layout", "sync.reachable", "backup.folder", "disk.logs" };

    private static IDiagnosticsFacts? Facts(DoctorContext d) => d.Host as IDiagnosticsFacts;
    private static DoctorCheck CouldNot(string id, string title) => DoctorCheck.Skip(id, title, "Could not tell.");
    private static DoctorRemediation Fix(string hint, string? command = null, string? pane = null) => new(hint, command, pane);

    public static DoctorCheck TokenFile(DoctorContext d)
    {
        const string id = "token.file", title = "Token file";
        if (Facts(d)?.TokenFileFacts() is not { } t) return CouldNot(id, title);
        var path = t.Path ?? "automation.token";
        if (!t.Exists) return DoctorCheck.Fail(id, title, $"{path} is missing.", Fix("Restart Perch: it writes the file when it starts.", null, "perch:Automation"));
        if (t.MatchesRunning == false)
            return DoctorCheck.Fail(id, title, $"{path} does not hold the token this Perch is using (another Perch may have replaced it).", Fix("Quit the other Perch, then restart this one."));
        if (t.OwnerOnly == false)
            return DoctorCheck.Warn(id, title, $"Other users on this computer can read {path}.", Fix("Make it readable by you only.", d.Host.Platform == "mac" ? $"chmod 600 \"{path}\"" : null));
        return DoctorCheck.Pass(id, title, t.OwnerOnly == true ? "Present, readable only by you, and it holds the token in use." : "Present, and it holds the token in use.");
    }

    public static DoctorCheck EventTap(DoctorContext d)
    {
        const string id = "engine.eventTap", title = "Input engine";
        if (Facts(d)?.InputEngineRunning() is not { } running) return CouldNot(id, title);
        if (running) return DoctorCheck.Pass(id, title, "The input engine is running.");
        var mac = d.Host.Platform == "mac";
        return DoctorCheck.Fail(id, title, "The input engine is not running, so buttons and the wheel are not being remapped.",
            Fix(mac ? "Check the permissions above, then restart Perch." : "Restart Perch.", null, mac ? "macos:Privacy_ListenEvent" : null));
    }

    public static DoctorCheck DeviceAccess(DoctorContext d)
    {
        const string id = "device.access", title = "Device access";
        if (Facts(d)?.DeviceAccessProblems() is not { } list) return CouldNot(id, title);
        if (list.Count == 0) return DoctorCheck.Pass(id, title, "No device reported that it could not be opened.");
        var names = string.Join(", ", list.Select(p => p.Name));
        var devices = new JsonArray(list.Select(p =>
        {
            var o = new JsonObject { ["name"] = p.Name };
            if (p.Id != null) o["id"] = p.Id;
            if (p.Cause != null) o["cause"] = p.Cause;
            return (JsonNode?)o;
        }).ToArray());
        return DoctorCheck.Warn(id, title, $"{(list.Count == 1 ? "1 device" : $"{list.Count} devices")} could not be opened: {names}.", Fix(list[0].Hint ?? "Unplug and replug the device.")) with
        {
            Details = new JsonObject { ["devices"] = devices },
        };
    }

    public static DoctorCheck DisplayLayout(DoctorContext d)
    {
        const string id = "display.layout", title = "Display layout";
        if (Facts(d)?.DisplayFacts() is not { } list) return CouldNot(id, title);
        if (list.Count == 0) return DoctorCheck.Skip(id, title, "No display found.");
        JsonObject Rows() => new()
        {
            ["displays"] = new JsonArray(list.Select(x => (JsonNode?)new JsonObject { ["index"] = x.Index, ["name"] = x.Name, ["x"] = x.X, ["y"] = x.Y, ["width"] = x.Width, ["height"] = x.Height }).ToArray()),
        };
        for (var i = 0; i < list.Count; i++)
            for (var j = i + 1; j < list.Count; j++)
            {
                var a = list[i]; var b = list[j];
                if (a.X == b.X && a.Y == b.Y && a.Width == b.Width && a.Height == b.Height)
                    return DoctorCheck.Warn(id, title, $"Displays {a.Index} and {b.Index} have the same frame (mirrored), so a workspace cannot tell them apart.",
                        Fix(d.Host.Platform == "mac" ? "Turn off mirroring in System Settings, Displays." : "Choose Extend these displays in Settings, System, Display.")) with { Details = Rows() };
            }
        return DoctorCheck.Pass(id, title, $"{list.Count} {(list.Count == 1 ? "display" : "displays")}, none mirrored.") with { Details = Rows() };
    }

    public static DoctorCheck SyncReachable(DoctorContext d)
    {
        const string id = "sync.reachable", title = "Sync server";
        if (Facts(d)?.SyncReachability() is not { } f) return CouldNot(id, title);
        var host = f.Host != null ? SecretFilter.HostOnly(f.Host) : "the sync server";
        switch (f.State)
        {
            case "off": return DoctorCheck.Skip(id, title, "Sync is off.");
            case "not-configured": return DoctorCheck.Warn(id, title, "Sync is on but not set up.", Fix("Set up the server in Backup and Sync.", null, "perch:Backup"));
            case "reachable": return DoctorCheck.Pass(id, title, $"{host} answered.");
            default:
                var why = f.Reason != null ? $" ({SecretFilter.Redact(f.Reason).Text})" : "";
                return DoctorCheck.Warn(id, title, $"{host} did not answer{why}.", Fix("Check the network and the address in Backup and Sync.", null, "perch:Backup"));
        }
    }

    public static DoctorCheck BackupFolder(DoctorContext d)
    {
        const string id = "backup.folder", title = "Backup folder";
        if (Facts(d)?.BackupFolderFacts() is not { } f) return CouldNot(id, title);
        if (!f.Automatic) return DoctorCheck.Skip(id, title, "Automatic backups are off.");
        if (f.Exists && f.Writable) return DoctorCheck.Pass(id, title, f.Path);
        return DoctorCheck.Warn(id, title, $"The backup folder is missing or cannot be written: {f.Path}", Fix("Choose a folder in Backup and Sync, or create this one.", null, "perch:Backup"));
    }

    /// <summary>50 MB of log or under 1 GB free is a warning.</summary>
    public const long LogLimitBytes = 50L * 1_000_000;
    public const long FreeLimitBytes = 1_000_000_000L;

    public static string Gigabytes(long bytes) { var tenths = bytes / 100_000_000; return $"{tenths / 10}.{tenths % 10}"; }

    public static DoctorCheck DiskLogs(DoctorContext d)
    {
        const string id = "disk.logs", title = "Disk and logs";
        if (Facts(d)?.DiskFacts() is not { } f || (f.LogBytes == null && f.FreeBytes == null)) return CouldNot(id, title);
        var details = new JsonObject();
        if (f.LogPath != null) details["logPath"] = f.LogPath;
        if (f.LogBytes is { } l) details["logBytes"] = l;
        if (f.FreeBytes is { } fr) details["freeBytes"] = fr;
        var problems = new List<string>();
        if (f.LogBytes is { } lb && lb > LogLimitBytes) problems.Add($"The log is {lb / 1_000_000} MB.");
        if (f.FreeBytes is { } fb && fb < FreeLimitBytes) problems.Add($"Only {Gigabytes(fb)} GB is free on the disk that holds Perch's settings.");
        if (problems.Count > 0)
            return DoctorCheck.Warn(id, title, string.Join(" ", problems), Fix("Free some space; Perch starts a fresh log when the old one passes 10 MB.")) with { Details = details };
        var parts = new List<string>();
        if (f.LogBytes is { } l2) parts.Add($"Log {l2 / 1_000_000} MB");
        if (f.FreeBytes is { } f2) parts.Add($"{Gigabytes(f2)} GB free");
        return DoctorCheck.Pass(id, title, string.Join(", ", parts) + ".") with { Details = details };
    }
}
