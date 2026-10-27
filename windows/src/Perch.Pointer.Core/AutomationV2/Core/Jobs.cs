using System.Security.Cryptography;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

public enum JobState { Accepted, Running, Succeeded, Failed, Cancelled }

public sealed record JobTarget(string Kind, string Id, string? Name = null)
{
    public JsonObject ToJson()
    {
        var o = new JsonObject { ["kind"] = Kind, ["id"] = Id };
        if (Name != null) o["name"] = Name;
        return o;
    }
}

/// <summary>
/// A job in the registry (contract section 6). An area owns its runner and talks to the registry through a <see cref="JobHandle"/>:
/// <c>Start()</c>, <c>Progress(...)</c>, <c>Item(...)</c>, <c>Finish(...)</c> or <c>Fail(...)</c>, checking <c>CancelRequested</c> between steps.
/// </summary>
public sealed class JobHandle
{
    private readonly JobRegistry registry;
    internal readonly object Gate;
    internal JobHandle(JobRegistry registry, string id, string kind, JobTarget? target, DateTimeOffset created)
    {
        this.registry = registry; Gate = registry.Gate; Id = id; Kind = kind; Target = target; CreatedAt = created;
        Cancellation = new CancellationTokenSource();
    }

    public string Id { get; }
    public string Kind { get; }
    public JobTarget? Target { get; }
    public DateTimeOffset CreatedAt { get; }
    public DateTimeOffset? StartedAt { get; internal set; }
    public DateTimeOffset? FinishedAt { get; internal set; }
    public JobState State { get; internal set; } = JobState.Accepted;
    public bool CancelRequested { get; internal set; }
    public (int Step, int Of, string? Label)? ProgressNow { get; internal set; }
    public JsonObject? Result { get; internal set; }
    public Failure? Error { get; internal set; }
    public long UpdateSeq { get; internal set; } = 1;
    internal readonly List<JsonObject> Items = new();
    internal readonly List<TaskCompletionSource> Waiters = new();
    internal readonly List<Action> CancelHooks = new();
    internal CancellationTokenSource Cancellation { get; }

    /// <summary>Cancelled when a client asks for it. Pass it to anything that can stop early.</summary>
    public CancellationToken CancelToken => Cancellation.Token;
    public bool Finished => State is JobState.Succeeded or JobState.Failed or JobState.Cancelled;

    /// <summary>The first step began. Does nothing once the job has started or finished.</summary>
    public void Start() => registry.Change(this, () =>
    {
        if (State != JobState.Accepted) return false;
        State = JobState.Running; StartedAt = registry.Clock.Now; return true;
    });

    public void Progress(int step, int of, string? label = null) => registry.Change(this, () =>
    {
        if (Finished) return false;
        if (State == JobState.Accepted) { State = JobState.Running; StartedAt = registry.Clock.Now; }
        ProgressNow = (step, of, label); return true;
    });

    /// <summary>Record one item's outcome (schema itemResult): <c>{item:{id,name}, outcome, note?, windowId?, display?, frame?, errorCode?}</c>.</summary>
    public void Item(JsonObject item) => registry.Change(this, () =>
    {
        if (Finished) return false;
        Items.Add(item); return true;
    });

    /// <summary>Run this when a client asks to cancel (for example to wake a runner that is waiting). Called outside the registry lock.</summary>
    public void OnCancel(Action hook)
    {
        var runNow = false;
        lock (Gate) { if (CancelRequested) runNow = true; else CancelHooks.Add(hook); }
        if (runNow) hook();
    }

    /// <summary>Finish normally. <paramref name="status"/> is ok or partial; leave it null to get partial when any item failed. Counts come from the items unless given.</summary>
    public void Finish(JsonObject? result = null, string? status = null) => registry.Change(this, () =>
    {
        if (Finished) return false;
        var r = result ?? new JsonObject();
        r["status"] = status ?? (r["status"]?.GetValue<string>() ?? (Items.Any(i => i["outcome"]?.GetValue<string>() == "failed") ? "partial" : "ok"));
        if (Items.Count > 0 && r["items"] == null) r["items"] = new JsonArray(Items.Select(i => (JsonNode?)i.DeepClone()).ToArray());
        if (r["counts"] == null && Items.Count > 0)
        {
            var counts = new JsonObject();
            foreach (var g in Items.GroupBy(i => i["outcome"]?.GetValue<string>() ?? "unknown")) counts[g.Key] = g.Count();
            r["counts"] = counts;
        }
        Result = r; State = JobState.Succeeded; FinishedAt = registry.Clock.Now; StartedAt ??= FinishedAt;
        return true;
    });

    public void Fail(Failure error) => registry.Change(this, () =>
    {
        if (Finished) return false;
        Error = error; State = JobState.Failed; FinishedAt = registry.Clock.Now; StartedAt ??= FinishedAt;
        if (Items.Count > 0) Result = new JsonObject { ["status"] = "failed", ["items"] = new JsonArray(Items.Select(i => (JsonNode?)i.DeepClone()).ToArray()) };
        return true;
    });

    /// <summary>The runner reached a cancellation check and stopped. Steps already done stay done.</summary>
    public void MarkCancelled() => registry.Change(this, () =>
    {
        if (Finished) return false;
        State = JobState.Cancelled; FinishedAt = registry.Clock.Now;
        if (Items.Count > 0) Result = new JsonObject { ["status"] = "partial", ["items"] = new JsonArray(Items.Select(i => (JsonNode?)i.DeepClone()).ToArray()) };
        return true;
    });
}

/// <summary>In-memory jobs: every active job and the 100 most recent finished ones; finished jobs older than an hour go (contract section 6.3). The clock and the id source are injected so tests are exact.</summary>
public sealed class JobRegistry
{
    internal readonly object Gate = new();
    private readonly Dictionary<string, JobHandle> jobs = new();
    private readonly List<string> order = new();
    private readonly Func<string> newId;
    private readonly int retain;
    private readonly TimeSpan maxAge;
    public IClock Clock { get; }

    /// <summary>Called (outside the lock) with the job's JSON after every change; the app publishes <c>job.updated</c> from it.</summary>
    public Action<JsonObject>? Updated { get; set; }

    public JobRegistry(IClock clock, Func<string>? newId = null, int retain = 100, TimeSpan? maxAge = null)
    {
        Clock = clock; this.newId = newId ?? (() => Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant());
        this.retain = retain; this.maxAge = maxAge ?? TimeSpan.FromHours(1);
    }

    public int Retained => retain;

    /// <summary>Register a job in the accepted state. A singleton kind allows one active job; a second request gets <c>busy</c> with the job in the way.</summary>
    public JobHandle Begin(string kind, JobTarget? target = null, bool singleton = false)
    {
        JobHandle h;
        lock (Gate)
        {
            Prune();
            if (singleton)
            {
                var active = jobs.Values.FirstOrDefault(j => j.Kind == kind && !j.Finished);
                if (active != null) throw Failure.BusyWith($"A {kind} job is already running.", active.Id).Throw();
            }
            var id = "j_" + newId();
            h = new JobHandle(this, id, kind, target, Clock.Now);
            jobs[id] = h; order.Add(id);
        }
        Notify(h);
        return h;
    }

    /// <summary>Begin a job and run <paramref name="work"/> off the request. Exceptions become a failed job; a runner that returns after a cancel request ends cancelled.</summary>
    public JobHandle Launch(string kind, JobTarget? target, Func<JobHandle, Task> work, bool singleton = false)
    {
        var h = Begin(kind, target, singleton);
        _ = Task.Run(async () =>
        {
            try
            {
                h.Start();
                if (h.CancelRequested) { h.MarkCancelled(); return; }
                await work(h).ConfigureAwait(false);
                if (!h.Finished) { if (h.CancelRequested) h.MarkCancelled(); else h.Finish(); }
            }
            catch (ApiFailure f) { h.Fail(f.Failure); }
            catch (OperationCanceledException) { h.MarkCancelled(); }
            catch (Exception e) { h.Fail(new Failure(ErrorCode.Internal, "The job failed unexpectedly.", new JsonObject { ["exception"] = e.GetType().Name })); }
        });
        return h;
    }

    internal void Change(JobHandle h, Func<bool> mutate)
    {
        List<TaskCompletionSource> wake;
        lock (Gate)
        {
            if (!mutate()) return;
            h.UpdateSeq++;
            wake = h.Waiters.ToList(); h.Waiters.Clear();
        }
        foreach (var w in wake) w.TrySetResult();
        Notify(h);
    }

    private void Notify(JobHandle h)
    {
        var cb = Updated;
        if (cb == null) return;
        JsonObject json;
        lock (Gate) json = ToJsonLocked(h);
        cb(json);
    }

    private void Prune()
    {
        var now = Clock.Now;
        foreach (var id in order.ToList())
        {
            var j = jobs[id];
            if (j.Finished && j.FinishedAt is { } f && now - f > maxAge) { jobs.Remove(id); order.Remove(id); }
        }
        var finished = order.Where(id => jobs[id].Finished).ToList();
        for (var i = 0; i < finished.Count - retain; i++) { jobs.Remove(finished[i]); order.Remove(finished[i]); }
    }

    public int ActiveCount { get { lock (Gate) return jobs.Values.Count(j => !j.Finished); } }

    public JsonObject? Get(string id) { lock (Gate) { Prune(); return jobs.TryGetValue(id, out var h) ? ToJsonLocked(h) : null; } }

    public JobHandle? Handle(string id) { lock (Gate) return jobs.TryGetValue(id, out var h) ? h : null; }

    /// <summary>Newest first.</summary>
    public IReadOnlyList<JsonObject> List(string? state = null, string? kind = null)
    {
        lock (Gate)
        {
            Prune();
            return order.AsEnumerable().Reverse().Select(id => jobs[id])
                .Where(j => (state == null || StateName(j.State) == state) && (kind == null || j.Kind == kind))
                .Select(ToJsonLocked).ToList();
        }
    }

    /// <summary>The job with the given kind that is not finished, if any.</summary>
    public JsonObject? ActiveOfKind(string kind) { lock (Gate) return jobs.Values.Where(j => j.Kind == kind && !j.Finished).Select(ToJsonLocked).FirstOrDefault(); }

    /// <summary>Long poll: returns when the job finishes, or (with <paramref name="since"/>) when its updateSeq passes it, or after <paramref name="timeout"/> with the job as it is.</summary>
    public async Task<(JsonObject? Job, bool TimedOut)> WaitAsync(string id, TimeSpan timeout, long? since, CancellationToken ct)
    {
        var deadline = DateTime.UtcNow + timeout;
        while (true)
        {
            TaskCompletionSource tcs;
            lock (Gate)
            {
                if (!jobs.TryGetValue(id, out var h)) return (null, false);
                if (h.Finished || (since != null && h.UpdateSeq > since)) return (ToJsonLocked(h), false);
                tcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                h.Waiters.Add(tcs);
            }
            var left = deadline - DateTime.UtcNow;
            if (left <= TimeSpan.Zero) { lock (Gate) return (jobs.TryGetValue(id, out var again) ? ToJsonLocked(again) : null, true); }
            try { await Task.WhenAny(tcs.Task, Task.Delay(left, ct)).ConfigureAwait(false); }
            catch (OperationCanceledException) { }
            if (ct.IsCancellationRequested) { lock (Gate) return (jobs.TryGetValue(id, out var gone) ? ToJsonLocked(gone) : null, true); }
        }
    }

    /// <summary>Ask a job to stop. Cooperative: the state changes when the runner reaches its next check. A finished job is left alone.</summary>
    public JsonObject? Cancel(string id)
    {
        JobHandle? h; List<Action> hooks = new(); bool changed = false;
        lock (Gate)
        {
            if (!jobs.TryGetValue(id, out h)) return null;
            if (!h.Finished && !h.CancelRequested) { h.CancelRequested = true; hooks = h.CancelHooks.ToList(); h.CancelHooks.Clear(); changed = true; }
        }
        if (changed)
        {
            Change(h, () => { h.UpdateSeq += 0; return true; });
            try { h.Cancellation.Cancel(); } catch (Exception) { }
            foreach (var hook in hooks) { try { hook(); } catch (Exception) { } }
        }
        lock (Gate) return ToJsonLocked(h);
    }

    public static string StateName(JobState s) => s switch
    {
        JobState.Accepted => "accepted", JobState.Running => "running", JobState.Succeeded => "succeeded", JobState.Failed => "failed", _ => "cancelled",
    };

    private JsonObject ToJsonLocked(JobHandle h)
    {
        var o = new JsonObject { ["jobId"] = h.Id, ["kind"] = h.Kind, ["state"] = StateName(h.State) };
        if (h.Target != null) o["target"] = h.Target.ToJson();
        if (h.CancelRequested) o["cancelRequested"] = true;
        o["createdAt"] = Iso.Format(h.CreatedAt);
        if (h.StartedAt is { } s) o["startedAt"] = Iso.Format(s);
        if (h.FinishedAt is { } f) o["finishedAt"] = Iso.Format(f);
        if (h.ProgressNow is { } p)
        {
            var po = new JsonObject { ["step"] = p.Step, ["of"] = p.Of };
            if (p.Label != null) po["label"] = p.Label;
            o["progress"] = po;
        }
        if (h.Result != null) o["result"] = h.Result.DeepClone();
        if (h.Error != null) o["error"] = h.Error.ToJson();
        o["updateSeq"] = h.UpdateSeq;
        return o;
    }
}
