using Perch.Core.Config;
using Perch.Logitech.Core;
using Perch.Devices;
using Perch.Keyboards;
using Perch.Logitech;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer;
using Perch.Sync;
using Perch.Touchpad;
using Perch.Macros;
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
        new TouchpadFeature(),
        new MacrosFeature(),
        new SyncFeature(),
    };

    public IReadOnlyList<IPerchFeature> Features => features;
    public event Action? DevicesChanged;

    /// <summary>The running app's feature host, for the automation API's devices area (one per app run).</summary>
    public static FeatureHost? Current { get; private set; }

    public FeatureHost(PerchEngine engine)
    {
        this.engine = engine;
        Current = this;
        Perch.Pointer.Presenting.CheatSheetSources.Gather = () => CheatSheetGather.Gather(engine, this);
        // Mirror's camera needs the Windows 10 camera APIs, so it lives in a project of its own and is plugged in here.
        try { Perch.Mirror.WinRtCameraSource.Install(); }
        catch (Exception e) { Perch.Platform.Log.Warn("Mirror's camera could not be set up: " + e.Message); }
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

    /// <summary>Every device as the features list it, including a keyboard's built-in pointing device (which <see cref="Devices"/> leaves out).</summary>
    public IReadOnlyList<DeviceInfo> AllDevices() => Collect();

    /// <summary>The devices to show: a pointing device that is built into a keyboard is part of that keyboard, not a device of its own.</summary>
    public IReadOnlyList<DeviceInfo> Devices()
    {
        var all = Collect();
        var linked = all.Where(d => d.PointerKind != null).Select(d => d.PointerKind!).ToHashSet();
        return linked.Count == 0 ? all : all.Where(d => !linked.Contains(d.Kind)).ToList();
    }

    /// <summary>How many devices the person has hidden, across the features that can hide them.</summary>
    public int HiddenDeviceCount() => features.OfType<IHiddenDevices>().Sum(f => { try { return f.HiddenCount; } catch { return 0; } });

    /// <summary>Offer every hidden device again.</summary>
    public void ShowHiddenDevicesAgain()
    {
        foreach (var f in features.OfType<IHiddenDevices>()) { try { f.ShowHiddenAgain(); } catch (Exception e) { Log.Warn("Could not show hidden devices again: " + e.Message); } }
    }

    private IReadOnlyList<DeviceInfo> Collect()
    {
        var all = new List<DeviceInfo>();
        foreach (var f in features)
        {
            try { all.AddRange(f.Devices().Select(d => d.Feature == "" ? new DeviceInfo { Kind = d.Kind, Title = d.Title, Class = d.Class, Subtitle = d.Subtitle, Status = d.Status, Tone = d.Tone, Feature = f.Id, Notice = d.Notice } : d)); }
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
