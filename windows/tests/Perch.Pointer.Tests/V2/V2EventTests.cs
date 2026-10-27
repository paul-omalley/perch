using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

public class EventBusTests
{
    private static EventBus Bus(int capacity = 500, int queue = 256) => new(new FixedClock(new DateTimeOffset(2026, 10, 27, 9, 0, 0, TimeSpan.FromHours(11))), "c41e9a02", capacity, queue);
    private static JsonObject D(string k = "x") => new() { ["k"] = k };

    [Fact]
    public void IdsStartAtTwoAndRise()
    {
        var bus = Bus();
        Assert.Equal(1, bus.LastId);
        Assert.Equal(2, bus.Publish("job.updated", D()).Id);
        Assert.Equal(3, bus.Publish("feature.changed", D()).Id);
        Assert.Equal(3, bus.LastId);
    }

    [Fact]
    public void FrameHasIdEventAndOneLineOfData()
    {
        var e = Bus().Publish("device.connected", new JsonObject { ["device"] = new JsonObject { ["id"] = "mxMaster3S" } });
        Assert.Equal("id: 2\nevent: device.connected\ndata: {\"id\":2,\"type\":\"device.connected\",\"time\":\"2026-10-27T09:00:00+11:00\",\"data\":{\"device\":{\"id\":\"mxMaster3S\"}}}\n\n", e.ToFrame());
    }

    [Fact]
    public void FilterAcceptsExactAndPrefixGlobsAndAlwaysStreamEvents()
    {
        var f = EventFilter.Parse("job.updated, device.*");
        Assert.True(f.Matches("job.updated")); Assert.True(f.Matches("device.connected")); Assert.True(f.Matches("device.disconnected"));
        Assert.False(f.Matches("feature.changed")); Assert.True(f.Matches("stream.hello"));
        Assert.True(EventFilter.Parse(null).Matches("anything"));
        Assert.True(EventFilter.Parse("*").Matches("setting.changed"));
    }

    [Fact]
    public void ReplayReturnsWhatIsStillInTheRing()
    {
        var bus = Bus(capacity: 3);
        for (var i = 0; i < 5; i++) bus.Publish("job.updated", D(i.ToString()));      // ids 2..6, ring keeps 4,5,6
        using var recent = bus.Open(4, EventFilter.All)!;
        Assert.Null(recent.Lost);
        Assert.Equal(new long[] { 5, 6 }, recent.Replay.Select(e => e.Id));
        using var tooOld = bus.Open(1, EventFilter.All)!;
        Assert.Equal("since-too-old", tooOld.Lost!["reason"]!.GetValue<string>());
        Assert.Equal(2, tooOld.Lost["missed"]!.GetValue<long>());
        Assert.Equal(4, tooOld.Lost["oldestId"]!.GetValue<long>());
        Assert.Empty(tooOld.Replay);
        using var fromFuture = bus.Open(99, EventFilter.All)!;
        Assert.Equal("restarted", fromFuture.Lost!["reason"]!.GetValue<string>());
        using var caughtUp = bus.Open(6, EventFilter.All)!;
        Assert.Null(caughtUp.Lost); Assert.Empty(caughtUp.Replay);
    }

    [Fact]
    public void ReplayHonoursTheFilter()
    {
        var bus = Bus();
        bus.Publish("job.updated", D()); bus.Publish("feature.changed", D()); bus.Publish("job.updated", D());
        using var sub = bus.Open(1, EventFilter.Parse("feature.*"))!;
        Assert.Equal(new long[] { 3 }, sub.Replay.Select(e => e.Id));
    }

    [Fact]
    public void AtMostEightStreams()
    {
        var bus = Bus();
        var subs = Enumerable.Range(0, 8).Select(_ => bus.Open(null, EventFilter.All)).ToList();
        Assert.All(subs, s => Assert.NotNull(s));
        Assert.Equal(8, bus.StreamCount);
        Assert.Null(bus.Open(null, EventFilter.All));
        subs[0]!.Dispose();
        Assert.NotNull(bus.Open(null, EventFilter.All));
    }

    [Fact]
    public async Task ALiveStreamGetsHelloThenEventsAndAHeartbeat()
    {
        var bus = Bus();
        var sub = bus.Open(null, EventFilter.All)!;
        var frames = new List<string>();
        using var cts = new CancellationTokenSource();
        var run = EventStream.RunAsync(bus, sub, "9c2e-42", "2.0", 0.05, (t, _) => { lock (frames) frames.Add(t); return Task.CompletedTask; }, cts.Token);
        await Task.Delay(30);
        bus.Publish("job.updated", D());
        await Task.Delay(200);
        cts.Cancel();
        try { await run; } catch (OperationCanceledException) { }
        string[] snapshot; lock (frames) snapshot = frames.ToArray();
        Assert.StartsWith("id: 1\nevent: stream.hello\ndata: ", snapshot[0]);
        Assert.Contains("\"epoch\":\"c41e9a02\"", snapshot[0]);
        Assert.Contains("\"lastId\":1", snapshot[0]);
        Assert.Contains("\"revision\":\"9c2e-42\"", snapshot[0]);
        Assert.Contains(snapshot, f => f.StartsWith("id: 2\nevent: job.updated"));
        Assert.Contains(snapshot, f => f == ": hb\n\n");
        Assert.Equal(0, bus.StreamCount);                      // disposing the stream frees its slot
    }

    [Fact]
    public async Task ASlowClientIsToldAndDropped()
    {
        var bus = Bus(queue: 4);
        var sub = bus.Open(null, EventFilter.All)!;
        for (var i = 0; i < 10; i++) bus.Publish("job.updated", D(i.ToString()));      // nobody is reading: the queue of 4 overflows
        Assert.True(sub.Slow);
        var frames = new List<string>();
        await EventStream.RunAsync(bus, sub, "r-1", "2.0", 5, (t, _) => { frames.Add(t); return Task.CompletedTask; }, default);
        Assert.Contains(frames, f => f.Contains("event: stream.lost") && f.Contains("slow-client"));
    }

    [Fact]
    public async Task LostMarkerComesAfterHelloAndBeforeLiveEvents()
    {
        var bus = Bus(capacity: 2);
        for (var i = 0; i < 5; i++) bus.Publish("job.updated", D());
        var sub = bus.Open(1, EventFilter.All)!;
        var frames = new List<string>();
        using var cts = new CancellationTokenSource(100);
        try { await EventStream.RunAsync(bus, sub, "r", "2.0", 0.02, (t, _) => { frames.Add(t); return Task.CompletedTask; }, cts.Token); } catch (OperationCanceledException) { }
        Assert.Contains("stream.hello", frames[0]);
        Assert.Contains("stream.lost", frames[1]); Assert.Contains("since-too-old", frames[1]);
    }
}
