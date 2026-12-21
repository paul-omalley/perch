using System.Text;
using NAudio.Wave;
using Perch.Platform;
using Perch.Pointer.Core.Teleprompter;
using Whisper.net;

namespace Perch.Pointer.Teleprompter;

/// <summary>
/// Local speech follower powered by NAudio (<see cref="WaveInEvent"/>, 16 kHz mono PCM) and Whisper.net.
/// Keeps audio strictly in memory in a rolling 12-second buffer; nothing is ever written to disk or logged.
/// </summary>
internal sealed class WhisperFollower : IDisposable
{
    public const int SampleRate = 16000;
    public const double WindowSeconds = 8.0;
    public const double StepSeconds = 1.0;
    public const double BufferSeconds = 12.0;
    public const float SilenceRms = 0.002f;

    public string ModelId { get; }
    private readonly string modelPath;
    private readonly Action<Action> dispatch;
    private readonly object gate = new();
    private readonly RollingSamples buffer = new((int)(BufferSeconds * SampleRate));

    private WaveInEvent? waveIn;
    private WhisperFactory? factory;
    private WhisperProcessor? processor;
    private CancellationTokenSource? loopCts;
    private Task? loopTask;
    private int session;
    private int generation;
    private bool active;
    private bool disposed;

    public Action<string>? OnTranscript { get; set; }
    public Action<TeleprompterVoiceStatusText.Status>? OnStatus { get; set; }

    public WhisperFollower(string modelId, string modelPath, Action<Action> dispatch)
    {
        ModelId = modelId;
        this.modelPath = modelPath;
        this.dispatch = dispatch;
    }

    public static IReadOnlyList<(string Id, string Name)> ListMicrophones()
    {
        var list = new List<(string Id, string Name)>();
        try
        {
            var count = WaveInEvent.DeviceCount;
            for (var i = 0; i < count; i++)
            {
                var caps = WaveInEvent.GetCapabilities(i);
                var name = string.IsNullOrWhiteSpace(caps.ProductName) ? $"Microphone {i + 1}" : caps.ProductName.Trim();
                list.Add((name, name));
            }
        }
        catch { }
        return list;
    }

    public async Task StartAsync(string microphoneId)
    {
        int mySession;
        CancellationToken ct;
        lock (gate)
        {
            if (disposed) return;
            StopInternalLocked();
            session++;
            generation++;
            active = true;
            buffer.Clear();
            mySession = session;
            loopCts = new CancellationTokenSource();
            ct = loopCts.Token;
        }

        DeliverStatus(new TeleprompterVoiceStatusText.Status.Preparing("Loading the speech model"), mySession);
        try
        {
            await Task.Run(() => EnsureModelLoaded(mySession), ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            return;
        }
        catch (Exception e)
        {
            Log.Warn("teleprompter: speech model failed to load: " + e.GetType().Name);
            DeliverStatus(new TeleprompterVoiceStatusText.Status.Failed("The speech model could not be loaded."), mySession);
            return;
        }

        if (!IsCurrent(mySession)) return;
        DeliverStatus(new TeleprompterVoiceStatusText.Status.Preparing("Opening the microphone"), mySession);

        try
        {
            var deviceNumber = ResolveMicrophoneIndex(microphoneId);
            var wi = new WaveInEvent
            {
                DeviceNumber = deviceNumber,
                WaveFormat = new WaveFormat(SampleRate, 16, 1),
                BufferMilliseconds = 100,
            };
            wi.DataAvailable += (_, args) => OnAudioData(args.Buffer, args.BytesRecorded, mySession);
            wi.RecordingStopped += (_, args) =>
            {
                if (args.Exception != null && IsCurrent(mySession))
                    DeliverStatus(new TeleprompterVoiceStatusText.Status.Failed("The microphone stopped unexpectedly."), mySession);
            };
            wi.StartRecording();
            lock (gate)
            {
                if (!active || session != mySession || disposed)
                {
                    SafeStopWaveIn(wi);
                    return;
                }
                waveIn = wi;
                loopTask = Task.Run(() => TranscribeLoopAsync(mySession, ct), ct);
            }
            DeliverStatus(new TeleprompterVoiceStatusText.Status.Listening(), mySession);
        }
        catch (Exception e)
        {
            Log.Warn("teleprompter: microphone did not start: " + e.GetType().Name);
            Stop();
            DeliverStatus(new TeleprompterVoiceStatusText.Status.Failed("Voice mode could not open the microphone. Check that one is connected and allowed in Windows Settings."), mySession);
        }
    }

    public void Stop()
    {
        lock (gate) { StopInternalLocked(); }
        dispatch(() => OnStatus?.Invoke(new TeleprompterVoiceStatusText.Status.Idle()));
    }

    public void ClearHypothesis()
    {
        lock (gate)
        {
            generation++;
            buffer.Clear();
        }
    }

    private void StopInternalLocked()
    {
        session++;
        generation++;
        active = false;
        buffer.Clear();
        try { loopCts?.Cancel(); } catch { }
        loopCts?.Dispose();
        loopCts = null;
        if (waveIn != null)
        {
            SafeStopWaveIn(waveIn);
            waveIn = null;
        }
    }

    private void EnsureModelLoaded(int mySession)
    {
        lock (gate)
        {
            if (processor != null || !active || session != mySession) return;
        }
        var f = WhisperFactory.FromPath(modelPath);
        var p = f.CreateBuilder()
            .WithLanguage("en")
            .WithTemperature(0f)
            .WithTemperatureInc(0f)
            .WithNoContext()
            .WithSingleSegment()
            .WithPrintTimestamps(false)
            .Build();
        lock (gate)
        {
            if (!active || session != mySession || disposed)
            {
                try { p.DisposeAsync().AsTask().GetAwaiter().GetResult(); } catch { }
                f.Dispose();
                return;
            }
            factory = f;
            processor = p;
        }
    }

    private async Task TranscribeLoopAsync(int mySession, CancellationToken ct)
    {
        var windowCount = (int)(WindowSeconds * SampleRate);
        long lastTotal = -1;
        while (!ct.IsCancellationRequested && IsCurrent(mySession))
        {
            var began = DateTime.UtcNow;
            float[] samples;
            long total;
            int gen;
            WhisperProcessor? proc;
            lock (gate)
            {
                if (!active || session != mySession || processor == null) break;
                samples = buffer.Latest(windowCount);
                total = buffer.TotalAppended;
                gen = generation;
                proc = processor;
            }

            if (total != lastTotal && samples.Length >= SampleRate / 2 && proc != null)
            {
                lastTotal = total;
                var text = "";
                if (RollingSamples.Rms(samples) >= SilenceRms)
                {
                    var sb = new StringBuilder();
                    try
                    {
                        await foreach (var segment in proc.ProcessAsync(samples, ct).ConfigureAwait(false))
                        {
                            if (!string.IsNullOrEmpty(segment.Text))
                            {
                                if (sb.Length > 0) sb.Append(' ');
                                sb.Append(segment.Text);
                            }
                        }
                        text = sb.ToString();
                    }
                    catch (OperationCanceledException) { break; }
                    catch (Exception e) { Log.Warn("teleprompter: decode error: " + e.GetType().Name); }
                }

                if (IsCurrent(mySession) && IsGeneration(gen))
                {
                    var hypothesis = text;
                    dispatch(() =>
                    {
                        if (IsCurrent(mySession) && IsGeneration(gen))
                            OnTranscript?.Invoke(hypothesis);
                    });
                }
            }

            var waitMs = (int)Math.Max(0, StepSeconds * 1000.0 - (DateTime.UtcNow - began).TotalMilliseconds);
            if (waitMs > 0)
            {
                try { await Task.Delay(waitMs, ct).ConfigureAwait(false); }
                catch (OperationCanceledException) { break; }
            }
        }
    }

    private void OnAudioData(byte[] pcm, int bytesRecorded, int mySession)
    {
        var sampleCount = bytesRecorded / 2;
        if (sampleCount <= 0) return;
        var floats = new float[sampleCount];
        for (var i = 0; i < sampleCount; i++)
            floats[i] = BitConverter.ToInt16(pcm, i * 2) / 32768f;
        lock (gate)
        {
            if (active && session == mySession)
                buffer.Append(floats);
        }
    }

    private static int ResolveMicrophoneIndex(string microphoneId)
    {
        var count = WaveInEvent.DeviceCount;
        if (count <= 0) throw new InvalidOperationException("No microphone found.");
        if (string.IsNullOrWhiteSpace(microphoneId)) return 0;
        for (var i = 0; i < count; i++)
        {
            var name = WaveInEvent.GetCapabilities(i).ProductName?.Trim();
            if (string.Equals(name, microphoneId.Trim(), StringComparison.OrdinalIgnoreCase))
                return i;
        }
        throw new InvalidOperationException("The selected microphone is not connected.");
    }

    private bool IsCurrent(int mySession) { lock (gate) { return active && session == mySession && !disposed; } }
    private bool IsGeneration(int gen) { lock (gate) { return generation == gen; } }

    private void DeliverStatus(TeleprompterVoiceStatusText.Status status, int mySession)
    {
        dispatch(() =>
        {
            if (IsCurrent(mySession) || status is TeleprompterVoiceStatusText.Status.Failed)
                OnStatus?.Invoke(status);
        });
    }

    private static void SafeStopWaveIn(WaveInEvent wi)
    {
        try { wi.StopRecording(); } catch { }
        try { wi.Dispose(); } catch { }
    }

    public void Dispose()
    {
        WhisperProcessor? p;
        WhisperFactory? f;
        lock (gate)
        {
            if (disposed) return;
            disposed = true;
            StopInternalLocked();
            p = processor; processor = null;
            f = factory; factory = null;
        }
        if (p != null) { try { p.DisposeAsync().AsTask().GetAwaiter().GetResult(); } catch { } }
        f?.Dispose();
    }
}
