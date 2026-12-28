using Perch.Pointer.Core.Audio;
using Xunit;

namespace Perch.Pointer.Tests;

public class AudioTests
{
    private sealed class FakeHardware : IAudioHardware
    {
        public List<AudioDevice> DeviceList = new();
        public Dictionary<AudioScope, string?> Defaults = new();
        public Dictionary<AudioKey, AudioLevel> Levels = new();
        public List<string> Writes = new();
        public bool RefuseMute;
        public Action? OnChange { get; set; }

        public IReadOnlyList<AudioDevice> Devices() => DeviceList.ToList();
        public string? DefaultUid(AudioScope scope) => Defaults.TryGetValue(scope, out var u) ? u : null;
        public bool SetDefault(string uid, AudioScope scope) { Defaults[scope] = uid; Writes.Add($"default:{scope}:{uid}"); return true; }
        public AudioLevel Level(AudioKey key) => Levels.TryGetValue(key, out var l) ? l : new AudioLevel(null, null);
        public bool SetMuted(bool muted, AudioKey key)
        {
            Writes.Add($"mute:{key.Uid}:{key.Scope}:{muted}");
            if (RefuseMute) return false;
            var cur = Level(key);
            Levels[key] = cur with { Muted = muted };
            return true;
        }
        public bool SetVolume(float volume, AudioKey key)
        {
            Writes.Add($"vol:{key.Uid}:{key.Scope}:{volume:0.##}");
            var cur = Level(key);
            Levels[key] = cur with { Volume = volume };
            return true;
        }
    }

    private sealed class FakeStash : IAudioStash
    {
        public Dictionary<AudioKey, float> Volumes = new();
        public Dictionary<string, string> Names = new();
        public HashSet<AudioKey> PendingReleases { get; set; } = new();
        public float? Volume(AudioKey key) => Volumes.TryGetValue(key, out var v) ? v : null;
        public void SetVolume(float? volume, AudioKey key) { if (volume is { } v) Volumes[key] = v; else Volumes.Remove(key); }
        public string? Name(string uid) => Names.TryGetValue(uid, out var n) ? n : null;
        public void SetName(string name, string uid) => Names[uid] = name;
    }

    private sealed class FakeWaveLink : IWaveLinkService
    {
        public bool IsReachable { get; set; }
        public List<WaveLinkInput> InputList = new();
        public IReadOnlyList<WaveLinkInput> Inputs => InputList;
        public bool WantsConnection { get; set; }
        public Action? OnChange { get; set; }
        public List<(bool Muted, string DeviceId, string InputId)> Writes = new();

        public bool SetMuted(bool muted, string deviceId, string inputId)
        {
            if (!IsReachable) return false;
            Writes.Add((muted, deviceId, inputId));
            var i = InputList.FindIndex(x => x.DeviceId == deviceId && x.InputId == inputId);
            if (i >= 0) InputList[i] = InputList[i] with { IsMuted = muted };
            return true;
        }
    }

    [Fact]
    public void AudioSettingsClampedDeduplicatesAndDropsEmpty()
    {
        var s = new AudioSettings(
            hiddenDevices: new() { "", "a", "b", "a" },
            mutedOutputs: new() { "out1", "", "out1" },
            mutedInputs: new() { "in1", "in2", "in1" });
        var c = s.Clamped();
        Assert.Equal(new[] { "a", "b" }, c.HiddenDevices);
        Assert.Equal(new[] { "out1" }, c.MutedOutputs);
        Assert.Equal(new[] { "in1", "in2" }, c.MutedInputs);
    }

    [Fact]
    public void StashCodingHandlesPipesInsideUids()
    {
        var key = new AudioKey("dev|with|pipe", AudioScope.Input);
        var encoded = AudioStashCoding.Encode(key);
        Assert.Equal("dev|with|pipe|input", encoded);
        Assert.Equal(key, AudioStashCoding.Decode(encoded));
        Assert.Null(AudioStashCoding.Decode("|input"));
        Assert.Null(AudioStashCoding.Decode("uid|unknown"));
    }

    [Fact]
    public void DefaultWriteAndElementChoiceFollowRules()
    {
        Assert.Equal(new[] { AudioDefaultWrite.Target.DefaultOutput, AudioDefaultWrite.Target.SystemOutput }, AudioDefaultWrite.Plan(AudioScope.Output, null));
        Assert.Equal(new[] { AudioDefaultWrite.Target.DefaultOutput }, AudioDefaultWrite.Plan(AudioScope.Output, false));
        Assert.Equal(new[] { AudioDefaultWrite.Target.DefaultInput }, AudioDefaultWrite.Plan(AudioScope.Input, true));
        Assert.True(AudioDefaultWrite.Succeeded(new Dictionary<AudioDefaultWrite.Target, bool>
        {
            [AudioDefaultWrite.Target.DefaultOutput] = true,
            [AudioDefaultWrite.Target.SystemOutput] = false,
        }));

        Assert.Equal(MuteControl.Mute, MuteControlExtensions.Resolve(AudioElementChoiceRules.Write(false, new[] { true, true }), AudioElementChoice.None, 2));
        Assert.Equal(MuteControl.None, MuteControlExtensions.Resolve(AudioElementChoice.Channels, AudioElementChoice.None, 6));
    }

    [Fact]
    public void WriteCheckVerifiesReadback()
    {
        Assert.True(AudioWriteCheck.MuteStuck(true, true));
        Assert.False(AudioWriteCheck.MuteStuck(true, false));
        Assert.True(AudioWriteCheck.MuteStuck(true, null));
        Assert.True(AudioWriteCheck.VolumeStuck(0f, 0.01f, 0.5f));
        Assert.True(AudioWriteCheck.VolumeStuck(0f, 0.25f, 0.5f));
        Assert.False(AudioWriteCheck.VolumeStuck(0f, 0.5f, 0.5f));
    }

    [Fact]
    public void EnforcementAndEchoGuardKeepListedDevicesMutedAndRestoreVolumeOnly()
    {
        var hw = new FakeHardware();
        var stash = new FakeStash();
        var now = new DateTimeOffset(2026, 12, 21, 10, 0, 0, TimeSpan.Zero);
        Action? deferred = null;
        hw.DeviceList.Add(new AudioDevice("spk", "Desk Speakers", true, false, MuteControl.Mute, MuteControl.None));
        hw.DeviceList.Add(new AudioDevice("mic", "USB Mic", false, true, MuteControl.None, MuteControl.VolumeOnly));
        hw.Levels[new AudioKey("spk", AudioScope.Output)] = new AudioLevel(false, 0.6f);
        hw.Levels[new AudioKey("mic", AudioScope.Input)] = new AudioLevel(null, 0.7f);

        var settings = new AudioSettings(true, true, new(), new() { "spk" }, new() { "mic" });
        var controller = new AudioController(hw, stash, settings, _ => { }, () => now, (_, work) => deferred = work);

        Assert.True(hw.Levels[new AudioKey("spk", AudioScope.Output)].Muted);
        Assert.Equal(0f, hw.Levels[new AudioKey("mic", AudioScope.Input)].Volume);
        Assert.Equal(0.7f, stash.Volume(new AudioKey("mic", AudioScope.Input)));

        // Within echo window: skipped, recheck scheduled.
        hw.Levels[new AudioKey("spk", AudioScope.Output)] = new AudioLevel(false, 0.6f);
        hw.Writes.Clear();
        hw.OnChange?.Invoke();
        Assert.Empty(hw.Writes);
        Assert.NotNull(deferred);

        // Past echo window: re-enforced.
        now = now.AddMilliseconds(500);
        deferred!();
        Assert.True(hw.Levels[new AudioKey("spk", AudioScope.Output)].Muted);

        // Release volume-only device restores saved volume.
        var text = controller.SetMuted(false, "mic", AudioScope.Input);
        Assert.Equal("Unmuted USB Mic", text);
        Assert.Equal(0.7f, hw.Levels[new AudioKey("mic", AudioScope.Input)].Volume);
        Assert.Null(stash.Volume(new AudioKey("mic", AudioScope.Input)));

        // Refused write reports failure.
        hw.Levels[new AudioKey("spk", AudioScope.Output)] = new AudioLevel(false, 0.6f);
        hw.RefuseMute = true;
        Assert.True(AudioController.IsFailure(controller.SetMuted(true, "spk", AudioScope.Output)));
    }

    [Fact]
    public void MenuModelHidesDevicesAndReportsHiddenDefault()
    {
        var devices = new[]
        {
            new AudioDevice("d1", "Speakers", true, false, MuteControl.Mute, MuteControl.None),
            new AudioDevice("d2", "Headphones", true, false, MuteControl.Mute, MuteControl.None),
            new AudioDevice("m1", "Mic", false, true, MuteControl.None, MuteControl.Mute),
        };
        var model = AudioMenuModel.Make(devices, "d1", "m1", new AudioSettings(true, true, new() { "d1" }, new(), new() { "m1" }));
        Assert.Single(model.Outputs);
        Assert.Equal("d2", model.Outputs[0].Uid);
        Assert.Equal("Speakers", model.HiddenDefaultOutput);
        Assert.Single(model.Inputs);
        Assert.True(model.Inputs[0].IsMuted);
    }

    [Fact]
    public void WaveLinkWireParsesAppliesChangesAndMatchesWindowsUsbSerial()
    {
        Assert.True(WaveLinkWire.IsWaveLinkApplicationInfo("""{"jsonrpc":"2.0","id":1,"result":{"appID":"EWL"}}"""));
        Assert.False(WaveLinkWire.IsWaveLinkApplicationInfo("""{"jsonrpc":"2.0","id":1,"result":{"appID":"OTHER"}}"""));

        var parsed = WaveLinkWire.ParseInputs("""
            {"jsonrpc":"2.0","id":2,"result":{"inputDevices":[
              {"id":"Wave XLR MK.2 ABC123","isWaveDevice":true,"inputs":[{"id":"mic1","isMuted":false}]},
              {"id":"Built-in Mic","isWaveDevice":false,"inputs":[{"id":"in0","isMuted":true}]}
            ]}}
            """);
        Assert.Equal(2, parsed.Count);

        var updated = WaveLinkWire.ApplyChange("""
            {"jsonrpc":"2.0","method":"inputDeviceChanged","params":{"id":"Wave XLR MK.2 ABC123","inputs":[{"id":"mic1","isMuted":true}]}}
            """, parsed);
        Assert.True(updated[0].IsMuted);

        Assert.Equal("ABC123", WaveLinkMatch.ExtractElgatoSerial(@"USB\VID_0FD9&PID_007D\ABC123"));
        Assert.Null(WaveLinkMatch.ExtractElgatoSerial(@"USB\VID_0FD9&PID_007D&MI_00\7&1234&0&0000"));
        Assert.False(WaveLinkMatch.LooksLikeWaveDevice("{0.0.1.00000000}.{id}", "Wave Link Stream", "ABC123"));
        Assert.True(WaveLinkMatch.LooksLikeWaveDevice("{0.0.1.00000000}.{id}", "Elgato Wave XLR", "ABC123"));

        var match = WaveLinkMatch.InputForUid("{0.0.1.00000000}.{id}", updated, "abc123");
        Assert.NotNull(match);
        Assert.Equal("Wave XLR MK.2 ABC123", match!.DeviceId);

        // RoutedAudioHardware routes Wave input mute to Wave Link when reachable and NeedsWaveLink when away.
        var hw = new FakeHardware();
        hw.DeviceList.Add(new AudioDevice("wave-ep", "Elgato Wave XLR", false, true, MuteControl.None, MuteControl.Ignored, "ABC123"));
        var wl = new FakeWaveLink();
        var routed = new RoutedAudioHardware(hw, wl);
        Assert.True(wl.WantsConnection);
        Assert.Equal(MuteControl.NeedsWaveLink, routed.Devices()[0].InputMute);
        Assert.False(routed.SetMuted(true, new AudioKey("wave-ep", AudioScope.Input)));

        wl.IsReachable = true;
        wl.InputList.AddRange(updated);
        Assert.Equal(MuteControl.Mute, routed.Devices()[0].InputMute);
        Assert.True(routed.SetMuted(true, new AudioKey("wave-ep", AudioScope.Input)));
        Assert.Single(wl.Writes);
    }

    [Fact]
    public void AutomationCommandsFindADeviceAndSayWhenTheyCannot()
    {
        var hw = new FakeHardware();
        hw.DeviceList.Add(new AudioDevice("m1", "USB Mic", false, true, MuteControl.None, MuteControl.Mute));
        hw.DeviceList.Add(new AudioDevice("m2", "Webcam Mic", false, true, MuteControl.None, MuteControl.Mute));
        hw.Defaults[AudioScope.Input] = "m1";
        hw.Levels[new AudioKey("m1", AudioScope.Input)] = new AudioLevel(false, null);
        var controller = new AudioController(hw, new FakeStash(), new AudioSettings(), _ => { });

        Assert.True(controller.Command("toggle-mute").Ok);
        Assert.True(controller.InputMuted("m1"));
        Assert.True(controller.Command("toggle-mute").Ok);
        Assert.False(controller.InputMuted("m1"));
        Assert.True(controller.Command("input", "webcam").Ok);
        Assert.Equal("m2", hw.Defaults[AudioScope.Input]);
        Assert.Equal("ambiguous", controller.Command("input", "mic").Code);
        Assert.Equal("not-found", controller.Command("mute", "nothing").Code);
        Assert.False(controller.Command("output").Ok);
        Assert.False(controller.Command("mute", scope: "sideways").Ok);
        Assert.Equal(2, controller.Command("list").Value!["devices"]!.AsArray().Count);
    }
}
