using System.Text.Json.Nodes;
using System.Threading.Channels;

namespace Perch.Pointer.Core.V2;

public sealed record BusEvent(long Id, string Type, DateTimeOffset Time, JsonObject Data)
{
    public JsonObject ToJson() => new() { ["id"] = Id, ["type"] = Type, ["time"] = Iso.Format(Time), ["data"] = Data.DeepClone() };

    /// <summary>The Server-Sent Events frame: id, event, one line of data, blank line.</summary>
    public string ToFrame() => $"id: {Id}\nevent: {Type}\ndata: {Json.Text(ToJson())}\n\n";
}

/// <summary>A list of event types the client wants: <c>job.updated,device.*</c>. <c>stream.*</c> is always delivered.</summary>
public sealed class EventFilter
{
    private readonly List<string> patterns;
    private EventFilter(List<string> p) { patterns = p; }
    public static readonly EventFilter All = new(new List<string>());

    public static EventFilter Parse(string? types)
    {
        if (string.IsNullOrWhiteSpace(types)) return All;
        return new EventFilter(types.Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).ToList());
    }

    public bool Matches(string type)
    {
        if (type.StartsWith("stream.", StringComparison.Ordinal) || patterns.Count == 0) return true;
        foreach (var p in patterns)
        {
            if (p == "*" || p == type) return true;
            if (p.EndsWith('*') && type.StartsWith(p[..^1], StringComparison.Ordinal)) return true;
        }
        return false;
    }
}

/// <summary>
/// The event bus (contract section 7): a ring buffer of the last 500 events, ids that rise within one run of the app (the epoch says which run),
/// and a bounded queue per stream. Ids start at 2: id 1 is the "bus started" event the hello of a new stream carries as its last id.
/// </summary>
public sealed class EventBus
{
    public const int DefaultRing = 500, DefaultQueue = 256, MaxStreams = 8;

    private readonly object gate = new();
    private readonly IClock clock;
    private readonly int capacity, queueLimit;
    private readonly LinkedList<BusEvent> ring = new();
    private readonly List<Subscription> subscribers = new();
    private long lastId = 1;

    public EventBus(IClock clock, string? epoch = null, int capacity = DefaultRing, int queueLimit = DefaultQueue)
    {
        this.clock = clock; this.capacity = capacity; this.queueLimit = queueLimit;
        Epoch = epoch ?? Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(4)).ToLowerInvariant();
    }

    public string Epoch { get; }
    public DateTimeOffset Now => clock.Now;
    public int Capacity => capacity;
    public long LastId { get { lock (gate) return lastId; } }
    public int StreamCount { get { lock (gate) return subscribers.Count; } }

    public BusEvent Publish(string type, JsonObject data)
    {
        BusEvent e; List<Subscription> targets;
        lock (gate)
        {
            e = new BusEvent(++lastId, type, clock.Now, data);
            ring.AddLast(e);
            while (ring.Count > capacity) ring.RemoveFirst();
            targets = subscribers.ToList();
        }
        foreach (var s in targets) s.Offer(e);
        return e;
    }

    /// <summary>A new stream. Replay and the live queue are set up under one lock so no event is missed or repeated. Null when there are already 8 streams.</summary>
    public Subscription? Open(long? since, EventFilter filter, int maxStreams = MaxStreams)
    {
        lock (gate)
        {
            if (subscribers.Count >= maxStreams) return null;
            var s = new Subscription(this, filter, queueLimit) { OpenedAtLastId = lastId };
            if (since is { } n)
            {
                var oldest = ring.First?.Value.Id ?? (lastId + 1);
                if (n > lastId) s.Lost = new JsonObject { ["reason"] = "restarted" };
                else if (n < lastId && n + 1 < oldest)
                    s.Lost = new JsonObject { ["reason"] = "since-too-old", ["missed"] = oldest - n - 1, ["oldestId"] = oldest };
                else foreach (var e in ring) if (e.Id > n && filter.Matches(e.Type)) s.Replay.Add(e);
            }
            subscribers.Add(s);
            return s;
        }
    }

    internal void Close(Subscription s) { lock (gate) subscribers.Remove(s); }

    public sealed class Subscription : IDisposable
    {
        private readonly EventBus bus; private readonly EventFilter filter;
        private readonly System.Threading.Channels.Channel<BusEvent> queue;
        public Subscription(EventBus bus, EventFilter filter, int limit)
        {
            this.bus = bus; this.filter = filter;
            queue = System.Threading.Channels.Channel.CreateBounded<BusEvent>(new BoundedChannelOptions(limit) { FullMode = BoundedChannelFullMode.Wait, SingleReader = true });
        }
        public long OpenedAtLastId { get; init; }
        public JsonObject? Lost { get; internal set; }
        public List<BusEvent> Replay { get; } = new();
        public bool Slow { get; private set; }
        public System.Threading.Channels.ChannelReader<BusEvent> Reader => queue.Reader;

        internal void Offer(BusEvent e)
        {
            if (!filter.Matches(e.Type) || Slow) return;
            if (!queue.Writer.TryWrite(e)) { Slow = true; queue.Writer.TryComplete(); }
        }

        public void Dispose() { bus.Close(this); queue.Writer.TryComplete(); }
    }
}

/// <summary>Writes one stream: hello, a lost marker or the replay, then live events with a heartbeat comment. Pure: the transport supplies the writer.</summary>
public static class EventStream
{
    public static async Task RunAsync(EventBus bus, EventBus.Subscription sub, string revision, string apiVersion, double heartbeatSeconds,
        Func<string, CancellationToken, Task> write, CancellationToken ct)
    {
        using var _ = sub;
        var hello = new BusEvent(sub.OpenedAtLastId, "stream.hello", bus.Now,
            new JsonObject { ["apiVersion"] = apiVersion, ["epoch"] = bus.Epoch, ["lastId"] = sub.OpenedAtLastId, ["revision"] = revision });
        await write(hello.ToFrame(), ct).ConfigureAwait(false);
        if (sub.Lost != null)
            await write(new BusEvent(sub.OpenedAtLastId, "stream.lost", bus.Now, (JsonObject)sub.Lost.DeepClone()).ToFrame(), ct).ConfigureAwait(false);
        foreach (var e in sub.Replay) await write(e.ToFrame(), ct).ConfigureAwait(false);

        var beat = TimeSpan.FromSeconds(heartbeatSeconds);
        while (!ct.IsCancellationRequested)
        {
            using var wait = CancellationTokenSource.CreateLinkedTokenSource(ct);
            wait.CancelAfter(beat);
            try
            {
                if (!await sub.Reader.WaitToReadAsync(wait.Token).ConfigureAwait(false))
                {
                    if (sub.Slow)
                        await write(new BusEvent(bus.LastId, "stream.lost", bus.Now, new JsonObject { ["reason"] = "slow-client" }).ToFrame(), ct).ConfigureAwait(false);
                    return;
                }
                while (sub.Reader.TryRead(out var e)) await write(e.ToFrame(), ct).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            {
                await write(": hb\n\n", ct).ConfigureAwait(false);
            }
        }
    }
}
