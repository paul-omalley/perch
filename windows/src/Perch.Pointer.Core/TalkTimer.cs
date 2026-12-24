using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

// Talk Timer & Haptic Pacing Coach: a countdown timer built for live talks, demos and workshops. Fires configurable haptic waveforms on
// compatible Logitech devices (Spotlight 2, MX Master 4) at halfway, warning thresholds, time's up and optional overtime repeats, and shows
// an optional screen-share-excluded floating pill. Shared with macOS as global/talkTimer (Sources/RemapperCore/TalkTimer.swift), so JSON
// serialisation is tolerant and unknown fields survive a save.

[JsonConverter(typeof(TalkTimerPositionConverter))]
public enum TalkTimerPosition
{
    TopCentre,
    TopLeft,
    TopRight,
    BottomCentre,
    BottomLeft,
    BottomRight,
}

public static class TalkTimerPositionExtensions
{
    public static readonly IReadOnlyList<TalkTimerPosition> All = new[]
    {
        TalkTimerPosition.TopCentre, TalkTimerPosition.TopLeft, TalkTimerPosition.TopRight,
        TalkTimerPosition.BottomCentre, TalkTimerPosition.BottomLeft, TalkTimerPosition.BottomRight,
    };

    public static string Wire(this TalkTimerPosition pos) => pos switch
    {
        TalkTimerPosition.TopLeft => "topLeft",
        TalkTimerPosition.TopRight => "topRight",
        TalkTimerPosition.BottomCentre => "bottomCentre",
        TalkTimerPosition.BottomLeft => "bottomLeft",
        TalkTimerPosition.BottomRight => "bottomRight",
        _ => "topCentre",
    };

    public static string Title(this TalkTimerPosition pos) => pos switch
    {
        TalkTimerPosition.TopLeft => "Top left",
        TalkTimerPosition.TopRight => "Top right",
        TalkTimerPosition.BottomCentre => "Bottom centre",
        TalkTimerPosition.BottomLeft => "Bottom left",
        TalkTimerPosition.BottomRight => "Bottom right",
        _ => "Top centre",
    };

    public static bool TryParse(string? text, out TalkTimerPosition pos)
    {
        switch (text?.Trim())
        {
            case "topCentre": case "topCenter": pos = TalkTimerPosition.TopCentre; return true;
            case "topLeft": pos = TalkTimerPosition.TopLeft; return true;
            case "topRight": pos = TalkTimerPosition.TopRight; return true;
            case "bottomCentre": case "bottomCenter": pos = TalkTimerPosition.BottomCentre; return true;
            case "bottomLeft": pos = TalkTimerPosition.BottomLeft; return true;
            case "bottomRight": pos = TalkTimerPosition.BottomRight; return true;
            default: pos = TalkTimerPosition.TopCentre; return false;
        }
    }
}

internal sealed class TalkTimerPositionConverter : JsonConverter<TalkTimerPosition>
{
    public override TalkTimerPosition Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        reader.TokenType == JsonTokenType.String && TalkTimerPositionExtensions.TryParse(reader.GetString(), out var p)
            ? p
            : TalkTimerPosition.TopCentre;

    public override void Write(Utf8JsonWriter writer, TalkTimerPosition value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.Wire());
}

[JsonConverter(typeof(TalkTimerHapticTargetConverter))]
public enum TalkTimerHapticTarget
{
    All,
    Spotlight2,
    MxMaster4,
    Off,
}

public static class TalkTimerHapticTargetExtensions
{
    public static readonly IReadOnlyList<TalkTimerHapticTarget> All = new[]
    {
        TalkTimerHapticTarget.All, TalkTimerHapticTarget.Spotlight2, TalkTimerHapticTarget.MxMaster4, TalkTimerHapticTarget.Off,
    };

    public static string Wire(this TalkTimerHapticTarget target) => target switch
    {
        TalkTimerHapticTarget.Spotlight2 => "spotlight2",
        TalkTimerHapticTarget.MxMaster4 => "mxMaster4",
        TalkTimerHapticTarget.Off => "off",
        _ => "all",
    };

    public static string Title(this TalkTimerHapticTarget target) => target switch
    {
        TalkTimerHapticTarget.Spotlight2 => "Spotlight 2",
        TalkTimerHapticTarget.MxMaster4 => "MX Master 4",
        TalkTimerHapticTarget.Off => "Off",
        _ => "All haptic devices",
    };

    public static bool TryParse(string? text, out TalkTimerHapticTarget target)
    {
        switch (text?.Trim())
        {
            case "all": target = TalkTimerHapticTarget.All; return true;
            case "spotlight2": target = TalkTimerHapticTarget.Spotlight2; return true;
            case "mxMaster4": target = TalkTimerHapticTarget.MxMaster4; return true;
            case "off": target = TalkTimerHapticTarget.Off; return true;
            default: target = TalkTimerHapticTarget.All; return false;
        }
    }
}

internal sealed class TalkTimerHapticTargetConverter : JsonConverter<TalkTimerHapticTarget>
{
    public override TalkTimerHapticTarget Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        reader.TokenType == JsonTokenType.String && TalkTimerHapticTargetExtensions.TryParse(reader.GetString(), out var t)
            ? t
            : TalkTimerHapticTarget.All;

    public override void Write(Utf8JsonWriter writer, TalkTimerHapticTarget value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.Wire());
}

public enum TalkTimerPhase { Idle, Running, Paused, Overtime }

public static class TalkTimerPhaseExtensions
{
    public static string Wire(this TalkTimerPhase phase) => phase switch
    {
        TalkTimerPhase.Running => "running",
        TalkTimerPhase.Paused => "paused",
        TalkTimerPhase.Overtime => "overtime",
        _ => "idle",
    };

    public static TalkTimerPhase Parse(string? text) => text switch
    {
        "running" => TalkTimerPhase.Running,
        "paused" => TalkTimerPhase.Paused,
        "overtime" => TalkTimerPhase.Overtime,
        _ => TalkTimerPhase.Idle,
    };
}

public enum TalkTimerUrgency { Normal, Halfway, Warning, Critical, Overtime }

public static class TalkTimerUrgencyExtensions
{
    public static string Wire(this TalkTimerUrgency urgency) => urgency switch
    {
        TalkTimerUrgency.Halfway => "halfway",
        TalkTimerUrgency.Warning => "warning",
        TalkTimerUrgency.Critical => "critical",
        TalkTimerUrgency.Overtime => "overtime",
        _ => "normal",
    };

    public static TalkTimerUrgency Parse(string? text) => text switch
    {
        "halfway" => TalkTimerUrgency.Halfway,
        "warning" => TalkTimerUrgency.Warning,
        "critical" => TalkTimerUrgency.Critical,
        "overtime" => TalkTimerUrgency.Overtime,
        _ => TalkTimerUrgency.Normal,
    };
}

public enum TalkTimerCueKind { Halfway, Warning, Overtime, OvertimeRepeat }

public sealed record TalkTimerCue(TalkTimerCueKind Kind, int Waveform, string Label, string? DeviceKind, int? MinutesRemaining);

public sealed record TalkTimerHapticChoice(int Id, string Title);

[JsonConverter(typeof(TalkTimerSettingsConverter))]
public sealed class TalkTimerSettings : IEquatable<TalkTimerSettings>
{
    public const int MinDurationMinutes = 1;
    public const int MaxDurationMinutes = 240;
    public const int MinWaveform = 0;
    public const int MaxWaveform = 27;
    public const int DefaultHalfwayWaveform = 12;   // Knock knock
    public const int DefaultWarningWaveform = 18;   // Timer beeps
    public const int DefaultEndWaveform = 11;       // Rattle
    public const int MaxOvertimeRepeatMinutes = 30;
    public const double MinOpacity = 0.4;
    public const double MaxOpacity = 1.0;

    public static readonly IReadOnlyList<int> Presets = new[] { 5, 10, 15, 20, 30, 45, 60 };
    public static readonly IReadOnlyList<int> DefaultWarningMinutes = new[] { 5, 2, 1 };

    public static readonly IReadOnlyList<TalkTimerHapticChoice> HapticChoices = new TalkTimerHapticChoice[]
    {
        new(12, "Knock knock"),
        new(18, "Timer beeps"),
        new(11, "Rattle"),
        new(1, "Soft click"),
        new(4, "Light tap"),
        new(9, "Wave"),
        new(8, "Steady buzz"),
        new(6, "Angry alert"),
        new(7, "Completed"),
    };

    [JsonPropertyName("durationMinutes")]
    public int DurationMinutes { get; set; } = 30;

    [JsonPropertyName("halfwayCue")]
    public bool HalfwayCue { get; set; } = true;

    [JsonPropertyName("halfwayWaveform")]
    public int HalfwayWaveform { get; set; } = DefaultHalfwayWaveform;

    [JsonPropertyName("warningMinutes")]
    public List<int> WarningMinutes { get; set; } = DefaultWarningMinutes.ToList();

    [JsonPropertyName("warningWaveform")]
    public int WarningWaveform { get; set; } = DefaultWarningWaveform;

    [JsonPropertyName("endWaveform")]
    public int EndWaveform { get; set; } = DefaultEndWaveform;

    [JsonPropertyName("overtimeRepeatMinutes")]
    public int OvertimeRepeatMinutes { get; set; }

    [JsonPropertyName("hapticTarget")]
    public TalkTimerHapticTarget HapticTarget { get; set; } = TalkTimerHapticTarget.All;

    [JsonPropertyName("showPill")]
    public bool ShowPill { get; set; } = true;

    [JsonPropertyName("excludeFromCapture")]
    public bool ExcludeFromCapture { get; set; } = true;

    [JsonPropertyName("pillPosition")]
    public TalkTimerPosition PillPosition { get; set; } = TalkTimerPosition.TopCentre;

    [JsonPropertyName("pillOpacity")]
    public double PillOpacity { get; set; } = 0.92;

    [JsonPropertyName("syncWithTeleprompter")]
    public bool SyncWithTeleprompter { get; set; }

    /// <summary>Fields added by another platform or newer version, preserved untouched on save.</summary>
    [JsonExtensionData]
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public TalkTimerSettings Clone() => new()
    {
        DurationMinutes = DurationMinutes,
        HalfwayCue = HalfwayCue,
        HalfwayWaveform = HalfwayWaveform,
        WarningMinutes = new List<int>(WarningMinutes),
        WarningWaveform = WarningWaveform,
        EndWaveform = EndWaveform,
        OvertimeRepeatMinutes = OvertimeRepeatMinutes,
        HapticTarget = HapticTarget,
        ShowPill = ShowPill,
        ExcludeFromCapture = ExcludeFromCapture,
        PillPosition = PillPosition,
        PillOpacity = PillOpacity,
        SyncWithTeleprompter = SyncWithTeleprompter,
        Extra = Extra != null ? new Dictionary<string, JsonElement>(Extra, StringComparer.Ordinal) : null,
    };

    public TalkTimerSettings Normalized()
    {
        var s = Clone();
        s.DurationMinutes = Math.Clamp(s.DurationMinutes, MinDurationMinutes, MaxDurationMinutes);
        s.HalfwayWaveform = Math.Clamp(s.HalfwayWaveform, MinWaveform, MaxWaveform);
        s.WarningWaveform = Math.Clamp(s.WarningWaveform, MinWaveform, MaxWaveform);
        s.EndWaveform = Math.Clamp(s.EndWaveform, MinWaveform, MaxWaveform);
        s.OvertimeRepeatMinutes = Math.Clamp(s.OvertimeRepeatMinutes, 0, MaxOvertimeRepeatMinutes);
        s.PillOpacity = Math.Clamp(double.IsFinite(s.PillOpacity) ? s.PillOpacity : 0.92, MinOpacity, MaxOpacity);
        s.WarningMinutes = NormalizeWarningMinutes(s.WarningMinutes);
        return s;
    }

    public static List<int> NormalizeWarningMinutes(IEnumerable<int> raw) =>
        raw.Where(m => m >= 1 && m < MaxDurationMinutes).Distinct().OrderByDescending(m => m).ToList();

    public static List<int> ParseWarningMinutes(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return new List<int>();
        var parts = text.Split(new[] { ',', ';', ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
        var values = new List<int>();
        foreach (var part in parts)
        {
            if (int.TryParse(part.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var m) && m >= 1 && m < MaxDurationMinutes)
                values.Add(m);
        }
        return NormalizeWarningMinutes(values);
    }

    public static string FormatWarningMinutes(IEnumerable<int> minutes) =>
        string.Join(", ", NormalizeWarningMinutes(minutes).Select(m => m.ToString(CultureInfo.InvariantCulture)));

    public static string HapticLabel(int id)
    {
        var match = HapticChoices.FirstOrDefault(c => c.Id == id);
        return match != null ? $"{match.Title} ({match.Id})" : $"Pattern {id}";
    }

    public bool Equals(TalkTimerSettings? other)
    {
        if (other == null) return false;
        return DurationMinutes == other.DurationMinutes
            && HalfwayCue == other.HalfwayCue
            && HalfwayWaveform == other.HalfwayWaveform
            && WarningMinutes.SequenceEqual(other.WarningMinutes)
            && WarningWaveform == other.WarningWaveform
            && EndWaveform == other.EndWaveform
            && OvertimeRepeatMinutes == other.OvertimeRepeatMinutes
            && HapticTarget == other.HapticTarget
            && ShowPill == other.ShowPill
            && ExcludeFromCapture == other.ExcludeFromCapture
            && PillPosition == other.PillPosition
            && Math.Abs(PillOpacity - other.PillOpacity) < 1e-9
            && SyncWithTeleprompter == other.SyncWithTeleprompter;
    }

    public override bool Equals(object? obj) => Equals(obj as TalkTimerSettings);

    public override int GetHashCode()
    {
        var hash = new HashCode();
        hash.Add(DurationMinutes);
        hash.Add(HalfwayCue);
        hash.Add(HalfwayWaveform);
        hash.Add(WarningWaveform);
        hash.Add(EndWaveform);
        hash.Add(OvertimeRepeatMinutes);
        hash.Add(HapticTarget);
        hash.Add(ShowPill);
        hash.Add(ExcludeFromCapture);
        hash.Add(PillPosition);
        hash.Add(SyncWithTeleprompter);
        return hash.ToHashCode();
    }
}

internal sealed class TalkTimerSettingsConverter : JsonConverter<TalkTimerSettings>
{
    public override TalkTimerSettings Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        var s = new TalkTimerSettings();
        if (reader.TokenType != JsonTokenType.StartObject) { reader.Skip(); return s; }
        using var doc = JsonDocument.ParseValue(ref reader);
        Dictionary<string, JsonElement>? extra = null;
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            switch (p.Name)
            {
                case "durationMinutes": if (TryReadInt(p.Value, out var dm)) s.DurationMinutes = dm; break;
                case "halfwayCue": if (TryReadBool(p.Value, out var hc)) s.HalfwayCue = hc; break;
                case "halfwayWaveform": if (TryReadInt(p.Value, out var hw)) s.HalfwayWaveform = hw; break;
                case "warningMinutes":
                    if (p.Value.ValueKind == JsonValueKind.Array)
                    {
                        var list = new List<int>();
                        foreach (var item in p.Value.EnumerateArray())
                            if (TryReadInt(item, out var wm) && wm >= 1 && wm < TalkTimerSettings.MaxDurationMinutes) list.Add(wm);
                        s.WarningMinutes = TalkTimerSettings.NormalizeWarningMinutes(list);
                    }
                    break;
                case "warningWaveform": if (TryReadInt(p.Value, out var ww)) s.WarningWaveform = ww; break;
                case "endWaveform": if (TryReadInt(p.Value, out var ew)) s.EndWaveform = ew; break;
                case "overtimeRepeatMinutes": if (TryReadInt(p.Value, out var or)) s.OvertimeRepeatMinutes = or; break;
                case "hapticTarget":
                    if (p.Value.ValueKind == JsonValueKind.String && TalkTimerHapticTargetExtensions.TryParse(p.Value.GetString(), out var ht))
                        s.HapticTarget = ht;
                    break;
                case "showPill": if (TryReadBool(p.Value, out var sp)) s.ShowPill = sp; break;
                case "excludeFromCapture": if (TryReadBool(p.Value, out var ex)) s.ExcludeFromCapture = ex; break;
                case "pillPosition":
                    if (p.Value.ValueKind == JsonValueKind.String && TalkTimerPositionExtensions.TryParse(p.Value.GetString(), out var pp))
                        s.PillPosition = pp;
                    break;
                case "pillOpacity": if (TryReadDouble(p.Value, out var po) && double.IsFinite(po)) s.PillOpacity = po; break;
                case "syncWithTeleprompter": if (TryReadBool(p.Value, out var st)) s.SyncWithTeleprompter = st; break;
                default:
                    extra ??= new Dictionary<string, JsonElement>(StringComparer.Ordinal);
                    extra[p.Name] = p.Value.Clone();
                    break;
            }
        }
        s.Extra = extra;
        return s.Normalized();
    }

    public override void Write(Utf8JsonWriter writer, TalkTimerSettings value, JsonSerializerOptions options)
    {
        var s = value.Normalized();
        writer.WriteStartObject();
        writer.WriteNumber("durationMinutes", s.DurationMinutes);
        writer.WriteBoolean("halfwayCue", s.HalfwayCue);
        writer.WriteNumber("halfwayWaveform", s.HalfwayWaveform);
        writer.WritePropertyName("warningMinutes");
        writer.WriteStartArray();
        foreach (var m in s.WarningMinutes) writer.WriteNumberValue(m);
        writer.WriteEndArray();
        writer.WriteNumber("warningWaveform", s.WarningWaveform);
        writer.WriteNumber("endWaveform", s.EndWaveform);
        writer.WriteNumber("overtimeRepeatMinutes", s.OvertimeRepeatMinutes);
        writer.WriteString("hapticTarget", s.HapticTarget.Wire());
        writer.WriteBoolean("showPill", s.ShowPill);
        writer.WriteBoolean("excludeFromCapture", s.ExcludeFromCapture);
        writer.WriteString("pillPosition", s.PillPosition.Wire());
        writer.WriteNumber("pillOpacity", s.PillOpacity);
        writer.WriteBoolean("syncWithTeleprompter", s.SyncWithTeleprompter);
        if (s.Extra != null)
        {
            foreach (var (k, v) in s.Extra)
            {
                writer.WritePropertyName(k);
                v.WriteTo(writer);
            }
        }
        writer.WriteEndObject();
    }

    private static bool TryReadBool(JsonElement el, out bool v)
    {
        if (el.ValueKind == JsonValueKind.True) { v = true; return true; }
        if (el.ValueKind == JsonValueKind.False) { v = false; return true; }
        v = false;
        return false;
    }

    private static bool TryReadInt(JsonElement el, out int v)
    {
        if (el.ValueKind == JsonValueKind.Number && el.TryGetInt32(out v)) return true;
        v = 0;
        return false;
    }

    private static bool TryReadDouble(JsonElement el, out double v)
    {
        if (el.ValueKind == JsonValueKind.Number && el.TryGetDouble(out v)) return true;
        v = 0;
        return false;
    }
}

/// <summary>Snapshot of the talk timer for Home, Automation status, CLI and overlays.</summary>
public sealed record TalkTimerStatus(
    TalkTimerPhase Phase,
    double RemainingSeconds,
    double OvertimeSeconds,
    double TotalSeconds,
    double Progress,
    TalkTimerUrgency Urgency,
    string ClockText,
    string DisplayText)
{
    public bool IsActive => Phase != TalkTimerPhase.Idle;

    public static TalkTimerStatus Idle => new(TalkTimerPhase.Idle, 0, 0, 0, 0, TalkTimerUrgency.Normal, "0:00", "Off");

    public JsonObject ToJson() => new()
    {
        ["phase"] = Phase.Wire(),
        ["remainingSeconds"] = Math.Round(RemainingSeconds, 3),
        ["overtimeSeconds"] = Math.Round(OvertimeSeconds, 3),
        ["totalSeconds"] = Math.Round(TotalSeconds, 3),
        ["progress"] = Math.Round(Progress, 4),
        ["urgency"] = Urgency.Wire(),
        ["clockText"] = ClockText,
        ["displayText"] = DisplayText,
    };

    public static TalkTimerStatus? FromJson(JsonNode? node)
    {
        if (node is not JsonObject o) return null;
        var phase = TalkTimerPhaseExtensions.Parse(o["phase"]?.GetValue<string>());
        var remaining = ReadDouble(o["remainingSeconds"]);
        var overtime = ReadDouble(o["overtimeSeconds"]);
        var total = ReadDouble(o["totalSeconds"]);
        var progress = ReadDouble(o["progress"]);
        var urgency = TalkTimerUrgencyExtensions.Parse(o["urgency"]?.GetValue<string>());
        var clock = o["clockText"]?.GetValue<string>() ?? "0:00";
        var display = o["displayText"]?.GetValue<string>() ?? "Off";
        return new TalkTimerStatus(phase, remaining, overtime, total, progress, urgency, clock, display);
    }

    private static double ReadDouble(JsonNode? node) =>
        node is JsonValue v && v.TryGetValue<double>(out var d) && double.IsFinite(d) ? d : 0;
}

/// <summary>
/// Talk timer state machine with no clock of its own: callers pass a monotonic timestamp in seconds so every cue, pause, adjustment
/// and overtime repeat can be tested deterministically without waiting.
/// </summary>
public sealed class TalkTimerEngine
{
    private double endsAt;
    private double totalSeconds;
    private double pausedRemaining;
    private bool halfwayFired;
    private readonly HashSet<int> firedWarnings = new();
    private int overtimeRepeatIndex;

    public TalkTimerPhase Phase { get; private set; } = TalkTimerPhase.Idle;
    public bool IsActive => Phase != TalkTimerPhase.Idle;

    public static string? DeviceKindForTarget(TalkTimerHapticTarget target) => target switch
    {
        TalkTimerHapticTarget.Spotlight2 => DeviceKinds.Spotlight2,
        TalkTimerHapticTarget.MxMaster4 => DeviceKinds.MxMaster4,
        _ => null,
    };

    public void Start(int? minutes, TalkTimerSettings settings, double now)
    {
        var s = settings.Normalized();
        var m = Math.Clamp(minutes ?? s.DurationMinutes, TalkTimerSettings.MinDurationMinutes, TalkTimerSettings.MaxDurationMinutes);
        totalSeconds = m * 60.0;
        endsAt = now + totalSeconds;
        pausedRemaining = 0;
        halfwayFired = false;
        firedWarnings.Clear();
        overtimeRepeatIndex = 0;
        Phase = TalkTimerPhase.Running;
    }

    public bool Pause(double now)
    {
        if (Phase != TalkTimerPhase.Running) return false;
        pausedRemaining = Math.Max(0, endsAt - now);
        Phase = TalkTimerPhase.Paused;
        return true;
    }

    public bool Resume(double now)
    {
        if (Phase != TalkTimerPhase.Paused) return false;
        endsAt = now + pausedRemaining;
        Phase = TalkTimerPhase.Running;
        return true;
    }

    public bool? TogglePause(double now)
    {
        if (Phase == TalkTimerPhase.Running) { Pause(now); return false; }
        if (Phase == TalkTimerPhase.Paused) { Resume(now); return true; }
        return null;
    }

    public void Stop()
    {
        Phase = TalkTimerPhase.Idle;
        endsAt = 0;
        totalSeconds = 0;
        pausedRemaining = 0;
        halfwayFired = false;
        firedWarnings.Clear();
        overtimeRepeatIndex = 0;
    }

    /// <summary>
    /// Adds or subtracts minutes. Subtracting never accidentally ends the talk (floors at 1 minute left, or keeps the current value if already under 1 minute).
    /// Adding during overtime starts a fresh countdown of that many minutes. Adding clears fired cues above the new remaining time so they fire again.
    /// </summary>
    public bool Adjust(int minutes, TalkTimerSettings settings, double now)
    {
        if (Phase == TalkTimerPhase.Idle || minutes == 0) return false;
        var s = settings.Normalized();
        if (Phase == TalkTimerPhase.Overtime)
        {
            if (minutes <= 0) return false;
            Start(minutes, s, now);
            return true;
        }

        var left = Phase == TalkTimerPhase.Paused ? pausedRemaining : Math.Max(0, endsAt - now);
        var wanted = left + minutes * 60.0;
        var maxSeconds = TalkTimerSettings.MaxDurationMinutes * 60.0;
        var next = minutes > 0
            ? Math.Min(wanted, maxSeconds)
            : Math.Max(wanted, Math.Min(left, 60.0));
        if (minutes > 0 && next < left) next = left;

        var delta = next - left;
        totalSeconds = Math.Max(next, totalSeconds + delta);
        if (Phase == TalkTimerPhase.Paused)
            pausedRemaining = next;
        else
            endsAt = now + next;

        if (next > totalSeconds / 2.0) halfwayFired = false;
        firedWarnings.RemoveWhere(w => next > w * 60.0);
        // Adding time can make the talk longer than a warning that was skipped as too long for it; with less left than that, it is past.
        if (minutes > 0)
            foreach (var w in s.WarningMinutes.Where(w => w * 60.0 >= next)) firedWarnings.Add(w);
        return true;
    }

    /// <summary>Advances the state machine and returns any pacing cues crossed since the last tick.</summary>
    public IReadOnlyList<TalkTimerCue> Tick(TalkTimerSettings settings, double now)
    {
        if (Phase is TalkTimerPhase.Idle or TalkTimerPhase.Paused) return Array.Empty<TalkTimerCue>();
        var s = settings.Normalized();
        var deviceKind = DeviceKindForTarget(s.HapticTarget);
        var cues = new List<TalkTimerCue>(1);

        if (Phase == TalkTimerPhase.Running)
        {
            var remaining = endsAt - now;
            if (remaining <= 0)
            {
                Phase = TalkTimerPhase.Overtime;
                overtimeRepeatIndex = 0;
                cues.Add(new TalkTimerCue(TalkTimerCueKind.Overtime, s.EndWaveform, "Time's up", deviceKind, 0));
                return cues;
            }

            // Collect crossed warning thresholds (descending); if multiple were skipped in one jump, emit only the most urgent (lowest remaining).
            int? crossedWarning = null;
            foreach (var w in s.WarningMinutes)
            {
                var threshold = w * 60.0;
                if (threshold >= totalSeconds || firedWarnings.Contains(w)) continue;
                if (remaining <= threshold)
                {
                    firedWarnings.Add(w);
                    crossedWarning = w;
                }
            }

            var crossedHalfway = false;
            if (s.HalfwayCue && !halfwayFired && totalSeconds >= 120.0 && remaining <= totalSeconds / 2.0)
            {
                halfwayFired = true;
                crossedHalfway = true;
            }

            if (crossedWarning is { } warnMin)
            {
                cues.Add(new TalkTimerCue(TalkTimerCueKind.Warning, s.WarningWaveform, $"{warnMin} min left", deviceKind, warnMin));
            }
            else if (crossedHalfway)
            {
                cues.Add(new TalkTimerCue(TalkTimerCueKind.Halfway, s.HalfwayWaveform, "Halfway", deviceKind, null));
            }
            return cues;
        }

        // Overtime
        if (s.OvertimeRepeatMinutes > 0)
        {
            var elapsed = Math.Max(0, now - endsAt);
            var bucket = (int)Math.Floor(elapsed / (s.OvertimeRepeatMinutes * 60.0));
            if (bucket > overtimeRepeatIndex)
            {
                overtimeRepeatIndex = bucket;
                var overMins = bucket * s.OvertimeRepeatMinutes;
                cues.Add(new TalkTimerCue(TalkTimerCueKind.OvertimeRepeat, s.EndWaveform, $"{overMins} min over", deviceKind, 0));
            }
        }
        return cues;
    }

    public TalkTimerStatus StatusAt(TalkTimerSettings settings, double now)
    {
        if (Phase == TalkTimerPhase.Idle) return TalkTimerStatus.Idle;
        var s = settings.Normalized();

        if (Phase == TalkTimerPhase.Overtime)
        {
            var over = Math.Max(0, now - endsAt);
            var clock = BreakTimer.ClockUp(over);
            return new TalkTimerStatus(TalkTimerPhase.Overtime, 0, over, totalSeconds, 1.0, TalkTimerUrgency.Overtime, clock, $"{clock} over");
        }

        var remaining = Phase == TalkTimerPhase.Paused ? pausedRemaining : Math.Max(0, endsAt - now);
        var progress = totalSeconds > 0 ? Math.Clamp(1.0 - remaining / totalSeconds, 0.0, 1.0) : 0.0;
        var urgency = ComputeUrgency(remaining, totalSeconds, s);
        var text = BreakTimer.Clock(remaining);
        var display = Phase == TalkTimerPhase.Paused ? $"Paused {text}" : $"{text} left";
        return new TalkTimerStatus(Phase, remaining, 0, totalSeconds, progress, urgency, text, display);
    }

    private static TalkTimerUrgency ComputeUrgency(double remaining, double total, TalkTimerSettings s)
    {
        if (total > 120.0 && remaining <= 60.0) return TalkTimerUrgency.Critical;
        var maxWarn = s.WarningMinutes.FirstOrDefault(w => w * 60.0 < total);
        if (maxWarn > 0 && remaining <= maxWarn * 60.0) return TalkTimerUrgency.Warning;
        if (s.HalfwayCue && total >= 120.0 && remaining <= total / 2.0) return TalkTimerUrgency.Halfway;
        return TalkTimerUrgency.Normal;
    }
}
