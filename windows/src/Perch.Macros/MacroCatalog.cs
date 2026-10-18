using Perch.Core.Config;
using Perch.Macros.Core;
using Perch.Platform.Features;

namespace Perch.Macros;

/// <summary>
/// What the action picker in the app needs to offer "Run a macro": the macros that exist, the action to store for one, and a title for a
/// binding that runs one. The stored action is <c>{"kind":"macro","target":"&lt;macro id&gt;"}</c>.
/// </summary>
public static class MacroCatalog
{
    /// <summary>The <c>kind</c> of the action that runs a macro.</summary>
    public const string ActionKind = MacroKinds.Kind;

    /// <summary>The macros in the config, in the order they are stored, as (id, name). Macros that cannot be read are left out.</summary>
    public static IReadOnlyList<(string Id, string Name)> List(IPerchHost host) => List(host.Config);

    /// <inheritdoc cref="List(IPerchHost)"/>
    public static IReadOnlyList<(string Id, string Name)> List(AppConfig config)
    {
        try
        {
            return MacroStore.Read(config)
                .Where(m => !m.IsUnreadable && !string.IsNullOrEmpty(m.Id))
                .Select(m => (m.Id, MacroStore.DisplayName(m)))
                .ToList();
        }
        catch (Exception) { return Array.Empty<(string, string)>(); }
    }

    /// <summary>The action to store in a binding that runs the macro with this id.</summary>
    public static ActionSpec SpecFor(string macroId) => MacroKinds.SpecFor(macroId);

    /// <summary>"Run macro: Sign off", or "Macro not found" if the id is not in the config. For a binding's title in the Buttons page.</summary>
    public static string Title(AppConfig config, ActionSpec action) => MacroStore.Title(config, action);

    /// <summary>True for an action that runs a macro.</summary>
    public static bool IsMacro(ActionSpec action) => action.Kind == MacroKinds.Kind;
}
