namespace Perch.Pointer.Core.Audio;

public abstract record AudioAction
{
    public sealed record SetMuted(AudioKey Key, bool Muted) : AudioAction;
    public sealed record SetVolume(AudioKey Key, float Volume) : AudioAction;
}

/// <summary>The keep-muted rules, as pure plans.</summary>
public static class AudioEnforcement
{
    public static IReadOnlyList<AudioAction> MutePlan(
        IReadOnlyList<AudioDevice> devices,
        IReadOnlyDictionary<AudioKey, AudioLevel> levels,
        AudioSettings settings)
    {
        if (!settings.Enabled || !settings.KeepMuted) return Array.Empty<AudioAction>();
        var s = settings.Clamped();
        var listedOut = s.MutedOutputs.ToHashSet(StringComparer.Ordinal);
        var listedIn = s.MutedInputs.ToHashSet(StringComparer.Ordinal);
        var plan = new List<AudioAction>();
        foreach (var d in devices)
        {
            foreach (var scope in new[] { AudioScope.Output, AudioScope.Input })
            {
                var listed = scope == AudioScope.Output ? listedOut : listedIn;
                if (!d.Has(scope) || !listed.Contains(d.Uid)) continue;
                var key = new AudioKey(d.Uid, scope);
                if (!levels.TryGetValue(key, out var level)) continue;
                switch (d.MuteControlFor(scope))
                {
                    case MuteControl.Mute:
                        if (level.Muted == false) plan.Add(new AudioAction.SetMuted(key, true));
                        break;
                    case MuteControl.VolumeOnly:
                        if (level.Volume is > 0f) plan.Add(new AudioAction.SetVolume(key, 0f));
                        break;
                }
            }
        }
        return plan;
    }

    public static IReadOnlyList<AudioAction> ReleasePlan(AudioKey key, AudioDevice device, AudioLevel level, float? saved) =>
        device.MuteControlFor(key.Scope) switch
        {
            MuteControl.Mute => new AudioAction[] { new AudioAction.SetMuted(key, false) },
            MuteControl.VolumeOnly when saved is { } s && level.Volume == 0f => new AudioAction[] { new AudioAction.SetVolume(key, s) },
            _ => Array.Empty<AudioAction>(),
        };
}

/// <summary>Remembers Perch's own writes so the change notification they cause is not mistaken for the user changing the device.</summary>
public sealed class AudioEchoGuard
{
    public static readonly TimeSpan Window = TimeSpan.FromMilliseconds(400);
    private readonly Dictionary<AudioKey, DateTimeOffset> writes = new();

    public void NoteWrite(AudioKey key, DateTimeOffset at) => writes[key] = at;

    public bool IsEcho(AudioKey key, DateTimeOffset at)
    {
        if (!writes.TryGetValue(key, out var last)) return false;
        var elapsed = at - last;
        return elapsed >= TimeSpan.Zero && elapsed <= Window;
    }
}
