using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Core.Config;

/// <summary>The values of <see cref="ActionSpec.Kind"/>, the same strings the Mac app writes.</summary>
public static class ActionKinds
{
    public const string Effects = "effects", Shortcut = "shortcut", None = "none", PointerSpeed = "pointerSpeed",
        ScrollMode = "scrollMode", System = "system", MouseClick = "mouseClick", Media = "media", Launch = "launch",
        Shell = "shell", TypeText = "typeText", ScrollStep = "scrollStep", Passthrough = "passthrough",
        Gesture = "gesture", Press = "press", Haptic = "haptic";
}

/// <summary>
/// What a binding does. Mirrors the Mac app's <c>ActionSpec</c> field for field, so the same file loads on
/// both. Members this app does not know are kept in <see cref="Extra"/> and written back untouched.
/// </summary>
public sealed class ActionSpec
{
    public string Kind { get; set; } = ActionKinds.None;
    /// <summary>macOS virtual key code (for shortcuts chosen on the Mac). Not used on Windows.</summary>
    public int? KeyCode { get; set; }
    /// <summary>macOS modifier names (command, shift, option, control, fn). Not used on Windows.</summary>
    public List<string>? Modifiers { get; set; }
    public string? Mode { get; set; }
    public double? SpeedFactor { get; set; }
    public string? SystemAction { get; set; }
    public int? Button { get; set; }
    public int? ClickCount { get; set; }
    public string? MediaKey { get; set; }
    /// <summary>For launch, shell and typeText. On Windows a custom shortcut keeps its keys here, for example "ctrl+alt+t".</summary>
    public string? Target { get; set; }
    public string? Direction { get; set; }
    /// <summary>The catalogue id this action was chosen from.</summary>
    public string? Preset { get; set; }
    /// <summary>Kept as raw JSON: gestures are not available on Windows yet, but must survive a save.</summary>
    public JsonElement? Gesture { get; set; }
    public PressSpec? Press { get; set; }
    public int? Waveform { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public ActionSpec() { }
    public ActionSpec(string kind) { Kind = kind; }

    public ActionSpec Clone() => ConfigJson.Deserialize<ActionSpec>(ConfigJson.Serialize(this))!;

    public bool IsSameAs(ActionSpec? other) =>
        other != null && ConfigJson.Serialize(this) == ConfigJson.Serialize(other);
}

/// <summary>A short press and a long press that do different things.</summary>
public sealed class PressSpec
{
    public const string ShortKey = "short", LongKey = "long";
    public const double DefaultLongPress = 0.45;

    public double LongPressSeconds { get; set; } = DefaultLongPress;
    public Dictionary<string, ActionSpec> Actions { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public ActionSpec? ShortAction => Actions.GetValueOrDefault(ShortKey);
    [JsonIgnore] public ActionSpec? LongAction => Actions.GetValueOrDefault(LongKey);
}

public sealed class ButtonBinding
{
    public Trigger Trigger { get; set; } = new();
    public ActionSpec Action { get; set; } = new();
    public string? Note { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public ButtonBinding() { }
    public ButtonBinding(Trigger trigger, ActionSpec action, string? note = null)
    {
        Trigger = trigger; Action = action; Note = note;
    }
}
