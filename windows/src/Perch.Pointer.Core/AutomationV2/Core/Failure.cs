using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Automation API v2: the shared core. Pure code, no system calls, so every rule here is unit-tested. The contract is docs/cli-api-v2.md
// (Mac and Windows are built from it and must behave the same). Mirrors Sources/RemapperCore/AutomationV2/Core/ on the Mac.

/// <summary>The error codes of section 3.2 of the contract.</summary>
public enum ErrorCode
{
    InvalidArgument, ValidationFailed, Unauthorized, PermissionDenied, TierDenied, NeedsConfirmation, NotFound, Ambiguous,
    Conflict, Busy, UnsupportedOnPlatform, Timeout, Cancelled, NotRunning, Internal,
}

/// <summary>Each code's wire name, HTTP status and CLI exit code (contract sections 3.2 and 3.4).</summary>
public static class ErrorCodes
{
    private static readonly (ErrorCode Code, string Name, int Http, int Exit)[] Table =
    {
        (ErrorCode.InvalidArgument, "invalid-argument", 400, 2),
        (ErrorCode.ValidationFailed, "validation-failed", 422, 5),
        (ErrorCode.Unauthorized, "unauthorized", 401, 4),
        (ErrorCode.PermissionDenied, "permission-denied", 403, 6),
        (ErrorCode.TierDenied, "tier-denied", 403, 6),
        (ErrorCode.NeedsConfirmation, "needs-confirmation", 428, 13),
        (ErrorCode.NotFound, "not-found", 404, 8),
        (ErrorCode.Ambiguous, "ambiguous", 409, 12),
        (ErrorCode.Conflict, "conflict", 412, 10),
        (ErrorCode.Busy, "busy", 409, 10),
        (ErrorCode.UnsupportedOnPlatform, "unsupported-on-platform", 501, 7),
        (ErrorCode.Timeout, "timeout", 504, 9),
        (ErrorCode.Cancelled, "cancelled", 200, 11),
        (ErrorCode.NotRunning, "not-running", 503, 3),
        (ErrorCode.Internal, "internal", 500, 1),
    };

    public static IReadOnlyList<string> Names => Table.Select(t => t.Name).ToArray();
    public static string Name(ErrorCode code) => Table.First(t => t.Code == code).Name;
    public static int Http(ErrorCode code) => Table.First(t => t.Code == code).Http;
    public static int Exit(ErrorCode code) => Table.First(t => t.Code == code).Exit;

    public static bool TryParse(string? name, out ErrorCode code)
    {
        foreach (var t in Table) if (t.Name == name) { code = t.Code; return true; }
        code = ErrorCode.Internal;
        return false;
    }

    /// <summary>The CLI exit code for an error code given by name; 1 for anything unknown.</summary>
    public static int ExitForName(string? name) => TryParse(name, out var c) ? Exit(c) : 1;

    /// <summary>The text of the exit code table, for <c>perch help exit-codes</c>.</summary>
    public static readonly IReadOnlyList<(int Code, string Meaning)> ExitTable = new (int, string)[]
    {
        (0, "done"),
        (1, "general failure: internal error, a job that finished with some items failed (partial), anything unmapped"),
        (2, "usage: bad flags, missing arguments, invalid-argument"),
        (3, "Perch is not running (no automation.json, dead process, nothing answering)"),
        (4, "not authorised (the token was rejected, after one re-read of automation.json)"),
        (5, "validation-failed: the request was well formed but not acceptable"),
        (6, "permission-denied or tier-denied"),
        (7, "unsupported-on-platform"),
        (8, "not-found"),
        (9, "timed out (timeout, or --wait/--timeout ran out; the job keeps running)"),
        (10, "conflict or busy"),
        (11, "the job was cancelled"),
        (12, "ambiguous: a name or prefix matched more than one item"),
        (13, "needs-confirmation: run it again with --yes"),
    };
}

/// <summary>A typed failure: a code, one sentence a person can read, machine details (section 3.3) and a hint.</summary>
public sealed record Failure(ErrorCode Code, string Message, JsonObject? Details = null, string? Hint = null, int? Status = null)
{
    public int HttpStatus => Status ?? ErrorCodes.Http(Code);

    public JsonObject ToJson()
    {
        var o = new JsonObject { ["code"] = ErrorCodes.Name(Code), ["message"] = Message };
        if (Details != null) o["details"] = Details.DeepClone();
        if (Hint != null) o["hint"] = Hint;
        return o;
    }

    public ApiFailure Throw() => new(this);

    public static Failure Invalid(string message, string reason, string? member = null, string? flag = null, string? suggestion = null, string? hint = null)
    {
        var d = new JsonObject { ["reason"] = reason };
        if (member != null) d["member"] = member;
        if (flag != null) d["flag"] = flag;
        if (suggestion != null) d["suggestion"] = suggestion;
        return new Failure(ErrorCode.InvalidArgument, message, d, hint);
    }

    public static Failure Validation(string message, params JsonObject[] problems) =>
        new(ErrorCode.ValidationFailed, message, new JsonObject { ["problems"] = new JsonArray(problems.Select(p => (JsonNode?)p).ToArray()) });

    public static JsonObject Problem(string path, string code, string message, JsonNode? allowed = null, double? min = null, double? max = null)
    {
        var p = new JsonObject { ["path"] = path, ["code"] = code, ["message"] = message };
        if (allowed != null) p["allowed"] = allowed;
        if (min != null) p["min"] = min;
        if (max != null) p["max"] = max;
        return p;
    }

    public static Failure NotFound(string kind, string reference, string? message = null, string? hint = null) =>
        new(ErrorCode.NotFound, message ?? $"There is no {kind} called \"{reference}\".", new JsonObject { ["kind"] = kind, ["ref"] = reference }, hint);

    public static Failure Unsupported(string feature, string platform, string reason) =>
        new(ErrorCode.UnsupportedOnPlatform, reason, new JsonObject { ["feature"] = feature, ["platform"] = platform, ["reason"] = reason });

    public static Failure Permission(string permission, string message, string? pane = null)
    {
        var d = new JsonObject { ["permission"] = permission };
        if (pane != null) d["pane"] = pane;
        return new Failure(ErrorCode.PermissionDenied, message, d);
    }

    public static Failure BusyWith(string message, string? jobId = null, int? status = null) =>
        new(ErrorCode.Busy, message, jobId == null ? null : new JsonObject { ["jobId"] = jobId }, null, status);
}

/// <summary>Thrown by a handler to stop with a typed failure.</summary>
public sealed class ApiFailure : Exception
{
    public Failure Failure { get; }
    public ApiFailure(Failure failure) : base(failure.Message) { Failure = failure; }
}
