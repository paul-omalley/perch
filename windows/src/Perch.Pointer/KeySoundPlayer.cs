using System.Text.Json;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer;

/// <summary>
/// Plays the sound of a keyboard as keys go down and up. A pack is a folder of recordings (<c>n-down.wav</c>, <c>n-up.wav</c>) with an index
/// (<c>packs.json</c>) in the KeyboardSounds folder next to the program. Each key always uses the same recording, panned toward its side of the
/// keyboard, and every sound is mixed into one output, so fast typing never cuts a sound short.
/// </summary>
internal sealed class KeySoundPlayer : IDisposable
{
    private sealed class Clip : ISampleProvider
    {
        private readonly float[] data; private readonly float gain; private int position;
        public Clip(float[] data, float gain) { this.data = data; this.gain = gain; WaveFormat = WaveFormat.CreateIeeeFloatWaveFormat(RATE, 1); }
        public WaveFormat WaveFormat { get; }
        public int Read(float[] buffer, int offset, int count)
        {
            var n = Math.Min(count, data.Length - position);
            for (var i = 0; i < n; i++) buffer[offset + i] = data[position + i] * gain;
            position += n;
            return n;
        }
    }

    private sealed record Loaded(string Name, KeyboardSoundPacks.Pack Pack, Dictionary<int, float[]> Down, Dictionary<int, float[]> Up);

    private const int RATE = 44100;
    private float[]? bellDown, bellUp;
    private bool bellTried;
    private readonly string root = Path.Combine(AppContext.BaseDirectory, "KeyboardSounds");
    private readonly Random random = new();
    private Dictionary<string, KeyboardSoundPacks.Pack>? index;
    private volatile Loaded? loaded;
    private string? loading;
    private WaveOutEvent? output;
    private MixingSampleProvider? mixer;

    private Dictionary<string, KeyboardSoundPacks.Pack> Index()
    {
        if (index != null) return index;
        try
        {
            var path = Path.Combine(root, "packs.json");
            index = File.Exists(path) ? ConfigJson.Deserialize<Dictionary<string, KeyboardSoundPacks.Pack>>(File.ReadAllText(path)) ?? new() : new();
        }
        catch (Exception e) { Log.Warn("Could not read the keyboard sound packs: " + e.Message); index = new(); }
        return index;
    }

    /// <summary>The typewriter bell Klack plays on Return: <c>ding-down.wav</c> and <c>ding-up.wav</c> at the root of the KeyboardSounds folder, shared by every pack. Loaded the first time it is wanted.</summary>
    private void LoadBell()
    {
        if (bellTried) return;
        bellTried = true;
        try { bellDown = Read(Path.Combine(root, "ding-down.wav")); bellUp = Read(Path.Combine(root, "ding-up.wav")); }
        catch (Exception e) { Log.Warn("Could not load the typewriter bell: " + e.Message); }
    }

    /// <summary>Whether the bell recordings are there (they are not in a build with no sound packs).</summary>
    public bool HasBell { get { LoadBell(); return bellDown != null; } }

    /// <summary>The packs that can be chosen, by name.</summary>
    public IReadOnlyList<string> PackNames => Index().Keys.OrderBy(k => k, StringComparer.OrdinalIgnoreCase).ToList();

    private static IReadOnlyList<string>? available;

    /// <summary>The packs that are installed, without starting any audio (for the settings page).</summary>
    public static IReadOnlyList<string> Available() => available ??= new KeySoundPlayer().PackNames;

    private static bool? bellAvailable;

    /// <summary>Whether the typewriter bell recordings are installed, without starting any audio (for the settings page).</summary>
    public static bool BellAvailable() => bellAvailable ??= new KeySoundPlayer().HasBell;

    /// <summary>Make a pack ready, loading its recordings in the background the first time. Cheap to call again with the same name.</summary>
    public void Use(string name)
    {
        if (loaded?.Name == name || loading == name || !Index().TryGetValue(name, out var pack)) return;
        loading = name;
        Task.Run(() =>
        {
            try
            {
                var folder = Path.Combine(root, name);
                var down = new Dictionary<int, float[]>(); var up = new Dictionary<int, float[]>();
                foreach (var n in pack.Keys)
                {
                    if (Read(Path.Combine(folder, $"{n}-down.wav")) is { } d) down[n] = d;
                    if (Read(Path.Combine(folder, $"{n}-up.wav")) is { } u) up[n] = u;
                }
                if (loading == name) { loaded = new Loaded(name, pack, down, up); }
            }
            catch (Exception e) { Log.Warn("Could not load the keyboard sound pack " + name + ": " + e.Message); }
            finally { if (loading == name) loading = null; }
        });
    }

    private static float[]? Read(string path)
    {
        if (!File.Exists(path)) return null;
        using var reader = new AudioFileReader(path);
        var samples = new List<float>((int)reader.Length / 4);
        var buffer = new float[4096];
        int n;
        while ((n = reader.Read(buffer, 0, buffer.Length)) > 0) samples.AddRange(buffer.Take(n));
        return reader.WaveFormat.Channels == 1 ? samples.ToArray() : Downmix(samples, reader.WaveFormat.Channels);
    }

    private static float[] Downmix(List<float> samples, int channels)
    {
        var mono = new float[samples.Count / channels];
        for (var i = 0; i < mono.Length; i++) { var sum = 0f; for (var c = 0; c < channels; c++) sum += samples[i * channels + c]; mono[i] = sum / channels; }
        return mono;
    }

    /// <summary>Start the audio output (when keyboard sounds are wanted) and stop it when they are not.</summary>
    public void SetRunning(bool on)
    {
        if (on) Start(); else Stop();
    }

    private void Start()
    {
        if (output != null) return;
        try
        {
            mixer = new MixingSampleProvider(WaveFormat.CreateIeeeFloatWaveFormat(RATE, 2)) { ReadFully = true };
            output = new WaveOutEvent { DesiredLatency = 60 };
            output.Init(mixer);
            output.Play();
        }
        catch (Exception e) { Log.Warn("Keyboard sounds could not start the audio output: " + e.Message); Stop(); }
    }

    private void Stop()
    {
        try { output?.Stop(); output?.Dispose(); } catch { }
        output = null; mixer = null;
    }

    /// <summary>Play one key going down or up.</summary>
    public void Play(int vk, bool down, double volume, double spread)
    {
        var m = mixer; var l = loaded;
        if (m == null || l == null) return;
        var number = KeyboardSoundPacks.Sound(vk, l.Pack);
        if (number is not { } n) return;
        if (!(down ? l.Down : l.Up).TryGetValue(n, out var data)) return;
        // A touch of difference each time, so a run of the same key does not sound like one recording on repeat.
        var gain = (float)(Math.Clamp(volume, 0, 1) * (0.88 + random.NextDouble() * 0.12) * (down ? 1 : 0.8));
        var panned = new PanningSampleProvider(new Clip(data, gain)) { Pan = (float)KeyboardSoundPacks.Pan(vk, spread) };
        m.AddMixerInput(panned);
    }

    /// <summary>Ring the bell for Return going down or up, in the middle of the stereo picture.</summary>
    public void PlayBell(bool down, double volume)
    {
        var m = mixer;
        LoadBell();
        var data = down ? bellDown : bellUp;
        if (m == null || data == null) return;
        var gain = (float)(Math.Clamp(volume, 0, 1) * (0.88 + random.NextDouble() * 0.12) * (down ? 1 : 0.8));
        m.AddMixerInput(new PanningSampleProvider(new Clip(data, gain)) { Pan = 0f });
    }

    public void Dispose() => Stop();
}
