using System.IO;
using System.Text.Json;
using Perch.Platform;
using Perch.Pointer.Core.Audio;

namespace Perch.Pointer.Audio;

/// <summary>Stores non-setting audio memory (saved volume-only levels, last-seen names, pending releases) in audio-stash.json.</summary>
internal sealed class FileAudioStash : IAudioStash
{
    private sealed class StashModel
    {
        public Dictionary<string, float> Volumes { get; set; } = new(StringComparer.Ordinal);
        public Dictionary<string, string> Names { get; set; } = new(StringComparer.Ordinal);
        public List<string> PendingReleases { get; set; } = new();
    }

    private readonly string path;
    private StashModel model = new();

    public FileAudioStash(string path)
    {
        this.path = path;
        Load();
    }

    public float? Volume(AudioKey key) =>
        model.Volumes.TryGetValue(AudioStashCoding.Encode(key), out var v) ? v : null;

    public void SetVolume(float? volume, AudioKey key)
    {
        var encoded = AudioStashCoding.Encode(key);
        if (volume is { } v)
        {
            if (model.Volumes.TryGetValue(encoded, out var existing) && MathF.Abs(existing - v) < 1e-6f) return;
            model.Volumes[encoded] = v;
        }
        else
        {
            if (!model.Volumes.Remove(encoded)) return;
        }
        Save();
    }

    public string? Name(string uid) =>
        model.Names.TryGetValue(uid, out var n) ? n : null;

    public void SetName(string name, string uid)
    {
        if (model.Names.TryGetValue(uid, out var existing) && existing == name) return;
        model.Names[uid] = name;
        Save();
    }

    public HashSet<AudioKey> PendingReleases
    {
        get
        {
            var set = new HashSet<AudioKey>();
            foreach (var raw in model.PendingReleases)
                if (AudioStashCoding.Decode(raw) is { } k) set.Add(k);
            return set;
        }
        set
        {
            var next = value.Select(AudioStashCoding.Encode).OrderBy(s => s, StringComparer.Ordinal).ToList();
            if (model.PendingReleases.SequenceEqual(next, StringComparer.Ordinal)) return;
            model.PendingReleases = next;
            Save();
        }
    }

    private void Load()
    {
        try
        {
            if (!File.Exists(path)) return;
            var json = File.ReadAllText(path);
            model = JsonSerializer.Deserialize<StashModel>(json) ?? new StashModel();
        }
        catch (Exception e)
        {
            Log.Warn("Audio stash could not be read: " + e.Message);
            model = new StashModel();
        }
    }

    private void Save()
    {
        try
        {
            var dir = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            var tmp = path + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(model, new JsonSerializerOptions { WriteIndented = true }));
            File.Move(tmp, path, overwrite: true);
        }
        catch (Exception e)
        {
            Log.Warn("Audio stash could not be saved: " + e.Message);
        }
    }
}
