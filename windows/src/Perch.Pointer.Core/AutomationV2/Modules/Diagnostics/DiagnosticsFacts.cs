namespace Perch.Pointer.Core.V2;

// What the extra doctor checks and the log route need to know (docs/cli-api-v2.md section 9.1, "Diagnostics"). The app's host (HostBridge) implements <see cref="IDiagnosticsFacts"/> next to
// IV2Host; a host that does not (or cannot tell) makes every one of these checks <c>skip</c>. Every method reads and never changes anything. Mirrors DiagnosticsFacts.swift.

public sealed record TokenFileFacts(string? Path = null, bool Exists = true, bool? OwnerOnly = null, bool? MatchesRunning = null);

/// <summary>A connected device the app could not open (a refused HID open found in the app's own log).</summary>
public sealed record DeviceAccessProblem(string Name, string? Cause = null, string? Hint = null);

public sealed record DisplayLayoutFact(int Index, string Name, int X, int Y, int Width, int Height);

/// <summary><c>State</c> is off, not-configured, reachable or unreachable. <c>Host</c> is the server's host name only.</summary>
public sealed record SyncReachabilityFact(string State, string? Host = null, string? Reason = null);

public sealed record BackupFolderFacts(bool Automatic, string Path, bool Exists, bool Writable);

public sealed record DiskFacts(string? LogPath = null, long? LogBytes = null, long? FreeBytes = null);

public interface IDiagnosticsFacts
{
    TokenFileFacts? TokenFileFacts();
    /// <summary>Whether the input engine (the Mac's event tap, the Windows input hook) is running. Null when it is paused or the host cannot tell.</summary>
    bool? InputEngineRunning();
    IReadOnlyList<DeviceAccessProblem>? DeviceAccessProblems();
    IReadOnlyList<DisplayLayoutFact>? DisplayFacts();
    /// <summary>A bounded (3 s) connection to the sync server's host, with no credentials sent. Null when the host cannot tell.</summary>
    SyncReachabilityFact? SyncReachability();
    BackupFolderFacts? BackupFolderFacts();
    DiskFacts? DiskFacts();
    string? LogPath();
    /// <summary>The last <paramref name="max"/> lines of the app's own log, oldest first, unfiltered (the module filters). Null when there is no log.</summary>
    IReadOnlyList<string>? LogLines(int max);
}
