using Perch.Platform;
using Perch.Platform.Features;
using Perch.Sync.Core;

namespace Perch.Sync;

internal sealed class KeyUseSettings
{
    /// <summary>Keyboards (device kinds) whose key presses are being counted. Empty by default: it is opt-in, per keyboard.</summary>
    public List<string> Enabled { get; set; } = new();
}

/// <summary>
/// Key use, opt-in per keyboard: how many times each key is pressed, per day. The host delivers key down and up for the chosen keyboards
/// only, never while a password field might have the focus, and nothing at all until this asks. What is kept is a total per key per day
/// in <c>health\keys-&lt;device&gt;.json</c>: never the order, never text, never the time of day. Nothing about keys is ever logged.
/// </summary>
internal sealed class KeyUseService
{
    private readonly IPerchHost host;
    private readonly string settingsFile;
    private readonly KeyActivityStore store;
    private readonly object gate = new();
    private readonly Dictionary<string, KeyUseCounter> counters = new(StringComparer.Ordinal);
    private KeyUseSettings settings;
    private IDisposable? handle;
    private Timer? flushTimer;

    /// <summary>Raised on the UI thread when the choice of keyboards changes.</summary>
    public event Action? Changed;

    public KeyUseService(IPerchHost host, string healthFolder)
    {
        this.host = host;
        store = new KeyActivityStore(healthFolder);
        settingsFile = Path.Combine(healthFolder, "key-use-settings.json");
        settings = JsonFile.Load<KeyUseSettings>(settingsFile);
    }

    public bool IsEnabled(string kind) { lock (gate) return settings.Enabled.Contains(kind); }

    /// <summary>On the UI thread: ask the host for the keyboards switched on, and save what is counted every minute.</summary>
    public void Start()
    {
        Apply();
        flushTimer = new Timer(_ => Flush(), null, TimeSpan.FromSeconds(60), TimeSpan.FromSeconds(60));
        try { AppDomain.CurrentDomain.ProcessExit += OnExit; } catch (Exception) { }
    }

    private void OnExit(object? sender, EventArgs e) => Flush();

    public void SetEnabled(string kind, bool on)
    {
        lock (gate)
        {
            if (on) { if (!settings.Enabled.Contains(kind)) settings.Enabled.Add(kind); }
            else settings.Enabled.Remove(kind);
            JsonFile.Save(settingsFile, settings);
        }
        Apply();
        if (!on) Flush();
        Changed?.Invoke();
    }

    /// <summary>The PC woke or unlocked: ask the host again (it may have let go of the keyboards).</summary>
    public void Resumed() => Apply();

    /// <summary>(Re)make the one request that covers every keyboard switched on. Call on the UI thread.</summary>
    private void Apply()
    {
        string[] kinds;
        lock (gate) kinds = settings.Enabled.ToArray();
        try { handle?.Dispose(); } catch (Exception) { }
        handle = null;
        if (kinds.Length == 0) return;
        try { handle = host.RequestKeyPresses(kinds, OnKey); }
        catch (Exception e) { Log.Warn("Key use could not start: " + e.GetType().Name); }
    }

    // Called for every key down and up of a counted keyboard. Deliberately no logging of any kind here.
    private void OnKey(KeyPress key)
    {
        var now = DateTimeOffset.Now;
        lock (gate)
        {
            if (!settings.Enabled.Contains(key.Kind)) return;
            CounterFor(key.Kind).Feed(key.Usage, key.Down, key.TimeNanoseconds, now);
        }
    }

    private KeyUseCounter CounterFor(string kind)
    {
        if (!counters.TryGetValue(kind, out var c)) counters[kind] = c = new KeyUseCounter(store.Load(kind));
        return c;
    }

    /// <summary>A copy of what is counted for a keyboard (so a page can read it while keys keep arriving).</summary>
    public KeyActivityLog Snapshot(string kind)
    {
        lock (gate) return KeyActivityLog.FromJson(CounterFor(kind).Log.ToJson());
    }

    public void Reset(string kind)
    {
        lock (gate) { CounterFor(kind).Reset(); }
        Flush();
    }

    /// <summary>Write whatever changed. Also on switching off, on stop and on exit.</summary>
    public void Flush()
    {
        try
        {
            lock (gate)
                foreach (var (kind, c) in counters)
                    if (c.Dirty && store.Save(kind, c.Log)) c.Dirty = false;
        }
        catch (Exception e) { Log.Warn("Key use could not be saved: " + e.GetType().Name); }
    }

    public void Stop()
    {
        try { handle?.Dispose(); } catch (Exception) { }
        handle = null;
        flushTimer?.Dispose();
        Flush();
        try { AppDomain.CurrentDomain.ProcessExit -= OnExit; } catch (Exception) { }
    }
}
