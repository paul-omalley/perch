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

    /// <summary>A keyboard that answered as Vial and whose definition is being read from it: shown on Home with how far it has got.</summary>
    private sealed record Reading(string Title, double Progress);

    private readonly object gate = new();
    private readonly Dictionary<string, Entry> entries = new();
    /// <summary>Keyboards being asked whether they are Vial (by kind), so a second device change does not ask again.</summary>
    private readonly HashSet<string> probing = new();
    private readonly Dictionary<string, Reading> reading = new();
    private IPerchHost? host;
    private bool started;
    private KeyboardSyncSource? syncSource;

    public string Id => "keyboards";
    public event Action? DevicesChanged;

    public void Start(IPerchHost host)
    {
        this.host = host;
        started = true;
        RegisterTitles();
        HidWatcher.Instance.Changed += OnHidChanged;
        host.SystemResumed += OnResumed;
        KeyboardPhotos.Changed += OnPhotoChanged;
        syncSource = new KeyboardSyncSource(() => { lock (gate) return entries.Values.Where(e => e.Board != null).Select(e => e.Board!).ToList(); });
        KeyboardSync.Source = syncSource;
        HidWatcher.Instance.Start();
        // The watcher polls on its own schedule; look at what it already knows too.
        var snapshot = HidWatcher.Instance.Snapshot;
        if (snapshot.Count > 0) Refresh(snapshot);
    }

    public void Stop()
    {
        started = false;
        HidWatcher.Instance.Changed -= OnHidChanged;
        KeyboardPhotos.Changed -= OnPhotoChanged;
        if (ReferenceEquals(KeyboardSync.Source, syncSource)) KeyboardSync.Source = null;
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

    private void OnPhotoChanged()
    {
        try { host?.RunOnUi(() => { if (started) DevicesChanged?.Invoke(); }); }
        catch (Exception e) { Log.Warn("Keyboards: could not redraw a card after its photo changed: " + e.Message); }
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
            lock (gate) { if (entries.ContainsKey(kind) || probing.Contains(kind)) continue; }
            // Ask the keyboard whether it is Vial first (a read, off the UI thread): a Vial keyboard brings its own definition, which wins over any file.
            var dataDir = host.DataDir;
            lock (gate) probing.Add(kind);
            Task.Run(() =>
            {
                VialProbeResult? result = null;
                try
                {
                    var lastReported = -1.0;
                    result = VialProbe.Run(info, dataDir,
                        progress: p =>
                        {
                            if (p < 1 && p - lastReported < 0.1) return;
                            lastReported = p;
                            SetReading(kind, info, p);
                        });
                }
                catch (Exception e) { Log.Warn("Keyboards: asking a keyboard whether it is Vial failed: " + e.Message); }
                try { host?.RunOnUi(() => FinishProbe(info, kind, result)); }
                catch (Exception e) { Log.Warn("Keyboards: could not finish setting up a keyboard: " + e.Message); }
            });
        }
        if (changed) DevicesChanged?.Invoke();
    }

    private void SetReading(string kind, HidInfo info, double progress)
    {
        var title = !string.IsNullOrWhiteSpace(info.Product) ? info.Product!.Trim() : $"Keyboard {info.Id}";
        lock (gate) reading[kind] = new Reading(title, progress);
        try { host?.RunOnUi(() => { if (started) DevicesChanged?.Invoke(); }); }
        catch (Exception e) { Log.Warn("Keyboards: could not show the reading progress: " + e.Message); }
    }

    /// <summary>On the UI thread: the Vial question is answered (or not). Build the keyboard's entry from it, or exactly as before Vial support if it was not Vial.</summary>
    private void FinishProbe(HidInfo info, string kind, VialProbeResult? vial)
    {
        lock (gate) { probing.Remove(kind); reading.Remove(kind); }
        if (host == null || !started) return;
        // The keyboard may have been unplugged while it was being asked.
        if (!HidWatcher.Instance.Snapshot.Any(h => h.Path.Equals(info.Path, StringComparison.OrdinalIgnoreCase))) { DevicesChanged?.Invoke(); return; }
        lock (gate) { if (entries.ContainsKey(kind)) return; }
        Entry entry;
        if (vial != null)
        {
            var definition = vial.Definition.Via;
            var title = ViaDefinitionImport.DisplayName(info.Vid, info.Pid, definition.Name);
            DeviceKinds.RegisterTitle(kind, title);
            var board = new KeyboardBoard(host, info, definition, vial.Source == VialProbeResult.FromCache ? "kept from the keyboard" : "read from the keyboard", kind, title,
                new VialBoardInfo(vial.Identity, vial.Definition.Extras, vial.Counts, vial.Capabilities, vial.SupportedSettings));
            entry = new Entry { Info = info, Kind = kind, Title = title, Source = "Vial", Board = board };
            Watch(board);
            Log.Info($"Keyboards: found {title} ({info.Id}), a Vial keyboard, with the definition {vial.Source}");
        }
        else
        {
            var found = KeyboardDefinitions.Find(host.DataDir, info.Vid, info.Pid);
            if (found != null)
            {
                var title = ViaDefinitionImport.DisplayName(info.Vid, info.Pid, found.Definition.Name);
                DeviceKinds.RegisterTitle(kind, title);
                entry = new Entry { Info = info, Kind = kind, Title = title, Source = found.Source, Board = new KeyboardBoard(host, info, found.Definition, found.Source, kind, title) };
                if (entry.Board != null) Watch(entry.Board);
                entry.Board?.StartSwapWatch();
                Log.Info($"Keyboards: found {title} ({info.Id}) with its {found.Source} definition");
            }
            else
            {
                var title = !string.IsNullOrWhiteSpace(info.Product) ? info.Product!.Trim() : $"Keyboard {info.Id}";
                entry = new Entry { Info = info, Kind = kind, Title = title };
                Log.Info($"Keyboards: found a VIA keyboard ({info.Id}, {title}) with no definition yet");
            }
        }
        lock (gate) entries[kind] = entry;
        DevicesChanged?.Invoke();
    }

    /// <summary>Tell History when a keyboard has been read (so a "when it connected" snapshot can be taken) and when it was changed (so an "after changes" one can).</summary>
    private void Watch(KeyboardBoard board)
    {
        board.Edited += () => { syncSource?.Publish(board); syncSource?.Raise(board.Kind, KeyboardChangeKind.Edited); };
        board.AboutToChange += () => { syncSource?.Publish(board); syncSource?.Raise(board.Kind, KeyboardChangeKind.AboutToChange); };
        board.Changed += change =>
        {
            if (change is not (BoardChange.Loaded or BoardChange.Menus or BoardChange.Keychron)) return;
            syncSource?.Publish(board);
            syncSource?.Raise(board.Kind, KeyboardChangeKind.Read);
        };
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
        List<KeyValuePair<string, Reading>> busy;
        lock (gate) busy = reading.ToList();
        var present = all.Select(e => e.Kind).Concat(busy.Select(b => b.Key)).ToHashSet();
        var remembered = RememberedNotPresent(present);
        var inProgress = busy.Select(b => new DeviceInfo
        {
            Kind = b.Key, Title = b.Value.Title, Class = DeviceClass.Keyboard, Feature = Id,
            Subtitle = "A Vial keyboard: reading its own key layout", Status = $"Reading its layout ({(int)(b.Value.Progress * 100)}%)", Tone = StatusTone.Neutral,
        });
        return remembered.Concat(inProgress).Concat(all.Select(e => new DeviceInfo
        {
            Kind = e.Kind, Title = e.Title, Class = DeviceClass.Keyboard, Feature = Id,
            PointerKind = ViaDefinitionImport.IdsOfKind(e.Kind) is { } ids ? ViaDefinitionImport.PointerKindFor(ids.VendorId, ids.ProductId) : null,
            Subtitle = e.Board == null ? "A VIA keyboard that Perch has no key layout for yet" : e.Board.IsVial ? "Vial keyboard over USB" : "VIA keyboard over USB",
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
            if (present.Contains(kind) || KeyboardDefinitions.FindForDisplay(host.DataDir, vid, pid) is not { } found) continue;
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
            // A photo the person chose wins over the drawing.
            if (host != null && KeyboardPhotos.Load(host.DataDir, board.VendorId, board.ProductId) is { } photo)
                return new System.Windows.Controls.Image { Source = photo, Height = height, Stretch = System.Windows.Media.Stretch.Uniform, IsHitTestVisible = false };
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
                && KeyboardDefinitions.FindForDisplay(host.DataDir, ids.VendorId, ids.ProductId) is { } located)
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
        yield return new MatrixTesterPage(entry.Board);
        yield return new FirmwarePage(entry.Board);
        // A Vial keyboard also gets its own settings page, and a page for each kind of dynamic entry it has any slots of (none are shown for a count of 0).
        if (entry.Board.IsVial)
        {
            if (entry.Board.VialExtras!.Settings.Any(g => VialSettings.Drawable(g).Any())) yield return new VialSettingsPage(entry.Board);
            if (entry.Board.HasAdvancedSettings) yield return new VialSettingsPage(entry.Board, advanced: true);
            foreach (var kind in new[] { VialDynamicKind.TapDance, VialDynamicKind.Combo, VialDynamicKind.KeyOverride, VialDynamicKind.AltRepeat })
                if (entry.Board.EntryCount(kind) > 0) yield return new VialEntriesPage(entry.Board, kind);
        }
    }

    /// <summary>Two testers that are not about one keyboard: the key tester for any keyboard, and the typing test.</summary>
    public IEnumerable<PerchPage> GlobalPages()
    {
        yield return new KeyTesterPage();
        yield return new TypingTestPage(() => host?.DataDir);
    }
}
