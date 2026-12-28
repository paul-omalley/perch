using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core;

// Perch automation: the commands that the `perch` tool, perch:// links, Power Automate Desktop and the Stream Deck plugin can run, and how they
// are written down. No system calls here, so all of it is tested. It mirrors Sources/RemapperCore/Automation.swift; the protocol is in
// docs/perch-automation.md.

public enum AutomationSafety
{
    /// <summary>Harmless toggles: allowed from perch:// links as well as from the control server.</summary>
    Safe,
    /// <summary>Can send keystrokes, launch things or change settings that matter: the control server only (with the token), unless links may run any command.</summary>
    Guarded,
}

public sealed record AutomationCommandInfo(string Id, string Title, AutomationSafety Safety, IReadOnlyList<string> Args, string Summary)
{
    public JsonObject ToJson() => new()
    {
        ["id"] = Id, ["title"] = Title, ["safety"] = Safety == AutomationSafety.Safe ? "safe" : "guarded",
        ["args"] = new JsonArray(Args.Select(a => (JsonNode?)JsonValue.Create(a)).ToArray()), ["summary"] = Summary,
    };
}

/// <summary>One thing to run: a command id and its arguments (text, numbers and booleans).</summary>
public sealed class AutomationInvocation : IEquatable<AutomationInvocation>
{
    public string Command { get; }
    public IReadOnlyDictionary<string, JsonNode?> Args { get; }

    public AutomationInvocation(string command, IDictionary<string, JsonNode?>? args = null)
    {
        Command = command;
        Args = args == null ? new Dictionary<string, JsonNode?>() : new Dictionary<string, JsonNode?>(args);
    }

    public string? String(string key)
    {
        if (!Args.TryGetValue(key, out var v) || v is not JsonValue value) return null;
        if (value.TryGetValue<string>(out var s)) return s;
        if (value.TryGetValue<bool>(out var b)) return b ? "true" : "false";
        if (value.TryGetValue<double>(out var n)) return n == Math.Round(n) && Math.Abs(n) < 1e15 ? ((long)n).ToString(CultureInfo.InvariantCulture) : n.ToString("R", CultureInfo.InvariantCulture);
        return null;
    }

    public double? Number(string key)
    {
        if (!Args.TryGetValue(key, out var v) || v is not JsonValue value) return null;
        if (value.TryGetValue<double>(out var n)) return n;
        if (value.TryGetValue<int>(out var i)) return i;
        if (value.TryGetValue<long>(out var l)) return l;
        if (value.TryGetValue<string>(out var s) && Automation.TryDouble(s, out var parsed)) return parsed;
        return null;
    }

    public bool Has(string key) => Args.ContainsKey(key);

    private static string Canon(JsonNode? n) => n?.ToJsonString() ?? "null";
    public bool Equals(AutomationInvocation? other) =>
        other != null && Command == other.Command && Args.Count == other.Args.Count &&
        Args.All(kv => other.Args.TryGetValue(kv.Key, out var o) && Canon(kv.Value) == Canon(o));
    public override bool Equals(object? obj) => Equals(obj as AutomationInvocation);
    public override int GetHashCode() => Command.GetHashCode();
    public override string ToString() => Command + " " + new JsonObject(Args.Select(kv => KeyValuePair.Create(kv.Key, kv.Value?.DeepClone())).ToArray()).ToJsonString();
}

public sealed record AutomationError(string Message);

/// <summary>What a command did: a message to show, or an error. A failure is either a mistake in the request (400) or something that went wrong (500).</summary>
public sealed record AutomationResult(bool Ok, string Message, string? Error = null, bool ServerFault = false, JsonNode? Value = null, string? Code = null)
{
    public static AutomationResult Done(string message, JsonNode? value = null) => new(true, message, null, false, value);
    /// <summary>A mistake in the request. <paramref name="code"/> is an API v2 error code name (for example not-found) when the host knows it; otherwise it is validation-failed.</summary>
    public static AutomationResult Bad(string error, string? code = null) => new(false, "", error, false, null, code);
    public static AutomationResult Failed(string error) => new(false, "", error, true);
    /// <summary>The thing cannot run right now (for example too many macros are running): /v1 answers 409, /v2 answers busy.</summary>
    public static AutomationResult Busy(string error) => new(false, "", error, false, null, "busy");
}

/// <summary>What the control server says about Perch right now. Clients poll it.</summary>
public sealed record AutomationFeature(bool On, string? Detail = null, string? EndsAt = null)
{
    public JsonObject ToJson()
    {
        var o = new JsonObject { ["on"] = On };
        if (Detail != null) o["detail"] = Detail;
        if (EndsAt != null) o["endsAt"] = EndsAt;
        return o;
    }

    public static AutomationFeature FromJson(JsonNode? n) =>
        new(n?["on"]?.GetValue<bool>() ?? false, n?["detail"]?.GetValue<string>(), n?["endsAt"]?.GetValue<string>());
}

public sealed class AutomationState
{
    public string App { get; init; } = "Perch";
    public string Version { get; init; } = "";
    public string Platform { get; init; } = "windows";
    public bool Paused { get; init; }
    public AutomationFeature KeepAwake { get; init; } = new(false);
    public AutomationFeature FocusDim { get; init; } = new(false);
    public AutomationFeature HideDesktop { get; init; } = new(false);
    public AutomationFeature Mirror { get; init; } = new(false);
    public AutomationFeature Keystrokes { get; init; } = new(false);
    public AutomationFeature CursorRing { get; init; } = new(false);
    public AutomationFeature CursorWrap { get; init; } = new(false);
    public AutomationFeature AutoHideCursor { get; init; } = new(false);
    public AutomationFeature Spotlight { get; init; } = new(false);
    /// <summary>On when any window is pinned; the detail says how many ("2 windows").</summary>
    public AutomationFeature AlwaysOnTop { get; init; } = new(false);
    /// <summary>The active scene, when reported by the host.</summary>
    public SceneStatus? Scene { get; init; }
    /// <summary>The talk timer state, when reported by the host.</summary>
    public TalkTimerStatus? TalkTimer { get; init; }
    /// <summary>The Desk KVM monitor and preset status, when reported by the host.</summary>
    public DeskKvmStatus? DeskKvm { get; init; }
    public IReadOnlyDictionary<string, JsonNode?> Settings { get; init; } = new Dictionary<string, JsonNode?>();

    public JsonObject ToJson()
    {
        var o = new JsonObject
        {
            ["app"] = App, ["version"] = Version, ["platform"] = Platform, ["paused"] = Paused,
            ["features"] = new JsonObject
            {
                ["keepAwake"] = KeepAwake.ToJson(), ["focusDim"] = FocusDim.ToJson(), ["hideDesktop"] = HideDesktop.ToJson(),
                ["mirror"] = Mirror.ToJson(), ["keystrokes"] = Keystrokes.ToJson(), ["cursorRing"] = CursorRing.ToJson(),
                ["cursorWrap"] = CursorWrap.ToJson(), ["autoHideCursor"] = AutoHideCursor.ToJson(), ["spotlight"] = Spotlight.ToJson(),
                ["alwaysOnTop"] = AlwaysOnTop.ToJson(),
            },
            ["settings"] = new JsonObject(Settings.Select(kv => KeyValuePair.Create(kv.Key, kv.Value?.DeepClone())).ToArray()),
        };
        if (Scene != null) o["scene"] = Scene.ToJson();
        if (TalkTimer != null) o["talkTimer"] = TalkTimer.ToJson();
        if (DeskKvm != null) o["deskKvm"] = DeskKvm.ToJson();
        return o;
    }

    public static AutomationState FromJson(JsonNode n) => new()
    {
        App = n["app"]?.GetValue<string>() ?? "Perch", Version = n["version"]?.GetValue<string>() ?? "", Platform = n["platform"]?.GetValue<string>() ?? "",
        Paused = n["paused"]?.GetValue<bool>() ?? false,
        KeepAwake = AutomationFeature.FromJson(n["features"]?["keepAwake"]), FocusDim = AutomationFeature.FromJson(n["features"]?["focusDim"]),
        HideDesktop = AutomationFeature.FromJson(n["features"]?["hideDesktop"]), Mirror = AutomationFeature.FromJson(n["features"]?["mirror"]),
        Keystrokes = AutomationFeature.FromJson(n["features"]?["keystrokes"]), CursorRing = AutomationFeature.FromJson(n["features"]?["cursorRing"]),
        CursorWrap = AutomationFeature.FromJson(n["features"]?["cursorWrap"]), AutoHideCursor = AutomationFeature.FromJson(n["features"]?["autoHideCursor"]),
        Spotlight = AutomationFeature.FromJson(n["features"]?["spotlight"]), AlwaysOnTop = AutomationFeature.FromJson(n["features"]?["alwaysOnTop"]),
        Scene = SceneStatus.FromJson(n["scene"]),
        TalkTimer = TalkTimerStatus.FromJson(n["talkTimer"]),
        DeskKvm = DeskKvmStatus.FromJson(n["deskKvm"]),
        Settings = (n["settings"] as JsonObject)?.ToDictionary(kv => kv.Key, kv => kv.Value?.DeepClone()) ?? new Dictionary<string, JsonNode?>(),
    };
}

public enum AutomationSettingType { Choice, Bool, Number }

public sealed record AutomationSettingKind(AutomationSettingType Type, IReadOnlyList<string>? Choices = null, double Min = 0, double Max = 0)
{
    public static AutomationSettingKind Choice(params string[] choices) => new(AutomationSettingType.Choice, choices);
    public static readonly AutomationSettingKind Boolean = new(AutomationSettingType.Bool);
    public static AutomationSettingKind Range(double min, double max) => new(AutomationSettingType.Number, null, min, max);
}

public static class Automation
{
    public const int DefaultPort = 47615;

    /// <summary>The features with on, off and toggle, by their name in a command.</summary>
    public static readonly IReadOnlyList<string> Toggles = new[] { "keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "cursor-ring", "key-caps", "key-sound", "cursor-wrap", "auto-hide-cursor", "spotlight", "always-on-top" };

    private static readonly Dictionary<string, string> ToggleTitles = new()
    {
        ["keep-awake"] = "Keep Awake", ["focus-dim"] = "Focus Dim", ["hide-desktop"] = "Hide Desktop", ["mirror"] = "Mirror",
        ["keystrokes"] = "Keystrokes", ["cursor-ring"] = "Cursor ring", ["key-caps"] = "Key Caps", ["key-sound"] = "Keyboard Sound",
        ["cursor-wrap"] = "Cursor Wrap", ["auto-hide-cursor"] = "Auto Hide Cursor", ["spotlight"] = "Find my pointer", ["always-on-top"] = "Always On Top",
    };

    public static readonly IReadOnlyList<AutomationCommandInfo> Commands = BuildCommands();

    private static List<AutomationCommandInfo> BuildCommands()
    {
        var list = new List<AutomationCommandInfo>();
        foreach (var feature in Toggles)
        {
            var name = ToggleTitles.GetValueOrDefault(feature, feature);
            var pin = feature == "always-on-top";      // on pins the front window, off lets every pinned window go, toggle pins or unpins the front window
            list.Add(new($"{feature}.on", $"{name} on", AutomationSafety.Safe, feature == "keep-awake" ? new[] { "minutes", "until", "app" } : Array.Empty<string>(), pin ? "Pin the front window on top of the others" : $"Turn {name} on"));
            list.Add(new($"{feature}.off", $"{name} off", AutomationSafety.Safe, Array.Empty<string>(), pin ? "Unpin every pinned window" : $"Turn {name} off"));
            list.Add(new($"{feature}.toggle", $"{name} on or off", AutomationSafety.Safe, Array.Empty<string>(), pin ? "Pin or unpin the front window" : $"Switch {name} on or off"));
        }
        list.Add(new("spotlight.show", "Find my pointer now", AutomationSafety.Safe, Array.Empty<string>(), "Shine the spotlight (Find my pointer) on the pointer now"));
        list.Add(new("mouse-jump.show", "Show Mouse Jump", AutomationSafety.Safe, Array.Empty<string>(), "Show the map of your displays to jump the pointer"));
        list.Add(new("zoom.show", "Show a still zoom", AutomationSafety.Safe, Array.Empty<string>(), "Freeze the display the pointer is on and zoom into it (Esc leaves)"));
        list.Add(new("draw.show", "Draw on the screen", AutomationSafety.Safe, Array.Empty<string>(), "Freeze the display the pointer is on and draw on it (Esc leaves)"));
        list.Add(new("cover.toggle", "Cover boxes", AutomationSafety.Guarded, Array.Empty<string>(), "Show or hide the screen share cover boxes"));
        list.Add(new("cover.edit", "Edit cover boxes", AutomationSafety.Guarded, Array.Empty<string>(), "Draw and move the cover boxes on the pointer's display (or finish)"));
        list.Add(new("cover.curtain", "Privacy curtain", AutomationSafety.Guarded, Array.Empty<string>(), "Cover the pointer's display with the curtain (or take it down)"));
        list.Add(new("draw.live", "Live draw", AutomationSafety.Safe, Array.Empty<string>(), "Draw over the running apps on the pointer's display (or end it)"));
        list.Add(new("draw.through", "Live draw: draw or click through", AutomationSafety.Safe, Array.Empty<string>(), "Switch live draw between drawing and clicking through (starts it when it is off)"));
        list.Add(new("break.start", "Start a break timer", AutomationSafety.Safe, new[] { "minutes" }, "Show a full-screen countdown for a break (minutes, 1 to 180; the setting's default when left out)"));
        list.Add(new("break.stop", "End the break timer", AutomationSafety.Safe, Array.Empty<string>(), "End the break countdown"));
        list.Add(new("teleprompter.show", "Show the teleprompter", AutomationSafety.Safe, Array.Empty<string>(), "Shows the teleprompter on the pointer's display, with the last script if none is open."));
        list.Add(new("teleprompter.hide", "Hide the teleprompter", AutomationSafety.Safe, Array.Empty<string>(), "Hides the teleprompter. Anything moving stops and the place is kept."));
        list.Add(new("teleprompter.toggle", "Show or hide the teleprompter", AutomationSafety.Safe, Array.Empty<string>(), "Show or hide the teleprompter"));
        list.Add(new("teleprompter.play", "Play the open script", AutomationSafety.Safe, Array.Empty<string>(), "Starts the open script: Pace scrolls (after the 3, 2, 1 count when that is on), Voice listens, and Manual only changes the badge."));
        list.Add(new("teleprompter.pause", "Pause the open script", AutomationSafety.Safe, Array.Empty<string>(), "Pause the open script"));
        list.Add(new("teleprompter.toggle-play", "Play the open script, or pause it", AutomationSafety.Safe, Array.Empty<string>(), "Play the open script, or pause it"));
        list.Add(new("teleprompter.speed", "Set the Pace mode speed", AutomationSafety.Safe, new[] { "wpm" }, "Sets the pace in words a minute. A value outside 60 to 300 is held to the nearest end."));
        list.Add(new("teleprompter.jump", "Move the script by sentences or sections", AutomationSafety.Safe, new[] { "sentences", "sections" }, "Moves the open script by whole sentences or by sections (headings). Give one of them; a negative number goes back."));
        list.Add(new("teleprompter.open", "Open a script from the library", AutomationSafety.Safe, new[] { "name", "id" }, "Opens a script from the teleprompter's library and shows it."));
        list.Add(new("teleprompter.load", "Load a file or some text as a new script", AutomationSafety.Guarded, new[] { "file", "text", "title" }, "Reads a file (full path) or takes text, adds it to the library and shows it."));
        list.Add(new("scene.on", "Activate a scene", AutomationSafety.Guarded, new[] { "id", "name" }, "Activate a scene and snapshot the current settings so they can be restored"));
        list.Add(new("scene.off", "Exit the active scene", AutomationSafety.Safe, Array.Empty<string>(), "Exit the active scene and restore the settings it changed"));
        list.Add(new("scene.toggle", "Toggle a scene", AutomationSafety.Guarded, new[] { "id", "name" }, "Activate a scene, or exit it and restore settings if it is already active"));
        list.Add(new("talk-timer.start", "Start the talk timer", AutomationSafety.Safe, new[] { "minutes" }, "Start a countdown talk timer with haptic pacing cues (optional minutes, 1 to 240)"));
        list.Add(new("talk-timer.stop", "Stop the talk timer", AutomationSafety.Safe, Array.Empty<string>(), "Stop the talk timer and hide its floating pill"));
        list.Add(new("talk-timer.pause", "Pause the talk timer", AutomationSafety.Safe, Array.Empty<string>(), "Pause the running talk timer"));
        list.Add(new("talk-timer.resume", "Resume the talk timer", AutomationSafety.Safe, Array.Empty<string>(), "Resume the paused talk timer"));
        list.Add(new("talk-timer.toggle", "Toggle the talk timer", AutomationSafety.Safe, new[] { "minutes" }, "Start the talk timer, or stop it if it is already running"));
        list.Add(new("talk-timer.adjust", "Adjust the talk timer", AutomationSafety.Safe, new[] { "minutes" }, "Add or subtract minutes on the active talk timer (-60 to 60, non-zero)"));
        list.Add(new("desk-kvm.brightness", "Set monitor brightness", AutomationSafety.Safe, new[] { "value", "display" }, "Set external monitor brightness over DDC/CI (0 to 100)"));
        list.Add(new("desk-kvm.contrast", "Set monitor contrast", AutomationSafety.Safe, new[] { "value", "display" }, "Set external monitor contrast over DDC/CI (0 to 100)"));
        list.Add(new("desk-kvm.input", "Switch monitor input", AutomationSafety.Guarded, new[] { "source", "display" }, "Switch an external monitor input source over DDC/CI (for example hdmi1, dp1, usbc, or 0x11)"));
        list.Add(new("desk-kvm.host", "Switch Easy-Switch host", AutomationSafety.Guarded, new[] { "channel", "device" }, "Switch a paired Logitech Easy-Switch mouse channel (requires opt-in in Desk KVM settings)"));
        list.Add(new("desk-kvm.preset", "Run a Desk KVM preset", AutomationSafety.Guarded, new[] { "id", "name" }, "Run a saved Desk KVM preset (applies monitor settings first, then optional Easy-Switch)"));
        list.Add(new("desk-kvm.read", "Read Desk KVM monitors", AutomationSafety.Safe, Array.Empty<string>(), "Read external monitors and DDC/CI brightness, contrast and input status"));
        list.Add(new("perch.pause", "Pause Perch", AutomationSafety.Safe, Array.Empty<string>(), "Pause every remap and effect"));
        list.Add(new("perch.resume", "Resume Perch", AutomationSafety.Safe, Array.Empty<string>(), "Resume after a pause"));
        list.Add(new("perch.toggle", "Pause or resume Perch", AutomationSafety.Safe, Array.Empty<string>(), "Switch the pause on or off"));
        list.Add(new("setting.get", "Read a setting", AutomationSafety.Safe, new[] { "key" }, "Read one of the settings Perch lets automation use"));
        list.Add(new("setting.set", "Change a setting", AutomationSafety.Safe, new[] { "key", "value" }, "Change one of the settings Perch lets automation use"));
        list.Add(new("action.run", "Run a button action", AutomationSafety.Guarded, new[] { "id" }, "Run any action from the catalogue, for example snapLeft"));
        list.Add(new("macro.run", "Run a macro", AutomationSafety.Guarded, new[] { "id" }, "Run a macro by its id or name"));
        list.Add(new("audio.list", "List the audio devices", AutomationSafety.Safe, Array.Empty<string>(), "Every audio device, which are the defaults and which are muted"));
        list.Add(new("audio.mute", "Mute a microphone or output", AutomationSafety.Guarded, new[] { "scope", "device" }, "Mute the default microphone, or the device and scope given (scope is input or output)"));
        list.Add(new("audio.unmute", "Unmute a microphone or output", AutomationSafety.Guarded, new[] { "scope", "device" }, "Unmute the default microphone, or the device and scope given"));
        list.Add(new("audio.toggle-mute", "Mute or unmute", AutomationSafety.Guarded, new[] { "scope", "device" }, "Toggle the mute of the default microphone, or of the device and scope given"));
        list.Add(new("audio.output", "Choose the output", AutomationSafety.Guarded, new[] { "device" }, "Make a device the default output, by name or id"));
        list.Add(new("audio.input", "Choose the microphone", AutomationSafety.Guarded, new[] { "device" }, "Make a device the default microphone, by name or id"));
        list.Add(new("workspace.run", "Run a workspace", AutomationSafety.Guarded, new[] { "id", "name" }, "Open the apps in a workspace and put their windows where it says (never closes anything)"));
        return list;
    }

    public static AutomationCommandInfo? Info(string command) => Commands.FirstOrDefault(c => c.Id == command);

    /// <summary>The tier of a command: null for a command that does not exist.</summary>
    public static AutomationSafety? SafetyOf(string command) => Info(command)?.Safety;

    // ---- settings

    /// <summary>The settings automation may read and change (all of them harmless).</summary>
    public static readonly IReadOnlyList<(string Key, AutomationSettingKind Kind, string Summary)> Settings = new (string, AutomationSettingKind, string)[]
    {
        ("scroll.direction", AutomationSettingKind.Choice("natural", "traditional", "system"), "The shared wheel direction mice start from"),
        ("scroll.smooth", AutomationSettingKind.Boolean, "Shared smooth scrolling"),
        ("pointer.slowFactor", AutomationSettingKind.Range(0.1, 1), "Slow pointer speed, as a fraction of normal"),
        ("keep-awake.allowScreenSaver", AutomationSettingKind.Boolean, "Let the screen saver start while Keep Awake is on"),
        ("focus-dim.mode", AutomationSettingKind.Choice("activeWindow", "allWindows"), "What Focus Dim keeps bright"),
        ("focus-dim.strength", AutomationSettingKind.Range(0.1, 0.95), "How dark Focus Dim is"),
        ("keystrokes.showKeys", AutomationSettingKind.Boolean, "Show key caps on screen"),
        ("keystrokes.sound", AutomationSettingKind.Boolean, "Keyboard sounds on or off"),
        ("keystrokes.volume", AutomationSettingKind.Range(0, 1), "Keyboard sound volume"),
        ("keystrokes.returnBell", AutomationSettingKind.Boolean, "Typewriter bell on the Return key"),
    };

    public static AutomationSettingKind? SettingKind(string key) => Settings.Where(s => s.Key == key).Select(s => (AutomationSettingKind?)s.Kind).FirstOrDefault();

    /// <summary>true or false from the ways people write it.</summary>
    public static bool? ParseBool(string text) => text.ToLowerInvariant() switch
    {
        "true" or "on" or "yes" or "1" => true,
        "false" or "off" or "no" or "0" => false,
        _ => null,
    };

    internal static bool TryDouble(string text, out double value)
    {
        value = 0;
        if (string.IsNullOrWhiteSpace(text) || text != text.Trim()) return false;
        if (!double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out value)) return false;
        return !double.IsNaN(value) && !double.IsInfinity(value);
    }

    /// <summary>A typed value as a JSON value: numbers, true and false (and on, off, yes, no) become numbers and booleans, anything else stays text.</summary>
    public static JsonNode Coerce(string text)
    {
        if (TryDouble(text, out var n)) return JsonValue.Create(n);
        return text.ToLowerInvariant() switch
        {
            "true" or "on" or "yes" => JsonValue.Create(true),
            "false" or "off" or "no" => JsonValue.Create(false),
            _ => JsonValue.Create(text),
        };
    }

    private static string? AsText(JsonNode? value)
    {
        if (value is not JsonValue v) return null;
        if (v.TryGetValue<string>(out var s)) return s;
        if (v.TryGetValue<bool>(out var b)) return b ? "true" : "false";
        if (v.TryGetValue<double>(out var n)) return n.ToString("R", CultureInfo.InvariantCulture);
        return null;
    }

    /// <summary>The value of a setting checked and tidied, or an error in words.</summary>
    public static (JsonNode? Value, AutomationError? Error) CheckedSetting(string key, JsonNode? value)
    {
        var kind = SettingKind(key);
        if (kind == null) return (null, new AutomationError($"Unknown setting \"{key}\"."));
        var text = AsText(value) ?? "";
        switch (kind.Type)
        {
            case AutomationSettingType.Bool:
                return ParseBool(text) is { } b ? (JsonValue.Create(b), null) : (null, new AutomationError($"{key} is on or off."));
            case AutomationSettingType.Number:
                return TryDouble(text, out var n) && n >= kind.Min && n <= kind.Max
                    ? (JsonValue.Create(n), null)
                    : (null, new AutomationError($"{key} is a number from {FormatNumber(kind.Min)} to {FormatNumber(kind.Max)}."));
            default:
                var match = kind.Choices!.FirstOrDefault(c => string.Equals(c, text, StringComparison.OrdinalIgnoreCase));
                return match != null ? (JsonValue.Create(match), null) : (null, new AutomationError($"{key} is one of {string.Join(", ", kind.Choices!)}."));
        }
    }

    private static string FormatNumber(double n) => n.ToString("0.##", CultureInfo.InvariantCulture);

    // ---- checking a command

    /// <summary>Why an invocation cannot run, or null when it is well formed.</summary>
    public static string? Problem(AutomationInvocation invocation, DateTime? now = null)
    {
        var info = Info(invocation.Command);
        if (info == null) return $"Unknown command \"{invocation.Command}\".";
        switch (invocation.Command)
        {
            case "keep-awake.on":
            {
                var given = new[] { "minutes", "until", "app" }.Count(invocation.Has);
                if (given > 1) return "Give only one of minutes, until or app.";
                if (invocation.Has("minutes"))
                {
                    if (invocation.Number("minutes") is not { } m) return "minutes is a number.";
                    if (m < 1 || m > 10080) return "minutes is from 1 to 10080.";
                }
                if (invocation.String("until") is { } until && KeepAwakeSchedules.ParseTime(until, now ?? DateTime.Now) == null)
                    return $"\"{until}\" is not a time Perch understands. Try 5pm, 5:30 pm or 17:30.";
                if (invocation.String("app") is { } app && string.IsNullOrWhiteSpace(app)) return "app needs the name of an open app.";
                break;
            }
            case "setting.get":
            {
                if (invocation.String("key") is not { } key) return "setting.get needs a key.";
                if (SettingKind(key) == null) return $"Unknown setting \"{key}\".";
                break;
            }
            case "setting.set":
            {
                if (invocation.String("key") is not { } key) return "setting.set needs a key.";
                if (!invocation.Args.TryGetValue("value", out var value) || value == null) return "setting.set needs a value.";
                var (_, error) = CheckedSetting(key, value);
                if (error != null) return error.Message;
                break;
            }
            case "action.run":
            case "macro.run":
                if (string.IsNullOrEmpty(invocation.String("id"))) return $"{info.Id} needs an id.";
                break;
            case "break.start":
                if (invocation.Has("minutes"))
                {
                    if (invocation.Number("minutes") is not { } breakMinutes) return "minutes is a number.";
                    if (breakMinutes < ZoomToolsSettings.MinBreakMinutes || breakMinutes > ZoomToolsSettings.MaxBreakMinutes) return $"minutes is from {ZoomToolsSettings.MinBreakMinutes} to {ZoomToolsSettings.MaxBreakMinutes}.";
                }
                break;
            case "workspace.run":
                if (string.IsNullOrWhiteSpace(invocation.String("id")) && string.IsNullOrWhiteSpace(invocation.String("name"))) return "workspace.run needs an id or a name.";
                break;
            case "scene.on":
            case "scene.toggle":
                if (string.IsNullOrWhiteSpace(invocation.String("id")) && string.IsNullOrWhiteSpace(invocation.String("name"))) return $"{info.Id} needs an id or a name.";
                break;
            case "talk-timer.start":
            case "talk-timer.toggle":
                if (invocation.Has("minutes"))
                {
                    if (invocation.Number("minutes") is not { } ttMinutes) return "minutes is a number.";
                    if (ttMinutes < TalkTimerSettings.MinDurationMinutes || ttMinutes > TalkTimerSettings.MaxDurationMinutes)
                        return $"minutes is from {TalkTimerSettings.MinDurationMinutes} to {TalkTimerSettings.MaxDurationMinutes}.";
                }
                break;
            case "talk-timer.adjust":
                if (!invocation.Has("minutes")) return "talk-timer.adjust needs minutes.";
                if (invocation.Number("minutes") is not { } adjMinutes) return "minutes is a number.";
                if (adjMinutes == 0 || adjMinutes < -60 || adjMinutes > 60) return "minutes is from -60 to 60 (non-zero).";
                break;
            case "desk-kvm.brightness":
            case "desk-kvm.contrast":
                if (!invocation.Has("value")) return $"{info.Id} needs value.";
                if (invocation.Number("value") is not { } ddcVal) return "value is a number.";
                if (ddcVal < 0 || ddcVal > 100) return "value is from 0 to 100.";
                break;
            case "desk-kvm.input":
                if (!invocation.Args.TryGetValue("source", out var sourceNode) || sourceNode == null) return "desk-kvm.input needs source.";
                if (DdcInputs.Parse(sourceNode) == null) return "source must be a valid DDC/CI input (for example hdmi1, dp1, usbc, or 0x11).";
                break;
            case "desk-kvm.host":
                if (!invocation.Has("channel")) return "desk-kvm.host needs channel.";
                if (invocation.Number("channel") is not { } channel || channel != Math.Truncate(channel) || channel < 1 || channel > 3)
                    return "channel is a whole number from 1 to 3.";
                break;
            case "desk-kvm.preset":
                if (string.IsNullOrWhiteSpace(invocation.String("id")) && string.IsNullOrWhiteSpace(invocation.String("name")))
                    return "desk-kvm.preset needs an id or a name.";
                break;
            case var cmd when cmd.StartsWith("teleprompter.", StringComparison.Ordinal):
                return Teleprompter.TeleprompterAutomation.Problem(invocation);
        }
        return null;
    }

    /// <summary>Whether a link may run this: safe commands always (when links are allowed), guarded ones only when links may run any command.</summary>
    public static bool LinkMayRun(AutomationInvocation invocation, bool allowAny) =>
        SafetyOf(invocation.Command) is { } safety && (safety == AutomationSafety.Safe || allowAny);

    // ---- writing a command down

    /// <summary>perch://keep-awake/on?minutes=30 as a command, or null when it is not a Perch link.</summary>
    public static AutomationInvocation? FromUrl(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || !uri.Scheme.Equals("perch", StringComparison.OrdinalIgnoreCase)) return null;
        var feature = uri.Host.ToLowerInvariant();
        if (feature.Length == 0) return null;
        var verbs = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
        if (verbs.Length != 1) return null;
        var args = new Dictionary<string, JsonNode?>();
        var query = uri.Query.StartsWith('?') ? uri.Query[1..] : uri.Query;
        foreach (var pair in query.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var eq = pair.IndexOf('=');
            if (eq < 0) { args[Uri.UnescapeDataString(pair)] = JsonValue.Create(true); continue; }
            args[Uri.UnescapeDataString(pair[..eq])] = Coerce(Uri.UnescapeDataString(pair[(eq + 1)..]));
        }
        return new AutomationInvocation($"{feature}.{Uri.UnescapeDataString(verbs[0]).ToLowerInvariant()}", args);
    }

    /// <summary>The words typed after perch, as a command: keep-awake on --minutes 30, set scroll.direction natural, get scroll.smooth,
    /// action snapLeft, macro "Morning setup". --json and --launch belong to the tool and are left out. Null when there is no command in it.</summary>
    public static AutomationInvocation? FromArguments(IEnumerable<string> arguments)
    {
        var words = arguments.Where(a => a != "--json" && a != "--launch").ToList();
        var positional = new List<string>();
        var args = new Dictionary<string, JsonNode?>();
        for (var i = 0; i < words.Count; i++)
        {
            var w = words[i];
            if (w.StartsWith("--", StringComparison.Ordinal) && w.Length > 2)
            {
                var body = w[2..];
                var eq = body.IndexOf('=');
                if (eq >= 0) args[body[..eq]] = Coerce(body[(eq + 1)..]);
                else if (i + 1 < words.Count && !words[i + 1].StartsWith("--", StringComparison.Ordinal)) { args[body] = Coerce(words[i + 1]); i++; }
                else args[body] = JsonValue.Create(true);
            }
            else positional.Add(w);
        }
        if (positional.Count == 0) return null;
        var first = positional[0].ToLowerInvariant();
        switch (first)
        {
            case "set":
                return positional.Count >= 3 ? new AutomationInvocation("setting.set", new Dictionary<string, JsonNode?> { ["key"] = positional[1], ["value"] = Coerce(positional[2]) }) : null;
            case "get":
                return positional.Count >= 2 ? new AutomationInvocation("setting.get", new Dictionary<string, JsonNode?> { ["key"] = positional[1] }) : null;
            case "action":
                return positional.Count >= 2 ? new AutomationInvocation("action.run", new Dictionary<string, JsonNode?> { ["id"] = positional[1] }) : null;
            case "macro":
                return positional.Count >= 2 ? new AutomationInvocation("macro.run", new Dictionary<string, JsonNode?> { ["id"] = string.Join(" ", positional.Skip(1)) }) : null;
            case "workspace" when positional.Count >= 3 && positional[1].Equals("run", StringComparison.OrdinalIgnoreCase):
                args["name"] = JsonValue.Create(string.Join(" ", positional.Skip(2)));
                return new AutomationInvocation("workspace.run", args);
            case "scene" when positional.Count >= 3 && (positional[1].Equals("on", StringComparison.OrdinalIgnoreCase) || positional[1].Equals("toggle", StringComparison.OrdinalIgnoreCase)):
                args["name"] = JsonValue.Create(string.Join(" ", positional.Skip(2)));
                return new AutomationInvocation($"scene.{positional[1].ToLowerInvariant()}", args);
            case "audio" when positional.Count >= 3:
                var chosen = positional[1].ToLowerInvariant();
                args["device"] = JsonValue.Create(string.Join(" ", positional.Skip(2)));
                return new AutomationInvocation($"audio.{chosen}", args);
            case "state":
            case "commands":
            case "ping":
                return null;
            default:
                return positional.Count >= 2 ? new AutomationInvocation($"{first}.{positional[1].ToLowerInvariant()}", args) : null;
        }
    }

    /// <summary>The same text for a message: "5pm" and the like are kept as typed.</summary>
    public static JsonObject ReplyJson(AutomationResult result, AutomationState? state)
    {
        var o = new JsonObject { ["ok"] = result.Ok };
        if (result.Ok) o["message"] = result.Message; else o["error"] = result.Error ?? "That did not work.";
        if (result.Value != null) o["value"] = result.Value.DeepClone();
        if (state != null) o["state"] = state.ToJson();
        return o;
    }
}

/// <summary>The three per-computer switches for automation (kept in windows-settings.json, never synced).</summary>
public sealed record AutomationSwitches(bool Enabled = true, bool LinksEnabled = true, bool LinksRunAny = false);

/// <summary>What the app does for the commands: run them and describe itself. Called from the server's threads; the app puts the work on its UI thread.</summary>
public interface IAutomationHost
{
    Task<AutomationState> SnapshotAsync();
    Task<AutomationResult> ExecuteAsync(AutomationInvocation invocation);
}

/// <summary>perch:// links: parse, check the switches and the tier, run. Returns a short notice to show when the link was refused or did not work, else null.</summary>
public static class AutomationLinks
{
    public static async Task<string?> RunAsync(string url, AutomationSwitches switches, IAutomationHost host)
    {
        if (!switches.Enabled || !switches.LinksEnabled) return "perch:// links are switched off in Settings, Automation.";
        var invocation = Automation.FromUrl(url);
        if (invocation == null) return "That is not a Perch link.";
        if (Automation.SafetyOf(invocation.Command) == null) return $"Perch does not know the command \"{invocation.Command}\".";
        if (!Automation.LinkMayRun(invocation, switches.LinksRunAny))
            return "A link tried to run a command that links are not allowed to run. You can allow it in Settings, Automation.";
        if (Automation.Problem(invocation) is { } problem) return problem;
        try
        {
            var result = await host.ExecuteAsync(invocation).ConfigureAwait(false);
            return result.Ok ? null : result.Error ?? "That link did not work.";
        }
        catch (Exception e) { return "That link did not work: " + e.Message; }
    }
}
