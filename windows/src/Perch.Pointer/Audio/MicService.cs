using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Hid;
using Perch.Platform.Native;
using Perch.Input;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Audio;
using Perch.Pointer.Overlay;

namespace Perch.Pointer.Audio;

/// <summary>
/// Push-to-talk and push-to-mute on the default microphone, from a held button or shortcut, and the MIC LIVE / MUTED pill.
/// UI thread only. While talk is held a marker file names the microphone, so a crash is put right (muted) at the next start.
/// </summary>
internal sealed class MicService : IDisposable
{
    private readonly AudioService audio;
    private readonly string marker;
    private readonly MicHold hold = new();
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly DispatcherTimer timer, keyPoll;
    private readonly HotKeySlot talkKey, muteKey;
    private string? mic;            // the microphone the holds are about: a change of default mid-hold does not move them
    private string? leftLive;       // from the marker, not yet muted
    private int recoveryTries = 20;
    private readonly Dictionary<string, int> heldKeys = new();
    private Window? pill;
    private TextBlock? pillText;
    private Border? pillBody;
    private bool pillWanted, disposed;
    private int ticks;
    private HashSet<string> devices;

    public MicService(AudioService audio, string dataDir)
    {
        this.audio = audio;
        marker = Path.Combine(dataDir, "mic-live.txt");
        try { if (File.Exists(marker)) leftLive = File.ReadAllText(marker).Trim(); }
        catch (Exception e) { Log.Warn("mic: could not read the marker: " + e.Message); }
        talkKey = new HotKeySlot(this, "talk key", MicHoldKind.Talk);
        muteKey = new HotKeySlot(this, "mute key", MicHoldKind.Mute);
        timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        timer.Tick += (_, _) => Tick();
        keyPoll = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(30) };
        keyPoll.Tick += (_, _) => PollKeys();
        SystemEvents.SessionSwitch += OnSession;
        SystemEvents.PowerModeChanged += OnPower;
        devices = HidWatcher.Instance.Snapshot.Select(h => h.Path).ToHashSet(StringComparer.OrdinalIgnoreCase);
        HidWatcher.Instance.Changed += OnDevices;
        HidWatcher.Instance.Start();
        if (leftLive != null) timer.Start();
    }

    public string? TalkShortcutProblem => talkKey.Problem;
    public string? MuteShortcutProblem => muteKey.Problem;

    public void Apply(AppConfig config)
    {
        var s = PointerConfig.Audio(config);
        talkKey.Configure(HotKeySpec.From(s.TalkKeyCode, s.TalkModifiers));
        muteKey.Configure(HotKeySpec.From(s.MuteKeyCode, s.MuteModifiers));
        pillWanted = s.MicPill;
        ShowPill();
    }

    public void Down(MicHoldKind kind, string holder)
    {
        if (disposed) return;
        if (!hold.Holding)
        {
            var now = audio.DefaultMic();
            if (now != mic) hold.Forget();
            mic = now;
        }
        if (mic == null) { Overlay.FlashHud.Show("No microphone to mute"); return; }
        Set(hold.Down(kind, holder, audio.MicMuted(mic) ?? true, clock.Elapsed.TotalSeconds));
        timer.Start();
    }

    public void Up(string holder) => Set(hold.Up(holder));

    /// <summary>The release will not come.</summary>
    public void Abort()
    {
        heldKeys.Clear();
        keyPoll.Stop();
        Set(hold.Abort());
    }

    private void Set(bool? muted)
    {
        if (muted is not { } m || mic == null) return;
        try
        {
            // The marker means "a held push-to-talk has this microphone live". Restoring one that was live before is not that.
            var talking = !m && hold.Holding;
            if (talking) File.WriteAllText(marker, mic);
            var ok = audio.HoldMute(mic, m);
            if (!hold.Holding) audio.EndHold();
            if (ok && !talking && File.Exists(marker) && File.ReadAllText(marker).Trim() == mic) { File.Delete(marker); leftLive = null; }
            if (!ok) Overlay.FlashHud.Show(m ? "Could not mute the microphone. It may still be live." : "Could not unmute the microphone", 4);
        }
        catch (Exception e) { Log.Error("mic: could not change the microphone", e); }
        ShowPill();
    }

    private void Tick()
    {
        Set(hold.Tick(clock.Elapsed.TotalSeconds));
        // Kept until it works (Wave Link may start late, the microphone may be unplugged): every tick at first, then every 5 seconds.
        if (leftLive != null && !hold.Holding && (recoveryTries-- > 0 || ++ticks % 10 == 0))
        {
            if (audio.HoldMute(leftLive, true)) { leftLive = null; try { File.Delete(marker); } catch { } }
        }
        ShowPill();
        if (!hold.Holding && leftLive == null && pill == null) timer.Stop();
    }

    private void PollKeys()
    {
        foreach (var (holder, vk) in heldKeys.ToList())
        {
            if ((GetAsyncKeyState(vk) & 0x8000) != 0) continue;
            heldKeys.Remove(holder);
            Up(holder);
        }
        if (heldKeys.Count == 0) keyPoll.Stop();
    }

    private void OnSession(object sender, SessionSwitchEventArgs e)
    {
        if (e.Reason is SessionSwitchReason.SessionLock or SessionSwitchReason.SessionLogoff or SessionSwitchReason.ConsoleDisconnect or SessionSwitchReason.RemoteDisconnect)
            Application.Current?.Dispatcher.BeginInvoke(Abort);
    }

    private void OnPower(object sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Suspend) Application.Current?.Dispatcher.Invoke(Abort);
    }

    /// <summary>A device went away: if a button is held, its release may have gone with it.</summary>
    private void OnDevices(IReadOnlyList<HidInfo> list) => Application.Current?.Dispatcher.BeginInvoke(() =>
    {
        var now = list.Select(h => h.Path).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var lost = devices.Any(p => !now.Contains(p));
        devices = now;
        if (lost && hold.Holding) Abort();
    });

    private void ShowPill()
    {
        if (!pillWanted || disposed)
        {
            pill?.Close();
            pill = null;
            return;
        }
        if (pill == null)
        {
            pillText = new TextBlock { Foreground = Brushes.White, FontSize = 14, FontWeight = FontWeights.Bold };
            pillBody = new Border { CornerRadius = new CornerRadius(14), Padding = new Thickness(12, 5, 12, 6), Child = pillText };
            pill = new Window
            {
                WindowStyle = WindowStyle.None, AllowsTransparency = true, Background = Brushes.Transparent, ShowInTaskbar = false, Topmost = true,
                ShowActivated = false, SizeToContent = SizeToContent.WidthAndHeight, Content = pillBody,
            };
            pill.SizeChanged += (_, _) => Place();
            pill.Show();
            var hwnd = new WindowInteropHelper(pill).Handle;
            PointerNative.SetWindowLong(hwnd, PointerNative.GWL_EXSTYLE, PointerNative.GetWindowLong(hwnd, PointerNative.GWL_EXSTYLE)
                | PointerNative.WS_EX_TOOLWINDOW | PointerNative.WS_EX_TRANSPARENT | PointerNative.WS_EX_NOACTIVATE);
            PointerNative.SetWindowDisplayAffinity(hwnd, PointerNative.WDA_EXCLUDEFROMCAPTURE);
            timer.Start();
        }
        // What the microphone itself reports, not what Perch asked for.
        var uid = hold.Holding ? mic : audio.DefaultMic();
        var muted = uid == null ? null : audio.MicMuted(uid);
        pillText!.Text = muted switch { true => "MUTED", false => "MIC LIVE", _ => "NO MIC" };
        pillBody!.Background = new SolidColorBrush(muted == false ? Color.FromRgb(0xD3, 0x2F, 0x2F) : Color.FromRgb(0x45, 0x4A, 0x52));
        Place();
    }

    private void Place()
    {
        if (pill == null) return;
        var area = SystemParameters.WorkArea;
        pill.Left = area.Right - pill.ActualWidth - 16;
        pill.Top = area.Top + 16;
    }

    public void Dispose()
    {
        if (disposed) return;
        Abort();
        disposed = true;
        SystemEvents.SessionSwitch -= OnSession;
        SystemEvents.PowerModeChanged -= OnPower;
        HidWatcher.Instance.Changed -= OnDevices;
        timer.Stop();
        talkKey.Dispose();
        muteKey.Dispose();
        pill?.Close();
        pill = null;
    }

    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);

    /// <summary>A held global shortcut: Windows reports only the press, so the key is then watched until it comes up.</summary>
    private sealed class HotKeySlot : IDisposable
    {
        private readonly GlobalHotKey key = new();
        private HotKeySpec? wanted;
        public string? Problem { get; private set; }

        public HotKeySlot(MicService owner, string holder, MicHoldKind kind)
        {
            key.Pressed += () =>
            {
                if (wanted == null || owner.heldKeys.ContainsKey(holder)) return;
                owner.heldKeys[holder] = wanted.Value.Vk;
                owner.Down(kind, holder);
                owner.keyPoll.Start();
            };
        }

        public void Configure(HotKeySpec? spec)
        {
            if (Equals(spec, wanted)) return;
            wanted = spec;
            key.Unregister();
            Problem = spec != null && !key.Register(spec.Value.Modifiers, spec.Value.Vk) ? "Another program or Perch tool has this shortcut." : null;
        }

        public void Dispose() => key.Dispose();
    }
}
