using System.Text.Json;
using Perch.Core.Config;
using Perch.Core.Devices;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Sync.Core;

namespace Perch.Sync;

/// <summary>
/// The one way items from a backup, a synced copy or an undo get into the config: always through <see cref="IPerchHost.UpdateConfig"/>,
/// always onto a copy, and always after a safety copy of the config and a History snapshot of each device. Never writes the file itself.
/// Call <see cref="Apply"/> and <see cref="Undo"/> on the UI thread.
/// </summary>
internal sealed class ConfigApplier
{
    private readonly IPerchHost host;
    private readonly SafetyCopies safety;
    private readonly ForeignItemsStore foreign;
    private readonly ItemShadow shadow;
    private readonly HistoryService history;
    private readonly object gate = new();

    /// <summary>Keyboards whose settings arrived from a backup or another machine and are waiting for the person to apply them. Never written to a keyboard by this class.</summary>
    public PendingKeyboardStore Pending { get; }

    public ConfigApplier(IPerchHost host, string syncFolder, string safetyFolder, HistoryService history)
    {
        this.host = host; this.history = history;
        safety = new SafetyCopies(safetyFolder);
        foreign = new ForeignItemsStore(Path.Combine(syncFolder, "foreign-items.json"));
        shadow = new ItemShadow(Path.Combine(syncFolder, "item-shadow.json"));
        Pending = new PendingKeyboardStore(Path.Combine(syncFolder, "pending-keyboards.json"), new SecretMacroVault(host.Secrets));
    }

    /// <summary>
    /// What an apply did: settings changed, items of a Mac this PC only keeps aside, mice whose names were applied, and keyboards now waiting for the person to apply them
    /// (a keyboard is never written by sync or a restore).
    /// </summary>
    public sealed record Applied(string? SafetyCopy, bool SettingsChanged, int ForeignItems, IReadOnlyList<string>? KeyboardsWaiting = null, int NamesApplied = 0)
    {
        public IReadOnlyList<string> Waiting => KeyboardsWaiting ?? Array.Empty<string>();
        public bool IsEmpty => !SettingsChanged && ForeignItems == 0 && Waiting.Count == 0 && NamesApplied == 0;
    }

    /// <summary>The state each keyboard was last read to hold, from its History (null if it has not been read on this PC).</summary>
    private KeyboardState? HardwareState(string kind) => history.LatestKeyboardState(kind);

    /// <summary>
    /// Everything this PC holds that can travel: the config's items (as they arrived, where untouched since), each keyboard (what it was last read to hold, or the copy waiting for a
    /// decision), the names of mice another machine has named, and the other foreign items carried through untouched.
    /// </summary>
    public Dictionary<string, JsonElement> LocalItems()
    {
        lock (gate)
        {
            var items = shadow.Resolve(ConfigItems.Items(host.Config));
            var held = foreign.Load();
            foreach (var (k, v) in held) items[k] = v;
            foreach (var (k, v) in KeyboardItems.Local(Pending, history.KeyboardKinds(), HardwareState, kind => KeyboardSync.Source?.TitleOf(kind) ?? DeviceKinds.Title(kind), held)) items[k] = v;
            if (DeviceNames.Source is { } names)
            {
                var mine = names.Names().ToDictionary(n => n.Kind, n => new RegistryItems.Names(n.Name, n.Maker, n.ButtonNames), StringComparer.Ordinal);
                foreach (var (k, v) in RegistryItems.Local(held, kind => mine.GetValueOrDefault(kind))) items[k] = v;
            }
            return items;
        }
    }

    /// <summary>
    /// Put items onto this PC. <paramref name="fromSync"/> means they are the whole of the shared copy (so foreign items missing from it are
    /// gone); a restore only adds to them.
    /// </summary>
    public Applied Apply(IReadOnlyDictionary<string, JsonElement> items, string label, bool fromSync, IReadOnlyDictionary<string, MacroBlob>? macros = null)
    {
        history.RecordAll(SnapshotReason.BeforeRestore);
        var current = host.Config;
        var currentText = ConfigStore.Encode(current);
        var copySaved = safety.Save(current, label);
        if (copySaved == null) Log.Warn("Could not save a safety copy of the config before applying " + label + ".");

        var copy = ConfigStore.Decode(currentText);
        ConfigItems.Apply(items, copy);
        var changed = ConfigStore.Encode(copy) != currentText;
        if (changed) host.UpdateConfig(copy);

        // The names of mice another machine has named are applied to the mice this PC knows; keyboards are only set aside for a decision, never written.
        var names = 0;
        if (DeviceNames.Source is { } source)
        {
            var mine = source.Names().ToDictionary(n => n.Kind, n => new RegistryItems.Names(n.Name, n.Maker, n.ButtonNames), StringComparer.Ordinal);
            var due = RegistryItems.ToApply(items, kind => mine.GetValueOrDefault(kind));
            if (due.Count > 0) names = source.Apply(due.Select(d => new DeviceNameEntry(d.Kind, d.Names.Name, d.Names.Maker, d.Names.ButtonNames)).ToList());
        }
        IReadOnlyList<string> waiting;
        var foreignCount = items.Keys.Count(k => ConfigItems.IsForeign(k) && !KeyboardItems.Is(k) && !RegistryItems.Is(k));
        lock (gate)
        {
            if (fromSync) foreign.Replace(items); else foreign.Merge(items);
            shadow.Record(items, ConfigItems.Items(host.Config));
            waiting = KeyboardItems.SetAside(items, Pending, HardwareState, label == "sync" ? "the synced copy" : "the backup", macros, DateTimeOffset.UtcNow);
        }
        return new Applied(copySaved, changed, foreignCount, waiting, names);
    }

    /// <summary>Put the config back the way a safety copy had it.</summary>
    public bool Undo(string path)
    {
        var config = SafetyCopies.Load(path);
        if (config == null) return false;
        history.RecordAll(SnapshotReason.BeforeRestore);
        host.UpdateConfig(config);
        lock (gate) shadow.Clear();
        return true;
    }

    public string? SaveSafetyCopy(string label) => safety.Save(host.Config, label);

    // ---- keyboards that arrived

    /// <summary>
    /// Write a waiting keyboard to the keyboard itself, only because the person pressed Apply: through the same read-back-verified path History uses (never while locked, nothing that
    /// restarts or erases it, a snapshot of how it is now saved first so it can be undone from History). The keyboard has to be on a cable. If it all reads back as asked, it stops waiting.
    /// Call on the UI thread.
    /// </summary>
    public async Task<RestoreReport> ApplyWaitingAsync(string kind)
    {
        if (!Pending.Items.TryGetValue(kind, out var pending) || pending.State is not { } state) return RestoreReport.Failed("Nothing is waiting for that keyboard.");
        var source = KeyboardSync.Source;
        if (source == null || !source.Connected().Contains(kind)) return RestoreReport.Failed("Plug the keyboard in by cable first: it has to be connected to be changed.");
        try
        {
            history.RecordKeyboard(kind, SnapshotReason.BeforeRestore, "Before applying settings from " + pending.Source, force: true);
            var macros = Pending.Macros(kind);
            var report = await source.RestoreAsync(kind, state, macros == null ? null : new KeyboardMacros(macros.Count, macros.Data)).ConfigureAwait(true);
            var result = new RestoreReport
            {
                Changed = report.Changed, Failure = report.Failure, Notes = report.Notes, ReadBackFrom = "keyboard",
                Remaining = report.Remaining.Select(c => new SnapshotChange(c.Area, c.Text)).ToList(),
            };
            if (result.Clean)
            {
                Pending.Remove(kind);
                history.RecordKeyboard(kind, SnapshotReason.AfterChange, force: true);
            }
            return result;
        }
        catch (Exception e)
        {
            Log.Error("Applying a waiting keyboard failed", e);
            return RestoreReport.Failed("That did not work: " + e.Message);
        }
    }

    /// <summary>Keep what the keyboard has, and let that be what syncs.</summary>
    public void KeepKeyboard(string kind) => Pending.Remove(kind);

    /// <summary>What applying a waiting keyboard would change, in words: the keyboard as it was last read against what arrived. Empty if the keyboard has not been read here.</summary>
    public List<SnapshotChange> WaitingChanges(string kind)
    {
        if (!Pending.Items.TryGetValue(kind, out var pending) || pending.State is not { } wanted || history.LatestKeyboardState(kind) is not { } have) return new List<SnapshotChange>();
        var naming = KeyboardSync.Source?.NamingFor(kind);
        return KeyboardStateDiff.Between(have, wanted, naming).Select(c => new SnapshotChange(c.Area, c.Text)).ToList();
    }
}

/// <summary>A waiting keyboard's macros, kept in the secret store (encrypted for this Windows account), never in the clear on disk.</summary>
internal sealed class SecretMacroVault : IMacroVault
{
    private readonly ISecretStore secrets;
    public SecretMacroVault(ISecretStore secrets) { this.secrets = secrets; }

    private static string Name(string kind) => "pending-macros-" + kind;

    public MacroBlob? Load(string kind)
    {
        try
        {
            if (secrets.Get(Name(kind)) is not { Length: > 0 } text) return null;
            var e = PerchJson.Parse(text);
            return e.Int("count") is int count && e.Str("data") is { } data ? new MacroBlob(count, Convert.FromBase64String(data)) : null;
        }
        catch (Exception ex) when (ex is JsonException or FormatException or InvalidOperationException) { return null; }
    }

    public void Save(string kind, MacroBlob? macros)
    {
        try
        {
            if (macros == null) secrets.Set(Name(kind), null);
            else secrets.Set(Name(kind), PerchJson.Write(PerchJson.ToElement(PerchJson.Obj(("count", macros.Count), ("data", Convert.ToBase64String(macros.Data))))));
        }
        catch (Exception ex) { Log.Warn("Could not keep a waiting keyboard's macros: " + ex.GetType().Name); }
    }
}
