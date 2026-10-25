using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>An app that can be given its own buttons: the program's file name in lower case (what a profile is stored under), a name to show, and where it came from.</summary>
public sealed record AppChoice(string Id, string Name, string? Detail = null);

/// <summary>
/// Per-app profiles on the Buttons page: turning what a person picks, browses to or types into the id a profile is kept under ("chrome.exe"), a
/// friendly name for it, the list of apps that have a profile, the running programs worth offering, and adding a profile. Removing one with Undo is
/// <see cref="ConfigEdits.RemoveAppProfiles"/>. The Mac keys profiles by bundle id; Windows keys them by program name (a profile does not carry
/// across), and everything else works the same way. Pure, so it is tested anywhere.
/// </summary>
public static class AppProfiles
{
    /// <summary>What the foreground tracker calls a program it cannot identify (an elevated or protected one). Never a profile.</summary>
    public const string Unknown = "(unknown)";

    /// <summary>
    /// The id a profile is stored under for a program path, a file name or a bare name: "C:\Apps\Chrome.exe", "Chrome.EXE" and "chrome" all give
    /// "chrome.exe". Null when there is nothing usable (empty, not a program, or the unknown marker).
    /// </summary>
    public static string? IdFor(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var t = text.Trim().Trim('"').Trim();
        if (t.Length == 0 || t.Equals(Unknown, StringComparison.OrdinalIgnoreCase)) return null;
        var name = t.Replace('/', '\\');
        name = name[(name.LastIndexOf('\\') + 1)..].Trim();
        if (name.Length == 0) return null;
        if (!name.Contains('.')) name += ".exe";
        if (!name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return null;
        if (name.Length <= 4 || name.IndexOfAny(new[] { ':', '*', '?', '"', '<', '>', '|', '\0' }) >= 0) return null;
        return name.ToLowerInvariant();
    }

    /// <summary>A readable name from an id when nothing better is known: "chrome.exe" becomes "Chrome", "winword.exe" "Winword".</summary>
    public static string FriendlyName(string id)
    {
        var name = id.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? id[..^4] : id;
        return name.Length == 0 ? id : char.ToUpperInvariant(name[0]) + name[1..];
    }

    /// <summary>The name to show for an app: the name saved with its profile, else a readable one from the id.</summary>
    public static string NameOf(AppConfig config, string id)
    {
        foreach (var p in config.Profiles)
            if (p.App == id && !string.IsNullOrWhiteSpace(p.AppName)) return p.AppName!;
        return FriendlyName(id);
    }

    /// <summary>The apps that have a profile, in the order they were added, each once.</summary>
    public static List<AppChoice> Profiled(AppConfig config)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var list = new List<AppChoice>();
        foreach (var p in config.Profiles)
            if (p.App is { } id && seen.Add(id)) list.Add(new AppChoice(id, NameOf(config, id), id));
        return list;
    }

    /// <summary>Whether any profile belongs to this app.</summary>
    public static bool Has(AppConfig config, string? id) => id != null && config.Profiles.Any(p => p.App == id);

    /// <summary>
    /// Make a profile for an app that has none (nothing is changed when it already has one). It starts empty, so the app inherits everything until a
    /// button is changed. Returns true when a profile was made.
    /// </summary>
    public static bool Add(AppConfig config, string id, string? name)
    {
        if (Has(config, id)) return false;
        config.SetOwnBindings(new List<ButtonBinding>(), new BindingScope(null, id), string.IsNullOrWhiteSpace(name) ? FriendlyName(id) : name.Trim());
        return true;
    }

    /// <summary>
    /// The running programs to offer, from the windows that are open. Each program once (the first window found, which is the front-most), named by
    /// <paramref name="describe"/> (its own description) or from its file name. Programs that already have a profile are left out, as are windows no
    /// person would choose (a tool window, a system helper, Perch itself). The Store's frame host is left out too: every Store app shares it, so a profile
    /// for it would apply to all of them.
    /// </summary>
    public static List<AppChoice> Running(IEnumerable<OpenWindow> windows, Func<string, string?>? describe, IEnumerable<string>? alreadyProfiled = null)
    {
        var skip = new HashSet<string>(alreadyProfiled ?? Array.Empty<string>(), StringComparer.OrdinalIgnoreCase);
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var list = new List<AppChoice>();
        foreach (var w in windows)
        {
            if (!WorkspaceCapture.Matchable(w.Facts, w.Frame)) continue;
            if (IdFor(w.Facts.ExePath) is not { } id || id == "applicationframehost.exe") continue;
            if (skip.Contains(id) || !seen.Add(id)) continue;
            var name = (describe?.Invoke(w.Facts.ExePath!) ?? "").Trim();
            if (name.Length == 0) name = FriendlyName(id);
            list.Add(new AppChoice(id, name, id));
        }
        list.Sort((a, b) => string.Compare(a.Name, b.Name, StringComparison.CurrentCultureIgnoreCase));
        return list;
    }
}
