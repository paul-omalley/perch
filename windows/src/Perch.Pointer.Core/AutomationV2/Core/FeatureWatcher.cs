using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// Raises <c>feature.changed</c> for any feature of the state that switches on or off (or changes its detail), whoever caused it: the UI, the API, a link, a button.
/// The app calls <see cref="PollAsync"/> about once a second and right after a command; the first poll only remembers the state.
/// </summary>
public sealed class FeatureWatcher
{
    private readonly IAutomationHost host;
    private readonly EventBus events;
    private readonly SemaphoreSlim gate = new(1, 1);
    private JsonObject? last;

    public FeatureWatcher(IAutomationHost host, EventBus events) { this.host = host; this.events = events; }

    public async Task PollAsync()
    {
        if (!await gate.WaitAsync(0).ConfigureAwait(false)) return;
        try
        {
            var state = (await host.SnapshotAsync().ConfigureAwait(false)).ToJson();
            foreach (var e in Diff(last, state)) events.Publish("feature.changed", e);
            last = state;
        }
        catch (Exception) { /* the app is not ready, or is closing: try again at the next poll */ }
        finally { gate.Release(); }
    }

    /// <summary>The <c>feature.changed</c> payloads between two states (the JSON of <see cref="AutomationState"/>). Nothing when there is no earlier state.</summary>
    public static IEnumerable<JsonObject> Diff(JsonObject? before, JsonObject after)
    {
        if (before?["features"] is not JsonObject was || after["features"] is not JsonObject now) yield break;
        foreach (var kv in now)
        {
            var current = kv.Value as JsonObject;
            if (current == null) continue;
            var previous = was[kv.Key] as JsonObject;
            if (previous != null && previous.ToJsonString() == current.ToJsonString()) continue;
            var e = new JsonObject { ["feature"] = kv.Key, ["on"] = current["on"]?.GetValue<bool>() ?? false };
            if (current["detail"] != null) e["detail"] = current["detail"]!.DeepClone();
            if (current["endsAt"] != null) e["endsAt"] = current["endsAt"]!.DeepClone();
            yield return e;
        }
    }
}
