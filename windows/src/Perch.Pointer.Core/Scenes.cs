using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

// Reversible Scenes: named bundles of presenting tools, audio choices and an optional workspace. Turning a scene on snapshots the live state
// so turning it off puts every setting it touched back the way it was. Apps launched by a workspace are never closed on exit. Shared with the Mac
// as global/scenes (Sources/RemapperCore/Scenes.swift), so deserialisation is tolerant and unknown fields survive a save.

/// <summary>A reversible bundle of presenting settings, audio devices and an optional workspace.</summary>
public sealed class PerchScene : IEquatable<PerchScene>
{
    public const string DefaultIcon = "sparkles";
    public static readonly IReadOnlyList<string> CuratedIcons = new[]
    {
        "sparkles", "video", "mic", "moon", "cup.and.saucer", "play.rectangle", "bolt", "headphones",
    };

    [JsonPropertyName("id")]
    public string Id { get; set; } = SceneStore.NewId();

    [JsonPropertyName("name")]
    public string Name { get; set; } = "New Scene";

    [JsonPropertyName("icon")]
    public string Icon { get; set; } = DefaultIcon;

    [JsonPropertyName("keepAwake")]
    public bool? KeepAwake { get; set; }

    [JsonPropertyName("keepAwakeMinutes")]
    public int? KeepAwakeMinutes { get; set; }

    [JsonPropertyName("hideDesktop")]
    public bool? HideDesktop { get; set; }

    [JsonPropertyName("focusDim")]
    public bool? FocusDim { get; set; }

    [JsonPropertyName("mirror")]
    public bool? Mirror { get; set; }

    [JsonPropertyName("cursorRing")]
    public bool? CursorRing { get; set; }

    [JsonPropertyName("keystrokes")]
    public bool? Keystrokes { get; set; }

    [JsonPropertyName("cursorWrap")]
    public bool? CursorWrap { get; set; }

    [JsonPropertyName("autoHideCursor")]
    public bool? AutoHideCursor { get; set; }

    [JsonPropertyName("spotlight")]
    public bool? Spotlight { get; set; }

    [JsonPropertyName("teleprompter")]
    public bool? Teleprompter { get; set; }

    [JsonPropertyName("coverBoxes")]
    public bool? CoverBoxes { get; set; }

    [JsonPropertyName("audioOutput")]
    public string? AudioOutput { get; set; }

    [JsonPropertyName("audioInput")]
    public string? AudioInput { get; set; }

    [JsonPropertyName("audioInputMute")]
    public bool? AudioInputMute { get; set; }

    [JsonPropertyName("workspaceId")]
    public string? WorkspaceId { get; set; }

    [JsonPropertyName("triggerApps")]
    public List<string> TriggerApps { get; set; } = new();

    [JsonPropertyName("autoActivate")]
    public bool AutoActivate { get; set; }

    /// <summary>Fields added by another platform or newer version, preserved untouched on save.</summary>
    [JsonExtensionData]
    public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore]
    public int? ClampedKeepAwakeMinutes => KeepAwakeMinutes is { } m ? Math.Clamp(m, 1, 1440) : null;

    [JsonIgnore]
    public string SafeIcon => CuratedIcons.Contains(Icon) ? Icon : DefaultIcon;

    public PerchScene Clone()
    {
        var json = JsonSerializer.Serialize(this, ConfigJson.Options);
        return FromJson(JsonDocument.Parse(json).RootElement) ?? new PerchScene();
    }

    public JsonElement ToElement() => JsonSerializer.SerializeToElement(this, ConfigJson.Options);

    /// <summary>Reads a scene tolerantly: odd field types fall back to null/defaults instead of failing the file.</summary>
    public static PerchScene? FromJson(JsonElement el)
    {
        if (el.ValueKind != JsonValueKind.Object) return null;
        var s = new PerchScene();
        var known = new HashSet<string>(StringComparer.Ordinal)
        {
            "id", "name", "icon", "keepAwake", "keepAwakeMinutes", "hideDesktop", "focusDim", "mirror",
            "cursorRing", "keystrokes", "cursorWrap", "autoHideCursor", "spotlight", "teleprompter", "coverBoxes",
            "audioOutput", "audioInput", "audioInputMute", "workspaceId", "triggerApps", "autoActivate",
        };
        foreach (var p in el.EnumerateObject())
        {
            switch (p.Name)
            {
                case "id": if (p.Value.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(p.Value.GetString())) s.Id = p.Value.GetString()!.Trim().ToLowerInvariant(); break;
                case "name": if (p.Value.ValueKind == JsonValueKind.String) s.Name = p.Value.GetString()!; break;
                case "icon": if (p.Value.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(p.Value.GetString())) s.Icon = p.Value.GetString()!.Trim(); break;
                case "keepAwake": s.KeepAwake = OptBool(p.Value); break;
                case "keepAwakeMinutes": s.KeepAwakeMinutes = OptInt(p.Value); break;
                case "hideDesktop": s.HideDesktop = OptBool(p.Value); break;
                case "focusDim": s.FocusDim = OptBool(p.Value); break;
                case "mirror": s.Mirror = OptBool(p.Value); break;
                case "cursorRing": s.CursorRing = OptBool(p.Value); break;
                case "keystrokes": s.Keystrokes = OptBool(p.Value); break;
                case "cursorWrap": s.CursorWrap = OptBool(p.Value); break;
                case "autoHideCursor": s.AutoHideCursor = OptBool(p.Value); break;
                case "spotlight": s.Spotlight = OptBool(p.Value); break;
                case "teleprompter": s.Teleprompter = OptBool(p.Value); break;
                case "coverBoxes": s.CoverBoxes = OptBool(p.Value); break;
                case "audioOutput": s.AudioOutput = OptString(p.Value); break;
                case "audioInput": s.AudioInput = OptString(p.Value); break;
                case "audioInputMute": s.AudioInputMute = OptBool(p.Value); break;
                case "workspaceId": s.WorkspaceId = OptString(p.Value); break;
                case "autoActivate": if (p.Value.ValueKind is JsonValueKind.True or JsonValueKind.False) s.AutoActivate = p.Value.GetBoolean(); break;
                case "triggerApps":
                    if (p.Value.ValueKind == JsonValueKind.Array)
                    {
                        var apps = new List<string>();
                        foreach (var item in p.Value.EnumerateArray())
                        {
                            if (item.ValueKind == JsonValueKind.String && item.GetString() is { } name)
                            {
                                var trimmed = name.Trim();
                                if (trimmed.Length > 0 && !apps.Any(a => string.Equals(a, trimmed, StringComparison.OrdinalIgnoreCase)))
                                    apps.Add(trimmed);
                            }
                        }
                        s.TriggerApps = apps;
                    }
                    break;
                default:
                    if (!known.Contains(p.Name))
                        (s.Extra ??= new Dictionary<string, JsonElement>())[p.Name] = p.Value.Clone();
                    break;
            }
        }
        return s;
    }

    private static bool? OptBool(JsonElement v) => v.ValueKind switch
    {
        JsonValueKind.True => true,
        JsonValueKind.False => false,
        _ => null,
    };

    private static int? OptInt(JsonElement v)
    {
        if (v.ValueKind != JsonValueKind.Number) return null;
        if (v.TryGetInt32(out var i)) return Math.Clamp(i, 1, 1440);
        if (v.TryGetDouble(out var d) && double.IsFinite(d)) return Math.Clamp((int)Math.Round(d), 1, 1440);
        return null;
    }

    private static string? OptString(JsonElement v)
    {
        if (v.ValueKind != JsonValueKind.String) return null;
        var s = v.GetString()?.Trim();
        return string.IsNullOrEmpty(s) ? null : s;
    }

    /// <summary>Concise human-readable description of what this scene changes.</summary>
    public string Summary()
    {
        var parts = new List<string>();
        void Tool(bool? v, string name) { if (v == true) parts.Add(name); else if (v == false) parts.Add($"{name} off"); }
        if (KeepAwake == true)
            parts.Add(ClampedKeepAwakeMinutes is { } m ? $"Keep Awake ({KeepAwakeSettings.Title(m)})" : "Keep Awake");
        else if (KeepAwake == false)
            parts.Add("Keep Awake off");
        Tool(HideDesktop, "Hide Desktop");
        Tool(FocusDim, "Focus Dim");
        Tool(Mirror, "Mirror");
        Tool(CursorRing, "Cursor ring");
        Tool(Keystrokes, "Keystrokes");
        Tool(CursorWrap, "Cursor Wrap");
        Tool(AutoHideCursor, "Auto Hide Cursor");
        Tool(Spotlight, "Find my pointer");
        Tool(Teleprompter, "Teleprompter");
        Tool(CoverBoxes, "Cover boxes");
        if (!string.IsNullOrWhiteSpace(AudioOutput)) parts.Add($"Output: {AudioOutput}");
        if (!string.IsNullOrWhiteSpace(AudioInput)) parts.Add($"Input: {AudioInput}");
        if (AudioInputMute == true) parts.Add("Mute mic");
        else if (AudioInputMute == false) parts.Add("Unmute mic");
        if (!string.IsNullOrWhiteSpace(WorkspaceId)) parts.Add("Workspace");
        if (AutoActivate && TriggerApps.Count > 0) parts.Add($"Auto ({string.Join(", ", TriggerApps)})");
        return parts.Count == 0 ? "Nothing configured yet" : string.Join(", ", parts);
    }

    public bool Equals(PerchScene? o) =>
        o != null &&
        string.Equals(Id, o.Id, StringComparison.Ordinal) &&
        string.Equals(Name, o.Name, StringComparison.Ordinal) &&
        string.Equals(Icon, o.Icon, StringComparison.Ordinal) &&
        KeepAwake == o.KeepAwake &&
        KeepAwakeMinutes == o.KeepAwakeMinutes &&
        HideDesktop == o.HideDesktop &&
        FocusDim == o.FocusDim &&
        Mirror == o.Mirror &&
        CursorRing == o.CursorRing &&
        Keystrokes == o.Keystrokes &&
        CursorWrap == o.CursorWrap &&
        AutoHideCursor == o.AutoHideCursor &&
        Spotlight == o.Spotlight &&
        Teleprompter == o.Teleprompter &&
        CoverBoxes == o.CoverBoxes &&
        string.Equals(AudioOutput, o.AudioOutput, StringComparison.Ordinal) &&
        string.Equals(AudioInput, o.AudioInput, StringComparison.Ordinal) &&
        AudioInputMute == o.AudioInputMute &&
        string.Equals(WorkspaceId, o.WorkspaceId, StringComparison.Ordinal) &&
        TriggerApps.SequenceEqual(o.TriggerApps, StringComparer.Ordinal) &&
        AutoActivate == o.AutoActivate &&
        TolerantJson.SameExtra(Extra, o.Extra);

    public override bool Equals(object? obj) => Equals(obj as PerchScene);
    public override int GetHashCode() => HashCode.Combine(Id, Name, Icon);
}

public enum SceneField
{
    KeepAwake,
    HideDesktop,
    FocusDim,
    Mirror,
    CursorRing,
    Keystrokes,
    CursorWrap,
    AutoHideCursor,
    Spotlight,
    Teleprompter,
    AudioOutput,
    AudioInput,
    AudioInputMute,
    CoverBoxes,
}

/// <param name="Muted">Whether this microphone is muted now, so exiting can put a mic the scene muted or unmuted back.</param>
public sealed record SceneAudioEndpoint(string Uid, string Title, bool Muted = false);

public enum SceneKeepAwakeKind { UntilOff, Until, WhileOpen, Schedule }

/// <summary>How Keep Awake was on, so exiting a scene puts back the same session and not only "on".</summary>
public sealed record SceneKeepAwakeSession(SceneKeepAwakeKind Kind, DateTime? EndsAt = null, string? App = null);

public sealed record SceneLiveState(
    bool KeepAwake = false,
    bool HideDesktop = false,
    bool FocusDim = false,
    bool Mirror = false,
    bool CursorRing = false,
    bool Keystrokes = false,
    bool CursorWrap = false,
    bool AutoHideCursor = false,
    bool Spotlight = false,
    bool Teleprompter = false,
    string? AudioOutputUid = null,
    string? AudioInputUid = null,
    bool AudioInputMuted = false,
    IReadOnlyList<SceneAudioEndpoint>? Outputs = null,
    IReadOnlyList<SceneAudioEndpoint>? Inputs = null,
    SceneKeepAwakeSession? KeepAwakeSession = null,
    bool CoverBoxes = false)
{
    public IReadOnlyList<SceneAudioEndpoint> OutputList => Outputs ?? Array.Empty<SceneAudioEndpoint>();
    public IReadOnlyList<SceneAudioEndpoint> InputList => Inputs ?? Array.Empty<SceneAudioEndpoint>();
}

public abstract record SceneAction
{
    public sealed record SetKeepAwake(bool On, int? Minutes = null) : SceneAction;
    public sealed record RestoreKeepAwake(SceneKeepAwakeSession Session) : SceneAction;
    public sealed record SetHideDesktop(bool On) : SceneAction;
    public sealed record SetFocusDim(bool On) : SceneAction;
    public sealed record SetMirror(bool On) : SceneAction;
    public sealed record SetCursorRing(bool On) : SceneAction;
    public sealed record SetKeystrokes(bool On) : SceneAction;
    public sealed record SetCursorWrap(bool On) : SceneAction;
    public sealed record SetAutoHideCursor(bool On) : SceneAction;
    public sealed record SetSpotlight(bool On) : SceneAction;
    public sealed record SetTeleprompter(bool On) : SceneAction;
    public sealed record SetCoverBoxes(bool On) : SceneAction;
    public sealed record SetAudioOutput(string Uid) : SceneAction;
    public sealed record SetAudioInput(string Uid) : SceneAction;
    public sealed record SetAudioInputMute(string Uid, bool Muted) : SceneAction;
    public sealed record RunWorkspace(string WorkspaceId) : SceneAction;
}

/// <summary>Live status of the active scene, carried on automation state.</summary>
public sealed record SceneStatus(bool Active, string? Id = null, string? Name = null, string? ActivatedBy = null)
{
    public JsonObject ToJson()
    {
        var o = new JsonObject { ["active"] = Active };
        if (Id != null) o["id"] = Id;
        if (Name != null) o["name"] = Name;
        if (ActivatedBy != null) o["activatedBy"] = ActivatedBy;
        return o;
    }

    public static SceneStatus? FromJson(JsonNode? n)
    {
        if (n is not JsonObject o) return null;
        return new SceneStatus(
            o["active"]?.GetValue<bool>() ?? false,
            o["id"]?.GetValue<string>(),
            o["name"]?.GetValue<string>(),
            o["activatedBy"]?.GetValue<string>());
    }
}

public sealed record SceneTransition(
    IReadOnlyList<SceneAction> Actions,
    string Message,
    bool AlreadyActive = false,
    IReadOnlyList<string>? Warnings = null)
{
    public IReadOnlyList<string> WarningList => Warnings ?? Array.Empty<string>();
}

/// <summary>
/// Pure reversible scene engine. Remembers the baseline captured before the first active scene so switching directly from Scene A to Scene B
/// keeps the original baseline, restores anything A touched that B leaves alone, and applies B.
/// </summary>
public sealed class SceneEngine
{
    /// <param name="MutedBefore">Each microphone a scene set to muted or unmuted, with how it was before.</param>
    public sealed record ActiveSceneState(string SceneId, string SceneName, string ActivatedBy, SceneLiveState Baseline, HashSet<SceneField> Touched,
        IReadOnlyDictionary<string, bool> MutedBefore);

    public ActiveSceneState? Active { get; private set; }

    public SceneStatus Status => Active is { } a
        ? new SceneStatus(true, a.SceneId, a.SceneName, a.ActivatedBy)
        : new SceneStatus(false);

    public SceneTransition Activate(PerchScene scene, SceneLiveState live, string by = "manual")
    {
        if (Active is { } cur && string.Equals(cur.SceneId, scene.Id, StringComparison.OrdinalIgnoreCase))
            return new SceneTransition(Array.Empty<SceneAction>(), $"{scene.Name} is already active", AlreadyActive: true);

        var baseline = Active?.Baseline ?? live;
        var prevTouched = Active != null ? new HashSet<SceneField>(Active.Touched) : new HashSet<SceneField>();
        var nextTouched = new HashSet<SceneField>(prevTouched);
        var actions = new List<SceneAction>();
        var warnings = new List<string>();
        var mutedBefore = Active != null
            ? new Dictionary<string, bool>(Active.MutedBefore, StringComparer.Ordinal)
            : new Dictionary<string, bool>(StringComparer.Ordinal);

        // Put back every microphone an earlier scene changed, except `keep`.
        void RestoreMics(string? keep)
        {
            foreach (var uid in mutedBefore.Keys.Where(k => k != keep).OrderBy(k => k, StringComparer.Ordinal).ToList())
            {
                var mic = live.InputList.FirstOrDefault(e => e.Uid == uid);
                if (mic == null) continue;
                var was = mutedBefore[uid];
                mutedBefore.Remove(uid);
                if (IsMuted(mic, live) != was) actions.Add(new SceneAction.SetAudioInputMute(uid, was));
            }
        }

        void BoolField(SceneField field, bool? desired, bool currentVal, bool baseVal, Func<bool, SceneAction> make)
        {
            if (desired is { } want)
            {
                nextTouched.Add(field);
                if (currentVal != want) actions.Add(make(want));
            }
            else if (prevTouched.Contains(field) && currentVal != baseVal)
            {
                actions.Add(make(baseVal));
            }
        }

        // Keep Awake carries an optional minute duration when turning on.
        if (scene.KeepAwake is { } kaWant)
        {
            nextTouched.Add(SceneField.KeepAwake);
            if (live.KeepAwake != kaWant || (kaWant && scene.ClampedKeepAwakeMinutes != null))
                actions.Add(new SceneAction.SetKeepAwake(kaWant, kaWant ? scene.ClampedKeepAwakeMinutes : null));
        }
        else if (prevTouched.Contains(SceneField.KeepAwake) && RestoreKeepAwake(live, baseline) is { } restore)
        {
            actions.Add(restore);
        }

        BoolField(SceneField.HideDesktop, scene.HideDesktop, live.HideDesktop, baseline.HideDesktop, v => new SceneAction.SetHideDesktop(v));
        BoolField(SceneField.FocusDim, scene.FocusDim, live.FocusDim, baseline.FocusDim, v => new SceneAction.SetFocusDim(v));
        BoolField(SceneField.Mirror, scene.Mirror, live.Mirror, baseline.Mirror, v => new SceneAction.SetMirror(v));
        BoolField(SceneField.CursorRing, scene.CursorRing, live.CursorRing, baseline.CursorRing, v => new SceneAction.SetCursorRing(v));
        BoolField(SceneField.Keystrokes, scene.Keystrokes, live.Keystrokes, baseline.Keystrokes, v => new SceneAction.SetKeystrokes(v));
        BoolField(SceneField.CursorWrap, scene.CursorWrap, live.CursorWrap, baseline.CursorWrap, v => new SceneAction.SetCursorWrap(v));
        BoolField(SceneField.AutoHideCursor, scene.AutoHideCursor, live.AutoHideCursor, baseline.AutoHideCursor, v => new SceneAction.SetAutoHideCursor(v));
        BoolField(SceneField.Spotlight, scene.Spotlight, live.Spotlight, baseline.Spotlight, v => new SceneAction.SetSpotlight(v));
        BoolField(SceneField.Teleprompter, scene.Teleprompter, live.Teleprompter, baseline.Teleprompter, v => new SceneAction.SetTeleprompter(v));
        BoolField(SceneField.CoverBoxes, scene.CoverBoxes, live.CoverBoxes, baseline.CoverBoxes, v => new SceneAction.SetCoverBoxes(v));

        // Audio output
        if (!string.IsNullOrWhiteSpace(scene.AudioOutput))
        {
            var resolved = ResolveAudio(scene.AudioOutput!, live.OutputList);
            if (resolved != null)
            {
                nextTouched.Add(SceneField.AudioOutput);
                if (!string.Equals(live.AudioOutputUid, resolved, StringComparison.Ordinal))
                    actions.Add(new SceneAction.SetAudioOutput(resolved));
            }
            else
            {
                warnings.Add($"Audio output \"{scene.AudioOutput}\" is not connected.");
            }
        }
        else if (prevTouched.Contains(SceneField.AudioOutput) && baseline.AudioOutputUid != null && !string.Equals(live.AudioOutputUid, baseline.AudioOutputUid, StringComparison.Ordinal))
        {
            if (live.OutputList.Any(e => string.Equals(e.Uid, baseline.AudioOutputUid, StringComparison.Ordinal)))
                actions.Add(new SceneAction.SetAudioOutput(baseline.AudioOutputUid));
        }

        // Audio input
        string? targetInputUid = live.AudioInputUid;
        if (!string.IsNullOrWhiteSpace(scene.AudioInput))
        {
            var resolved = ResolveAudio(scene.AudioInput!, live.InputList);
            if (resolved != null)
            {
                targetInputUid = resolved;
                nextTouched.Add(SceneField.AudioInput);
                if (!string.Equals(live.AudioInputUid, resolved, StringComparison.Ordinal))
                    actions.Add(new SceneAction.SetAudioInput(resolved));
            }
            else
            {
                warnings.Add($"Audio input \"{scene.AudioInput}\" is not connected.");
            }
        }
        else if (prevTouched.Contains(SceneField.AudioInput) && baseline.AudioInputUid != null && !string.Equals(live.AudioInputUid, baseline.AudioInputUid, StringComparison.Ordinal))
        {
            if (live.InputList.Any(e => string.Equals(e.Uid, baseline.AudioInputUid, StringComparison.Ordinal)))
            {
                targetInputUid = baseline.AudioInputUid;
                actions.Add(new SceneAction.SetAudioInput(baseline.AudioInputUid));
            }
        }

        // Audio input mute
        if (scene.AudioInputMute is { } muteWant)
        {
            if (!string.IsNullOrEmpty(targetInputUid))
            {
                RestoreMics(targetInputUid);
                if (!mutedBefore.ContainsKey(targetInputUid) && live.InputList.FirstOrDefault(e => e.Uid == targetInputUid) is { } mic)
                    mutedBefore[targetInputUid] = IsMuted(mic, live);
                nextTouched.Add(SceneField.AudioInputMute);
                var switchingMic = !string.Equals(targetInputUid, live.AudioInputUid, StringComparison.Ordinal);
                if (switchingMic || live.AudioInputMuted != muteWant)
                    actions.Add(new SceneAction.SetAudioInputMute(targetInputUid, muteWant));
            }
            else
            {
                warnings.Add("No active microphone to mute or unmute.");
            }
        }
        else if (prevTouched.Contains(SceneField.AudioInputMute))
        {
            RestoreMics(null);
        }

        if (!string.IsNullOrWhiteSpace(scene.WorkspaceId))
            actions.Add(new SceneAction.RunWorkspace(scene.WorkspaceId!));

        Active = new ActiveSceneState(scene.Id, scene.Name, by, baseline, nextTouched, mutedBefore);

        var msg = warnings.Count > 0 ? $"Scene {scene.Name} on ({warnings[0]})" : $"Scene {scene.Name} on";
        return new SceneTransition(actions, msg, AlreadyActive: false, Warnings: warnings);
    }

    public SceneTransition Deactivate(SceneLiveState live)
    {
        if (Active is not { } cur)
            return new SceneTransition(Array.Empty<SceneAction>(), "No scene is active");

        var actions = new List<SceneAction>();
        var b = cur.Baseline;

        void RestoreBool(SceneField field, bool currentVal, bool baseVal, Func<bool, SceneAction> make)
        {
            if (cur.Touched.Contains(field) && currentVal != baseVal)
                actions.Add(make(baseVal));
        }

        if (cur.Touched.Contains(SceneField.KeepAwake) && RestoreKeepAwake(live, b) is { } keepAwake) actions.Add(keepAwake);
        RestoreBool(SceneField.HideDesktop, live.HideDesktop, b.HideDesktop, v => new SceneAction.SetHideDesktop(v));
        RestoreBool(SceneField.FocusDim, live.FocusDim, b.FocusDim, v => new SceneAction.SetFocusDim(v));
        RestoreBool(SceneField.Mirror, live.Mirror, b.Mirror, v => new SceneAction.SetMirror(v));
        RestoreBool(SceneField.CursorRing, live.CursorRing, b.CursorRing, v => new SceneAction.SetCursorRing(v));
        RestoreBool(SceneField.Keystrokes, live.Keystrokes, b.Keystrokes, v => new SceneAction.SetKeystrokes(v));
        RestoreBool(SceneField.CursorWrap, live.CursorWrap, b.CursorWrap, v => new SceneAction.SetCursorWrap(v));
        RestoreBool(SceneField.AutoHideCursor, live.AutoHideCursor, b.AutoHideCursor, v => new SceneAction.SetAutoHideCursor(v));
        RestoreBool(SceneField.Spotlight, live.Spotlight, b.Spotlight, v => new SceneAction.SetSpotlight(v));
        RestoreBool(SceneField.Teleprompter, live.Teleprompter, b.Teleprompter, v => new SceneAction.SetTeleprompter(v));
        RestoreBool(SceneField.CoverBoxes, live.CoverBoxes, b.CoverBoxes, v => new SceneAction.SetCoverBoxes(v));

        if (cur.Touched.Contains(SceneField.AudioOutput) && b.AudioOutputUid != null && !string.Equals(live.AudioOutputUid, b.AudioOutputUid, StringComparison.Ordinal))
        {
            if (live.OutputList.Any(e => string.Equals(e.Uid, b.AudioOutputUid, StringComparison.Ordinal)))
                actions.Add(new SceneAction.SetAudioOutput(b.AudioOutputUid));
        }

        if (cur.Touched.Contains(SceneField.AudioInput) && b.AudioInputUid != null && !string.Equals(live.AudioInputUid, b.AudioInputUid, StringComparison.Ordinal))
        {
            if (live.InputList.Any(e => string.Equals(e.Uid, b.AudioInputUid, StringComparison.Ordinal)))
                actions.Add(new SceneAction.SetAudioInput(b.AudioInputUid));
        }

        if (cur.Touched.Contains(SceneField.AudioInputMute) && !string.IsNullOrEmpty(b.AudioInputUid))
        {
            var muteTarget = cur.Touched.Contains(SceneField.AudioInput) ? b.AudioInputUid : (live.AudioInputUid ?? b.AudioInputUid);
            var mic = live.InputList.FirstOrDefault(e => string.Equals(e.Uid, muteTarget, StringComparison.Ordinal));
            // Never unmute a mic the scene did not change: it was muted by hand since.
            // The default mic may have been changed by hand since, so a mic a scene set goes back to its own earlier state.
            var wanted = muteTarget != null && cur.MutedBefore.TryGetValue(muteTarget, out var earlier) ? earlier : b.AudioInputMuted;
            // A mic picked by hand that no scene set is left alone, and so is one muted by hand since.
            if (!string.IsNullOrEmpty(muteTarget) && mic != null && (cur.MutedBefore.ContainsKey(muteTarget) || (muteTarget == b.AudioInputUid && (b.AudioInputMuted || !IsMuted(mic, live)))))
            {
                if (live.AudioInputMuted != wanted || !string.Equals(muteTarget, live.AudioInputUid, StringComparison.Ordinal))
                    actions.Add(new SceneAction.SetAudioInputMute(muteTarget, wanted));
            }
        }

        // A mic the scene switched to keeps its own earlier state, even though it is no longer the default.
        foreach (var (uid, was) in cur.MutedBefore.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            var mic = live.InputList.FirstOrDefault(e => e.Uid == uid);
            if (mic == null || IsMuted(mic, live) == was) continue;
            if (!actions.OfType<SceneAction.SetAudioInputMute>().Any(a => a.Uid == uid)) actions.Add(new SceneAction.SetAudioInputMute(uid, was));
        }

        Active = null;
        var count = actions.Count;
        var message = count == 0
            ? $"Exited {cur.SceneName}"
            : count == 1
                ? $"Exited {cur.SceneName} and restored 1 setting"
                : $"Exited {cur.SceneName} and restored {count} settings";
        return new SceneTransition(actions, message);
    }

    private static bool IsMuted(SceneAudioEndpoint mic, SceneLiveState live) => mic.Uid == live.AudioInputUid ? live.AudioInputMuted : mic.Muted;

    /// <summary>What puts Keep Awake back as it was, or null when it already is.</summary>
    private static SceneAction? RestoreKeepAwake(SceneLiveState live, SceneLiveState baseline)
    {
        if (!baseline.KeepAwake) return live.KeepAwake ? new SceneAction.SetKeepAwake(false) : null;
        if (baseline.KeepAwakeSession is { } session)
            return live.KeepAwake && live.KeepAwakeSession == session ? null : new SceneAction.RestoreKeepAwake(session);
        return live.KeepAwake ? null : new SceneAction.SetKeepAwake(true);
    }

    public static string? ResolveAudio(string query, IReadOnlyList<SceneAudioEndpoint> endpoints)
    {
        var q = query.Trim();
        if (q.Length == 0 || endpoints.Count == 0) return null;
        var byUid = endpoints.FirstOrDefault(e => string.Equals(e.Uid, q, StringComparison.Ordinal));
        if (byUid != null) return byUid.Uid;
        var exact = endpoints.Where(e => string.Equals(e.Title.Trim(), q, StringComparison.OrdinalIgnoreCase)).ToList();
        if (exact.Count == 1) return exact[0].Uid;
        var sub = endpoints.Where(e => e.Title.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();
        return sub.Count == 1 ? sub[0].Uid : null;
    }
}

public static class SceneNames
{
    /// <summary>Find a scene by id, exact name (any case), or unique substring of the name.</summary>
    public static (PerchScene? Scene, string? Error, string? Code) Find(string query, IReadOnlyList<PerchScene> scenes)
    {
        var q = (query ?? "").Trim();
        if (q.Length == 0) return (null, "Give a scene id or name.", "invalid-argument");
        if (scenes.Count == 0) return (null, "There are no scenes saved yet.", "not-found");

        var byId = scenes.FirstOrDefault(s => string.Equals(s.Id, q, StringComparison.OrdinalIgnoreCase));
        if (byId != null) return (byId, null, null);

        var exact = scenes.Where(s => string.Equals(s.Name.Trim(), q, StringComparison.OrdinalIgnoreCase)).ToList();
        if (exact.Count == 1) return (exact[0], null, null);
        if (exact.Count > 1) return (null, $"More than one scene is named \"{q}\". Use its id instead.", "ambiguous");

        var partial = scenes.Where(s => s.Name.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();
        if (partial.Count == 1) return (partial[0], null, null);
        if (partial.Count > 1) return (null, $"\"{q}\" matches {partial.Count} scenes. Be more specific or use an id.", "ambiguous");

        return (null, $"There is no scene named \"{q}\".", "not-found");
    }

    public static string Unique(string desired, IReadOnlyList<PerchScene> existing)
    {
        var baseName = string.IsNullOrWhiteSpace(desired) ? "New Scene" : desired.Trim();
        if (!existing.Any(s => string.Equals(s.Name.Trim(), baseName, StringComparison.OrdinalIgnoreCase)))
            return baseName;
        for (var i = 2; i < 1000; i++)
        {
            var candidate = $"{baseName} {i}";
            if (!existing.Any(s => string.Equals(s.Name.Trim(), candidate, StringComparison.OrdinalIgnoreCase)))
                return candidate;
        }
        return baseName + " " + Guid.NewGuid().ToString("N")[..4];
    }
}

public static class ScenePresets
{
    public static IReadOnlyList<PerchScene> All(IReadOnlyList<PerchScene> existing) => new[]
    {
        LiveDemo(existing),
        Recording(existing),
        Focus(existing),
    };

    public static PerchScene LiveDemo(IReadOnlyList<PerchScene> existing) => new()
    {
        Id = SceneStore.NewId(),
        Name = SceneNames.Unique("Live Demo", existing),
        Icon = "play.rectangle",
        KeepAwake = true,
        KeepAwakeMinutes = 120,
        HideDesktop = true,
        CursorRing = true,
        Keystrokes = true,
        AutoHideCursor = false,
    };

    public static PerchScene Recording(IReadOnlyList<PerchScene> existing) => new()
    {
        Id = SceneStore.NewId(),
        Name = SceneNames.Unique("Recording", existing),
        Icon = "video",
        KeepAwake = true,
        KeepAwakeMinutes = 120,
        HideDesktop = true,
        Mirror = true,
        Teleprompter = true,
        AudioInputMute = false,
    };

    public static PerchScene Focus(IReadOnlyList<PerchScene> existing) => new()
    {
        Id = SceneStore.NewId(),
        Name = SceneNames.Unique("Focus", existing),
        Icon = "moon",
        KeepAwake = true,
        KeepAwakeMinutes = 90,
        FocusDim = true,
        AutoHideCursor = true,
    };
}

/// <summary>
/// Pure state machine for opt-in app-triggered scenes. Never overrides a manually activated scene. If the user manually exits an
/// auto-activated scene while its trigger app is still open, it stays suppressed until all matching trigger apps close.
/// </summary>
public sealed class SceneTriggerMachine
{
    public sealed record Decision(string? ActivateSceneId = null, bool Deactivate = false);

    private readonly HashSet<string> suppressedSceneIds = new(StringComparer.OrdinalIgnoreCase);

    public void SuppressManualExit(string? sceneId, string? activatedBy)
    {
        // However it was turned on: Evaluate forgets this as soon as the scene's trigger apps are not running.
        if (!string.IsNullOrEmpty(sceneId))
            suppressedSceneIds.Add(sceneId);
    }

    public Decision Evaluate(IReadOnlyList<PerchScene> scenes, IReadOnlyCollection<string> runningApps, SceneStatus active)
    {
        var matching = new List<PerchScene>();
        foreach (var s in scenes)
        {
            if (s.AutoActivate && s.TriggerApps.Count > 0 && MatchesAny(s.TriggerApps, runningApps))
                matching.Add(s);
            else
                suppressedSceneIds.Remove(s.Id);
        }

        if (active.Active)
        {
            if (string.Equals(active.ActivatedBy, "manual", StringComparison.Ordinal))
                return new Decision();
            if (string.Equals(active.ActivatedBy, "auto", StringComparison.Ordinal))
            {
                var stillMatched = matching.Any(s => string.Equals(s.Id, active.Id, StringComparison.OrdinalIgnoreCase));
                return stillMatched ? new Decision() : new Decision(Deactivate: true);
            }
            return new Decision();
        }

        var next = matching.FirstOrDefault(s => !suppressedSceneIds.Contains(s.Id));
        return next != null ? new Decision(ActivateSceneId: next.Id) : new Decision();
    }

    public static bool MatchesAny(IReadOnlyList<string> triggerApps, IReadOnlyCollection<string> runningApps)
    {
        foreach (var raw in triggerApps)
        {
            var trigger = NormaliseApp(raw);
            if (trigger.Length == 0) continue;
            foreach (var app in runningApps)
            {
                var candidate = NormaliseApp(app);
                if (candidate.Length == 0) continue;
                if (string.Equals(candidate, trigger, StringComparison.OrdinalIgnoreCase) ||
                    candidate.Contains(trigger, StringComparison.OrdinalIgnoreCase))
                    return true;
            }
        }
        return false;
    }

    private static string NormaliseApp(string name)
    {
        var trimmed = name.Trim();
        if (trimmed.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) trimmed = trimmed[..^4];
        if (trimmed.EndsWith(".app", StringComparison.OrdinalIgnoreCase)) trimmed = trimmed[..^4];
        return trimmed;
    }
}

public static class SceneStore
{
    public const string Section = PointerConfig.ScenesSection;

    public static string NewId() => Guid.NewGuid().ToString("D").ToLowerInvariant();

    public static List<PerchScene> Read(AppConfig config) => ReadWithRaw(config).Select(r => r.Scene).Where(s => s != null).Select(s => s!).ToList();

    private static List<(PerchScene? Scene, JsonElement Raw)> ReadWithRaw(AppConfig config)
    {
        var list = new List<(PerchScene?, JsonElement)>();
        if (config.Extra == null || !config.Extra.TryGetValue(Section, out var section) || section.ValueKind != JsonValueKind.Array) return list;
        foreach (var el in section.EnumerateArray())
        {
            try { list.Add((PerchScene.FromJson(el), el.Clone())); }
            catch (JsonException) { list.Add((null, el.Clone())); }
        }
        return list;
    }

    public static void Write(AppConfig config, IEnumerable<PerchScene> scenes)
    {
        config.SetSection(Section, scenes.Select(s => s.ToElement()).ToList());
    }

    public static AppConfig Edit(AppConfig current, Action<List<PerchScene>> change)
    {
        var copy = ConfigStore.Decode(ConfigStore.Encode(current));
        var raw = ReadWithRaw(copy);
        var scenes = raw.Where(r => r.Scene != null).Select(r => r.Scene!).ToList();
        change(scenes);
        var elements = scenes.Select(s => s.ToElement()).Concat(raw.Where(r => r.Scene == null).Select(r => r.Raw)).ToList();
        copy.SetSection(Section, elements);
        return copy;
    }
}
