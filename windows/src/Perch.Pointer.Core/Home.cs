using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using Perch.Core.Design;

namespace Perch.Pointer.Core;

// Home: which quick actions the Home page shows, and the words it builds from the live state. No system calls here, so all of it is tested.
// A port of the Mac's Home.swift. The model is shared with the Mac (JSON item global/home, section "home" of config.json), so it reads tolerantly
// and keeps ids it does not know. The design is in docs/home-design.md.

/// <summary>What the person chose for Home. Today that is the ordered list of quick action ids.</summary>
[JsonConverter(typeof(HomeSettingsConverter))]
public sealed class HomeSettings : IEquatable<HomeSettings>
{
    /// <summary>The usual set: what Home shows until the person changes it.</summary>
    public static readonly IReadOnlyList<string> DefaultQuickActions =
        new[] { "keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "cursor-ring", "cursor-wrap", "auto-hide-cursor" };

    /// <summary>The ids of the quick actions, in the order shown. Ids this build does not know are kept (another version or platform may) but not shown.</summary>
    public List<string> QuickActions { get; set; } = new(DefaultQuickActions);

    /// <summary>Fields this version does not know about, kept so a save does not lose them.</summary>
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public HomeSettings() { }
    public HomeSettings(IEnumerable<string> quickActions) { QuickActions = quickActions.ToList(); }

    public HomeSettings Clone() => new(QuickActions) { Extra = TolerantJson.CloneExtra(Extra) };

    /// <summary>The ids to show now: the known ones, in order, and a workspace's, scene's or Desk KVM preset's tile only while it still exists.</summary>
    public List<string> Shown(IReadOnlyList<Workspace> workspaces, IReadOnlyList<PerchScene>? scenes = null, IReadOnlyList<DeskKvmPreset>? deskKvmPresets = null) =>
        QuickActions.Where(id => HomeCatalog.IsShown(id, workspaces, scenes, deskKvmPresets)).ToList();

    /// <summary>Adds or removes one id (a new one goes to the end). Everything else, unknown ids included, stays where it is.</summary>
    public void Set(string id, bool on)
    {
        if (on) { if (!QuickActions.Contains(id)) QuickActions.Add(id); }
        else QuickActions.RemoveAll(x => x == id);
    }

    /// <summary>
    /// Reorders the shown ids as a list move does (<c>onMove</c> in SwiftUI): the ones shown are moved among themselves and the ones not shown
    /// keep their place. <paramref name="destination"/> counts places before anything is taken out.
    /// </summary>
    public void Move(IReadOnlyList<string> shown, IEnumerable<int> source, int destination)
    {
        var sources = source.Distinct().OrderBy(i => i).ToList();
        var moving = sources.Where(i => i >= 0 && i < shown.Count).Select(i => shown[i]).ToList();
        var ordered = shown.ToList();
        foreach (var i in sources.OrderByDescending(i => i))
            if (i >= 0 && i < ordered.Count) ordered.RemoveAt(i);
        var insertAt = destination - sources.Count(i => i < destination);
        ordered.InsertRange(Math.Min(Math.Max(insertAt, 0), ordered.Count), moving);
        var next = ordered.GetEnumerator();
        QuickActions = QuickActions.Select(id => shown.Contains(id) ? (next.MoveNext() ? next.Current : id) : id).ToList();
        // Ids shown but not yet in the list (a workspace tile just added) are appended in their new order.
        foreach (var id in ordered) if (!QuickActions.Contains(id)) QuickActions.Add(id);
    }

    /// <summary>The same move for a drag that ends with the row at a final position: the row at <paramref name="from"/> ends up at <paramref name="to"/> among the shown ones.</summary>
    public void Move(IReadOnlyList<string> shown, int from, int to)
    {
        if (from < 0 || from >= shown.Count || to < 0 || to >= shown.Count || from == to) return;
        Move(shown, new[] { from }, to > from ? to + 1 : to);
    }

    public void Reset() => QuickActions = new List<string>(DefaultQuickActions);

    public bool Equals(HomeSettings? o) => o != null && QuickActions.SequenceEqual(o.QuickActions) && TolerantJson.SameExtra(Extra, o.Extra);
    public override bool Equals(object? obj) => Equals(obj as HomeSettings);
    public override int GetHashCode() => HashCode.Combine(QuickActions.Count, QuickActions.FirstOrDefault());
}

/// <summary>
/// Reads Home's settings the way the Mac does: a missing or odd list is the usual set; an odd entry in a good list is dropped and the rest kept;
/// repeats are dropped. Writes <c>{ "quickActions": [...] }</c> and any keys it did not know.
/// </summary>
internal sealed class HomeSettingsConverter : JsonConverter<HomeSettings>
{
    public override HomeSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var s = new HomeSettings();
        if (doc.RootElement.ValueKind != JsonValueKind.Object) return s;
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            if (p.Name == "quickActions")
            {
                if (p.Value.ValueKind != JsonValueKind.Array) continue;          // not a list: the usual set
                var list = new List<string>();
                foreach (var e in p.Value.EnumerateArray())
                    if (e.ValueKind == JsonValueKind.String && e.GetString() is { } id && !list.Contains(id)) list.Add(id);
                s.QuickActions = list;
            }
            else (s.Extra ??= new Dictionary<string, JsonElement>())[p.Name] = p.Value.Clone();
        }
        return s;
    }

    public override void Write(Utf8JsonWriter w, HomeSettings s, JsonSerializerOptions options)
    {
        w.WriteStartObject();
        w.WriteStartArray("quickActions");
        foreach (var id in s.QuickActions) w.WriteStringValue(id);
        w.WriteEndArray();
        TolerantJson.WriteExtra(w, s.Extra);
        w.WriteEndObject();
    }
}

public enum HomeActionKind
{
    /// <summary>Switches something on or off; its tile lights while it is on.</summary>
    Toggle,
    /// <summary>Does something once (Zoom, Draw, a workspace); its tile is never lit.</summary>
    Act,
}

/// <summary>One thing that can sit among the quick actions.</summary>
public sealed record HomeAction
{
    public HomeAction(string id, string title, string symbol, HomeActionKind kind, string command, string summary,
                      IReadOnlyDictionary<string, JsonNode?>? args = null, bool availableOnWindows = true)
    {
        Id = id; Title = title; Symbol = symbol; Kind = kind; Command = command; Summary = summary;
        Args = args ?? new Dictionary<string, JsonNode?>(); AvailableOnWindows = availableOnWindows;
    }

    public string Id { get; init; }
    public string Title { get; init; }
    /// <summary>An icon name as the Mac spells it (an SF Symbol).</summary>
    public string Symbol { get; init; }
    public HomeActionKind Kind { get; init; }
    /// <summary>What the tile runs through the automation service (a command id).</summary>
    public string Command { get; init; }
    /// <summary>For a workspace tile: the arguments the command needs.</summary>
    public IReadOnlyDictionary<string, JsonNode?> Args { get; init; }
    /// <summary>What the Edit list says about it.</summary>
    public string Summary { get; init; }
    /// <summary>Whether this PC can do it. An action that cannot is kept in a shared list (the Mac may show it) but never shown here.</summary>
    public bool AvailableOnWindows { get; init; }

    /// <summary>The Windows icon name (a <c>SymbolRegular</c> member) for <see cref="Symbol"/>.</summary>
    public string FluentSymbol => PerchSymbols.Fluent(Symbol);

    /// <summary>The command to hand to the automation host.</summary>
    public AutomationInvocation ToInvocation() => new(Command, Args.ToDictionary(kv => kv.Key, kv => kv.Value?.DeepClone()));
}

public static class HomeCatalog
{
    public const string WorkspacePrefix = "workspace:";

    // On this PC every action the Mac offers works: the toggles are the automation toggles (Windows Automation.Toggles has the same twelve), the
    // acts are zoom.show, draw.show, break.start and mouse-jump.show, and Pause is perch.toggle. A test holds each command to the automation table.
    // The words differ only where the Mac says "Mac": a Windows action says "PC".

    /// <summary>Everything but the workspaces, in the order the Edit list shows them.</summary>
    public static readonly IReadOnlyList<HomeAction> Actions = new[]
    {
        new HomeAction("keep-awake", "Keep Awake", "cup.and.saucer", HomeActionKind.Toggle, "keep-awake.toggle", "Stop the PC sleeping"),
        new HomeAction("focus-dim", "Focus Dim", "moon", HomeActionKind.Toggle, "focus-dim.toggle", "Dim all but the active window"),
        new HomeAction("hide-desktop", "Hide Desktop", "rectangle.dashed", HomeActionKind.Toggle, "hide-desktop.toggle", "Hide the desktop icons"),
        new HomeAction("mirror", "Mirror", "person.crop.circle", HomeActionKind.Toggle, "mirror.toggle", "Your camera in a small window"),
        new HomeAction("keystrokes", "Keystrokes", "keyboard", HomeActionKind.Toggle, "keystrokes.toggle", "Key caps and keyboard sounds"),
        new HomeAction("key-caps", "Key Caps", "command", HomeActionKind.Toggle, "key-caps.toggle", "Show keys on screen"),
        new HomeAction("key-sound", "Key Sound", "speaker.wave.2", HomeActionKind.Toggle, "key-sound.toggle", "Keyboard click sounds"),
        new HomeAction("cursor-ring", "Cursor Ring", "circle.dashed", HomeActionKind.Toggle, "cursor-ring.toggle", "A ring that follows the pointer"),
        new HomeAction("cursor-wrap", "Cursor Wrap", "arrow.left.arrow.right", HomeActionKind.Toggle, "cursor-wrap.toggle", "The pointer wraps at the screen edge"),
        new HomeAction("auto-hide-cursor", "Auto Hide", "eye.slash", HomeActionKind.Toggle, "auto-hide-cursor.toggle", "Hide the pointer when it rests"),
        new HomeAction("spotlight", "Find my pointer", "flashlight.on.fill", HomeActionKind.Toggle, "spotlight.toggle", "Double tap a key to light up the pointer"),
        new HomeAction("always-on-top", "Always On Top", "pin", HomeActionKind.Toggle, "always-on-top.toggle", "Pin the front window above the rest"),
        new HomeAction("pause", "Pause Perch", "pause.circle", HomeActionKind.Toggle, "perch.toggle", "Pause every remap and effect"),
        new HomeAction("mouse-jump", "Mouse Jump", "rectangle.on.rectangle", HomeActionKind.Act, "mouse-jump.show", "Jump the pointer across displays"),
        new HomeAction("zoom", "Zoom", "plus.magnifyingglass", HomeActionKind.Act, "zoom.show", "Freeze the screen and zoom in"),
        new HomeAction("draw", "Draw", "pencil.tip", HomeActionKind.Act, "draw.show", "Draw on the screen"),
        new HomeAction("break", "Break Timer", "timer", HomeActionKind.Act, "break.start", "Start the break timer"),
        new HomeAction("teleprompter", "Teleprompter", "text.alignleft", HomeActionKind.Act, "teleprompter.toggle", "Show or hide your script"),
        new HomeAction("talk-timer", "Talk Timer", "stopwatch", HomeActionKind.Toggle, "talk-timer.toggle", "Countdown timer with haptic pacing cues"),
    };

    public static bool IsWorkspaceId(string id) => id.StartsWith(WorkspacePrefix, StringComparison.Ordinal);
    public static string WorkspaceId(Workspace workspace) => WorkspacePrefix + workspace.Id;

    public const string ScenePrefix = "scene:";
    public static bool IsSceneId(string id) => id.StartsWith(ScenePrefix, StringComparison.Ordinal);
    public static string SceneId(PerchScene scene) => ScenePrefix + scene.Id;

    public const string DeskKvmPrefix = "desk-kvm:";
    public static bool IsDeskKvmId(string id) => id.StartsWith(DeskKvmPrefix, StringComparison.Ordinal);
    public static string DeskKvmId(DeskKvmPreset preset) => DeskKvmPrefix + preset.Id;

    /// <summary>The action behind an id: one of the fixed ones, a saved workspace's, scene's or Desk KVM preset's tile. Null for an id this build does not know.</summary>
    public static HomeAction? Action(string id, IReadOnlyList<Workspace> workspaces, IReadOnlyList<PerchScene>? scenes = null, IReadOnlyList<DeskKvmPreset>? deskKvmPresets = null) =>
        Action(id, workspaces, Actions, scenes, deskKvmPresets);

    /// <summary>The same against a given list of fixed actions (to try a catalogue that holds an action this PC cannot do).</summary>
    public static HomeAction? Action(string id, IReadOnlyList<Workspace> workspaces, IReadOnlyList<HomeAction> fixedActions, IReadOnlyList<PerchScene>? scenes = null, IReadOnlyList<DeskKvmPreset>? deskKvmPresets = null)
    {
        var found = fixedActions.FirstOrDefault(a => a.Id == id);
        if (found != null) return found.AvailableOnWindows ? found : null;
        if (IsWorkspaceId(id))
        {
            var w = workspaces.FirstOrDefault(x => WorkspacePrefix + x.Id == id);
            return w == null ? null : WorkspaceAction(w);
        }
        if (IsSceneId(id) && scenes != null)
        {
            var s = scenes.FirstOrDefault(x => string.Equals(ScenePrefix + x.Id, id, StringComparison.OrdinalIgnoreCase));
            return s == null ? null : SceneAction(s);
        }
        if (IsDeskKvmId(id) && deskKvmPresets != null)
        {
            var p = deskKvmPresets.FirstOrDefault(x => string.Equals(DeskKvmPrefix + x.Id, id, StringComparison.OrdinalIgnoreCase));
            return p == null ? null : DeskKvmAction(p);
        }
        return null;
    }

    public static HomeAction WorkspaceAction(Workspace w) =>
        new(WorkspaceId(w), w.Name, "rectangle.3.group", HomeActionKind.Act, "workspace.run", $"Run the workspace {w.Name}",
            new Dictionary<string, JsonNode?> { ["id"] = JsonValue.Create(w.Id) });

    public static HomeAction SceneAction(PerchScene s) =>
        new(SceneId(s), s.Name, s.SafeIcon, HomeActionKind.Toggle, "scene.toggle", $"Toggle the scene {s.Name}",
            new Dictionary<string, JsonNode?> { ["id"] = JsonValue.Create(s.Id) });

    public static HomeAction DeskKvmAction(DeskKvmPreset p) =>
        new(DeskKvmId(p), p.Name, p.SafeIcon, HomeActionKind.Act, "desk-kvm.preset", $"Run the Desk KVM preset {p.Name}",
            new Dictionary<string, JsonNode?> { ["id"] = JsonValue.Create(p.Id) });

    public static bool IsShown(string id, IReadOnlyList<Workspace> workspaces, IReadOnlyList<PerchScene>? scenes = null, IReadOnlyList<DeskKvmPreset>? deskKvmPresets = null) =>
        Action(id, workspaces, scenes, deskKvmPresets) != null;

    /// <summary>Everything the Edit list offers: the fixed actions this PC can do, then saved scenes, Desk KVM presets, then saved workspaces.</summary>
    public static List<HomeAction> Candidates(IReadOnlyList<Workspace> workspaces, IReadOnlyList<PerchScene>? scenes = null, IReadOnlyList<DeskKvmPreset>? deskKvmPresets = null) =>
        Actions.Where(a => a.AvailableOnWindows)
            .Concat((scenes ?? Array.Empty<PerchScene>()).Select(SceneAction))
            .Concat((deskKvmPresets ?? Array.Empty<DeskKvmPreset>()).Select(DeskKvmAction))
            .Concat(workspaces.Select(WorkspaceAction))
            .ToList();

    /// <summary>The tiles in the order chosen, ready to draw.</summary>
    public static List<HomeAction> Tiles(HomeSettings settings, IReadOnlyList<Workspace> workspaces, IReadOnlyList<PerchScene>? scenes = null, IReadOnlyList<DeskKvmPreset>? deskKvmPresets = null) =>
        settings.QuickActions.Select(id => Action(id, workspaces, scenes, deskKvmPresets)).Where(a => a != null).Select(a => a!).ToList();

    // ---- A tile's state

    /// <summary>
    /// Whether a toggle is on and what its second line says. <paramref name="formatTime"/> writes a time of day ("5:00 pm") in the person's style.
    /// <paramref name="now"/> is the time to compare Keep Awake's end with.
    /// </summary>
    public static (bool On, string Line) State(HomeAction action, AutomationState? state, DateTimeOffset now, Func<DateTimeOffset, string> formatTime)
    {
        if (action.Kind == HomeActionKind.Act) return (false, ActLine(action.Id));
        if (state == null) return (false, "Off");
        if (IsSceneId(action.Id))
        {
            var sceneId = action.Id[ScenePrefix.Length..];
            var on = state.Scene is { Active: true } sc && string.Equals(sc.Id, sceneId, StringComparison.OrdinalIgnoreCase);
            return (on, on ? "Active" : "Off");
        }
        static (bool, string) Plain(AutomationFeature f) => (f.On, f.On ? "On" : "Off");
        switch (action.Id)
        {
            case "keep-awake":
                if (!state.KeepAwake.On) return (false, "Off");
                if (ParseIso(state.KeepAwake.EndsAt) is { } end && end > now) return (true, "Until " + formatTime(end));
                return (true, "On");
            case "focus-dim": return Plain(state.FocusDim);
            case "hide-desktop": return Plain(state.HideDesktop);
            case "mirror": return Plain(state.Mirror);
            case "keystrokes": return Plain(state.Keystrokes);
            case "cursor-ring": return Plain(state.CursorRing);
            case "cursor-wrap": return Plain(state.CursorWrap);
            case "auto-hide-cursor": return Plain(state.AutoHideCursor);
            case "spotlight": return Plain(state.Spotlight);
            case "always-on-top":
                if (!state.AlwaysOnTop.On) return (false, "Off");
                if (LeadingNumber(state.AlwaysOnTop.Detail) is { } n) return (true, $"{n} pinned");
                return (true, "On");
            case "talk-timer":
                if (state.TalkTimer is not { IsActive: true } t) return (false, "Off");
                return (true, t.DisplayText);
            case "pause": return state.Paused ? (true, "Paused") : (false, "Running");
            case "key-caps":
            {
                var on = SettingIsTrue(state, "keystrokes.showKeys") && state.Keystrokes.On;
                return (on, on ? "On" : "Off");
            }
            case "key-sound":
            {
                var on = SettingIsTrue(state, "keystrokes.sound") && state.Keystrokes.On;
                return (on, on ? "On" : "Off");
            }
            default: return (false, "Off");
        }
    }

    /// <summary>The same with the time now and times written as "h:mm tt" in lower case ("5:00 pm"), the way the Mac's tiles read.</summary>
    public static (bool On, string Line) State(HomeAction action, AutomationState? state) =>
        State(action, state, DateTimeOffset.Now, t => t.LocalDateTime.ToString("h:mm tt", CultureInfo.InvariantCulture).ToLowerInvariant());

    private static string ActLine(string id) => IsDeskKvmId(id) ? "Run preset" : id switch
    {
        "zoom" => "Magnify",
        "draw" => "Annotate",
        "break" => "Start",
        "mouse-jump" => "Jump",
        _ => "Run",
    };

    private static bool SettingIsTrue(AutomationState state, string key) =>
        state.Settings.TryGetValue(key, out var v) && v is JsonValue value && value.TryGetValue<bool>(out var b) && b;

    private static int? LeadingNumber(string? text)
    {
        if (string.IsNullOrEmpty(text)) return null;
        var digits = new string(text.TakeWhile(char.IsDigit).ToArray());
        return int.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out var n) ? n : null;
    }

    private static readonly Regex Zone = new(@"(Z|[+-]\d{2}:?\d{2})$", RegexOptions.Compiled);

    /// <summary>An ISO 8601 date and time with a zone ("2026-10-24T17:00:00+11:00", with or without fractions of a second), or null.</summary>
    internal static DateTimeOffset? ParseIso(string? text)
    {
        if (string.IsNullOrEmpty(text) || !Zone.IsMatch(text)) return null;
        return DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : null;
    }
}

// ---- The header's status line

/// <summary>The one live line under "Perch": how many devices are connected, Keep Awake, and how many other tools are on. Parts that are empty are left out.</summary>
public static class HomeStatus
{
    public sealed record Line(IReadOnlyList<string> Parts, bool Paused)
    {
        /// <summary>The parts, set apart by two spaces, a middle dot and two spaces.</summary>
        public string Text => string.Join("  \u00B7  ", Parts);
    }

    public static Line BuildLine(int connectedDevices, AutomationState? state, DateTimeOffset now, Func<DateTimeOffset, string> formatTime)
    {
        var parts = new List<string>();
        var paused = state?.Paused ?? false;
        if (paused) parts.Add("Paused");
        if (connectedDevices > 0) parts.Add($"{connectedDevices} device{(connectedDevices == 1 ? "" : "s")} connected");
        if (state != null)
        {
            if (state.KeepAwake.On)
            {
                var t = HomeCatalog.State(HomeCatalog.Actions[0], state, now, formatTime).Line;
                parts.Add(t == "On" ? "Keep Awake on" : $"Keep Awake {char.ToLowerInvariant(t[0])}{t[1..]}");
            }
            var others = OtherToolsOn(state);
            if (others > 0) parts.Add(others == 1 ? "1 other tool on" : $"{others} other tools on");
        }
        return new Line(parts, paused);
    }

    /// <summary>The same with the time now and times written the way the Mac's tiles read ("5:00 pm").</summary>
    public static Line BuildLine(int connectedDevices, AutomationState? state) =>
        BuildLine(connectedDevices, state, DateTimeOffset.Now, t => t.LocalDateTime.ToString("h:mm tt", CultureInfo.InvariantCulture).ToLowerInvariant());

    /// <summary>Tools that are on, not counting Keep Awake (it has its own part).</summary>
    public static int OtherToolsOn(AutomationState s) =>
        new[] { s.FocusDim, s.HideDesktop, s.Mirror, s.Keystrokes, s.CursorRing, s.CursorWrap, s.AutoHideCursor, s.Spotlight, s.AlwaysOnTop }.Count(f => f.On);
}

// ---- The three hub rows

/// <summary>What the three rows under "Your Perch" say: one status line and a few chips each.</summary>
public static class HomeHubs
{
    public enum ChipTone { Neutral, Connected }

    public sealed record Chip(string Id, string Text, ChipTone Tone = ChipTone.Neutral, int? Battery = null, bool Charging = false);

    public sealed record Row(string Status, IReadOnlyList<Chip> Chips, string? More = null);

    /// <summary>The tools that are on, by feature, among the names one hub shows.</summary>
    private static List<string> On(AutomationState? s, params string[] names)
    {
        if (s == null) return new List<string>();
        var all = new (string Name, bool Is)[]
        {
            ("Keep Awake", s.KeepAwake.On), ("Focus Dim", s.FocusDim.On), ("Hide Desktop", s.HideDesktop.On), ("Mirror", s.Mirror.On), ("Keystrokes", s.Keystrokes.On),
            ("Cursor Ring", s.CursorRing.On), ("Cursor Wrap", s.CursorWrap.On), ("Auto Hide", s.AutoHideCursor.On), ("Find my pointer", s.Spotlight.On),
            ("Always On Top", s.AlwaysOnTop.On),
        };
        return all.Where(t => t.Is && names.Contains(t.Name)).Select(t => t.Name).ToList();
    }

    private static string OnLine(IReadOnlyList<string> on) => on.Count switch { 0 => "Everything off", 1 => $"{on[0]} is on", _ => $"{on.Count} tools on" };

    private static List<Chip> Named(IEnumerable<string> names) => names.Select(p => new Chip(p, p)).ToList();

    public static readonly IReadOnlyList<string> InputPages = new[] { "Pointer", "Wheel", "Pointer tools", "Keyboard", "Macros" };
    public static readonly IReadOnlyList<string> PresentingPages = new[] { "Effects", "Zoom and Draw", "Teleprompter", "Talk Timer", "Mirror", "Keystrokes", "Scenes" };
    public static readonly IReadOnlyList<string> DesktopPages = new[] { "Workspaces", "Always On Top", "Hide Desktop", "Keep Awake" };
    public static readonly IReadOnlyList<string> MediaPages = new[] { "Audio", "Desk KVM" };
    public static readonly IReadOnlyList<string> PerchPages = new[] { "Automation", "Backup", "Settings" };

    public static Row Input(AutomationState? state, int macros)
    {
        var on = On(state, "Cursor Wrap", "Auto Hide", "Find my pointer");
        var count = $"{macros} macro{(macros == 1 ? "" : "s")}";
        return new Row(on.Count == 0 ? count : $"{OnLine(on)}  \u00B7  {count}", Named(InputPages));
    }

    public static Row Presenting(AutomationState? state)
    {
        if (state == null) return new Row("Tools for showing your screen", Named(PresentingPages));
        var on = On(state, "Mirror", "Keystrokes", "Cursor Ring");
        return new Row(OnLine(on), Named(on.Count == 0 ? PresentingPages : on));
    }

    public static Row Desktop(AutomationState? state)
    {
        if (state == null) return new Row("Windows, the desktop and sleep", Named(DesktopPages));
        var on = On(state, "Keep Awake", "Focus Dim", "Hide Desktop", "Always On Top");
        return new Row(OnLine(on), Named(on.Count == 0 ? DesktopPages : on));
    }

    public static Row Media() => new("Speakers, microphones and monitors", Named(MediaPages));

    public static Row Perch(bool automationOn) => new($"Automation {(automationOn ? "on" : "off")}", Named(PerchPages));

    /// <summary>A device as Home sees it.</summary>
    public sealed record Device(string Id, string Name, bool Connected, int? Battery = null, bool Charging = false);

    /// <summary>
    /// Chips for the connected devices (with a battery where known), at most <paramref name="limit"/>, and "and N more" for the rest. Away devices
    /// are counted in the status line but never listed.
    /// </summary>
    public static Row Devices(IReadOnlyList<Device> devices, int limit = 8)
    {
        var here = devices.Where(d => d.Connected).ToList();
        var away = devices.Count - here.Count;
        string status;
        if (devices.Count == 0) status = "No devices yet";
        else if (here.Count == 0) status = away == 1 ? "1 device, not connected" : $"{away} devices, none connected";
        else status = $"{here.Count} connected" + (away > 0 ? $", {away} not connected" : "");
        var shown = here.Take(Math.Max(limit, 0)).ToList();
        var chips = shown.Select(d => new Chip(d.Id, d.Name, ChipTone.Connected, d.Battery, d.Charging)).ToList();
        var rest = here.Count - shown.Count;
        return new Row(status, chips, rest > 0 ? $"and {rest} more" : null);
    }

    public static string? BatteryText(Chip chip) => chip.Battery is { } b ? $"{b}%" : null;
}
