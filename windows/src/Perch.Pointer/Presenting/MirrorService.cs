using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>
/// Mirror: your camera as a small window that floats over everything, for checking how you look before a call or putting yourself in a recording.
/// It has the cursor ring's shapes, can be flipped like a mirror, fades out of the way while the pointer is over it, and can be dragged anywhere.
/// Whether it is showing is not saved. The camera is only on while the window is showing, and nothing is recorded or saved.
/// </summary>
internal sealed class MirrorService : IDisposable
{
    private readonly Dispatcher ui;
    private readonly Func<IReadOnlyList<MonitorInfo>> monitors;
    private MirrorSettings settings = new();
    private MirrorWindow? window;
    private ICameraSource? camera;
    private int frameQueued;
    private int generation;

    public bool IsOn { get; private set; }
    public string? Message { get; private set; }
    public IReadOnlyList<CameraInfo> Cameras { get; private set; } = Array.Empty<CameraInfo>();

    // What each camera makes, learned when it is opened (reading the formats needs the camera on) and kept on disk, so the Quality and Frame rate pickers can list what the camera
    // supports. The usual camera is kept under "".
    private readonly Dictionary<string, IReadOnlyList<CameraFormat>> knownFormats = LoadFormats();
    private static string FormatsFile => System.IO.Path.Combine(Paths.DataDir, "camera-formats.json");
    private static string KeyOf(string? cameraId) => string.IsNullOrWhiteSpace(cameraId) ? "" : cameraId;

    /// <summary>The formats the chosen camera makes, once it has been opened (now or on an earlier run); null until then, and the pickers offer Automatic only.</summary>
    public IReadOnlyList<CameraFormat>? FormatsOfChosenCamera => knownFormats.TryGetValue(KeyOf(settings.CameraID), out var f) && f.Count > 0 ? f : null;

    /// <summary>What Mirror is using now, in plain words ("Using 1080p at 30 fps", "This camera has no 4K: using 1080p at 30 fps"); null while Mirror is off.</summary>
    public string? QualityDescription { get; private set; }

    private static Dictionary<string, IReadOnlyList<CameraFormat>> LoadFormats()
    {
        try { return File.Exists(FormatsFile) ? CameraFormatCache.Decode(File.ReadAllText(FormatsFile)) : new(); }
        catch (Exception e) { Log.Warn("Could not read the saved camera formats: " + e.Message); return new(); }
    }

    private void RememberFormats(string? cameraId, IReadOnlyList<CameraFormat> formats)
    {
        var key = KeyOf(cameraId);
        if (formats.Count == 0 || (knownFormats.TryGetValue(key, out var old) && old.SequenceEqual(formats))) return;
        knownFormats[key] = formats;
        try
        {
            Directory.CreateDirectory(Paths.DataDir);
            File.WriteAllText(FormatsFile, CameraFormatCache.Encode(knownFormats));
        }
        catch (Exception e) { Log.Warn("Could not save the camera formats: " + e.Message); }
    }
    public event Action? Changed;
    /// <summary>Raised with something to tell the user (the camera is off in Windows' privacy settings, none was found).</summary>
    public event Action<string>? Said;

    public MirrorService(Dispatcher ui, Func<IReadOnlyList<MonitorInfo>> monitors) { this.ui = ui; this.monitors = monitors; }

    public RectD? Bounds => IsOn ? window?.ScreenBounds : null;

    public void Apply(MirrorSettings s)
    {
        var old = settings;
        settings = s.Clamped();
        if (!IsOn || window == null) return;
        if (old.CameraID != settings.CameraID || old.Quality != settings.Quality || old.FrameRate != settings.FrameRate) StartCamera();     // a new camera or quality is applied at once, while it is on
        var moved = old.Position != settings.Position || old.Screens != settings.Screens || old.Size != settings.Size || old.Aspect != settings.Aspect;
        window.Configure(settings, moved, TargetMonitor());
    }

    private MonitorInfo TargetMonitor()
    {
        var list = monitors();
        if (list.Count == 0) return new MonitorInfo(0, 0, 1920, 1080, 1, true);
        if (settings.Screens == KeystrokeScreens.Pointer)
        {
            var (x, y) = PointerNative.Cursor();
            foreach (var m in list) if (x >= m.X && x < m.X + m.Width && y >= m.Y && y < m.Y + m.Height) return m;
        }
        return list.FirstOrDefault(m => m.Primary) is { Width: > 0 } p ? p : list[0];
    }

    /// <summary>Look for cameras (the page asks when it opens).</summary>
    public async void RefreshCameras()
    {
        try
        {
            var factory = PointerFeature.CameraFactory;
            if (factory == null) return;
            await using var probe = factory();
            var found = await probe.ListAsync();
            await ui.InvokeAsync(() => { Cameras = found; Changed?.Invoke(); });
        }
        catch (Exception e) { Log.Warn("Could not list the cameras: " + e.Message); }
    }

    public void Toggle() { if (IsOn) Hide(); else Show(); }

    public void Show()
    {
        if (IsOn) return;
        if (PointerFeature.CameraFactory == null) { Say("This build of Perch cannot use the camera"); return; }
        IsOn = true; Message = null;
        try
        {
            window = new MirrorWindow();
            window.Configure(settings, true, TargetMonitor());
        }
        catch (Exception e)
        {
            Log.Error("Mirror could not open its window", e);
            IsOn = false; window = null;
            Say("The Mirror could not open: " + e.Message);
            return;
        }
        StartCamera();
        Log.Info("Mirror on");
        Changed?.Invoke();
    }

    public void Hide()
    {
        if (!IsOn) return;
        IsOn = false;
        generation++;
        QualityDescription = null;
        StopCamera();
        try { window?.Close(); } catch (Exception e) { Log.Warn("Could not close the Mirror: " + e.Message); }
        window = null;
        Log.Info("Mirror off");
        Changed?.Invoke();
    }

    private void Say(string text)
    {
        Message = text;
        Said?.Invoke(text);
        Changed?.Invoke();
    }

    private void StopCamera()
    {
        var old = camera;
        camera = null;
        if (old == null) return;
        _ = Task.Run(async () => { try { await old.StopAsync(); await old.DisposeAsync(); } catch (Exception e) { Log.Warn("Could not stop the camera: " + e.Message); } });
    }

    /// <summary>(Re)start the camera the settings name, or the usual one.</summary>
    private void StartCamera()
    {
        StopCamera();
        var factory = PointerFeature.CameraFactory;
        if (factory == null) return;
        var mine = ++generation;
        var source = factory();
        camera = source;
        var id = string.IsNullOrWhiteSpace(settings.CameraID) ? null : settings.CameraID;
        var request = new CameraRequest(settings.Quality, settings.FrameRate);
        QualityDescription = null;
        _ = Task.Run(async () =>
        {
            try
            {
                var info = await source.StartAsync(id, request, frame =>
                {
                    if (mine != generation) return;
                    if (!PictureAdjust.IsNeutral(settings.Brightness, settings.Contrast, settings.Saturation))
                        PictureAdjust.Apply(frame.Pixels, frame.Stride * frame.Height, settings.Brightness, settings.Contrast, settings.Saturation);
                    // One picture waiting for the screen at a time: if it is busy, this one is dropped rather than queued.
                    if (Interlocked.Exchange(ref frameQueued, 1) == 1) return;
                    var copy = frame with { Pixels = (byte[])frame.Pixels.Clone() };      // the camera reuses its array for the next picture
                    try
                    {
                        ui.BeginInvoke(DispatcherPriority.Render, new Action(() =>
                        {
                            try { if (mine == generation) window?.Show(copy); }
                            finally { Interlocked.Exchange(ref frameQueued, 0); }
                        }));
                    }
                    catch { Interlocked.Exchange(ref frameQueued, 0); }
                });
                await ui.InvokeAsync(() =>
                {
                    if (mine != generation) return;
                    RememberFormats(id, info.Formats);
                    QualityDescription = info.Pick?.Description;
                    Changed?.Invoke();
                });
            }
            catch (CameraAccessDeniedException e)
            {
                Log.Warn("Mirror: camera access denied: " + e.Message);
                await ui.InvokeAsync(() => { if (mine == generation) { Hide(); Say("Camera access is off for Perch: turn on Settings > Privacy & security > Camera, and let desktop apps use the camera"); } });
            }
            catch (Exception e)
            {
                Log.Warn("Mirror: the camera would not start: " + e.Message);
                await ui.InvokeAsync(() => { if (mine == generation) { Hide(); Say("No camera could be opened: " + e.Message); } });
            }
        });
    }

    public void Dispose() { Hide(); }
}
