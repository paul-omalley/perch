using Perch.Core.Catalog;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

public enum GesturePreset { WindowNavigation, Media, ApplicationNavigation, Custom }

/// <summary>Ready-made mouse gesture swipe sets ported from macOS GesturePresets.swift (with Windows Alt+Shift+Tab for app switching backwards).</summary>
public static class GesturePresets
{
    public static readonly IReadOnlyList<GesturePreset> All = new[]
    {
        GesturePreset.WindowNavigation, GesturePreset.Media, GesturePreset.ApplicationNavigation, GesturePreset.Custom,
    };

    public static string Title(GesturePreset preset) => preset switch
    {
        GesturePreset.WindowNavigation => "Window navigation",
        GesturePreset.Media => "Media control",
        GesturePreset.ApplicationNavigation => "Application navigation",
        _ => "Custom",
    };

    public static Dictionary<string, ActionSpec> Actions(GesturePreset preset) => preset switch
    {
        GesturePreset.WindowNavigation => new()
        {
            [GestureSpec.TapKey] = Catalogue("missionControl"),
            ["up"] = Catalogue("missionControl"),
            ["down"] = Catalogue("appExpose"),
            ["left"] = Catalogue("spaceLeft"),
            ["right"] = Catalogue("spaceRight"),
        },
        GesturePreset.Media => new()
        {
            [GestureSpec.TapKey] = Catalogue("playPause"),
            ["up"] = Catalogue("volumeUp"),
            ["down"] = Catalogue("volumeDown"),
            ["left"] = Catalogue("previousTrack"),
            ["right"] = Catalogue("nextTrack"),
        },
        GesturePreset.ApplicationNavigation => new()
        {
            [GestureSpec.TapKey] = Catalogue("launchpad"),
            ["up"] = Catalogue("missionControl"),
            ["down"] = Catalogue("appExpose"),
            ["left"] = new ActionSpec(ActionKinds.Shortcut) { Target = "alt+shift+tab" },
            ["right"] = Catalogue("switchApp"),
        },
        _ => new(),
    };

    public static GesturePreset Matching(IReadOnlyDictionary<string, ActionSpec> actions)
    {
        foreach (var preset in All)
        {
            if (preset == GesturePreset.Custom) continue;
            var expected = Actions(preset);
            if (expected.Count != actions.Count) continue;
            if (expected.All(kv => actions.TryGetValue(kv.Key, out var actual) && kv.Value.IsSameAs(actual)))
                return preset;
        }
        return GesturePreset.Custom;
    }

    private static ActionSpec Catalogue(string id) =>
        ActionCatalog.Entry(id)?.Spec?.Clone() ?? new ActionSpec(ActionKinds.None);
}
