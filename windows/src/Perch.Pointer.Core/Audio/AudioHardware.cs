namespace Perch.Pointer.Core.Audio;

/// <summary>The seam between the audio controller and the system. UI/main thread only.</summary>
public interface IAudioHardware
{
    IReadOnlyList<AudioDevice> Devices();
    string? DefaultUid(AudioScope scope);
    bool SetDefault(string uid, AudioScope scope);
    AudioLevel Level(AudioKey key);
    bool SetMuted(bool muted, AudioKey key);
    bool SetVolume(float volume, AudioKey key);
    Action? OnChange { get; set; }
}

/// <summary>What Perch remembers about devices that is not a setting: saved volume-only fallback levels, last-seen names, and pending releases.</summary>
public interface IAudioStash
{
    float? Volume(AudioKey key);
    void SetVolume(float? volume, AudioKey key);
    string? Name(string uid);
    void SetName(string name, string uid);
    HashSet<AudioKey> PendingReleases { get; set; }
}
