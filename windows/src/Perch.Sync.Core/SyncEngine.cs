using System.Text.Json;

namespace Perch.Sync.Core;

/// <summary>
/// One round of sync, with the Mac's rules: read the server, merge with this PC against the last agreed state, and write back only
/// what changed. Never writes before it has read, and never overwrites a copy it has not read.
/// </summary>
public sealed class SyncEngine
{
    public const string FileName = "state.json";

    private readonly WebDavClient client;
    private readonly string hostID;
    private readonly string hostName;
    private readonly bool conditionalWrites;
    private readonly Func<DateTimeOffset> clock;

    public SyncEngine(WebDavClient client, string hostID, string hostName, bool conditionalWrites = true, Func<DateTimeOffset>? clock = null)
    {
        this.client = client; this.hostID = hostID; this.hostName = hostName; this.conditionalWrites = conditionalWrites;
        this.clock = clock ?? (() => DateTimeOffset.UtcNow);
    }

    public async Task<SyncResult> SyncAsync(IReadOnlyDictionary<string, JsonElement> local, SyncBase? @base, FirstSyncChoice? choice = null,
                                            IReadOnlyDictionary<string, SyncChoice>? resolutions = null, CancellationToken cancel = default)
    {
        Exception last = new WebDavException(WebDavErrorKind.PreconditionFailed);
        for (var attempt = 0; attempt < 4; attempt++)
        {
            try { return await OnceAsync(local, @base, choice, resolutions ?? new Dictionary<string, SyncChoice>(), attempt == 0, cancel).ConfigureAwait(false); }
            catch (WebDavException e) when (e.Kind == WebDavErrorKind.PreconditionFailed) { last = e; }       // someone wrote in between: read again
        }
        throw last;
    }

    private async Task<SyncResult> OnceAsync(IReadOnlyDictionary<string, JsonElement> local, SyncBase? @base, FirstSyncChoice? choice,
                                             IReadOnlyDictionary<string, SyncChoice> resolutions, bool useCache, CancellationToken cancel)
    {
        var fetched = await client.GetAsync(FileName, useCache ? @base?.ETag : null, cancel).ConfigureAwait(false);
        SyncDocument? remoteDoc = null;
        IReadOnlyDictionary<string, JsonElement> remoteItems;
        string? remoteETag;
        switch (fetched)
        {
            case WebDavClient.Fetched.Missing:
            {
                // Nothing on the server (never made, or lost): put this PC's copy there.
                var doc = MakeDocument(local, null, 1);
                var etag = await WriteAsync(doc, null, cancel).ConfigureAwait(false);
                return new SyncResult
                {
                    Kind = SyncResult.Kinds.Created, Base = new SyncBase(local, etag, 1, clock()), Items = PerchJson.CopyItems(local), Sent = local.Keys.ToList(),
                };
            }
            case WebDavClient.Fetched.NotModified:
                if (@base == null) throw new WebDavException(WebDavErrorKind.Unreadable, "The server said nothing changed, but this PC has no earlier copy.");
                // Nothing to send either: done, for the price of one conditional request. Otherwise read the whole copy, so entries that
                // are not changing keep who wrote them and when.
                if (!PerchJson.SameItems(local, @base.Items)) return await OnceAsync(local, @base, choice, resolutions, false, cancel).ConfigureAwait(false);
                remoteItems = @base.Items; remoteETag = @base.ETag;
                break;
            case WebDavClient.Fetched.Found found:
            {
                var doc = SyncDocument.Parse(found.Data);
                if (doc.Format != SyncDocument.FormatName) throw new WebDavException(WebDavErrorKind.Unreadable, "That file is not a Perch sync copy.");
                if (doc.SchemaVersion > SyncDocument.CurrentSchema) throw new WebDavException(WebDavErrorKind.NewerFormat, code: doc.SchemaVersion);
                remoteDoc = doc; remoteItems = doc.Values; remoteETag = found.ETag;
                break;
            }
            default: throw new InvalidOperationException();
        }
        var revision = remoteDoc?.Revision ?? @base?.Revision ?? 1;

        IReadOnlyDictionary<string, JsonElement>? effectiveBase = @base?.Items;
        if (@base == null)
        {
            if (PerchJson.SameItems(remoteItems, local))
                return new SyncResult { Kind = SyncResult.Kinds.UpToDate, Base = new SyncBase(local, remoteETag, revision, clock()), Items = PerchJson.CopyItems(local) };
            if (choice == null)
            {
                var summary = new SyncSummary(remoteItems.Count, remoteDoc?.WriterName ?? "another PC", remoteDoc?.UpdatedAt ?? clock());
                return new SyncResult { Kind = SyncResult.Kinds.NeedsChoice, LocalCount = local.Count, Remote = summary, Items = PerchJson.CopyItems(local) };
            }
            switch (choice.Value)
            {
                case FirstSyncChoice.UseThisPc:
                {
                    var doc = MakeDocument(local, remoteDoc, revision + 1);
                    var etag = await WriteAsync(doc, remoteETag, cancel).ConfigureAwait(false);
                    return new SyncResult
                    {
                        Kind = SyncResult.Kinds.Pushed, Base = new SyncBase(local, etag, revision + 1, clock()), Items = PerchJson.CopyItems(local), Sent = local.Keys.ToList(),
                    };
                }
                case FirstSyncChoice.UseSyncedCopy:
                    return new SyncResult
                    {
                        Kind = SyncResult.Kinds.Pulled, Base = new SyncBase(remoteItems, remoteETag, revision, clock()), Items = PerchJson.CopyItems(remoteItems),
                        FromRemote = remoteItems.Keys.ToList(),
                    };
                default:
                    effectiveBase = new Dictionary<string, JsonElement>();
                    break;
            }
        }

        var merge = SyncMerge.Merge(effectiveBase ?? new Dictionary<string, JsonElement>(), local, remoteItems, resolutions);
        if (merge.Conflicts.Count > 0)
            return new SyncResult { Kind = SyncResult.Kinds.Conflicts, Conflicts = merge.Conflicts, Base = @base, Items = merge.Merged, FromRemote = merge.FromRemote };
        if (PerchJson.SameItems(merge.Merged, remoteItems))
        {
            var agreed = new SyncBase(merge.Merged, remoteETag, revision, clock());
            return new SyncResult
            {
                Kind = merge.FromRemote.Count == 0 ? SyncResult.Kinds.UpToDate : SyncResult.Kinds.Pulled, Base = agreed, Items = merge.Merged, FromRemote = merge.FromRemote,
            };
        }
        var next = MakeDocument(merge.Merged, remoteDoc, revision + 1);
        var written = await WriteAsync(next, remoteETag, cancel).ConfigureAwait(false);
        return new SyncResult
        {
            Kind = merge.FromRemote.Count == 0 ? SyncResult.Kinds.Pushed : SyncResult.Kinds.Merged,
            Base = new SyncBase(merge.Merged, written, revision + 1, clock()), Items = merge.Merged, FromRemote = merge.FromRemote, Sent = merge.FromLocal,
        };
    }

    private SyncDocument MakeDocument(IReadOnlyDictionary<string, JsonElement> merged, SyncDocument? previous, int revision)
    {
        var now = clock();
        var doc = new SyncDocument { Revision = revision, UpdatedAt = now, WriterID = hostID, WriterName = hostName };
        foreach (var (key, value) in merged)
        {
            if (previous != null && previous.Items.TryGetValue(key, out var old) && PerchJson.DeepEquals(old.Value, value)) doc.Items[key] = old;
            else doc.Items[key] = new SyncDocument.Entry { Value = value.Clone(), ModifiedAt = now, WriterID = hostID };
        }
        return doc;
    }

    /// <summary>Write the document only over the copy that was read. A server that cannot refuse a stale write is checked just before.</summary>
    private async Task<string?> WriteAsync(SyncDocument doc, string? etag, CancellationToken cancel)
    {
        var data = doc.ToBytes();
        if (!conditionalWrites)
        {
            var current = await client.ETagAsync(FileName, cancel).ConfigureAwait(false);
            if (!WebDavClient.SameETag(current, etag)) throw new WebDavException(WebDavErrorKind.PreconditionFailed, $"Perch read the file as {etag ?? "none"}, then the server named it {current ?? "none"}");
        }
        var returned = await client.PutAsync(FileName, data, etag, conditionalWrites, cancel).ConfigureAwait(false);
        return returned ?? await client.ETagAsync(FileName, cancel).ConfigureAwait(false);
    }
}

/// <summary>
/// When automatic sync runs and how it backs off after a failure. Edits and polls are a little quicker than the Mac's (10 seconds, 2 minutes)
/// because a Windows PC has no other way to learn that the Mac changed something; every rule is pure so a test can check it.
/// </summary>
public static class SyncPolicy
{
    /// <summary>After any settings edit, sent this long after the last one, not on every slider tick.</summary>
    public static readonly TimeSpan EditDelay = TimeSpan.FromSeconds(10);
    /// <summary>A person who keeps adjusting things (a slider held down) still gets a push this long after the first unsent edit.</summary>
    public static readonly TimeSpan EditMaxWait = TimeSpan.FromSeconds(60);
    /// <summary>A conditional request every couple of minutes: an unchanged copy costs next to nothing.</summary>
    public static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(2);
    public static readonly TimeSpan AfterWake = TimeSpan.FromSeconds(8);
    public static readonly TimeSpan AtStart = TimeSpan.FromSeconds(6);
    public static readonly TimeSpan Rerun = TimeSpan.FromSeconds(3);
    /// <summary>Perch's window came to the front: look soon, so what the Mac changed a minute ago is there when the person looks.</summary>
    public static readonly TimeSpan AfterActivate = TimeSpan.FromSeconds(2);
    /// <summary>Coming to the front does not look again if a round ran this recently.</summary>
    public static readonly TimeSpan ActivateQuietPeriod = TimeSpan.FromSeconds(30);

    /// <summary>
    /// How long to wait before pushing an edit made at <paramref name="now"/>, when the oldest edit not yet sent was made at
    /// <paramref name="firstUnsentEdit"/> (null if this is the first). Never longer than <see cref="EditDelay"/>, and never past
    /// <see cref="EditMaxWait"/> after the first unsent edit.
    /// </summary>
    public static TimeSpan EditDelayFor(DateTimeOffset now, DateTimeOffset? firstUnsentEdit)
    {
        if (firstUnsentEdit is not { } first) return EditDelay;
        var untilCap = first + EditMaxWait - now;
        if (untilCap <= TimeSpan.Zero) return TimeSpan.Zero;
        return untilCap < EditDelay ? untilCap : EditDelay;
    }

    /// <summary>Whether Perch coming to the front should look at the synced copy: not if a round has just run.</summary>
    public static bool ShouldCheckOnActivate(DateTimeOffset now, DateTimeOffset? lastRoundStarted) =>
        lastRoundStarted is not { } last || now - last >= ActivateQuietPeriod;

    /// <summary>
    /// When an automatic round was held back until <paramref name="blockedUntil"/>, how long to wait before trying again (a second after it
    /// ends), so a change made during the hold-back is not left for the next poll. Null if nothing holds it back.
    /// </summary>
    public static TimeSpan? RetryWhenUnblocked(DateTimeOffset now, DateTimeOffset? blockedUntil)
    {
        if (blockedUntil is not { } until || now >= until) return null;
        return until - now + TimeSpan.FromSeconds(1);
    }

    /// <summary>Automatic rounds hold back after a failure: 1 minute, doubling, to a ceiling of 30. A person's click never waits.</summary>
    public static TimeSpan Backoff(int failures)
    {
        if (failures <= 0) return TimeSpan.Zero;
        var seconds = Math.Min(1800.0, 60.0 * Math.Pow(2, failures - 1));
        return TimeSpan.FromSeconds(seconds);
    }
}

/// <summary>
/// An item this PC used to carry through untouched (a "foreign" item: the Mac's macros, say) and now reads and writes itself. The record of
/// what was last agreed holds the old, carried-through copy, so the first round after the change would look as if this PC had just changed or
/// deleted the item, and send that over the Mac's. Forgetting the item from that record makes it a new item on both sides instead: this PC with
/// nothing takes the synced copy, the same on both sides stays, and different on both sides is a conflict the person chooses.
/// </summary>
public static class NativeItemMigration
{
    /// <summary>
    /// <paramref name="previouslyNative"/> is the list kept from the last run (null if there is none, which means the items of
    /// <see cref="ConfigItems.OriginalNative"/>). Returns the record without the items that have become native since, and says which they were.
    /// </summary>
    public static SyncBase? Reconcile(SyncBase? @base, IReadOnlyCollection<string>? previouslyNative, IEnumerable<string> nowNative, out List<string> forgotten)
    {
        forgotten = new List<string>();
        var before = new HashSet<string>(previouslyNative ?? ConfigItems.OriginalNative, StringComparer.Ordinal);
        var added = nowNative.Where(k => !before.Contains(k)).ToList();
        if (@base == null || added.Count == 0) return @base;
        var items = PerchJson.CopyItems(@base.Items);
        foreach (var k in added) if (items.Remove(k)) forgotten.Add(k);
        return forgotten.Count == 0 ? @base : new SyncBase(items, @base.ETag, @base.Revision, @base.SyncedAt);
    }
}
