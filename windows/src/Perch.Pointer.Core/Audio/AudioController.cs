using System.Text.Json.Nodes;
namespace Perch.Pointer.Core.Audio;

/// <summary>One device row on the Audio settings page: every connected device, then each remembered device still listed.</summary>
public sealed record AudioPageRow(
    string Uid,
    string Name,
    bool Connected,
    bool HasOutput,
    bool HasInput,
    MuteControl OutputMute,
    MuteControl InputMute,
    bool IsHidden,
    bool IsMutedOutput,
    bool IsMutedInput);

/// <summary>
/// The audio switcher's runtime: switches defaults, applies mutes, and keeps listed devices muted as the system changes.
/// Main/UI thread only (no locks).
/// </summary>
public sealed class AudioController
{
    private const string CouldNotChangePrefix = "Could not change ";
    private const int MaxPasses = 4;
    private static readonly TimeSpan RecheckDelay = AudioEchoGuard.Window + TimeSpan.FromMilliseconds(50);

    private readonly IAudioHardware hardware;
    private readonly IAudioStash stash;
    private AudioSettings settings;
    private readonly Func<DateTimeOffset> now;
    private readonly Action<TimeSpan, Action> after;
    private readonly Action<AudioSettings> settingsChanged;
    private readonly AudioEchoGuard echo = new();
    private bool enforcing;
    private bool changedWhileEnforcing;
    private bool recheckScheduled;

    public AudioController(
        IAudioHardware hardware,
        IAudioStash stash,
        AudioSettings settings,
        Action<AudioSettings> settingsChanged,
        Func<DateTimeOffset>? now = null,
        Action<TimeSpan, Action>? after = null)
    {
        this.hardware = hardware;
        this.stash = stash;
        this.settings = settings.Clone();
        this.settingsChanged = settingsChanged;
        this.now = now ?? (() => DateTimeOffset.UtcNow);
        this.after = after ?? ((_, work) => work());
        hardware.OnChange = Enforce;
        ForgetPendingReleasesThatAreListed();
        Enforce();
    }

    public static bool IsFailure(string flash) => flash.StartsWith(CouldNotChangePrefix, StringComparison.Ordinal);

    private static string CouldNotChange(string name) => CouldNotChangePrefix + name;

    public void Apply(AudioSettings @new)
    {
        var old = settings.Clamped();
        var next = @new.Clamped();
        settings = @new.Clone();
        ForgetPendingReleasesThatAreListed();
        foreach (var (scope, before, afterList) in new[]
                 {
                     (AudioScope.Output, old.MutedOutputs, next.MutedOutputs),
                     (AudioScope.Input, old.MutedInputs, next.MutedInputs),
                 })
        {
            var kept = afterList.ToHashSet(StringComparer.Ordinal);
            foreach (var uid in before)
                if (!kept.Contains(uid)) Release(new AudioKey(uid, scope));
        }
        Enforce();
    }

    public AudioMenuModel MenuModel() =>
        AudioMenuModel.Make(hardware.Devices(), hardware.DefaultUid(AudioScope.Output), hardware.DefaultUid(AudioScope.Input), settings);

    public string ChooseDefault(string uid, AudioScope scope)
    {
        var name = DisplayName(uid);
        if (!hardware.SetDefault(uid, scope)) return CouldNotChange(name);
        return $"{(scope == AudioScope.Output ? "Output" : "Input")}: {name}";
    }

    public string SetMuted(bool muted, string uid, AudioScope scope)
    {
        if (heldLive == uid) heldLive = null;
        var name = DisplayName(uid);
        var key = new AudioKey(uid, scope);
        var device = hardware.Devices().FirstOrDefault(d => d.Uid == uid);
        if (device != null && muted && (!device.Has(scope) || !device.MuteControlFor(scope).CanSilence()))
            return CouldNotChange(name);

        var next = settings.Clone();
        var list = (scope == AudioScope.Output ? settings.Clamped().MutedOutputs : settings.Clamped().MutedInputs).ToList();
        if (muted)
        {
            if (!list.Contains(uid, StringComparer.Ordinal)) list.Add(uid);
        }
        else
        {
            list.RemoveAll(u => u == uid);
        }
        if (scope == AudioScope.Output) next.MutedOutputs = list;
        else next.MutedInputs = list;

        if (!next.Equals(settings))
        {
            settings = next;
            ForgetPendingReleasesThatAreListed();
            settingsChanged(next.Clone());
        }

        bool ok;
        if (muted)
        {
            if (device == null) return $"Muted {name}";
            var level = new Dictionary<AudioKey, AudioLevel> { [key] = hardware.Level(key) };
            var only = scope == AudioScope.Output
                ? new AudioSettings(mutedOutputs: new List<string> { uid })
                : new AudioSettings(mutedInputs: new List<string> { uid });
            ok = Perform(AudioEnforcement.MutePlan(new[] { device }, level, only), level);
        }
        else
        {
            ok = Release(key);
        }

        if (!ok)
        {
            if (muted) UnlistIfControlStopped(key);
            return CouldNotChange(name);
        }
        return muted ? $"Muted {name}" : $"Unmuted {name}";
    }

    private string? heldLive;

    /// <summary>Whether a microphone is silent right now, as it reports itself; null when it is not there or cannot say.</summary>
    public bool? InputMuted(string uid) =>
        hardware.Devices().FirstOrDefault(d => d.Uid == uid) is { } found ? Silent(found, AudioScope.Input) : null;

    private bool? Silent(AudioDevice device, AudioScope scope)
    {
        if (!device.Has(scope)) return null;
        var level = hardware.Level(new AudioKey(device.Uid, scope));
        return device.MuteControlFor(scope) switch { MuteControl.Mute => level.Muted, MuteControl.VolumeOnly => level.Volume is { } v ? v == 0f : null, _ => null };
    }

    public string? DefaultInput => hardware.DefaultUid(AudioScope.Input);

    /// <summary>
    /// One of the audio.* automation commands. <paramref name="device"/> is a device's id, its name or the part of a name only one device
    /// has; without it mute, unmute and toggle-mute act on the default device. They act on the microphone unless scope is "output".
    /// </summary>
    public (bool Ok, string Message, JsonNode? Value, string? Code) Command(string verb, string? device = null, string? scope = null)
    {
        var devices = hardware.Devices();
        if (verb == "list") return (true, $"{devices.Count} audio {(devices.Count == 1 ? "device" : "devices")}", ListJson(devices), null);

        AudioScope on;
        if (verb is "output" or "input") on = verb == "output" ? AudioScope.Output : AudioScope.Input;
        else if (verb is not ("mute" or "unmute" or "toggle-mute")) return (false, $"Audio has no \"{verb}\".", null, "not-found");
        else if (string.IsNullOrWhiteSpace(scope) || scope.Equals("input", StringComparison.OrdinalIgnoreCase)) on = AudioScope.Input;
        else if (scope.Equals("output", StringComparison.OrdinalIgnoreCase)) on = AudioScope.Output;
        else return (false, "scope is input or output.", null, null);

        var wanted = device?.Trim() ?? "";
        var pool = devices.Where(d => d.Has(on)).ToList();
        List<AudioDevice> found;
        if (wanted.Length == 0)
        {
            if (verb is "output" or "input") return (false, $"audio.{verb} needs a device.", null, null);
            var current = hardware.DefaultUid(on);
            found = pool.Where(d => d.Uid == current).ToList();
            if (found.Count == 0) return (false, on == AudioScope.Output ? "There is no default output." : "There is no default microphone.", null, "not-found");
        }
        else
        {
            found = pool.Where(d => d.Uid == wanted || d.Name.Equals(wanted, StringComparison.OrdinalIgnoreCase)).ToList();
            if (found.Count == 0) found = pool.Where(d => d.Name.Contains(wanted, StringComparison.OrdinalIgnoreCase)).ToList();
            if (found.Count == 0) return (false, $"No {(on == AudioScope.Output ? "output" : "microphone")} called \"{wanted}\".", null, "not-found");
            if (found.Count > 1) return (false, $"More than one device fits \"{wanted}\".", null, "ambiguous");
        }
        var uid = found[0].Uid;

        string message;
        if (verb is "output" or "input") message = ChooseDefault(uid, on);
        else
        {
            bool mute;
            if (verb == "toggle-mute")
            {
                if (Silent(found[0], on) is not { } silent) return (false, $"{found[0].Name} does not say whether it is muted.", null, "internal");
                mute = !silent;
            }
            else mute = verb == "mute";
            message = SetMuted(mute, uid, on);
        }
        return IsFailure(message) ? (false, message, null, "internal") : (true, message, null, null);
    }

    private JsonObject ListJson(IReadOnlyList<AudioDevice> devices)
    {
        var output = hardware.DefaultUid(AudioScope.Output);
        var input = hardware.DefaultUid(AudioScope.Input);
        var list = new JsonArray();
        foreach (var d in devices)
        {
            var o = new JsonObject { ["uid"] = d.Uid, ["name"] = d.Name, ["output"] = d.HasOutput, ["input"] = d.HasInput };
            if (d.HasOutput) { o["defaultOutput"] = d.Uid == output; if (Silent(d, AudioScope.Output) is { } m) o["mutedOutput"] = m; }
            if (d.HasInput) { o["defaultInput"] = d.Uid == input; if (Silent(d, AudioScope.Input) is { } m) o["mutedInput"] = m; }
            list.Add(o);
        }
        return new JsonObject { ["devices"] = list };
    }

    /// <summary>
    /// Mute or unmute a microphone for as long as a button is held. Nothing is saved: the remembered mute list stands, and applies again
    /// once the hold mutes. Returns whether the microphone reads back as asked.
    /// </summary>
    public void EndHold() => heldLive = null;

    public bool HoldMute(string uid, bool muted)
    {
        var device = hardware.Devices().FirstOrDefault(d => d.Uid == uid);
        if (device == null || !device.HasInput || !device.InputMute.CanSilence()) return false;
        var key = new AudioKey(uid, AudioScope.Input);
        heldLive = muted ? null : uid;
        bool ok;
        if (muted)
        {
            var levels = new Dictionary<AudioKey, AudioLevel> { [key] = hardware.Level(key) };
            ok = Perform(AudioEnforcement.MutePlan(new[] { device }, levels, new AudioSettings(mutedInputs: new List<string> { uid })), levels);
        }
        else
        {
            ok = Release(key);
        }
        return ok;
    }

    public IReadOnlyList<AudioPageRow> DeviceRows()
    {
        var s = settings.Clamped();
        var hidden = s.HiddenDevices.ToHashSet(StringComparer.Ordinal);
        var mutedOut = s.MutedOutputs.ToHashSet(StringComparer.Ordinal);
        var mutedIn = s.MutedInputs.ToHashSet(StringComparer.Ordinal);
        var devices = hardware.Devices();
        var rows = new List<AudioPageRow>(devices.Count);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var d in devices)
        {
            seen.Add(d.Uid);
            rows.Add(new AudioPageRow(
                d.Uid, d.Name, Connected: true, d.HasOutput, d.HasInput,
                d.OutputMute, d.InputMute, hidden.Contains(d.Uid),
                mutedOut.Contains(d.Uid), mutedIn.Contains(d.Uid)));
        }
        foreach (var uid in s.MutedOutputs.Concat(s.MutedInputs).Concat(s.HiddenDevices))
        {
            if (!seen.Add(uid)) continue;
            rows.Add(new AudioPageRow(
                uid, stash.Name(uid) ?? uid, Connected: false,
                HasOutput: mutedOut.Contains(uid), HasInput: mutedIn.Contains(uid),
                MuteControl.None, MuteControl.None, hidden.Contains(uid),
                mutedOut.Contains(uid), mutedIn.Contains(uid)));
        }
        return rows;
    }

    private void UnlistIfControlStopped(AudioKey key)
    {
        var device = hardware.Devices().FirstOrDefault(d => d.Uid == key.Uid);
        if (device == null || !device.Has(key.Scope) || device.MuteControlFor(key.Scope).CanSilence()) return;
        var next = settings.Clone();
        if (key.Scope == AudioScope.Output) next.MutedOutputs.RemoveAll(u => u == key.Uid);
        else next.MutedInputs.RemoveAll(u => u == key.Uid);
        if (next.Equals(settings)) return;
        settings = next;
        stash.SetVolume(null, key);
        settingsChanged(next.Clone());
    }

    private void Enforce()
    {
        if (enforcing) { changedWhileEnforcing = true; return; }
        enforcing = true;
        try
        {
            var passes = 0;
            do
            {
                changedWhileEnforcing = false;
                EnforcePass();
                passes++;
            } while (changedWhileEnforcing && passes < MaxPasses);
        }
        finally { enforcing = false; }
    }

    private void EnforcePass()
    {
        var devices = hardware.Devices();
        foreach (var d in devices)
            if (stash.Name(d.Uid) != d.Name) stash.SetName(d.Name, d.Uid);
        FinishPendingReleases(devices);
        if (!settings.Enabled || !settings.KeepMuted) return;

        var s = settings.Clamped();
        if (heldLive != null) s.MutedInputs.Remove(heldLive);       // push-to-talk is speaking through a muted microphone
        var at = now();
        var listedOut = s.MutedOutputs.ToHashSet(StringComparer.Ordinal);
        var listedIn = s.MutedInputs.ToHashSet(StringComparer.Ordinal);
        var levels = new Dictionary<AudioKey, AudioLevel>();
        var skippedEcho = false;
        foreach (var d in devices)
        {
            foreach (var scope in new[] { AudioScope.Output, AudioScope.Input })
            {
                var listed = scope == AudioScope.Output ? listedOut : listedIn;
                if (!d.Has(scope) || !listed.Contains(d.Uid)) continue;
                var key = new AudioKey(d.Uid, scope);
                if (echo.IsEcho(key, at)) { skippedEcho = true; continue; }
                levels[key] = hardware.Level(key);
            }
        }
        Perform(AudioEnforcement.MutePlan(devices, levels, s), levels);
        if (skippedEcho) ScheduleRecheck();
    }

    private void ScheduleRecheck()
    {
        if (recheckScheduled) return;
        recheckScheduled = true;
        after(RecheckDelay, () =>
        {
            recheckScheduled = false;
            Enforce();
        });
    }

    private void FinishPendingReleases(IReadOnlyList<AudioDevice> devices)
    {
        var pending = stash.PendingReleases;
        if (pending.Count == 0) return;
        var connected = new HashSet<AudioKey>();
        foreach (var d in devices)
        {
            if (d.HasOutput) connected.Add(new AudioKey(d.Uid, AudioScope.Output));
            if (d.HasInput) connected.Add(new AudioKey(d.Uid, AudioScope.Input));
        }
        var due = pending.Intersect(connected).OrderBy(k => k.Uid, StringComparer.Ordinal).ThenBy(k => k.Scope).ToList();
        if (due.Count == 0) return;
        pending.ExceptWith(due);
        stash.PendingReleases = pending;
        foreach (var key in due)
        {
            Release(key);
            stash.SetVolume(null, key);
        }
    }

    private void ForgetPendingReleasesThatAreListed()
    {
        var pending = stash.PendingReleases;
        if (pending.Count == 0) return;
        var s = settings.Clamped();
        var listed = s.MutedOutputs.Select(u => new AudioKey(u, AudioScope.Output))
            .Concat(s.MutedInputs.Select(u => new AudioKey(u, AudioScope.Input)))
            .ToHashSet();
        if (pending.RemoveWhere(k => listed.Contains(k)) > 0)
            stash.PendingReleases = pending;
    }

    private bool Release(AudioKey key)
    {
        var device = hardware.Devices().FirstOrDefault(d => d.Uid == key.Uid);
        if (device == null || !device.Has(key.Scope))
        {
            var pending = stash.PendingReleases;
            pending.Add(key);
            stash.PendingReleases = pending;
            return true;
        }
        var level = hardware.Level(key);
        var ok = Perform(AudioEnforcement.ReleasePlan(key, device, level, stash.Volume(key)),
            new Dictionary<AudioKey, AudioLevel> { [key] = level });
        if (ok) stash.SetVolume(null, key);
        return ok;
    }

    private bool Perform(IReadOnlyList<AudioAction> plan, IReadOnlyDictionary<AudioKey, AudioLevel> levels)
    {
        var ok = true;
        foreach (var action in plan)
        {
            switch (action)
            {
                case AudioAction.SetMuted m:
                    echo.NoteWrite(m.Key, now());
                    ok = hardware.SetMuted(m.Muted, m.Key) && ok;
                    break;
                case AudioAction.SetVolume v:
                    if (v.Volume == 0f && levels.TryGetValue(v.Key, out var cur) && cur.Volume is > 0f)
                        stash.SetVolume(cur.Volume.Value, v.Key);
                    echo.NoteWrite(v.Key, now());
                    ok = hardware.SetVolume(v.Volume, v.Key) && ok;
                    break;
            }
        }
        return ok;
    }

    private string DisplayName(string uid) =>
        hardware.Devices().FirstOrDefault(d => d.Uid == uid)?.Name ?? stash.Name(uid) ?? uid;
}
