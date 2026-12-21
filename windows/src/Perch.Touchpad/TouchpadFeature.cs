using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Hid;
using Perch.Touchpad.Core;

namespace Perch.Touchpad;

/// <summary>
/// Custom gestures on a Windows Precision Touchpad (the Mac app's Trackpad gestures, with the same config): taps with two to five
/// fingers, three and four finger swipes, and taps in the corners. They are controls of one device, "trackpad", so they are bound on
/// the Buttons page like a mouse button, with the same per-app and per-device scoping.
///
/// Windows gives ordinary apps no direct access to the touchpad, but Raw Input delivers its HID reports. Perch listens only while a
/// gesture is bound (and Perch is not paused) or the Touchpad page is open, and only observes: the touchpad still does what Windows
/// would do, so Windows' own touchpad gestures need switching off if they overlap (the page says which).
/// </summary>
public sealed class TouchpadFeature : IPerchFeature
{
    private IPerchHost? host;
    private TouchpadMonitor? monitor;
    private IReadOnlyList<HidInfo> pads = Array.Empty<HidInfo>();
    private int pagesOpen;
    private string lastSignature = "";
    private bool stopped;

    // The title and the controls are registered as soon as the feature exists, which is before anything lists devices or controls.
    static TouchpadFeature()
    {
        DeviceKinds.RegisterTitle(TouchpadGestures.DeviceKind, "Touchpad");
        ControlCatalog.RegisterProvider(kind => kind == TouchpadGestures.DeviceKind ? TouchpadGestures.Controls() : Array.Empty<ControlInfo>());
    }

    public string Id => "touchpad";
    public event Action? DevicesChanged;

    internal IPerchHost? Host => host;
    internal TouchpadMonitor? Monitor => monitor;
    internal int PadCount => pads.Count;
    internal IReadOnlyList<string> PadNames => pads.Select(p => string.IsNullOrWhiteSpace(p.Product) ? "Touchpad" : p.Product!.Trim()).ToList();

    public void Start(IPerchHost host)
    {
        this.host = host;
        try
        {
            monitor = new TouchpadMonitor(host);
            monitor.ApplySettings(TouchpadConfig.Settings(host.Config));
            monitor.ProblemChanged += () => Evaluate();
            host.ConfigChanged += OnConfigChanged;
            host.PausedChanged += OnPausedChanged;
            host.SystemResumed += OnResumed;
            HidWatcher.Instance.Changed += OnHidChanged;
            HidWatcher.Instance.Start();
            // Looking for pads opens every HID device once to describe it, which can take a moment: not on the UI thread.
            Task.Run(() =>
            {
                try { var found = Find(); host.RunOnUi(() => SetPads(found)); }
                catch (Exception e) { Log.Warn("Touchpad: could not look for touchpads: " + e.Message); }
            });
        }
        catch (Exception e)
        {
            Log.Error("Touchpad feature could not start", e);
        }
    }

    public void Stop()
    {
        stopped = true;
        try
        {
            if (host != null)
            {
                host.ConfigChanged -= OnConfigChanged;
                host.PausedChanged -= OnPausedChanged;
                host.SystemResumed -= OnResumed;
            }
            HidWatcher.Instance.Changed -= OnHidChanged;
            monitor?.Dispose();          // takes the Raw Input registration off and closes the hidden window
        }
        catch (Exception e) { Log.Warn("Touchpad: stopping failed: " + e.Message); }
        monitor = null;
    }

    // ---- finding the pad

    private static List<HidInfo> Find(IReadOnlyList<HidInfo>? snapshot = null)
    {
        static bool IsTouchpad(HidInfo h) => h.UsagePage == PtpUsages.TouchPadUsagePage && h.Usage == PtpUsages.TouchPadUsage;
        return snapshot != null ? snapshot.Where(IsTouchpad).ToList() : HidEnumerator.List(IsTouchpad);
    }

    private void OnHidChanged(IReadOnlyList<HidInfo> all)
    {
        var h = host;
        if (h == null || stopped) return;
        var found = Find(all);
        h.RunOnUi(() => SetPads(found));
    }

    private void SetPads(List<HidInfo> found)
    {
        if (stopped) return;
        var same = found.Count == pads.Count && found.Select(p => p.Path).OrderBy(p => p, StringComparer.OrdinalIgnoreCase)
            .SequenceEqual(pads.Select(p => p.Path).OrderBy(p => p, StringComparer.OrdinalIgnoreCase), StringComparer.OrdinalIgnoreCase);
        if (same) { Evaluate(); return; }
        var arrived = found.Count > pads.Count;
        pads = found;
        if (arrived) monitor?.Refresh();       // a pad that came back may have a new handle: learn it again
        Evaluate();
    }

    // ---- deciding what to do

    private void OnConfigChanged() => host?.RunOnUi(() =>
    {
        if (stopped || host == null || monitor == null) return;
        monitor.ApplySettings(TouchpadConfig.Settings(host.Config));
        Evaluate();
    });

    private void OnPausedChanged() => host?.RunOnUi(Evaluate);

    private void OnResumed() => host?.RunOnUi(() =>
    {
        if (stopped) return;
        monitor?.Refresh();
        try { var found = Find(); SetPads(found); } catch (Exception e) { Log.Warn("Touchpad: could not look for touchpads after waking: " + e.Message); }
    });

    internal void PageOpened() { pagesOpen++; Evaluate(); }
    internal void PageClosed() { if (pagesOpen > 0) pagesOpen--; Evaluate(); }

    /// <summary>Work out whether the pad should be read, switch Raw Input on or off, and tell the Home page if its card changed. UI thread.</summary>
    internal void Evaluate()
    {
        try
        {
            if (stopped || host == null || monitor == null) return;
            var bound = TouchpadConfig.BoundGestures(host.Config).Count > 0;
            var momentumWants = TouchpadContactBridge.MomentumWantsPad?.Invoke() == true;
            var paused = host.IsPaused;
            monitor.FireEnabled = TouchpadPolicy.ShouldFire(bound, paused);
            monitor.SetListening(TouchpadPolicy.ShouldListen(pads.Count > 0, bound || momentumWants, paused, pagesOpen > 0));
            var info = Describe();
            var signature = info.Status + "|" + info.Subtitle + "|" + info.Tone;
            if (signature == lastSignature) return;
            lastSignature = signature;
            DevicesChanged?.Invoke();
        }
        catch (Exception e) { Log.Error("Touchpad: could not update", e); }
    }

    // ---- what the shell shows

    public IReadOnlyList<DeviceInfo> Devices() => new[] { Describe() };

    private DeviceInfo Describe()
    {
        var bound = host != null && TouchpadConfig.BoundGestures(host.Config).Count > 0;
        var status = TouchpadPolicy.Status(pads.Count > 0, bound, host?.IsPaused ?? false, monitor?.Problem);
        var subtitle = status switch
        {
            TouchpadStatus.NotFound => "No Precision Touchpad found",
            TouchpadStatus.Problem => monitor?.Problem ?? "Perch could not read the touchpad",
            _ => pads.Count > 1 ? $"Precision Touchpad ({pads.Count} found)" : "Precision Touchpad",
        };
        return new DeviceInfo
        {
            Kind = TouchpadGestures.DeviceKind,
            Title = "Touchpad",
            Class = DeviceClass.Mouse,
            Subtitle = subtitle,
            Status = TouchpadPolicy.Label(status),
            Tone = status switch
            {
                TouchpadStatus.Watching => StatusTone.Good,
                TouchpadStatus.Paused or TouchpadStatus.Problem => StatusTone.Warning,
                _ => StatusTone.Neutral,
            },
            Feature = Id,
        };
    }

    public IEnumerable<PerchPage> PagesFor(DeviceInfo device)
    {
        if (device.Kind != TouchpadGestures.DeviceKind) yield break;
        yield return new TouchpadPage(this);
    }

    public IEnumerable<PerchPage> GlobalPages() => Array.Empty<PerchPage>();
}
