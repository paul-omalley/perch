using System.Windows;
using Perch.Core.Config;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Hid;

namespace Perch.Keyboards;

/// <summary>
/// VIA and QMK keyboards: keymap, macros and lighting (Alice, Keychron). A keyboard is found by its vendor channel (usage page 0xFF60, usage 0x61): Windows
/// keeps the ordinary keyboard interfaces to itself, so this is the only way in. Nothing is read from or written to a keyboard until a page asks, and nothing
/// is written until the person changes something.
/// </summary>
public sealed class KeyboardsFeature : IPerchFeature
{
    private sealed class Entry
    {
        public required HidInfo Info { get; init; }
        public required string Kind { get; init; }
        public required string Title { get; init; }
        public KeyboardBoard? Board { get; init; }
        public string? Source { get; init; }
    }

    private readonly object gate = new();
    private readonly Dictionary<string, Entry> entries = new();
    private IPerchHost? host;
    private bool started;

    public string Id => "keyboards";
    public event Action? DevicesChanged;

    public void Start(IPerchHost host)
    {
        this.host = host;
        started = true;
        RegisterTitles();
        HidWatcher.Instance.Changed += OnHidChanged;
        host.SystemResumed += OnResumed;
        HidWatcher.Instance.Start();
        // The watcher polls on its own schedule; look at what it already knows too.
        var snapshot = HidWatcher.Instance.Snapshot;
        if (snapshot.Count > 0) Refresh(snapshot);
    }

    public void Stop()
    {
        started = false;
        HidWatcher.Instance.Changed -= OnHidChanged;
        if (host != null) host.SystemResumed -= OnResumed;
        List<Entry> all;
        lock (gate) { all = entries.Values.ToList(); entries.Clear(); }
        // Settings that were changed a moment ago are stored in the keyboard before it is let go.
        var closing = new List<Task>();
        foreach (var e in all) { try { if (e.Board != null) closing.Add(e.Board.CloseAsync()); } catch (Exception ex) { Log.Warn("Closing a keyboard failed: " + ex.Message); } }
        // Never wait long for a keyboard that does not answer: a few seconds at most, however many there are.
        try { Task.WaitAll(closing.ToArray(), 3500); } catch (Exception ex) { Log.Warn("Closing the keyboards took too long: " + ex.Message); }
    }

    /// <summary>The names of the keyboards Perch knows by id, so Home and the config can name them before they are plugged in.</summary>
    private static void RegisterTitles()
    {
        foreach (var key in DefinitionLocator.BundledKeys())
        {
            var json = DefinitionLocator.Bundled(Convert.ToInt32(key.Substring(0, 4), 16), Convert.ToInt32(key.Substring(5, 4), 16));
            if (json == null || ViaDefinition.TryParse(json) is not { } def || def.VendorId is not int v || def.ProductId is not int p) continue;
            DeviceKinds.RegisterTitle(ViaDefinitionImport.Kind(v, p), ViaDefinitionImport.DisplayName(v, p, def.Name));
        }
        DeviceKinds.RegisterTitle(ViaDefinitionImport.Kind(0x3434, 0x08D0), "Keychron Q13 Max");
        DeviceKinds.RegisterTitle(ViaDefinitionImport.Kind(0x3434, 0x0800), "Keychron Q0 Max");
    }

    /// <summary>The computer woke or was unlocked (on the UI thread): every keyboard that had been read is read again, and pages drop anything half done.</summary>
    private void OnResumed()
    {
        List<Entry> all;
        lock (gate) all = entries.Values.ToList();
        foreach (var e in all) { try { e.Board?.Resume(); } catch (Exception ex) { Log.Warn("Keyboards: could not refresh after waking: " + ex.Message); } }
    }

    private void OnHidChanged(IReadOnlyList<HidInfo> now)
    {
        // On the watcher's thread: do the cheap work here, and hand the rest to the UI thread.
        try { host?.RunOnUi(() => { if (started) Refresh(now); }); }
        catch (Exception e) { Log.Warn("Keyboards: could not handle a device change: " + e.Message); }
    }

    /// <summary>On the UI thread: match the vendor channels that are present to the keyboards Perch is holding.</summary>
    private void Refresh(IReadOnlyList<HidInfo> snapshot)
    {
        if (host == null) return;
        var present = snapshot.Where(h => h.UsagePage == Via.UsagePage && h.Usage == Via.Usage && h.Vid != 0)
            .GroupBy(h => ViaDefinitionImport.Kind(h.Vid, h.Pid)).Select(g => g.First()).ToList();
        var changed = false;
        List<Entry> gone;
        lock (gate)
        {
            gone = entries.Values.Where(e => !present.Any(p => p.Path.Equals(e.Info.Path, StringComparison.OrdinalIgnoreCase))).ToList();
            foreach (var e in gone) { entries.Remove(e.Kind); changed = true; }
        }
        foreach (var e in gone) { try { e.Board?.Dispose(); } catch (Exception ex) { Log.Warn("Closing a keyboard failed: " + ex.Message); } }

        foreach (var info in present)
        {
            var kind = ViaDefinitionImport.Kind(info.Vid, info.Pid);
            lock (gate) { if (entries.ContainsKey(kind)) continue; }
            var found = KeyboardDefinitions.Find(host.DataDir, info.Vid, info.Pid);
            Entry entry;
            if (found != null)
            {
                var title = ViaDefinitionImport.DisplayName(info.Vid, info.Pid, found.Definition.Name);
                DeviceKinds.RegisterTitle(kind, title);
                entry = new Entry { Info = info, Kind = kind, Title = title, Source = found.Source, Board = new KeyboardBoard(host, info, found.Definition, found.Source, kind, title) };
                entry.Board?.StartSwapWatch();
                Log.Info($"Keyboards: found {title} ({info.Id}) with its {found.Source} definition");
            }
            else
            {
                var title = !string.IsNullOrWhiteSpace(info.Product) ? info.Product!.Trim() : $"Keyboard {info.Id}";
                entry = new Entry { Info = info, Kind = kind, Title = title };
                Log.Info($"Keyboards: found a VIA keyboard ({info.Id}, {title}) with no definition yet");
            }
            lock (gate) entries[kind] = entry;
            changed = true;
        }
        if (changed) DevicesChanged?.Invoke();
    }

    /// <summary>A definition was supplied for a keyboard that was waiting for one: start it now.</summary>
    internal void DefinitionAdded(int vendorId, int productId)
    {
        if (host == null) return;
        var kind = ViaDefinitionImport.Kind(vendorId, productId);
        lock (gate) entries.Remove(kind);
        Refresh(HidWatcher.Instance.Snapshot);
    }

    public IReadOnlyList<DeviceInfo> Devices()
    {
        List<Entry> all;
        lock (gate) all = entries.Values.OrderBy(e => e.Title).ToList();
        var present = all.Select(e => e.Kind).ToHashSet();
        var remembered = RememberedNotPresent(present);
        return remembered.Concat(all.Select(e => new DeviceInfo
        {
            Kind = e.Kind, Title = e.Title, Class = DeviceClass.Keyboard, Feature = Id,
            PointerKind = ViaDefinitionImport.IdsOfKind(e.Kind) is { } ids ? ViaDefinitionImport.PointerKindFor(ids.VendorId, ids.ProductId) : null,
            Subtitle = e.Board == null ? "A VIA keyboard that Perch has no key layout for yet" : "VIA keyboard over USB",
            Art = e.Board == null ? null : ArtFor(e.Board.Definition, e.Board),
            Notice = e.Board == null ? NoticeFor(e) : null,
            Status = e.Board == null ? "Needs a definition" : "Connected",
            Tone = e.Board == null ? StatusTone.Warning : StatusTone.Good,
        })).ToList();
    }

    /// <summary>The "new keyboard found" card for a keyboard with no key layout: choose a file or look it up, the same two things its Key layout page does.</summary>
    private DeviceNotice? NoticeFor(Entry e)
    {
        if (host == null) return null;
        var dataDir = host.DataDir;
        return new DeviceNotice
        {
            Heading = Perch.Core.Devices.DeviceNoticeText.NewKeyboardHeading + ": " + e.Title,
            Body = Perch.Core.Devices.DeviceNoticeText.KeyboardBody,
            Actions = new[]
            {
                new DeviceNoticeAction { Title = "Choose file...", Run = () => Task.FromResult(DefinitionInstall.ChooseFile(this, dataDir, e.Info, e.Title)?.Message) },
                new DeviceNoticeAction { Title = "Find online", Accent = true, Run = async () => (await DefinitionInstall.FindAsync(this, dataDir, e.Info, e.Title, CancellationToken.None))?.Message },
            },
        };
    }

    /// <summary>Keyboards read before that are not on a cable now (on Bluetooth, or unplugged): listed so their last-known keys can still be looked at.</summary>
    private List<DeviceInfo> RememberedNotPresent(HashSet<string> present)
    {
        var list = new List<DeviceInfo>();
        if (host == null) return list;
        foreach (var (vid, pid) in KeyboardDefinitions.RememberedKeyboards(host.DataDir))
        {
            var kind = ViaDefinitionImport.Kind(vid, pid);
            if (present.Contains(kind) || KeyboardDefinitions.Find(host.DataDir, vid, pid) is not { } found) continue;
            var title = ViaDefinitionImport.DisplayName(vid, pid, found.Definition.Name);
            DeviceKinds.RegisterTitle(kind, title);
            list.Add(new DeviceInfo
            {
                Kind = kind, Title = title, Class = DeviceClass.Keyboard, Feature = Id,
                Subtitle = "Not on a cable now. Showing the keys as last read.", Status = "Not connected by cable", Tone = StatusTone.Neutral,
            });
        }
        return list;
    }

    /// <summary>
    /// The picture for Home and the sidebar: drawn from the definition in memory, with the layout option the keyboard reported when it was last read (or the remembered one),
    /// and never from the keyboard itself.
    /// </summary>
    private Func<double, FrameworkElement?> ArtFor(ViaDefinition definition, KeyboardBoard board) => height =>
    {
        try
        {
            var options = board.LayoutOptions.Count > 0 ? board.LayoutOptions
                : host != null ? KeyboardDefinitions.RememberedOptions(host.DataDir, board.VendorId, board.ProductId) : new List<int>();
            return KeyboardArt.Build(definition, options, height);
        }
        catch (Exception e) { Log.Warn("Could not draw the keyboard's picture: " + e.Message); return null; }
    };

    public IEnumerable<PerchPage> PagesFor(DeviceInfo device)
    {
        if (host == null || device.Feature != Id && !device.Kind.StartsWith("kbd-", StringComparison.Ordinal)) yield break;
        Entry? entry;
        lock (gate) entries.TryGetValue(device.Kind, out entry);
        if (entry == null)
        {
            // Not on a cable now: its last-known keys, read only, if Perch has read it before.
            if (ViaDefinitionImport.IdsOfKind(device.Kind) is { } ids && KeyboardDefinitions.LoadLastKeys(host.DataDir, ids.VendorId, ids.ProductId) is { } last
                && KeyboardDefinitions.Find(host.DataDir, ids.VendorId, ids.ProductId) is { } located)
                yield return new LastKnownKeysPage(located.Definition, last, ids.VendorId);
            yield break;
        }
        if (entry.Board == null)
        {
            yield return new DefinitionPage(this, entry.Info, entry.Title);
            yield break;
        }
        yield return new KeysPage(entry.Board);
        yield return new MacrosPage(entry.Board);
        // A board with no lighting or settings menus in its definition (a Keyball61 with no LEDs fitted) gets no empty Lighting page.
        if (entry.Board.Definition.Menus.Count > 0) yield return new LightingPage(entry.Board);
    }

    public IEnumerable<PerchPage> GlobalPages() => Array.Empty<PerchPage>();
}
