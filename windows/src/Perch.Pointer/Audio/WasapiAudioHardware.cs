using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using NAudio.CoreAudioApi;
using NAudio.CoreAudioApi.Interfaces;
using Perch.Platform;
using Perch.Pointer.Core.Audio;

namespace Perch.Pointer.Audio;

/// <summary>
/// Windows WASAPI implementation of <see cref="IAudioHardware"/> using NAudio's <see cref="MMDeviceEnumerator"/>,
/// <see cref="IMMNotificationClient"/>, <see cref="AudioEndpointVolume"/> readback verification, <see cref="PolicyConfig"/>
/// default switching, and cfgmgr32 parent traversal to extract Elgato USB serial numbers.
/// </summary>
internal sealed class WasapiAudioHardware : IAudioHardware, IMMNotificationClient, IDisposable
{
    private readonly Action<Action> dispatch;
    private readonly MMDeviceEnumerator? enumerator;
    private readonly Dictionary<string, AudioEndpointVolume> watchedVolumes = new(StringComparer.Ordinal);
    private readonly Dictionary<string, AudioEndpointVolumeNotificationDelegate> volumeHandlers = new(StringComparer.Ordinal);
    private readonly List<MMDevice> watchedDevices = new();
    private readonly HashSet<AudioKey> ignoredKeys = new();
    private readonly Dictionary<string, string?> serialCache = new(StringComparer.Ordinal);
    private bool changePending;
    private bool disposed;

    public WasapiAudioHardware(Action<Action>? dispatch = null)
    {
        this.dispatch = dispatch ?? DefaultDispatch;
        try
        {
            enumerator = new MMDeviceEnumerator();
            enumerator.RegisterEndpointNotificationCallback(this);
            RefreshVolumeSubscriptions();
        }
        catch (Exception e)
        {
            Log.Warn("Audio: MMDeviceEnumerator unavailable: " + e.Message);
        }
    }

    public Action? OnChange { get; set; }

    private static void DefaultDispatch(Action work)
    {
        var d = Application.Current?.Dispatcher;
        if (d == null || d.CheckAccess()) work();
        else d.BeginInvoke(work);
    }

    public IReadOnlyList<AudioDevice> Devices()
    {
        if (enumerator == null || disposed) return Array.Empty<AudioDevice>();
        var list = new List<AudioDevice>();
        foreach (var flow in new[] { DataFlow.Render, DataFlow.Capture })
        {
            var scope = flow == DataFlow.Render ? AudioScope.Output : AudioScope.Input;
            try
            {
                var col = enumerator.EnumerateAudioEndPoints(flow, DeviceState.Active);
                foreach (var dev in col)
                {
                    using (dev)
                    {
                        try
                        {
                            var name = dev.FriendlyName ?? dev.ID;
                            if (WaveLinkMatch.IsVirtualWaveLinkEndpoint(name)) continue;
                            var serial = LookupElgatoSerial(dev);
                            var key = new AudioKey(dev.ID, scope);
                            var mute = ignoredKeys.Contains(key) ? MuteControl.Ignored : ProbeMuteControl(dev);
                            list.Add(new AudioDevice(
                                dev.ID,
                                name,
                                HasOutput: scope == AudioScope.Output,
                                HasInput: scope == AudioScope.Input,
                                OutputMute: scope == AudioScope.Output ? mute : MuteControl.None,
                                InputMute: scope == AudioScope.Input ? mute : MuteControl.None,
                                UsbSerial: serial));
                        }
                        catch (Exception) { }
                    }
                }
            }
            catch (Exception) { }
        }
        return list;
    }

    public string? DefaultUid(AudioScope scope)
    {
        if (enumerator == null || disposed) return null;
        var flow = scope == AudioScope.Output ? DataFlow.Render : DataFlow.Capture;
        try
        {
            using var dev = enumerator.GetDefaultAudioEndpoint(flow, Role.Multimedia);
            return dev.ID;
        }
        catch (Exception)
        {
            return null;
        }
    }

    public bool SetDefault(string uid, AudioScope scope)
    {
        if (disposed || string.IsNullOrEmpty(uid)) return false;
        return PolicyConfig.TrySetDefaultEndpoint(uid);
    }

    public AudioLevel Level(AudioKey key)
    {
        using var dev = OpenDevice(key.Uid);
        if (dev == null) return new AudioLevel(null, null);
        try
        {
            var ep = dev.AudioEndpointVolume;
            return new AudioLevel(ep.Mute, ep.MasterVolumeLevelScalar);
        }
        catch (Exception)
        {
            return new AudioLevel(null, null);
        }
    }

    public bool SetMuted(bool muted, AudioKey key)
    {
        using var dev = OpenDevice(key.Uid);
        if (dev == null) return false;
        try
        {
            var ep = dev.AudioEndpointVolume;
            ep.Mute = muted;
            var read = ep.Mute;
            if (!AudioWriteCheck.MuteStuck(muted, read))
            {
                ignoredKeys.Add(key);
                return false;
            }
            ignoredKeys.Remove(key);
            return true;
        }
        catch (Exception)
        {
            return false;
        }
    }

    public bool SetVolume(float volume, AudioKey key)
    {
        using var dev = OpenDevice(key.Uid);
        if (dev == null) return false;
        try
        {
            var ep = dev.AudioEndpointVolume;
            var before = ep.MasterVolumeLevelScalar;
            var clamped = Math.Clamp(volume, 0f, 1f);
            ep.MasterVolumeLevelScalar = clamped;
            var read = ep.MasterVolumeLevelScalar;
            if (!AudioWriteCheck.VolumeStuck(clamped, read, before))
            {
                ignoredKeys.Add(key);
                return false;
            }
            ignoredKeys.Remove(key);
            return true;
        }
        catch (Exception)
        {
            return false;
        }
    }

    private MMDevice? OpenDevice(string uid)
    {
        if (enumerator == null || disposed) return null;
        try { return enumerator.GetDevice(uid); }
        catch (Exception) { return null; }
    }

    private static MuteControl ProbeMuteControl(MMDevice dev)
    {
        try
        {
            _ = dev.AudioEndpointVolume.Mute;
            return MuteControl.Mute;
        }
        catch (Exception)
        {
            try
            {
                _ = dev.AudioEndpointVolume.MasterVolumeLevelScalar;
                return MuteControl.VolumeOnly;
            }
            catch (Exception)
            {
                return MuteControl.None;
            }
        }
    }

    private string? LookupElgatoSerial(MMDevice dev)
    {
        var id = dev.ID;
        if (serialCache.TryGetValue(id, out var cached)) return cached;
        string? serial = null;
        try
        {
            if (dev.Properties != null)
            {
                var key = new PropertyKey(new Guid("B3F8FA53-0004-438E-9003-51A46E139BFC"), 2);
                var raw = dev.Properties[key]?.Value as string;
                if (!string.IsNullOrEmpty(raw)) serial = FindElgatoSerialViaCfgMgr(raw);
            }
        }
        catch (Exception) { }
        serialCache[id] = serial;
        return serial;
    }

    private static string? FindElgatoSerialViaCfgMgr(string endpointInstanceId)
    {
        // Strip leading "{1}." adapter prefix when present in PKEY_Device_InstanceId / PKEY_DeviceInterface_FriendlyName.
        var instance = endpointInstanceId;
        var brace = instance.IndexOf('}');
        if (brace >= 0 && brace + 2 < instance.Length && instance[brace + 1] == '.')
            instance = instance[(brace + 2)..];

        if (CM_Locate_DevNodeW(out var devInst, instance, 0) != 0) return null;
        for (var depth = 0; depth < 6; depth++)
        {
            var sb = new StringBuilder(512);
            if (CM_Get_Device_IDW(devInst, sb, sb.Capacity, 0) == 0)
            {
                var serial = WaveLinkMatch.ExtractElgatoSerial(sb.ToString());
                if (serial != null) return serial;
            }
            if (CM_Get_Parent(out var parent, devInst, 0) != 0 || parent == 0) break;
            devInst = parent;
        }
        return null;
    }

    private void RefreshVolumeSubscriptions()
    {
        ClearVolumeSubscriptions();
        if (enumerator == null || disposed) return;
        foreach (var flow in new[] { DataFlow.Render, DataFlow.Capture })
        {
            try
            {
                var col = enumerator.EnumerateAudioEndPoints(flow, DeviceState.Active);
                foreach (var dev in col)
                {
                    try
                    {
                        var ep = dev.AudioEndpointVolume;
                        AudioEndpointVolumeNotificationDelegate handler = _ => QueueChanged();
                        ep.OnVolumeNotification += handler;
                        watchedDevices.Add(dev);
                        watchedVolumes[dev.ID] = ep;
                        volumeHandlers[dev.ID] = handler;
                    }
                    catch (Exception)
                    {
                        try { dev.Dispose(); } catch { }
                    }
                }
            }
            catch (Exception) { }
        }
    }

    private void ClearVolumeSubscriptions()
    {
        foreach (var (id, ep) in watchedVolumes)
        {
            try
            {
                if (volumeHandlers.TryGetValue(id, out var h)) ep.OnVolumeNotification -= h;
            }
            catch { }
        }
        watchedVolumes.Clear();
        volumeHandlers.Clear();
        foreach (var dev in watchedDevices)
        {
            try { dev.Dispose(); } catch { }
        }
        watchedDevices.Clear();
    }

    private void QueueChanged(bool refreshDevices = false)
    {
        if (disposed || changePending) return;
        changePending = true;
        dispatch(() =>
        {
            changePending = false;
            if (disposed) return;
            if (refreshDevices)
            {
                serialCache.Clear();
                RefreshVolumeSubscriptions();
            }
            OnChange?.Invoke();
        });
    }

    // ---- IMMNotificationClient
    public void OnDeviceStateChanged(string deviceId, DeviceState newState) => QueueChanged(refreshDevices: true);
    public void OnDeviceAdded(string pwstrDeviceId) => QueueChanged(refreshDevices: true);
    public void OnDeviceRemoved(string deviceId) => QueueChanged(refreshDevices: true);
    public void OnDefaultDeviceChanged(DataFlow flow, Role role, string defaultDeviceId) => QueueChanged();
    public void OnPropertyValueChanged(string pwstrDeviceId, PropertyKey key) => QueueChanged();

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        ClearVolumeSubscriptions();
        try { enumerator?.UnregisterEndpointNotificationCallback(this); } catch { }
        try { enumerator?.Dispose(); } catch { }
    }

    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
    private static extern int CM_Locate_DevNodeW(out uint pdnDevInst, string pDeviceID, uint ulFlags);

    [DllImport("cfgmgr32.dll")]
    private static extern int CM_Get_Parent(out uint pdnDevInst, uint dnDevInst, uint ulFlags);

    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
    private static extern int CM_Get_Device_IDW(uint dnDevInst, StringBuilder buffer, int bufferLen, uint ulFlags);
}
