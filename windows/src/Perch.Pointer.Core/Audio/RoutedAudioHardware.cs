namespace Perch.Pointer.Core.Audio;

/// <summary>Routes a Wave device's input mute to Wave Link and everything else to the system audio hardware.</summary>
public sealed class RoutedAudioHardware : IAudioHardware
{
    private readonly IAudioHardware @base;
    private readonly IWaveLinkService waveLink;
    public Action? OnChange { get; set; }

    public RoutedAudioHardware(IAudioHardware @base, IWaveLinkService waveLink)
    {
        this.@base = @base;
        this.waveLink = waveLink;
        @base.OnChange = Changed;
        waveLink.OnChange = Changed;
        UpdateWantsConnection(@base.Devices());
    }

    public IReadOnlyList<AudioDevice> Devices()
    {
        var list = @base.Devices();
        UpdateWantsConnection(list);
        var result = new List<AudioDevice>(list.Count);
        foreach (var device in list)
        {
            if (!device.HasInput || !LooksLikeWave(device))
            {
                result.Add(device);
                continue;
            }
            var route = Resolve(device);
            result.Add(route.Kind switch
            {
                RouteKind.WaveLink => device with { InputMute = MuteControl.Mute },
                RouteKind.Away => device with { InputMute = MuteControl.NeedsWaveLink },
                _ => device,
            });
        }
        return result;
    }

    public string? DefaultUid(AudioScope scope) => @base.DefaultUid(scope);
    public bool SetDefault(string uid, AudioScope scope) => @base.SetDefault(uid, scope);

    public AudioLevel Level(AudioKey key)
    {
        var route = Resolve(key);
        return route.Kind == RouteKind.WaveLink && route.Input != null
            ? new AudioLevel(route.Input.IsMuted, null)
            : @base.Level(key);
    }

    public bool SetMuted(bool muted, AudioKey key)
    {
        var route = Resolve(key);
        return route.Kind switch
        {
            RouteKind.WaveLink when route.Input != null => waveLink.SetMuted(muted, route.Input.DeviceId, route.Input.InputId),
            RouteKind.Away => false,
            _ => @base.SetMuted(muted, key),
        };
    }

    public bool SetVolume(float volume, AudioKey key)
    {
        var route = Resolve(key);
        return route.Kind switch
        {
            RouteKind.WaveLink or RouteKind.Away => false,
            _ => @base.SetVolume(volume, key),
        };
    }

    private enum RouteKind { WaveLink, Away, System }
    private readonly record struct Route(RouteKind Kind, WaveLinkInput? Input = null);

    private Route Resolve(AudioKey key)
    {
        if (key.Scope != AudioScope.Input) return new Route(RouteKind.System);
        var device = @base.Devices().FirstOrDefault(d => d.Uid == key.Uid);
        if (device == null || !device.HasInput) return new Route(RouteKind.System);
        return Resolve(device);
    }

    private Route Resolve(AudioDevice device)
    {
        if (!LooksLikeWave(device)) return new Route(RouteKind.System);
        if (!waveLink.IsReachable) return new Route(RouteKind.Away);
        var input = WaveLinkMatch.InputForUid(device.Uid, waveLink.Inputs, device.UsbSerial);
        return input != null ? new Route(RouteKind.WaveLink, input) : new Route(RouteKind.System);
    }

    private static bool LooksLikeWave(AudioDevice device) =>
        WaveLinkMatch.LooksLikeWaveDevice(device.Uid, device.Name, device.UsbSerial);

    private void UpdateWantsConnection(IReadOnlyList<AudioDevice> list)
    {
        var wants = list.Any(LooksLikeWave);
        if (waveLink.WantsConnection != wants) waveLink.WantsConnection = wants;
    }

    private void Changed()
    {
        UpdateWantsConnection(@base.Devices());
        OnChange?.Invoke();
    }
}
