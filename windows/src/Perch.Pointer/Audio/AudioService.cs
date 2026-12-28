using System.IO;
using System.Text;
using System.Windows;
using System.Windows.Threading;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Audio;

namespace Perch.Pointer.Audio;

/// <summary>
/// Hosts the audio switcher, persistent mute enforcer, and Wave Link client for the running app.
/// Main/UI thread only.
/// </summary>
public sealed class AudioService : IDisposable
{
    private readonly IPerchHost host;
    private readonly WasapiAudioHardware wasapi;
    private readonly WaveLinkClient waveLink;
    private readonly RoutedAudioHardware routed;
    private readonly AudioController controller;
    private AudioSettings applied;

    public event Action? Changed;

    public AudioService(IPerchHost host)
    {
        this.host = host;
        applied = PointerConfig.Audio(host.Config).Clone();
        wasapi = new WasapiAudioHardware();
        waveLink = new WaveLinkClient();
        routed = new RoutedAudioHardware(wasapi, waveLink);
        var stash = new FileAudioStash(Path.Combine(host.DataDir, "audio-stash.json"));
        controller = new AudioController(
            routed,
            stash,
            applied,
            SaveSettings,
            after: (delay, work) =>
            {
                var timer = new DispatcherTimer { Interval = delay };
                timer.Tick += (_, _) => { timer.Stop(); work(); };
                timer.Start();
            });
        var enforce = routed.OnChange;
        routed.OnChange = () =>
        {
            enforce?.Invoke();
            RaiseChanged();
        };
    }

    public void RefreshConfig(AppConfig config)
    {
        var next = PointerConfig.Audio(config);
        if (next.Equals(applied)) return;
        applied = next.Clone();
        controller.Apply(applied);
        Changed?.Invoke();
    }

    public AudioMenuModel MenuModel() => controller.MenuModel();

    public IReadOnlyList<AudioPageRow> DeviceRows() => controller.DeviceRows();

    public string ChooseDefault(string uid, AudioScope scope)
    {
        var text = controller.ChooseDefault(uid, scope);
        Overlay.FlashHud.Show(text);
        Changed?.Invoke();
        return text;
    }

    public string SetMuted(bool muted, string uid, AudioScope scope)
    {
        var text = controller.SetMuted(muted, uid, scope);
        Changed?.Invoke();
        return text;
    }

    public (bool Ok, string Message, System.Text.Json.Nodes.JsonNode? Value, string? Code) Command(string verb, string? device, string? scope) => controller.Command(verb, device, scope);
    public string? DefaultMic() => controller.DefaultInput;
    public bool? MicMuted(string uid) => controller.InputMuted(uid);
    public void EndHold() => controller.EndHold();
    public bool HoldMute(string uid, bool muted)
    {
        var ok = controller.HoldMute(uid, muted);
        Changed?.Invoke();
        return ok;
    }

    public static bool IsFailure(string text) => AudioController.IsFailure(text);

    private void SaveSettings(AudioSettings next)
    {
        applied = next.Clone();
        var copy = PointerConfig.Copy(host.Config);
        PointerConfig.UpdateAudio(copy, a =>
        {
            a.Enabled = next.Enabled;
            a.KeepMuted = next.KeepMuted;
            a.HiddenDevices = new List<string>(next.HiddenDevices);
            a.MutedOutputs = new List<string>(next.MutedOutputs);
            a.MutedInputs = new List<string>(next.MutedInputs);
        });
        host.UpdateConfig(copy);
        Changed?.Invoke();
    }

    private void RaiseChanged()
    {
        var d = Application.Current?.Dispatcher;
        if (d == null || d.CheckAccess()) Changed?.Invoke();
        else d.BeginInvoke(() => Changed?.Invoke());
    }

    /// <summary>Read-only diagnostic dump for --audio-check.</summary>
    public static string BuildDiagnosticReport(string version)
    {
        var sb = new StringBuilder();
        sb.AppendLine($"Perch for Windows {version} audio check");
        sb.AppendLine($"Date: {DateTimeOffset.Now:O}");
        using var hw = new WasapiAudioHardware();
        var devices = hw.Devices();
        var defOut = hw.DefaultUid(AudioScope.Output);
        var defIn = hw.DefaultUid(AudioScope.Input);
        sb.AppendLine($"Active non-virtual endpoints: {devices.Count}");
        foreach (var d in devices)
        {
            var isDef = (d.HasOutput && d.Uid == defOut) || (d.HasInput && d.Uid == defIn);
            var scope = d.HasOutput ? "output" : "input";
            var control = d.HasOutput ? d.OutputMute : d.InputMute;
            var level = hw.Level(new AudioKey(d.Uid, d.HasOutput ? AudioScope.Output : AudioScope.Input));
            sb.AppendLine($"- [{scope}]{(isDef ? " [default]" : "")} {d.Name}");
            sb.AppendLine($"  id={d.Uid} mute={control} levelMuted={level.Muted} volume={level.Volume:0.00} usbSerial={d.UsbSerial ?? "(none)"}");
        }
        return sb.ToString();
    }

    public void Dispose()
    {
        waveLink.Dispose();
        wasapi.Dispose();
    }
}
