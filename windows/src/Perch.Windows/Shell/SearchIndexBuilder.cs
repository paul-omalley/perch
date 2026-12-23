using Perch.Core.Search;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Windows.Engine;

namespace Perch.Windows.Shell;

/// <summary>
/// What Search can find on this PC: the hand-kept catalogue (every page and about seventy settings, <see cref="SearchCatalog"/>), the automation
/// commands that are safe to run from the palette, "Run &lt;workspace&gt;" and "&lt;workspace&gt;" for each saved workspace, and for each device its name and each of its
/// pages ("MX Master 3S: Buttons"). Built when the palette opens, so it is always about what exists now. The matching and ranking are
/// <see cref="SearchEngine"/> (Perch.Core.Search), which the Mac shares.
/// </summary>
internal static class SearchIndexBuilder
{
    public static List<SearchEntry> Build(FeatureHost features, PerchEngine engine, Func<string, bool> pageKnown,
                                          IReadOnlyList<(DeviceInfo Device, string PageId, string PageTitle)> devicePages)
    {
        var entries = new List<SearchEntry>();
        foreach (var e in SearchCatalog.All)
            if (Exists(e.Destination, pageKnown)) entries.Add(e);
        entries.AddRange(SearchCatalog.CommandEntries());
        entries.AddRange(SearchCatalog.SceneEntries(SceneStore.Read(engine.Config)));
        entries.AddRange(SearchCatalog.DeskKvmEntries(PointerConfig.DeskKvm(engine.Config).Presets));
        entries.AddRange(SearchCatalog.WorkspaceEntries(WorkspaceStore.Read(engine.Config)));
        entries.AddRange(DeviceEntries(features, devicePages));
        return entries;
    }

    /// <summary>A page or setting is only offered when the page it opens exists in this build (a feature can fail to start).</summary>
    private static bool Exists(SearchDestination d, Func<string, bool> pageKnown) => d.Kind switch
    {
        SearchDestinationKind.Page => d.Name != null && SearchCatalog.WindowsPageIds.TryGetValue(d.Name, out var id) && pageKnown(id),
        _ => true,
    };

    /// <summary>A device, each of its pages, and (for a mouse that is here) where its pointer resolution is.</summary>
    internal static List<SearchEntry> DeviceEntries(FeatureHost features, IReadOnlyList<(DeviceInfo Device, string PageId, string PageTitle)> devicePages)
    {
        var output = new List<SearchEntry>();
        foreach (var d in features.Devices())
        {
            var keyboard = d.Class == DeviceClass.Keyboard;
            var family = keyboard ? "keyboard" : "mouse";
            var symbol = keyboard ? "keyboard" : "computermouse";
            output.Add(new SearchEntry($"device:{d.Kind}", d.Title, new[] { family, "device" }, new[] { SearchCatalog.Devices },
                                       SearchDestination.Device(d.Kind), null, SearchEntryKind.Device, symbol));
            foreach (var (device, pageId, pageTitle) in devicePages.Where(p => p.Device.Kind == d.Kind))
            {
                output.Add(new SearchEntry($"device:{d.Kind}:{pageId}", $"{d.Title}: {pageTitle}", new[] { family, pageTitle },
                                           new[] { SearchCatalog.Devices, d.Title }, SearchDestination.Device(d.Kind, pageId), null, SearchEntryKind.Device, symbol));
            }
            // Where the pointer resolution is, only for a mouse that is here (the general entry covers the rest).
            var settingsPage = devicePages.FirstOrDefault(p => p.Device.Kind == d.Kind && (p.PageId == "devices.settings" || p.PageId.StartsWith("logitech.settings.", StringComparison.Ordinal)));
            if (!keyboard && d.Tone == StatusTone.Good && settingsPage.PageId != null)
            {
                output.Add(new SearchEntry($"device:{d.Kind}:dpi", $"{d.Title}: pointer resolution", new[] { "dpi", "cpi", "sensitivity", "pointer speed" },
                                           new[] { SearchCatalog.Devices, d.Title, "Settings" }, SearchDestination.Device(d.Kind, settingsPage.PageId), "device.dpi",
                                           SearchEntryKind.Device, "computermouse"));
            }
        }
        return output;
    }
}
