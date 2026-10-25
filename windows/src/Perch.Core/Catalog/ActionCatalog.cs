using Perch.Core.Config;

namespace Perch.Core.Catalog;

/// <summary>The action picker's contents. The ids and titles are generated from the Mac app's catalogue.</summary>
public static class ActionCatalog
{
    public static readonly string Shortcut = "shortcut", Launch = "launch", Shell = "shell", TypeText = "text", Disable = "disable";

    private static readonly Dictionary<string, CatalogEntry> byId = MacCatalog.Entries.ToDictionary(e => e.Id);

    public static IReadOnlyList<CatalogEntry> Entries => MacCatalog.Entries;

    public static CatalogEntry? Entry(string id) => byId.GetValueOrDefault(id);

    public static string CategoryTitle(CatalogCategory c) => c switch
    {
        CatalogCategory.Pointer => "Pointer & effects",
        CatalogCategory.Mouse => "Mouse buttons",
        CatalogCategory.Scroll => "Scrolling",
        CatalogCategory.Windows => "Windows & desktops",
        CatalogCategory.Editing => "Editing",
        CatalogCategory.Browser => "Browser & tabs",
        CatalogCategory.Capture => "Screenshots",
        CatalogCategory.Tools => "Screen tools & typing",
        CatalogCategory.Media => "Media & display",
        CatalogCategory.System => "System",
        CatalogCategory.Launch => "Launch & automate",
        _ => "Other",
    };

    /// <summary>
    /// The action to store for a catalogue choice, with the entry's id as its preset (as the Mac does). The result is
    /// a fresh copy. For entries that need input, the caller fills in <paramref name="target"/>.
    /// </summary>
    public static ActionSpec? SpecFor(string id, string? target = null)
    {
        if (id == Shortcut) return new ActionSpec(ActionKinds.Shortcut) { Preset = Shortcut, Target = target };
        if (id == Launch) return new ActionSpec(ActionKinds.Launch) { Preset = Launch, Target = target };
        if (id == Shell) return new ActionSpec(ActionKinds.Shell) { Preset = Shell, Target = target };
        if (id == TypeText) return new ActionSpec(ActionKinds.TypeText) { Preset = TypeText, Target = target };
        var entry = Entry(id);
        if (entry?.Spec == null) return null;
        var spec = entry.Spec.Clone();
        spec.Preset = id;
        return spec;
    }

    /// <summary>True for the choices that need the user to type something (a shortcut, a path, a command, text).</summary>
    public static bool NeedsTarget(string id) => id == Shortcut || id == Launch || id == Shell || id == TypeText;

    /// <summary>The picker's title for an action: its catalogue entry, or a description of a custom one.</summary>
    public static string Title(ActionSpec a)
    {
        if (a.Preset != null && Entry(a.Preset) is { } e) return e.Title;
        return a.Kind switch
        {
            ActionKinds.System when a.SystemAction != null && Entry(a.SystemAction) is { } s => s.Title,
            ActionKinds.System => $"System: {a.SystemAction}",
            ActionKinds.Shortcut => !string.IsNullOrWhiteSpace(a.Target) ? $"Shortcut {a.Target}"
                : Perch.Core.Actions.MacShortcuts.ToChordText(a) is { } mac ? $"Shortcut {mac}" : "Keyboard shortcut (macOS)",
            ActionKinds.Launch => $"Open {a.Target}",
            ActionKinds.Shell => $"Run {a.Target}",
            ActionKinds.TypeText => $"Type \"{a.Target}\"",
            ActionKinds.Media => $"Media: {a.MediaKey}",
            ActionKinds.MouseClick => $"Mouse button {a.Button}",
            ActionKinds.ScrollStep => $"Scroll {a.Direction}",
            ActionKinds.None => "Nothing (swallow)",
            ActionKinds.Passthrough => "Leave alone here",
            ActionKinds.Press => "Short press and long press",
            ActionKinds.Effects => "Highlighter / magnifier",
            ActionKinds.PointerSpeed => "Slow pointer",
            ActionKinds.ScrollMode => "Scroll mode",
            ActionKinds.Gesture => "Gesture button",
            ActionKinds.Haptic => "Haptic pulse",
            _ => a.Kind,
        };
    }
}
