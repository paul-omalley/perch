using System.Text.Json;
using System.Text.Json.Serialization;
using Perch.Core.Config;

namespace Perch.Macros.Core;

/// <summary>Every limit in the shared macro format (docs/perch-macros-format.md), in one place so the Mac and Windows apps agree.</summary>
public static class MacroLimits
{
    public const int MaxSteps = 500;
    public const int MinWaitMs = 10, MaxWaitMs = 60000, DefaultWaitMs = 100;
    public const int MinRepeatCount = 1, MaxRepeatCount = 1000;
    public const int MinGapMs = 0, MaxGapMs = 60000;
    /// <summary>A loop never spins faster than this, whatever the gap says.</summary>
    public const int MinLoopIntervalMs = 10;
    public const int MaxConcurrentRuns = 8;
    public const int MaxRunMs = 10 * 60 * 1000;
    public const int MinClickCount = 1, MaxClickCount = 3;
    /// <summary>USB HID keyboard usages that are real keys: 0x04 (A) to 0xE7 (right Windows or Command key).</summary>
    public const int MinKeyUsage = 0x04, MaxKeyUsage = 0xE7;
    /// <summary>A scroll burst is limited to this many lines each way (not in the shared format; a sanity limit).</summary>
    public const double MaxScrollLines = 100;
    public const int RecordingMaxMs = 2 * 60 * 1000;
    public const int FixedRecordGapMs = 50;
}

public static class MacroModes
{
    public const string Once = "once", RepeatWhileHeld = "repeatWhileHeld", Toggle = "toggle", RepeatCount = "repeatCount";
    public static readonly IReadOnlyList<string> All = new[] { Once, RepeatWhileHeld, Toggle, RepeatCount };

    /// <summary>The canonical spelling of a mode, or "once" for anything unknown.</summary>
    public static string Normalise(string? mode) => All.FirstOrDefault(m => string.Equals(m, mode, StringComparison.OrdinalIgnoreCase)) ?? Once;

    public static string Title(string mode) => Normalise(mode) switch
    {
        RepeatWhileHeld => "Repeat while the button is held",
        Toggle => "Start and stop with the button (toggle)",
        RepeatCount => "Repeat a set number of times",
        _ => "Play once",
    };
}

public static class MacroIfRunning
{
    public const string Ignore = "ignore", Restart = "restart", Stop = "stop";
    public static readonly IReadOnlyList<string> All = new[] { Ignore, Restart, Stop };

    public static string Normalise(string? value) => All.FirstOrDefault(m => string.Equals(m, value, StringComparison.OrdinalIgnoreCase)) ?? Ignore;

    public static string Title(string value) => Normalise(value) switch
    {
        Restart => "Start it again from the top",
        Stop => "Stop it",
        _ => "Ignore the press",
    };
}

public static class StepTypes
{
    public const string Key = "key", Text = "text", Wait = "wait", Mouse = "mouse", Scroll = "scroll", Action = "action";
    public static readonly IReadOnlyList<string> All = new[] { Key, Text, Wait, Mouse, Scroll, Action };

    public static string Title(string? type) => type switch
    {
        Key => "Key",
        Text => "Type text",
        Wait => "Wait",
        Mouse => "Mouse button",
        Scroll => "Scroll",
        Action => "Perch action",
        _ => "Unknown step",
    };
}

public static class KeyActions
{
    public const string Tap = "tap", Down = "down", Up = "up";
    public static readonly IReadOnlyList<string> All = new[] { Tap, Down, Up };
}

public static class MouseActions
{
    public const string Click = "click", Down = "down", Up = "up";
    public static readonly IReadOnlyList<string> All = new[] { Click, Down, Up };
}

public static class MouseButtons
{
    public const string Left = "left", Right = "right", Middle = "middle", Back = "back", Forward = "forward";
    public static readonly IReadOnlyList<string> All = new[] { Left, Right, Middle, Back, Forward };

    public static string Title(string button) => button switch
    {
        Left => "Left button", Right => "Right button", Middle => "Middle button", Back => "Back button", Forward => "Forward button", _ => button,
    };
}

/// <summary>
/// One step of a macro. Every field of every step type lives here (the format has one object shape, told apart by <see cref="Type"/>),
/// and anything this build does not know is kept in <see cref="Extra"/> so it survives a save. The <c>action</c> member is a string for a
/// key or mouse step and an ordinary action object for an <c>action</c> step, so it is kept as raw JSON.
/// </summary>
public sealed class MacroStep
{
    public string? Type { get; set; }
    /// <summary>USB HID keyboard usage, for a key step.</summary>
    public int? Usage { get; set; }
    /// <summary>"tap", "down" or "up" (key), "click", "down" or "up" (mouse), or an action object (action step).</summary>
    public JsonElement? Action { get; set; }
    public string? Text { get; set; }
    public int? Ms { get; set; }
    public string? Button { get; set; }
    public int? Count { get; set; }
    public double? X { get; set; }
    public double? Y { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// <summary>The action word of a key or mouse step ("tap", "down", "up", "click"), or null if there is none or it is an object.</summary>
    public string? GetActionName() => Action is { ValueKind: JsonValueKind.String } a ? a.GetString() : null;

    /// <summary>The action of an <c>action</c> step, or null if the step has none or it cannot be read.</summary>
    public ActionSpec? GetActionSpec()
    {
        if (Action is not { ValueKind: JsonValueKind.Object } a) return null;
        try { return a.Deserialize<ActionSpec>(ConfigJson.Options); }
        catch (JsonException) { return null; }
    }

    public void SetActionName(string? name) =>
        Action = name == null ? null : JsonSerializer.SerializeToElement(name, ConfigJson.Options);

    public void SetActionSpec(ActionSpec? spec) =>
        Action = spec == null ? null : JsonSerializer.SerializeToElement(spec, ConfigJson.Options);

    public MacroStep Clone() => ConfigJson.Deserialize<MacroStep>(ConfigJson.Serialize(this))!;

    // ---- builders (the editor and the recorder use these, so the stored shape is always the same)

    public static MacroStep Key(int usage, string action = KeyActions.Tap)
    {
        var s = new MacroStep { Type = StepTypes.Key, Usage = usage };
        s.SetActionName(action);
        return s;
    }

    public static MacroStep TextStep(string text) => new() { Type = StepTypes.Text, Text = text };

    public static MacroStep Wait(int ms) => new() { Type = StepTypes.Wait, Ms = ms };

    public static MacroStep Mouse(string button = MouseButtons.Left, string action = MouseActions.Click, int? count = null)
    {
        var s = new MacroStep { Type = StepTypes.Mouse, Button = button, Count = action == MouseActions.Click ? count : null };
        s.SetActionName(action);
        return s;
    }

    public static MacroStep Scroll(double x, double y) => new() { Type = StepTypes.Scroll, X = x, Y = y };

    public static MacroStep RunAction(ActionSpec spec)
    {
        var s = new MacroStep { Type = StepTypes.Action };
        s.SetActionSpec(spec);
        return s;
    }

    /// <summary>A fresh step of the given type with sensible starting values.</summary>
    public static MacroStep Default(string type) => type switch
    {
        StepTypes.Key => Key(0x04),
        StepTypes.Text => TextStep(""),
        StepTypes.Wait => Wait(MacroLimits.DefaultWaitMs),
        StepTypes.Mouse => Mouse(),
        StepTypes.Scroll => Scroll(0, -3),
        StepTypes.Action => RunAction(new ActionSpec(ActionKinds.MouseClick) { Button = 0, ClickCount = 1 }),
        _ => new MacroStep { Type = type },
    };
}

/// <summary>A named list of steps. The same JSON as the Mac app's macro (see docs/perch-macros-format.md).</summary>
public sealed class Macro
{
    private List<MacroStep> steps = new();

    /// <summary>Lower-case UUID, never reused. A binding's <c>target</c> is this id.</summary>
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    /// <summary>once, repeatWhileHeld, toggle or repeatCount. Anything else plays like once.</summary>
    public string? Mode { get; set; }
    /// <summary>Only for repeatCount: 1 to 1000.</summary>
    public int? RepeatCount { get; set; }
    /// <summary>Pause between repeats, 0 to 60000 ms (never less than 10 in effect).</summary>
    public int? GapMs { get; set; }
    /// <summary>ignore, restart or stop: what pressing it again does while it plays.</summary>
    public string? IfRunning { get; set; }
    public List<MacroStep> Steps { get => steps; set => steps = value ?? new(); }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    /// <summary>Set when the stored macro could not be read (a field of the wrong kind). The original JSON is kept and written back untouched.</summary>
    [JsonIgnore] public JsonElement? UnreadableOriginal { get; set; }
    [JsonIgnore] public bool IsUnreadable => UnreadableOriginal.HasValue;

    [JsonIgnore] public string EffectiveMode => MacroModes.Normalise(Mode);
    [JsonIgnore] public string EffectiveIfRunning => MacroIfRunning.Normalise(IfRunning);
    [JsonIgnore] public int EffectiveRepeatCount => Math.Clamp(RepeatCount ?? MacroLimits.MinRepeatCount, MacroLimits.MinRepeatCount, MacroLimits.MaxRepeatCount);
    [JsonIgnore] public int EffectiveGapMs => Math.Clamp(GapMs ?? 0, MacroLimits.MinGapMs, MacroLimits.MaxGapMs);

    public Macro Clone()
    {
        if (UnreadableOriginal.HasValue) return new Macro { Id = Id, Name = Name, UnreadableOriginal = UnreadableOriginal };
        return ConfigJson.Deserialize<Macro>(ConfigJson.Serialize(this))!;
    }
}
