using System.Net.WebSockets;
using System.Text;
using System.Windows;
using Perch.Platform;
using Perch.Pointer.Core.Audio;

namespace Perch.Pointer.Audio;

/// <summary>
/// JSON-RPC 2.0 WebSocket client for Elgato Wave Link (ws://127.0.0.1:1884..1893, Origin: streamdeck://).
/// All mutable state is confined to the dispatcher/UI thread via <see cref="dispatch"/>; socket I/O runs in background tasks
/// tagged by socket generation so callbacks from closed sockets are ignored.
/// </summary>
public sealed class WaveLinkClient : IWaveLinkService, IDisposable
{
    private static readonly TimeSpan AttemptTimeout = TimeSpan.FromMilliseconds(1500);
    private static readonly TimeSpan RetryInterval = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan HoldOffAfterError = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan PingInterval = TimeSpan.FromSeconds(10);

    private enum Phase { Idle, Probing, Fetching, Ready }
    private enum PurposeKind { ApplicationInfo, Inputs, Write }
    private readonly record struct Purpose(PurposeKind Kind, string? DeviceId = null);

    private readonly Action<Action> dispatch;
    private Phase phase = Phase.Idle;
    private int probeIndex;
    private ClientWebSocket? socket;
    private CancellationTokenSource? socketCts;
    private int generation;
    private int nextId = 1;
    private readonly Dictionary<int, Purpose> requests = new();
    private bool refetchInFlight;
    private bool retryScheduled;
    private bool wantsConnection;
    private bool disposed;
    private readonly Dictionary<string, DateTimeOffset> heldBack = new(StringComparer.Ordinal);
    private List<WaveLinkInput> inputs = new();

    public WaveLinkClient(Action<Action>? dispatch = null)
    {
        this.dispatch = dispatch ?? DefaultDispatch;
    }

    public bool IsReachable { get; private set; }
    public int? Port { get; private set; }
    public IReadOnlyList<WaveLinkInput> Inputs => inputs;
    public Action? OnChange { get; set; }

    public bool WantsConnection
    {
        get => wantsConnection;
        set
        {
            if (wantsConnection == value || disposed) return;
            wantsConnection = value;
            if (wantsConnection) dispatch(ConnectIfNeeded);
            else Stop();
        }
    }

    public bool SetMuted(bool muted, string deviceId, string inputId)
    {
        if (!IsReachable || phase != Phase.Ready || socket == null || socket.State != WebSocketState.Open) return false;
        if (heldBack.TryGetValue(deviceId, out var until))
        {
            if (until > DateTimeOffset.UtcNow)
            {
                Log.Info("Wave Link: mute skipped, device had an error reply less than 5 seconds ago");
                return false;
            }
            heldBack.Remove(deviceId);
        }
        var idx = inputs.FindIndex(x => x.DeviceId == deviceId && x.InputId == inputId);
        if (idx < 0) return false;

        var id = Register(new Purpose(PurposeKind.Write, deviceId));
        Send(WaveLinkWire.SetMutedRequest(id, deviceId, inputId, muted), socket, generation);
        if (inputs[idx].IsMuted != muted)
        {
            inputs[idx] = inputs[idx] with { IsMuted = muted };
            OnChange?.Invoke();
        }
        return true;
    }

    /// <summary>One-shot diagnostic probe across ports 1884..1893 without keeping a persistent connection open.</summary>
    public static async Task<string> ProbeAsync(CancellationToken ct = default)
    {
        var sb = new StringBuilder();
        for (var i = 0; i < WaveLinkWire.PortCount; i++)
        {
            var port = WaveLinkWire.FirstPort + i;
            using var ws = new ClientWebSocket();
            ws.Options.SetRequestHeader("Origin", WaveLinkWire.OriginHeader);
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(AttemptTimeout);
            try
            {
                await ws.ConnectAsync(new Uri($"ws://127.0.0.1:{port}"), timeoutCts.Token).ConfigureAwait(false);
                var req = Encoding.UTF8.GetBytes(WaveLinkWire.ApplicationInfoRequest(1));
                await ws.SendAsync(req, WebSocketMessageType.Text, true, timeoutCts.Token).ConfigureAwait(false);
                var reply = await ReadTextMessageAsync(ws, timeoutCts.Token).ConfigureAwait(false);
                if (reply != null && WaveLinkWire.IsWaveLinkApplicationInfo(reply))
                {
                    sb.AppendLine($"Wave Link responded on port {port}.");
                    var inReq = Encoding.UTF8.GetBytes(WaveLinkWire.InputDevicesRequest(2));
                    await ws.SendAsync(inReq, WebSocketMessageType.Text, true, timeoutCts.Token).ConfigureAwait(false);
                    var inReply = await ReadTextMessageAsync(ws, timeoutCts.Token).ConfigureAwait(false);
                    var list = inReply != null ? WaveLinkWire.ParseInputs(inReply) : Array.Empty<WaveLinkInput>();
                    sb.AppendLine($"Inputs reporting mute: {list.Count}");
                    foreach (var item in list)
                        sb.AppendLine($"  - {item.DeviceId} / {item.InputId} (wave={item.IsWaveDevice}, muted={item.IsMuted})");
                    return sb.ToString();
                }
                sb.AppendLine($"Port {port}: answered, not Wave Link.");
            }
            catch (Exception e)
            {
                sb.AppendLine($"Port {port}: {e.GetType().Name}");
            }
        }
        sb.AppendLine("Wave Link was not found on ports 1884..1893.");
        return sb.ToString();
    }

    private static void DefaultDispatch(Action work)
    {
        var d = Application.Current?.Dispatcher;
        if (d == null || d.CheckAccess()) work();
        else d.BeginInvoke(work);
    }

    private void ConnectIfNeeded()
    {
        if (disposed || !wantsConnection || phase != Phase.Idle || retryScheduled) return;
        TryPort(0);
    }

    private void TryPort(int index)
    {
        CloseSocket();
        if (disposed || !wantsConnection) { phase = Phase.Idle; return; }
        if (index >= WaveLinkWire.PortCount)
        {
            phase = Phase.Idle;
            ScheduleRetry();
            return;
        }
        var port = WaveLinkWire.FirstPort + index;
        var ws = new ClientWebSocket();
        ws.Options.SetRequestHeader("Origin", WaveLinkWire.OriginHeader);
        ws.Options.KeepAliveInterval = PingInterval;
        var cts = new CancellationTokenSource();
        generation++;
        var gen = generation;
        socket = ws;
        socketCts = cts;
        Port = port;
        probeIndex = index;
        phase = Phase.Probing;

        _ = ConnectAndRunAsync(ws, port, gen, cts.Token);
        _ = Task.Delay(AttemptTimeout, cts.Token).ContinueWith(_ =>
        {
            dispatch(() =>
            {
                if (gen != generation || phase == Phase.Ready) return;
                if (phase == Phase.Probing) TryPort(probeIndex + 1);
                else Lost();
            });
        }, TaskContinuationOptions.OnlyOnRanToCompletion);
    }

    private async Task ConnectAndRunAsync(ClientWebSocket ws, int port, int gen, CancellationToken ct)
    {
        try
        {
            await ws.ConnectAsync(new Uri($"ws://127.0.0.1:{port}"), ct).ConfigureAwait(false);
            dispatch(() =>
            {
                if (gen != generation) return;
                Send(WaveLinkWire.ApplicationInfoRequest(Register(new Purpose(PurposeKind.ApplicationInfo))), ws, gen);
            });
            while (!ct.IsCancellationRequested && ws.State == WebSocketState.Open)
            {
                var text = await ReadTextMessageAsync(ws, ct).ConfigureAwait(false);
                if (text == null) break;
                dispatch(() =>
                {
                    if (gen == generation) HandleMessage(text);
                });
            }
            dispatch(() => { if (gen == generation) Failed(); });
        }
        catch (OperationCanceledException) { }
        catch (Exception)
        {
            dispatch(() => { if (gen == generation) Failed(); });
        }
    }

    private static async Task<string?> ReadTextMessageAsync(ClientWebSocket ws, CancellationToken ct)
    {
        var buffer = new byte[4096];
        using var ms = new MemoryStream();
        while (true)
        {
            var res = await ws.ReceiveAsync(buffer, ct).ConfigureAwait(false);
            if (res.MessageType == WebSocketMessageType.Close) return null;
            ms.Write(buffer, 0, res.Count);
            if (res.EndOfMessage) return Encoding.UTF8.GetString(ms.ToArray());
        }
    }

    private int Register(Purpose purpose)
    {
        var id = nextId++;
        requests[id] = purpose;
        return id;
    }

    private void Send(string text, ClientWebSocket ws, int gen)
    {
        var bytes = Encoding.UTF8.GetBytes(text);
        var ct = socketCts?.Token ?? CancellationToken.None;
        _ = Task.Run(async () =>
        {
            try { await ws.SendAsync(bytes, WebSocketMessageType.Text, true, ct).ConfigureAwait(false); }
            catch (Exception) { dispatch(() => { if (gen == generation) Failed(); }); }
        }, ct);
    }

    private void HandleMessage(string json)
    {
        switch (WaveLinkWire.ParseMessage(json))
        {
            case WaveLinkWire.WireMessage.Response r:
                if (!requests.Remove(r.Id, out var purpose)) return;
                switch (purpose.Kind)
                {
                    case PurposeKind.ApplicationInfo:
                        if (phase != Phase.Probing) return;
                        if (r.Ok && WaveLinkWire.IsWaveLinkApplicationInfo(json))
                        {
                            phase = Phase.Fetching;
                            FetchInputs();
                        }
                        else
                        {
                            TryPort(probeIndex + 1);
                        }
                        break;
                    case PurposeKind.Inputs:
                        refetchInFlight = false;
                        InputsArrived(json, r.Ok);
                        break;
                    case PurposeKind.Write:
                        if (!r.Ok && purpose.DeviceId != null) WriteRefused(purpose.DeviceId);
                        break;
                }
                break;
            case WaveLinkWire.WireMessage.Notification n:
                if (phase != Phase.Ready) return;
                if (n.Method == "inputDeviceChanged")
                {
                    var next = WaveLinkWire.ApplyChange(json, inputs);
                    if (!ReferenceEquals(next, inputs))
                    {
                        inputs = next.ToList();
                        OnChange?.Invoke();
                    }
                }
                else if (WaveLinkWire.NeedsRefetch(n.Method))
                {
                    FetchInputs();
                }
                break;
        }
    }

    private void FetchInputs()
    {
        if (socket == null || refetchInFlight) return;
        refetchInFlight = true;
        Send(WaveLinkWire.InputDevicesRequest(Register(new Purpose(PurposeKind.Inputs))), socket, generation);
    }

    private void InputsArrived(string json, bool ok)
    {
        if (phase == Phase.Fetching)
        {
            if (!ok) { Lost(); return; }
            inputs = WaveLinkWire.ParseInputs(json).ToList();
            phase = Phase.Ready;
            IsReachable = true;
            Log.Info($"Wave Link: connected on port {Port}, {inputs.Count} inputs report a mute");
            OnChange?.Invoke();
        }
        else if (phase == Phase.Ready && ok)
        {
            var next = WaveLinkWire.ParseInputs(json).ToList();
            if (!next.SequenceEqual(inputs))
            {
                inputs = next;
                OnChange?.Invoke();
            }
        }
    }

    private void WriteRefused(string deviceId)
    {
        Log.Info("Wave Link: mute refused with an error reply, holding back writes for 5 seconds");
        heldBack[deviceId] = DateTimeOffset.UtcNow + HoldOffAfterError;
        FetchInputs();
    }

    private void Failed()
    {
        if (phase == Phase.Probing) TryPort(probeIndex + 1);
        else Lost();
    }

    private void Lost()
    {
        var was = IsReachable;
        CloseSocket();
        phase = Phase.Idle;
        IsReachable = false;
        inputs.Clear();
        if (was)
        {
            Log.Info("Wave Link: disconnected");
            OnChange?.Invoke();
        }
        ScheduleRetry();
    }

    private void ScheduleRetry()
    {
        if (disposed || !wantsConnection || retryScheduled) return;
        retryScheduled = true;
        _ = Task.Delay(RetryInterval).ContinueWith(_ =>
        {
            dispatch(() =>
            {
                retryScheduled = false;
                ConnectIfNeeded();
            });
        }, TaskContinuationOptions.OnlyOnRanToCompletion);
    }

    private void CloseSocket()
    {
        generation++;
        try { socketCts?.Cancel(); } catch { }
        try { socket?.Dispose(); } catch { }
        try { socketCts?.Dispose(); } catch { }
        socket = null;
        socketCts = null;
        requests.Clear();
        refetchInFlight = false;
    }

    private void Stop()
    {
        CloseSocket();
        phase = Phase.Idle;
        IsReachable = false;
        inputs.Clear();
        heldBack.Clear();
        Port = null;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        wantsConnection = false;
        Stop();
    }
}
