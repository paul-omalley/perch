using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using Perch.Platform;
using Perch.Pointer.Core;
using Perch.Pointer.Presenting;
using Windows.Devices.Enumeration;
using Windows.Graphics.Imaging;
using Windows.Media.Capture;
using Windows.Media.Capture.Frames;
using Windows.Media.MediaProperties;

namespace Perch.Mirror;

/// <summary>
/// Mirror's camera, from the Windows camera API (MediaCapture and a frame reader). Each picture is checked for what it really is (a camera or driver can
/// say BGRA and send NV12 or YUY2) and handed to the Mirror as 4 bytes a pixel; nothing is recorded or saved. Windows turns the camera light on only while
/// this is running.
/// </summary>
public sealed class WinRtCameraSource : ICameraSource
{
    private MediaCapture? capture;
    private MediaFrameReader? reader;
    private Action<CameraFrame>? sink;
    private byte[] buffer = Array.Empty<byte>();
    private int busy;
    private string sourceDescription = "";
    private string requestedSubtype = "";
    private string lastLogged = "";
    private int logged;
    private int skipped;

    [ComImport, Guid("5B0D3235-4DBA-4D44-865E-8F1D0E4FD04D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private unsafe interface IMemoryBufferByteAccess { void GetBuffer(out byte* buffer, out uint capacity); }

    /// <summary>Plug this into the Pointer feature (call once, before it starts).</summary>
    public static void Install() => Perch.Pointer.PointerFeature.CameraFactory = () => new WinRtCameraSource();

    public async Task<IReadOnlyList<CameraInfo>> ListAsync()
    {
        var found = await DeviceInformation.FindAllAsync(DeviceClass.VideoCapture);
        return found.Select(d => new CameraInfo(d.Id, d.Name)).ToList();
    }

    public async Task<CameraStartInfo> StartAsync(string? cameraId, CameraRequest request, Action<CameraFrame> onFrame)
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
        // The camera's formats go to the picker, and the nearest to what was asked for is chosen (CameraFormatChoice: landscape only, so a camera with portrait formats, the Insta360 Link, is never flipped).
        // Automatic is about 720p at the best rate, which is plenty for a small window and keeps the work down.
        var supported = source.SupportedFormats.ToList();
        var formats = supported
            .Where(f => f.VideoFormat != null && f.FrameRate.Denominator > 0)
            .Select(f => new CameraFormat((int)f.VideoFormat.Width, (int)f.VideoFormat.Height, (double)f.FrameRate.Numerator / f.FrameRate.Denominator, f.Subtype ?? ""))
            .Distinct()
            .ToList();
        var pick = CameraFormatChoice.Pick(formats, request.Quality, request.FrameRate);
        if (pick != null)
        {
            var best = supported.FirstOrDefault(f => f.VideoFormat != null && f.FrameRate.Denominator > 0
                && (int)f.VideoFormat.Width == pick.Format.Width && (int)f.VideoFormat.Height == pick.Format.Height
                && Math.Abs((double)f.FrameRate.Numerator / f.FrameRate.Denominator - pick.Format.FrameRate) < 0.001
                && string.Equals(f.Subtype ?? "", pick.Format.Subtype, StringComparison.Ordinal));
            if (best != null)
            {
                try { await source.SetFormatAsync(best); } catch (Exception e) { Log.Info("Mirror: could not choose a camera format: " + e.Message); }
            }
            Log.Info($"Mirror: asked for {request.Quality} at {(request.FrameRate == 0 ? "the best rate" : request.FrameRate + " fps")}; {pick.Description} ({pick.Format.Subtype} {pick.Format.Width}x{pick.Format.Height})");
        }
        var current = source.CurrentFormat;
        sourceDescription = $"{current.Subtype} {current.VideoFormat?.Width}x{current.VideoFormat?.Height} @ {(current.FrameRate.Denominator > 0 ? (double)current.FrameRate.Numerator / current.FrameRate.Denominator : 0):0.#} fps";
        // NV12 and YUY2 are asked for as they are (Mirror converts them itself, with the buffer checked); anything else (MJPG and so on) is asked to be made BGRA by Windows.
        var native = current.Subtype ?? "";
        var wanted = native.Equals(MediaEncodingSubtypes.Nv12, StringComparison.OrdinalIgnoreCase) || native.Equals(MediaEncodingSubtypes.Yuy2, StringComparison.OrdinalIgnoreCase)
            ? native : MediaEncodingSubtypes.Bgra8;
        try { reader = await mc.CreateFrameReaderAsync(source, wanted); }
        catch (Exception e) when (wanted != MediaEncodingSubtypes.Bgra8)
        {
            Log.Info("Mirror: the camera would not give " + wanted + " as it is (" + e.Message + "), asking for BGRA");
            wanted = MediaEncodingSubtypes.Bgra8;
            reader = await mc.CreateFrameReaderAsync(source, wanted);
        }
        requestedSubtype = wanted; lastLogged = ""; logged = 0;
        Log.Info($"Mirror: camera source {sourceDescription}, asking the reader for {wanted}");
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
        return new CameraStartInfo(formats, pick);
    }

    private unsafe void OnFrame(MediaFrameReader sender, MediaFrameArrivedEventArgs args)
    {
        if (Interlocked.Exchange(ref busy, 1) == 1) return;
        SoftwareBitmap? copiedFromSurface = null;
        try
        {
            using var frame = sender.TryAcquireLatestFrame();
            var video = frame?.VideoMediaFrame;
            if (video == null) return;
            var bitmap = video.SoftwareBitmap;
            var fromSurface = false;
            if (bitmap == null && video.Direct3DSurface != null)
            {
                // A picture that stayed on the graphics card: bring it to memory.
                copiedFromSurface = SoftwareBitmap.CreateCopyFromSurfaceAsync(video.Direct3DSurface, BitmapAlphaMode.Ignore).AsTask().GetAwaiter().GetResult();
                bitmap = copiedFromSurface; fromSurface = true;
            }
            if (bitmap == null) return;

            var w = bitmap.PixelWidth; var h = bitmap.PixelHeight;
            if (w <= 0 || h <= 0) return;
            var reported = bitmap.BitmapPixelFormat.ToString();
            var length = w * h * 4;
            if (buffer.Length != length) buffer = new byte[length];

            var layout = FramePixelLayout.Unknown;
            var detail = "";
            try
            {
                using var locked = bitmap.LockBuffer(BitmapBufferAccessMode.Read);
                using var reference = locked.CreateReference();
                ((IMemoryBufferByteAccess)(object)reference).GetBuffer(out var data, out var capacityBytes);
                var capacity = (long)capacityBytes;
                var src = new ReadOnlySpan<byte>(data, (int)Math.Min(capacity, int.MaxValue));
                var planes = locked.GetPlaneCount();
                var p0 = locked.GetPlaneDescription(0);
                layout = CameraFrameMath.Detect(reported, w, h, capacity);
                detail = $"buffer {capacity} bytes, {planes} plane(s), stride {p0.Stride}";
                switch (layout)
                {
                    case FramePixelLayout.Bgra:
                    {
                        var stride = p0.Stride >= w * 4 && (long)p0.StartIndex + (long)p0.Stride * (h - 1) + w * 4 <= capacity ? p0.Stride : w * 4;
                        CameraFrameMath.CopyBgra(src.Slice(Math.Max(p0.StartIndex, 0)), stride, w, h, buffer);
                        break;
                    }
                    case FramePixelLayout.Nv12:
                    {
                        var honest = reported.Equals("Nv12", StringComparison.OrdinalIgnoreCase) && planes >= 2;
                        var yStride = honest ? p0.Stride : w;
                        var uvStride = honest ? locked.GetPlaneDescription(1).Stride : (w + 1) / 2 * 2;
                        var uvOffset = honest ? locked.GetPlaneDescription(1).StartIndex : w * h;
                        CameraFrameMath.Nv12ToBgra(src.Slice(Math.Max(p0.StartIndex, 0)), w, h, yStride, uvOffset - Math.Max(p0.StartIndex, 0), uvStride, buffer, CameraFrameMath.UsesBt709(h));
                        break;
                    }
                    case FramePixelLayout.Yuy2:
                    {
                        var honest = reported.Equals("Yuy2", StringComparison.OrdinalIgnoreCase);
                        var packed = (w + 1) / 2 * 4;
                        var stride = honest && p0.Stride >= packed && (long)p0.Stride * (h - 1) + packed <= capacity ? p0.Stride : packed;
                        CameraFrameMath.Yuy2ToBgra(src.Slice(Math.Max(p0.StartIndex, 0)), w, h, stride, buffer, CameraFrameMath.UsesBt709(h));
                        break;
                    }
                    case FramePixelLayout.Other:
                        break;                                              // handled below, with the Windows converter
                    default:
                        LogFrame(reported, bitmap, w, h, layout, detail, frame, fromSurface, "buffer too small, picture skipped");
                        return;
                }
            }
            catch (Exception e) when (e is not ArgumentException)
            {
                // The buffer could not be read directly: use the Windows converter, as before.
                layout = FramePixelLayout.Other;
                detail += " (direct read failed: " + e.Message + ")";
            }

            if (layout == FramePixelLayout.Other)
            {
                var converted = bitmap;
                try
                {
                    if (bitmap.BitmapPixelFormat != BitmapPixelFormat.Bgra8 || bitmap.BitmapAlphaMode != BitmapAlphaMode.Premultiplied)
                        converted = SoftwareBitmap.Convert(bitmap, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
                    converted.CopyToBuffer(buffer.AsBuffer());
                    for (var i = 3; i < length; i += 4) buffer[i] = 255;
                }
                finally { if (!ReferenceEquals(converted, bitmap)) converted.Dispose(); }
            }

            LogFrame(reported, bitmap, w, h, layout, detail, frame, fromSurface, "");
            sink?.Invoke(new CameraFrame(w, h, w * 4, buffer));
        }
        catch (Exception e) { if (skipped++ < 5) Log.Info("Mirror: a camera picture was skipped: " + e.Message); }
        finally
        {
            copiedFromSurface?.Dispose();
            Interlocked.Exchange(ref busy, 0);
        }
    }

    /// <summary>Write down what the camera really sends: the first picture, and again if its kind or size changes (a few times at most), so a log shows what to fix if the colours are ever wrong.</summary>
    private void LogFrame(string reported, SoftwareBitmap bitmap, int w, int h, FramePixelLayout layout, string detail, MediaFrameReference? frame, bool fromSurface, string note)
    {
        var signature = $"{reported}/{bitmap.BitmapAlphaMode}/{w}x{h}/{layout}/{note}";
        if (signature == lastLogged || logged >= 6) return;
        lastLogged = signature; logged++;
        string? frameSubtype = null;
        try { frameSubtype = frame?.Format?.Subtype; } catch { }
        Log.Info($"Mirror: picture {w}x{h}, Windows says {reported} ({bitmap.BitmapAlphaMode}), frame subtype {frameSubtype ?? "?"}, reader asked for {requestedSubtype}, source {sourceDescription}, "
                 + $"{detail}, treated as {layout}{(fromSurface ? ", copied from a graphics surface" : "")}{(note.Length > 0 ? ", " + note : "")}");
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
