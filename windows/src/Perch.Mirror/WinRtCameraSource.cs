using System.Runtime.InteropServices.WindowsRuntime;
using Perch.Platform;
using Perch.Pointer.Presenting;
using Windows.Devices.Enumeration;
using Windows.Graphics.Imaging;
using Windows.Media.Capture;
using Windows.Media.Capture.Frames;
using Windows.Media.MediaProperties;

namespace Perch.Mirror;

/// <summary>
/// Mirror's camera, from the Windows camera API (MediaCapture and a frame reader). It asks for pictures as 4 bytes a pixel and hands each one to the
/// Mirror; nothing is recorded or saved. Windows turns the camera light on only while this is running.
/// </summary>
public sealed class WinRtCameraSource : ICameraSource
{
    private MediaCapture? capture;
    private MediaFrameReader? reader;
    private Action<CameraFrame>? sink;
    private byte[] buffer = Array.Empty<byte>();
    private int busy;

    /// <summary>Plug this into the Pointer feature (call once, before it starts).</summary>
    public static void Install() => Perch.Pointer.PointerFeature.CameraFactory = () => new WinRtCameraSource();

    public async Task<IReadOnlyList<CameraInfo>> ListAsync()
    {
        var found = await DeviceInformation.FindAllAsync(DeviceClass.VideoCapture);
        return found.Select(d => new CameraInfo(d.Id, d.Name)).ToList();
    }

    public async Task StartAsync(string? cameraId, Action<CameraFrame> onFrame)
    {
        await StopAsync();
        sink = onFrame;
        var mc = new MediaCapture();
        try
        {
            var settings = new MediaCaptureInitializationSettings
            {
                StreamingCaptureMode = StreamingCaptureMode.Video,
                SharingMode = MediaCaptureSharingMode.SharedReadOnly,
                MemoryPreference = MediaCaptureMemoryPreference.Cpu,
            };
            if (!string.IsNullOrEmpty(cameraId)) settings.VideoDeviceId = cameraId;
            await mc.InitializeAsync(settings);
        }
        catch (UnauthorizedAccessException e)
        {
            mc.Dispose();
            throw new CameraAccessDeniedException("Windows does not let Perch use the camera", e);
        }
        catch
        {
            mc.Dispose();
            throw;
        }
        capture = mc;

        var source = mc.FrameSources.Values.FirstOrDefault(s => s.Info.SourceKind == MediaFrameSourceKind.Color && s.Info.MediaStreamType == MediaStreamType.VideoRecord)
                     ?? mc.FrameSources.Values.FirstOrDefault(s => s.Info.SourceKind == MediaFrameSourceKind.Color)
                     ?? throw new InvalidOperationException("The camera has no colour picture");
        // About 720p at a smooth rate is plenty for a small window (and keeps the work down).
        var best = source.SupportedFormats
            .Where(f => f.VideoFormat.Width <= 1920 && f.VideoFormat.Width > f.VideoFormat.Height && f.FrameRate.Denominator > 0)   // landscape only: a camera with portrait formats (the Insta360 Link) must not be flipped
            .OrderBy(f => Math.Abs((int)f.VideoFormat.Height - 720))
            .ThenByDescending(f => (double)f.FrameRate.Numerator / f.FrameRate.Denominator)
            .FirstOrDefault();
        if (best != null)
        {
            try { await source.SetFormatAsync(best); } catch (Exception e) { Log.Info("Mirror: could not choose a camera format: " + e.Message); }
        }
        reader = await mc.CreateFrameReaderAsync(source, MediaEncodingSubtypes.Bgra8);
        reader.AcquisitionMode = MediaFrameReaderAcquisitionMode.Realtime;
        reader.FrameArrived += OnFrame;
        var status = await reader.StartAsync();
        if (status != MediaFrameReaderStartStatus.Success)
        {
            await StopAsync();
            throw status == MediaFrameReaderStartStatus.ExclusiveControlNotAvailable
                ? new InvalidOperationException("Another app has the camera to itself")
                : new InvalidOperationException("The camera would not start (" + status + ")");
        }
    }

    private void OnFrame(MediaFrameReader sender, MediaFrameArrivedEventArgs args)
    {
        if (Interlocked.Exchange(ref busy, 1) == 1) return;
        try
        {
            using var frame = sender.TryAcquireLatestFrame();
            var bitmap = frame?.VideoMediaFrame?.SoftwareBitmap;
            if (bitmap == null) return;
            var converted = bitmap;
            try
            {
                if (bitmap.BitmapPixelFormat != BitmapPixelFormat.Bgra8 || bitmap.BitmapAlphaMode != BitmapAlphaMode.Premultiplied)
                    converted = SoftwareBitmap.Convert(bitmap, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
                var w = converted.PixelWidth; var h = converted.PixelHeight;
                var length = w * h * 4;
                if (buffer.Length != length) buffer = new byte[length];
                converted.CopyToBuffer(buffer.AsBuffer());
                sink?.Invoke(new CameraFrame(w, h, w * 4, buffer));
            }
            finally
            {
                if (!ReferenceEquals(converted, bitmap)) converted.Dispose();
            }
        }
        catch (Exception e) { Log.Info("Mirror: a camera picture was skipped: " + e.Message); }
        finally { Interlocked.Exchange(ref busy, 0); }
    }

    public async Task StopAsync()
    {
        sink = null;
        var r = reader; var c = capture;
        reader = null; capture = null;
        try
        {
            if (r != null) { r.FrameArrived -= OnFrame; await r.StopAsync(); r.Dispose(); }
        }
        catch (Exception e) { Log.Info("Mirror: the camera reader would not stop cleanly: " + e.Message); }
        try { c?.Dispose(); } catch (Exception e) { Log.Info("Mirror: the camera would not close cleanly: " + e.Message); }
    }

    public async ValueTask DisposeAsync() => await StopAsync();
}
