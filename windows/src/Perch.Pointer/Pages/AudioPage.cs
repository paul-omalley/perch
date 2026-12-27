using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Audio;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Audio settings page: Output and Input switching in the tray panel, keep muted devices muted,
/// per-device visibility and mute toggles, and remembered disconnected devices.
/// </summary>
internal sealed class AudioPage : PresentingPageBase
{
    private AudioSettings local = new();
    private string? notice;
    private DispatcherTimer? pollTimer;
    private IReadOnlyList<AudioPageRow> lastRows = Array.Empty<AudioPageRow>();

    public override string Id => "pointer.shared.audio";
    public override string Title => "Audio";
    public override SymbolRegular Icon => SymbolRegular.Speaker224;
    public override int Order => 34;
    protected override string Detail => "Switch speakers and microphones from the tray panel, hide devices you never use, and keep a device muted.";

    protected override void Watch(Action changed, out Action stop)
    {
        PointerFeature.AudioChanged += changed;
        pollTimer?.Stop();
        pollTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        pollTimer.Tick += (_, _) =>
        {
            var next = PointerFeature.AudioRows();
            if (!next.SequenceEqual(lastRows))
            {
                lastRows = next;
                changed();
            }
        };
        pollTimer.Start();
        stop = () =>
        {
            PointerFeature.AudioChanged -= changed;
            pollTimer?.Stop();
            pollTimer = null;
        };
    }

    public override void Closed()
    {
        pollTimer?.Stop();
        pollTimer = null;
        base.Closed();
    }

    private void W(Action<AudioSettings> change, bool rebuild = false)
    {
        change(local);
        Edit(c => PointerConfig.UpdateAudio(c, change));
        if (rebuild) Rebuild();
    }

    protected override IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.Audio(Host.Config);
        var s = local;

        if (!PointerFeature.AudioAvailable)
        {
            yield return Ui.Notice("Perch's audio switcher is not running right now. Restart Perch and open this page again.", StatusTone.Info);
            yield break;
        }

        if (notice != null)
            yield return Ui.Notice(notice, StatusTone.Warning);

        yield return Ui.Section(null, StatusLine(s),
            Ui.ToggleRow("Show Output and Input in the tray panel", null, s.Enabled, v => W(a => a.Enabled = v, rebuild: true)).Anchor("audio.enabled"),
            EnableIf(Ui.ToggleRow("Keep muted devices muted", null, s.KeepMuted, v => W(a => a.KeepMuted = v, rebuild: true)).Anchor("audio.keepMuted"), s.Enabled));

        yield return Ui.Section("Push-to-talk and push-to-mute", "Bind them to a button on the Buttons page, or hold a shortcut. A lost release leaves the microphone muted.",
            Ui.ToggleRow("Show the MIC LIVE / MUTED pill", "A corner pill showing what the microphone reports. Screen shares do not include it.", s.MicPill, v => W(a => a.MicPill = v)).Anchor("audio.micPill"),
            Ui.Row("Push-to-talk shortcut", PointerFeature.TalkShortcutProblem, new ShortcutRecorder(s.TalkKeyCode, s.TalkModifiers, (c, m) => W(a => { a.TalkKeyCode = c; a.TalkModifiers = m.ToList(); }, rebuild: true))),
            Ui.Row("Push-to-mute shortcut", PointerFeature.MuteShortcutProblem, new ShortcutRecorder(s.MuteKeyCode, s.MuteModifiers, (c, m) => W(a => { a.MuteKeyCode = c; a.MuteModifiers = m.ToList(); }, rebuild: true))));

        var rows = PointerFeature.AudioRows();
        lastRows = rows;
        var connected = rows.Where(r => r.Connected).ToList();
        var remembered = rows.Where(r => !r.Connected).ToList();

        if (connected.Count == 0)
        {
            yield return Ui.Section("Devices", null,
                Ui.Caption("No audio devices found. Plug in or switch on a speaker, headphones or microphone to see it here.").Anchor("audio.show"));
        }
        else
        {
            for (var i = 0; i < connected.Count; i++)
                yield return BuildDeviceSection(connected[i], first: i == 0);
        }

        if (remembered.Count > 0)
        {
            var items = remembered.Select(BuildRememberedRow).ToArray();
            yield return Ui.Section("Remembered",
                "These devices are not connected. Perch keeps their settings so they are muted or hidden again when they come back. Forget one to clear it.",
                items);
        }
    }

    private static FrameworkElement EnableIf(FrameworkElement el, bool enabled)
    {
        el.IsEnabled = enabled;
        el.Opacity = enabled ? 1.0 : 0.55;
        return el;
    }

    private FrameworkElement BuildDeviceSection(AudioPageRow row, bool first)
    {
        var items = new List<UIElement>();
        var showRow = Ui.ToggleRow(
            "Show in menu",
            row.IsHidden ? "Hidden from the tray panel. If it is the device in use, the panel still says so." : null,
            !row.IsHidden,
            show => SetHidden(!show, row.Uid));
        if (first) showRow.Anchor("audio.show");
        items.Add(showRow);

        if (row.HasOutput) items.Add(BuildMuteRow(row, AudioScope.Output));
        if (row.HasInput) items.Add(BuildMuteRow(row, AudioScope.Input));
        return Ui.Section(row.Name, null, items.ToArray());
    }

    private FrameworkElement BuildMuteRow(AudioPageRow row, AudioScope scope)
    {
        var control = scope == AudioScope.Output ? row.OutputMute : row.InputMute;
        var muted = scope == AudioScope.Output ? row.IsMutedOutput : row.IsMutedInput;
        var title = scope == AudioScope.Output ? "Mute output" : "Mute input";
        var note = control == MuteControl.VolumeOnly ? "Muting sets the volume to 0" : control.UnavailableReason();
        var toggleRow = Ui.ToggleRow(title, note, muted, on => SetMuted(on, row, scope));
        return EnableIf(toggleRow, control.CanSilence() || muted);
    }

    private FrameworkElement BuildRememberedRow(AudioPageRow row)
    {
        var parts = new List<string>();
        if (row.IsMutedOutput) parts.Add("Output muted");
        if (row.IsMutedInput) parts.Add("Input muted");
        if (row.IsHidden) parts.Add("Hidden from the menu");
        var summary = parts.Count == 0 ? "Not connected" : string.Join(", ", parts);
        return Ui.Row(row.Name, summary, Ui.ButtonFor("Forget", () => Forget(row)));
    }

    private void SetHidden(bool hidden, string uid)
    {
        W(a =>
        {
            var list = a.Clamped().HiddenDevices.ToList();
            if (hidden) { if (!list.Contains(uid, StringComparer.Ordinal)) list.Add(uid); }
            else list.RemoveAll(u => u == uid);
            a.HiddenDevices = list;
        }, rebuild: true);
    }

    private void SetMuted(bool muted, AudioPageRow row, AudioScope scope)
    {
        var text = PointerFeature.SetAudioMuted(muted, row.Uid, scope);
        if (Perch.Pointer.Audio.AudioService.IsFailure(text))
        {
            var now = PointerFeature.AudioRows().FirstOrDefault(r => r.Uid == row.Uid);
            var reason = (scope == AudioScope.Output ? now?.OutputMute : now?.InputMute)?.UnavailableReason();
            notice = muted && reason != null
                ? $"Perch could not mute {row.Name}. {reason}."
                : $"Perch could not {(muted ? "mute" : "unmute")} {row.Name}. Check it is connected, then try again.";
        }
        else
        {
            notice = null;
        }
        Rebuild();
    }

    private void Forget(AudioPageRow row)
    {
        if (row.IsMutedOutput) PointerFeature.SetAudioMuted(false, row.Uid, AudioScope.Output);
        if (row.IsMutedInput) PointerFeature.SetAudioMuted(false, row.Uid, AudioScope.Input);
        if (row.IsHidden) SetHidden(false, row.Uid);
        notice = null;
        Rebuild();
    }

    private static string StatusLine(AudioSettings s)
    {
        if (!s.Enabled)
            return "Off. The tray panel shows no Output or Input page and Perch keeps nothing muted. Your choices below are kept.";
        if (!s.KeepMuted)
            return "A device you mute here is muted now, but Perch will not mute it again if Windows or an app unmutes it.";
        return "A device you mute here stays muted: when you unplug headphones and Windows falls back to speakers, or an app unmutes it, Perch mutes it again.";
    }
}
