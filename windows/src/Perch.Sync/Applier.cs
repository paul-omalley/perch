using System.Text.Json;
using Perch.Core.Config;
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

    public ConfigApplier(IPerchHost host, string syncFolder, string safetyFolder, HistoryService history)
    {
        this.host = host; this.history = history;
        safety = new SafetyCopies(safetyFolder);
        foreign = new ForeignItemsStore(Path.Combine(syncFolder, "foreign-items.json"));
        shadow = new ItemShadow(Path.Combine(syncFolder, "item-shadow.json"));
    }

    public sealed record Applied(string? SafetyCopy, bool SettingsChanged, int ForeignItems)
    {
        public bool IsEmpty => !SettingsChanged && ForeignItems == 0;
    }

    /// <summary>Everything this PC holds that can travel: the config's items (as they arrived, where untouched since) and the foreign ones carried through.</summary>
    public Dictionary<string, JsonElement> LocalItems()
    {
        lock (gate)
        {
            var items = shadow.Resolve(ConfigItems.Items(host.Config));
            foreach (var (k, v) in foreign.Load()) items[k] = v;
            return items;
        }
    }

    /// <summary>
    /// Put items onto this PC. <paramref name="fromSync"/> means they are the whole of the shared copy (so foreign items missing from it are
    /// gone); a restore only adds to them.
    /// </summary>
    public Applied Apply(IReadOnlyDictionary<string, JsonElement> items, string label, bool fromSync)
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

        var foreignCount = items.Keys.Count(ConfigItems.IsForeign);
        lock (gate)
        {
            if (fromSync) foreign.Replace(items); else foreign.Merge(items);
            shadow.Record(items, ConfigItems.Items(host.Config));
        }
        return new Applied(copySaved, changed, foreignCount);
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
}
