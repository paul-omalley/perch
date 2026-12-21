using Perch.Core.Config;

namespace Perch.Core.Catalog;

public enum CatalogCategory
{
    Pointer, Mouse, Scroll, Windows, Editing, Browser, Capture, Tools, Media, System, Launch, Other,
}

/// <summary>One choice in the action picker. <see cref="Spec"/> is the macOS-flavoured action the Mac app stores for it (null if it needs input).</summary>
public sealed record CatalogEntry(string Id, string Title, CatalogCategory Category, ActionSpec? Spec);

/// <summary>Helpers the generated catalogue uses, matching the Mac's <c>key()</c>, <c>click()</c> and friends.</summary>
internal static class Spec
{
    public static ActionSpec Key(int code, params string[] mods) =>
        new(ActionKinds.Shortcut) { KeyCode = code, Modifiers = mods.Length > 0 ? mods.ToList() : new List<string>() };
    public static ActionSpec Click(int button, int? count = null) => new(ActionKinds.MouseClick) { Button = button, ClickCount = count };
    public static ActionSpec Media(string key) => new(ActionKinds.Media) { MediaKey = key };
    public static ActionSpec Step(string direction) => new(ActionKinds.ScrollStep) { Direction = direction };
    public static ActionSpec System(string name) => new(ActionKinds.System) { SystemAction = name };
    public static ActionSpec None() => new(ActionKinds.None);
    public static ActionSpec Launch(string target) => new(ActionKinds.Launch) { Target = target };
}
