using Perch.Core.Config;
using Perch.Core.Devices;
using Perch.Devices.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Hid;

namespace Perch.Devices;

/// <summary>
/// ELECOM IST Pro and HUGE device settings, and every other mouse that no other feature owns (the Glorious Model D and friends).
/// Finds them from the HID list the app already keeps, remembers the ones it has seen, and offers their Settings pages.
/// The one thing it writes to hardware is the IST Pro's resolution stages, and only when the person changes them.
/// </summary>
public sealed class DevicesFeature : IPerchFeature, IHiddenDevices
{
    public string Id => "devices";
    public event Action? DevicesChanged;

    private readonly object gate = new();            // the registry and the plan
    private readonly object saveGate = new();       // one file write at a time
    private readonly object refreshGate = new();     // one refresh at a time
    private readonly Dictionary<string, (int? Buttons, bool? XY)> buttonCache = new(StringComparer.OrdinalIgnoreCase);
    private IPerchHost? host;
    private ElecomCatalog catalog = ElecomCatalog.Empty;
    private MouseRegistry registry = new();
    private string registryPath = "";
    private IReadOnlyList<PlannedDevice> plan = Array.Empty<PlannedDevice>();
    private IReadOnlyList<HidInterface> lastInterfaces = Array.Empty<HidInterface>();   // under gate: what the plan was made from
    private bool stopped;
    private readonly HashSet<string> newKinds = new();       // under gate: mice added this run that the person has not dealt with yet

    internal IstProLink Link { get; } = new();
    internal ElecomCatalog Catalog => catalog;

    public void Start(IPerchHost host)
    {
        this.host = host;
        stopped = false;
        catalog = LoadCatalog();
        try
        {
            Directory.CreateDirectory(host.DataDir);
            registryPath = Path.Combine(host.DataDir, "devices.json");
            registry = MouseRegistry.Load(File.Exists(registryPath) ? File.ReadAllText(registryPath) : null);
            if (registry.Damaged) Log.Warn("devices.json could not be read: ignoring it this run and leaving it untouched");
        }
        catch (Exception e) { Log.Warn("Could not read the list of known mice: " + e.Message); registry = new MouseRegistry(); registryPath = ""; }

        host.SystemResumed += OnResumed;
        DeviceNames.Source = new NameSource(this);
        Link.Start();
        HidWatcher.Instance.Changed += OnHidChanged;
        HidWatcher.Instance.Start();
        Task.Run(() => Refresh(HidWatcher.Instance.Snapshot));
    }

    /// <summary>The names of the known mice, for Backup and Sync (the Mac's <c>registry/*</c> items): read and applied on the UI thread.</summary>
    private sealed class NameSource : IDeviceNameSource
    {
        private readonly DevicesFeature owner;
        public NameSource(DevicesFeature owner) { this.owner = owner; }

        public IReadOnlyList<DeviceNameEntry> Names()
        {
            lock (owner.gate)
                return owner.registry.Order.Select(k => (Kind: k, Traits: owner.registry.Get(k))).Where(x => x.Traits != null)
                    .Select(x => new DeviceNameEntry(x.Kind, x.Traits!.Name, x.Traits.Maker, x.Traits.ButtonNames.ToList())).ToList();
        }

        public int Apply(IReadOnlyList<DeviceNameEntry> arrived)
        {
            var changed = 0;
            lock (owner.gate)
                foreach (var entry in arrived)
                {
                    if (owner.registry.Get(entry.Kind) is not { } traits) continue;
                    if (traits.Name == entry.Name && traits.Maker == entry.Maker && traits.ButtonNames.SequenceEqual(entry.ButtonNames)) continue;
                    traits.Name = entry.Name; traits.Maker = entry.Maker; traits.ButtonNames = entry.ButtonNames.ToList();
                    changed++;
                }
            if (changed > 0) { owner.RefreshSoon(); Task.Run(owner.SaveRegistry); }
            return changed;
        }
    }

    public void Stop()
    {
        if (DeviceNames.Source is NameSource) DeviceNames.Source = null;
        stopped = true;
        HidWatcher.Instance.Changed -= OnHidChanged;
        if (host != null) host.SystemResumed -= OnResumed;
        Link.Stop();
        // Nothing to put back: Perch never changes a device at start-up, and a resolution the person set is meant to stay in the mouse.
    }

    private void OnHidChanged(IReadOnlyList<HidInfo> snapshot) => Refresh(snapshot);

    /// <summary>After the PC wakes devices may have come or gone: look again, and re-check Mouse Assistant. Nothing is written to any mouse.</summary>
    private void OnResumed() => Task.Run(() => { try { HidWatcher.Instance.Poll(); Refresh(HidWatcher.Instance.Snapshot); Link.CheckSoon(); } catch (Exception e) { Log.Warn("Devices: resume check failed: " + e.Message); } });

    private static ElecomCatalog LoadCatalog()
    {
        try
        {
            using var s = typeof(DevicesFeature).Assembly.GetManifestResourceStream("Perch.Devices.elecom-catalog.json");
            if (s == null) return ElecomCatalog.Empty;
            using var r = new StreamReader(s);
            return ElecomCatalog.Parse(r.ReadToEnd());
        }
        catch (Exception e) { Log.Warn("Could not read ELECOM's model list: " + e.Message); return ElecomCatalog.Empty; }
    }

    // ---- finding devices (any thread)

    private void Refresh(IReadOnlyList<HidInfo> snapshot)
    {
        if (stopped) return;
        try
        {
            lock (refreshGate)
            {
                var interfaces = snapshot.Select(ToInterface).ToList();
                IReadOnlyList<PlannedDevice> planned;
                bool changed;
                lock (gate)
                {
                    lastInterfaces = interfaces;
                    var before = registry.Order.ToHashSet();
                    planned = DevicePlanner.Plan(interfaces, registry, catalog, out changed);
                    foreach (var k in registry.Order) if (!before.Contains(k) && !registry.IsIgnored(k)) newKinds.Add(k);       // a mouse seen for the first time
                }
                if (changed) SaveRegistry();
                foreach (var d in planned)
                {
                    DeviceKinds.RegisterTitle(d.Kind, d.Title);
                    if (d.What == PlannedKind.OtherMouse) DeviceKinds.RegisterUsb($"{d.Vid:x4}", $"{d.Pid:x4}", d.Kind, d.Title);
                }
                lock (gate) plan = planned;
            }
            DevicesChanged?.Invoke();
        }
        catch (Exception e) { Log.Warn("Devices: could not list devices: " + e.Message); }
    }

    /// <summary>The button count and pointer axes are read only for the mice that might end up in the generic list, once per interface.</summary>
    private HidInterface ToInterface(HidInfo h)
    {
        int? buttons = null;
        bool? xy = null;
        if (HidCandidate(h))
        {
            lock (buttonCache)
            {
                if (!buttonCache.TryGetValue(h.Path, out var cached))
                {
                    cached = (HidCapsReader.MaxButton(h.Path), HidCapsReader.HasXY(h.Path));
                    buttonCache[h.Path] = cached;
                }
                (buttons, xy) = cached;
            }
        }
        return IstProLink.Describe(h, buttons, null, xy);
    }

    private static bool HidCandidate(HidInfo h) =>
        h.IsMouseCollection && h.Vid != 0 && h.Vid != DevicePlanner.LogitechVendor && !DevicePlanner.KeyboardVendors.Contains(h.Vid) &&
        !DevicePlanner.IsIstPro(h.Vid, h.Pid) && !DevicePlanner.IsHuge(h.Vid, h.Pid);

    private void SaveRegistry()
    {
        if (registryPath.Length == 0) return;
        lock (saveGate)
        try
        {
            string json;
            lock (gate) json = registry.ToJson();
            var temp = registryPath + ".tmp";
            File.WriteAllText(temp, json);
            if (File.Exists(registryPath)) File.Replace(temp, registryPath, null);
            else File.Move(temp, registryPath);
        }
        catch (Exception e) { Log.Warn("Could not save the list of known mice: " + e.Message); }
    }

    // ---- what the shell asks

    public IReadOnlyList<DeviceInfo> Devices()
    {
        IReadOnlyList<PlannedDevice> p;
        lock (gate) p = plan;
        return p.Select(d => new DeviceInfo
        {
            Kind = d.Kind, Title = d.Title, Class = DeviceClass.Mouse, Subtitle = d.Subtitle, Feature = Id,
            Status = d.Connected ? "Connected" : "Not connected", Tone = d.Connected ? StatusTone.Good : StatusTone.Neutral,
            Notice = d.Connected && d.What == PlannedKind.OtherMouse ? NoticeFor(d.Kind) : null,
        }).ToList();
    }

    /// <summary>The "new mouse found" card for a mouse added this run that has not been dealt with, or null.</summary>
    private DeviceNotice? NoticeFor(string kind)
    {
        MouseTraits? traits;
        lock (gate) { if (!newKinds.Contains(kind)) return null; traits = registry.Get(kind); }
        if (traits == null) return null;
        return new DeviceNotice
        {
            Heading = DeviceNoticeText.NewMouseHeading + ": " + traits.Name,
            Body = DeviceNoticeText.MouseBody(traits.Maker, traits.ButtonCount, traits.HasScrollWheel),
            Actions = new[]
            {
                new DeviceNoticeAction { Title = "Ignore", Run = () => { Hide(kind); Dismiss(kind); return Task.FromResult<string?>(null); } },
                new DeviceNoticeAction { Title = "Not now", Run = () => { Dismiss(kind); return Task.FromResult<string?>(null); } },
                new DeviceNoticeAction { Title = "Set up...", Accent = true, OpensDevice = true, Run = () => { Dismiss(kind); return Task.FromResult<string?>(null); } },
            },
        };
    }

    private void Dismiss(string kind)
    {
        lock (gate) newKinds.Remove(kind);
        DevicesChanged?.Invoke();
    }

    /// <summary>How many mice the person has hidden.</summary>
    public int HiddenCount { get { lock (gate) return registry.Ignored.Count; } }

    /// <summary>Bring every hidden mouse back.</summary>
    public void ShowHiddenAgain()
    {
        List<string> hidden;
        lock (gate) hidden = registry.Ignored.ToList();
        foreach (var k in hidden) Show(k);
    }

    internal PlannedDevice? Find(string kind)
    {
        lock (gate) return plan.FirstOrDefault(d => d.Kind == kind);
    }

    public IEnumerable<PerchPage> PagesFor(DeviceInfo device)
    {
        var d = Find(device.Kind);
        if (d == null) return Array.Empty<PerchPage>();
        return new PerchPage[] { new DeviceSettingsPage(this, d.Kind) };
    }

    public IEnumerable<PerchPage> GlobalPages() => new PerchPage[] { new KnownMicePage(this) };

    // ---- what the automation API asks (any thread; the same registry the pages use)

    /// <summary>A mouse Perch has registered (not the IST Pro or HUGE, which it knows by heart): what the Devices page shows about it.</summary>
    public sealed record KnownMouse(string Kind, string Name, string Maker, int VendorId, int ProductId, bool IsTrackball);

    public IReadOnlyList<KnownMouse> KnownMice()
    {
        lock (gate)
            return registry.Order.Select(k => (Kind: k, T: registry.Get(k))).Where(x => x.T != null).Select(x => new KnownMouse(x.Kind, x.T!.Name, x.T.Maker, x.T.VendorID, x.T.ProductID, x.T.IsTrackball)).ToList();
    }

    /// <summary>Renames a registered mouse as the Other mice page does. False when it is not registered.</summary>
    public bool RenameKnown(string kind, string name)
    {
        lock (gate) { if (registry.Get(kind) == null) return false; }
        Rename(kind, name);
        return true;
    }

    /// <summary>Forgets a registered mouse as the Other mice page does, and hands back what puts it back (its Undo). Null when it is not registered.</summary>
    public (string Name, Action Undo)? ForgetKnown(string kind) => ForgetUndoable(kind);

    // ---- changes the pages make (UI thread)

    internal IPerchHost? Host => host;

    internal MouseTraits? Traits(string kind) { lock (gate) return registry.Get(kind); }

    /// <summary>All the registered mice, and the hidden ones, for the "Other mice" page.</summary>
    internal (IReadOnlyList<(string Kind, MouseTraits Traits)> Known, IReadOnlyList<(string Kind, MouseTraits? Traits)> Hidden) Registry()
    {
        lock (gate)
        {
            var known = registry.Order.Where(k => !registry.IsIgnored(k)).Select(k => (k, registry.Get(k)!)).Where(x => x.Item2 != null).ToList();
            var hidden = registry.Ignored.Select(k => (k, registry.Get(k))).ToList();
            return (known, hidden);
        }
    }

    internal void Rename(string kind, string name)
    {
        name = name.Trim();
        if (name.Length == 0) return;
        lock (gate) { var t = registry.Get(kind); if (t == null || t.Name == name) return; t.Name = name; }
        RefreshSoon();
        Task.Run(SaveRegistry);
    }

    internal void ChooseModel(string kind, ElecomCatalog.Entry model)
    {
        lock (gate) { var t = registry.Get(kind); if (t == null) return; DevicePlanner.ApplyModel(t, model); }
        RefreshSoon();
        Task.Run(SaveRegistry);
    }

    internal void Hide(string kind) { lock (gate) registry.Ignore(kind); RefreshSoon(); Task.Run(SaveRegistry); }
    internal void Show(string kind) { lock (gate) registry.Unignore(kind); RefreshSoon(); Task.Run(SaveRegistry); }
    internal void Forget(string kind) { lock (gate) { registry.Forget(kind); registry.Unignore(kind); } RefreshSoon(); Task.Run(SaveRegistry); }

    /// <summary>
    /// Forgets a mouse at once and hands back what puts it back exactly as it was (its details, its place in the order, whether it was hidden), or null if
    /// there was nothing to forget. The page offers that as Undo for ten seconds instead of asking "are you sure?".
    /// </summary>
    internal (string Name, Action Undo)? ForgetUndoable(string kind)
    {
        MouseTraits? traits; int index; bool hidden;
        lock (gate)
        {
            traits = registry.Get(kind);
            if (traits == null) return null;
            index = registry.IndexOf(kind); hidden = registry.IsIgnored(kind);
            registry.Forget(kind); registry.Unignore(kind);
        }
        RefreshSoon(); Task.Run(SaveRegistry);
        var back = traits;
        return (traits.Name, () =>
        {
            lock (gate) registry.Restore(kind, back, index, hidden);
            RefreshSoon(); Task.Run(SaveRegistry);
        });
    }

    /// <summary>
    /// A change made on the page (rename, hide, model): plan again from the interfaces already read, so the UI thread never waits on HID
    /// I/O (a sleeping Bluetooth mouse can stall a refresh for a while). The registry is saved in the background.
    /// </summary>
    private void RefreshSoon()
    {
        IReadOnlyList<PlannedDevice> planned;
        lock (gate)
        {
            planned = DevicePlanner.Plan(lastInterfaces, registry, catalog, out _);
            plan = planned;
        }
        foreach (var d in planned)
        {
            DeviceKinds.RegisterTitle(d.Kind, d.Title);
            if (d.What == PlannedKind.OtherMouse) DeviceKinds.RegisterUsb($"{d.Vid:x4}", $"{d.Pid:x4}", d.Kind, d.Title);
        }
        DevicesChanged?.Invoke();
    }
}
