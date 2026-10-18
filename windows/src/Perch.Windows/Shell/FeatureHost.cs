using Perch.Core.Config;
using Perch.Logitech.Core;
using Perch.Devices;
using Perch.Keyboards;
using Perch.Logitech;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer;
using Perch.Sync;
using Perch.Windows.Engine;

namespace Perch.Windows.Shell;

/// <summary>Starts, stops and asks every feature. This is the one place that lists them.</summary>
internal sealed class FeatureHost
{
    private readonly PerchEngine engine;
    private readonly List<IPerchFeature> features = new()
    {
        new DevicesFeature(),
        new LogitechFeature(),
        new KeyboardsFeature(),
        new PointerFeature(),
        new SyncFeature(),
    };

    public IReadOnlyList<IPerchFeature> Features => features;
    public event Action? DevicesChanged;

    public FeatureHost(PerchEngine engine)
    {
        this.engine = engine;
        // The Buttons page lists a Logitech mouse's own controls (diverted buttons, thumb wheel) instead of the standard ones.
        ControlCatalog.RegisterProvider(kind => kind == null
            ? Array.Empty<Perch.Core.Config.ControlInfo>()
            : LogitechControls.For(kind)
                .Where(c => !(c.Trigger.Kind == Trigger.HidBit && c.Trigger.Value < 2))    // left and right click are never remapped
                .Select(c => new Perch.Core.Config.ControlInfo(c.Trigger, c.Name)));
    }

    public void Start()
    {
        foreach (var f in features)
        {
            try
            {
                f.DevicesChanged += () => engine.RunOnUi(() => DevicesChanged?.Invoke());
                f.Start(engine);
                Log.Info($"Feature started: {f.Id}");
            }
            catch (Exception e) { Log.Error($"Feature {f.Id} failed to start", e); }
        }
        // Devices appearing and leaving also change what the Home page shows.
        engine.StatusChanged += () => engine.RunOnUi(() => DevicesChanged?.Invoke());
    }

    public void Stop()
    {
        foreach (var f in Enumerable.Reverse(features))
        {
            try { f.Stop(); } catch (Exception e) { Log.Error($"Feature {f.Id} failed to stop", e); }
        }
    }

    public IReadOnlyList<DeviceInfo> Devices()
    {
        var all = new List<DeviceInfo>();
        foreach (var f in features)
        {
            try { all.AddRange(f.Devices().Select(d => d.Feature == "" ? new DeviceInfo { Kind = d.Kind, Title = d.Title, Class = d.Class, Subtitle = d.Subtitle, Status = d.Status, Tone = d.Tone, Feature = f.Id } : d)); }
            catch (Exception e) { Log.Warn($"Feature {f.Id} could not list devices: {e.Message}"); }
        }
        return all;
    }

    public IEnumerable<PerchPage> PagesFor(DeviceInfo device)
    {
        foreach (var f in features)
        {
            IEnumerable<PerchPage> pages;
            try { pages = f.PagesFor(device).ToList(); }
            catch (Exception e) { Log.Warn($"Feature {f.Id} could not list pages: {e.Message}"); continue; }
            foreach (var p in pages) yield return p;
        }
    }

    public IEnumerable<PerchPage> GlobalPages()
    {
        foreach (var f in features)
        {
            IEnumerable<PerchPage> pages;
            try { pages = f.GlobalPages().ToList(); }
            catch (Exception e) { Log.Warn($"Feature {f.Id} could not list pages: {e.Message}"); continue; }
            foreach (var p in pages) yield return p;
        }
    }
}
