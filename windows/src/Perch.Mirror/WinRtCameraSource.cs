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

    private byte[] rawCopy = Array.Empty<byte>();
    private int tierFloor;                          // the first way of reading a picture to try (0 direct, 1 copy, 2 Windows converter); moves on after a way keeps failing or gives a suspect picture
    private int outW, outH;                         // the size of the picture in buffer (the camera can send a bigger frame than Windows describes)
    private (int W, int H, int Stride, int Uv, int UvStride, int Length) nv12Key;
    private Nv12Score? nv12Pick;                    // the NV12 layout chosen for this frame size, kept until the size or buffer changes
    private string nv12Summary = "";
    private bool arbitrated;                        // the first picture of a start is checked for plausible colour, and a different way of reading is chosen if it is not
    private readonly int[] tierFailures = new int[3];
    private static readonly string[] TierNames = { "direct", "copy", "converter" };

    // IMemoryBufferByteAccess (a COM interface every Windows memory buffer reference also answers to): GetBuffer is the first method after IUnknown's three, so vtable slot 3.
    private static readonly Guid MemoryBufferByteAccessId = new("5B0D3235-4DBA-4D44-865E-8F1D0E4FD04D");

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
        requestedSubtype = wanted; lastLogged = ""; logged = 0; tierFloor = 0; arbitrated = false; nv12Pick = null; nv12Key = default; Array.Clear(tierFailures);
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

    private void OnFrame(MediaFrameReader sender, MediaFrameArrivedEventArgs args)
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

            // Ways of getting the picture into packed BGRA, best first: read the memory directly and convert it with our own (tested) maths; copy it out with the Windows API and convert
            // that the same way; ask Windows to convert it. The first picture of a start is checked for plausible colour, and if a way gives green and pink the next is tried.
            var notes = logged < 6 ? new System.Text.StringBuilder() : null;
            var chosen = -1; var layout = FramePixelLayout.Unknown; var detail = "";
            byte[]? firstSuspect = null; var suspectW = 0; var suspectH = 0; var suspectTier = -1; var suspectLayout = FramePixelLayout.Unknown; var suspectDetail = "";
            for (var tier = tierFloor; tier <= 2; tier++)
            {
                var ok = false; var l = FramePixelLayout.Unknown; var d = "";
                EnsureBuffer(w, h);
                try
                {
                    ok = tier switch
                    {
                        0 => TryDirect(bitmap, reported, w, h, out l, out d),
                        1 => TryCopy(bitmap, reported, w, h, out l, out d),
                        _ => TryConvert(bitmap, w, h, out l, out d),
                    };
                }
                catch (Exception e) { d = tier == 2 ? "" : d; d += (d.Length > 0 ? ", " : "") + "failed: " + e.GetType().Name + ": " + e.Message; }
                if (!ok)
                {
                    notes?.Append(TierNames[tier]).Append(' ').Append(d).Append("; ");
                    if (++tierFailures[tier] >= 3 && tier == tierFloor && tierFloor < 2) tierFloor++;      // a way that keeps failing is not tried every picture
                    continue;
                }
                tierFailures[tier] = 0;
                if (!arbitrated)
                {
                    var check = CameraFrameMath.CheckColour(buffer, outW, outH);
                    if (check.Suspect)
                    {
                        notes?.Append(TierNames[tier]).Append(" gave ").Append(check.Describe()).Append("; ");
                        if (firstSuspect == null) { firstSuspect = (byte[])buffer.Clone(); suspectW = outW; suspectH = outH; suspectTier = tier; suspectLayout = l; suspectDetail = d; }
                        continue;
                    }
                }
                chosen = tier; layout = l; detail = d;
                if (!arbitrated && tier > tierFloor) tierFloor = tier;                                      // an earlier way gave a bad picture: stay with the one that works
                break;
            }
            arbitrated = true;
            if (chosen < 0 && firstSuspect != null)
            {
                // Every way gave an odd picture (a very dull or one-colour scene looks like this too): show the best way's, and say so in the log.
                EnsureBuffer(suspectW, suspectH);
                Buffer.BlockCopy(firstSuspect, 0, buffer, 0, firstSuspect.Length);
                chosen = suspectTier; layout = suspectLayout; detail = suspectDetail;
            }
            if (chosen < 0)
            {
                LogFrame(reported, bitmap, w, h, FramePixelLayout.Unknown, "", "none", notes?.ToString() ?? "", frame, fromSurface, "no way of reading this picture worked, picture skipped", false);
                return;
            }
            LogFrame(reported, bitmap, w, h, layout, detail, TierNames[chosen], notes?.ToString() ?? "", frame, fromSurface, "", true);
            sink?.Invoke(new CameraFrame(outW, outH, outW * 4, buffer));
        }
        catch (Exception e) { if (skipped++ < 5) Log.Info("Mirror: a camera picture was skipped: " + e.Message); }
        finally
        {
            copiedFromSurface?.Dispose();
            Interlocked.Exchange(ref busy, 0);
        }
    }

    private void EnsureBuffer(int w, int h)
    {
        var length = w * h * 4;
        if (buffer.Length != length) buffer = new byte[length];
        outW = w; outH = h;
    }

    /// <summary>Way 0: read the bitmap's memory directly (the buffer is only valid while the lock and its reference are alive, so everything is done inside them).</summary>
    private unsafe bool TryDirect(SoftwareBitmap bitmap, string reported, int w, int h, out FramePixelLayout layout, out string detail)
    {
        layout = FramePixelLayout.Unknown; detail = "";
        using var locked = bitmap.LockBuffer(BitmapBufferAccessMode.Read);
        using var reference = locked.CreateReference();
        if (!TryGetBytes(reference, out var access, out var data, out var capacityBytes, out var how)) { detail = "direct read failed: " + how; return false; }
        try
        {
            var capacity = (long)capacityBytes;
            var src = new ReadOnlySpan<byte>(data, (int)Math.Min(capacity, int.MaxValue));
            var planes = locked.GetPlaneCount();
            var p0 = locked.GetPlaneDescription(0);
            var p1 = planes > 1 ? locked.GetPlaneDescription(1) : default;
            return ConvertRaw(src, capacity, reported, w, h, planes, p0, p1, "direct via " + how, out layout, out detail);
        }
        finally { Marshal.Release(access); }
    }

    /// <summary>Way 1: copy the bitmap's bytes out with the Windows API (no COM), then convert them the same way.</summary>
    private bool TryCopy(SoftwareBitmap bitmap, string reported, int w, int h, out FramePixelLayout layout, out string detail)
    {
        layout = FramePixelLayout.Unknown; detail = "";
        int planes; BitmapPlaneDescription p0, p1 = default; long needed;
        using (var locked = bitmap.LockBuffer(BitmapBufferAccessMode.Read))
        {
            planes = locked.GetPlaneCount();
            p0 = locked.GetPlaneDescription(0);
            if (planes > 1) p1 = locked.GetPlaneDescription(1);
            needed = (long)p0.StartIndex + (long)p0.Stride * p0.Height;
            for (var i = 1; i < planes; i++) { var p = locked.GetPlaneDescription(i); needed = Math.Max(needed, (long)p.StartIndex + (long)p.Stride * p.Height); }
        }
        if (planes > 1 && reported.Equals("Nv12", StringComparison.OrdinalIgnoreCase)) needed = Math.Max(needed, (long)p1.StartIndex + (long)p1.Stride * ((h + 1) / 2));
        if (needed <= 0 || needed > int.MaxValue) { detail = "copy: the planes describe " + needed + " bytes"; return false; }
        if (rawCopy.Length != needed) rawCopy = new byte[needed];
        bitmap.CopyToBuffer(rawCopy.AsBuffer());
        return ConvertRaw(rawCopy, needed, reported, w, h, planes, p0, p1, "copy", out layout, out detail);
    }

    /// <summary>Way 2: let Windows turn it into BGRA (opaque, not premultiplied, which is what a camera picture means).</summary>
    private bool TryConvert(SoftwareBitmap bitmap, int w, int h, out FramePixelLayout layout, out string detail)
    {
        layout = FramePixelLayout.Other; detail = "converter";
        var converted = bitmap;
        try
        {
            if (bitmap.BitmapPixelFormat != BitmapPixelFormat.Bgra8)
            {
                try { converted = SoftwareBitmap.Convert(bitmap, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore); }
                catch (Exception e) { detail += " (Ignore alpha refused: " + e.Message + ")"; converted = SoftwareBitmap.Convert(bitmap, BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied); }
            }
            if (converted.PixelWidth != w || converted.PixelHeight != h) { detail += ", the converted size " + converted.PixelWidth + "x" + converted.PixelHeight + " is not " + w + "x" + h; return false; }
            int stride;
            using (var lk = converted.LockBuffer(BitmapBufferAccessMode.Read)) stride = lk.GetPlaneDescription(0).Stride;
            detail += $", Bgra8 stride {stride}";
            if (stride == w * 4) converted.CopyToBuffer(buffer.AsBuffer());
            else
            {
                var temp = new byte[(long)stride * h];
                converted.CopyToBuffer(temp.AsBuffer());
                CameraFrameMath.CopyBgra(temp, stride, w, h, buffer);
            }
            for (var i = 3; i < w * h * 4; i += 4) buffer[i] = 255;
            return true;
        }
        finally { if (!ReferenceEquals(converted, bitmap)) converted.Dispose(); }
    }

    /// <summary>Turn raw bytes into packed BGRA in <see cref="buffer"/> with the tested maths, using the plane descriptions Windows gave. False for a format it does not read itself.</summary>
    private bool ConvertRaw(ReadOnlySpan<byte> src, long capacity, string reported, int w, int h, int planes, BitmapPlaneDescription p0, BitmapPlaneDescription p1, string how, out FramePixelLayout layout, out string detail)
    {
        layout = CameraFrameMath.Detect(reported, w, h, capacity);
        detail = $"{how}, buffer {capacity} bytes, {planes} plane(s), stride {p0.Stride}" + (planes > 1 ? $", plane 2 starts {p1.StartIndex} stride {p1.Stride}" : "");
        var start = Math.Max(p0.StartIndex, 0);
        switch (layout)
        {
            case FramePixelLayout.Bgra:
            {
                var stride = p0.Stride >= w * 4 && (long)start + (long)p0.Stride * (h - 1) + w * 4 <= capacity ? p0.Stride : w * 4;
                CameraFrameMath.CopyBgra(src.Slice(start), stride, w, h, buffer);
                return true;
            }
            case FramePixelLayout.Nv12:
            {
                var honest = reported.Equals("Nv12", StringComparison.OrdinalIgnoreCase) && planes >= 2
                    && p0.Stride >= w && p1.Stride >= (w + 1) / 2 * 2 && p1.StartIndex >= start + (long)p0.Stride * (h - 1) + w
                    && (long)p1.StartIndex + (long)p1.Stride * ((h + 1) / 2 - 1) + (w + 1) / 2 * 2 <= capacity;
                var yStride = honest ? p0.Stride : w;
                var uvStride = honest ? p1.Stride : (w + 1) / 2 * 2;
                var uvOffset = (honest ? p1.StartIndex : w * h) - start;
                var data = src.Slice(start);
                // Windows' description is not trusted blindly: a driver can describe 1280x720 and send a whole 1920x1080 frame. The layouts that fit the buffer are scored on a decode
                // of this first frame (smooth rows, colour near the middle, plausible colour, all of the buffer used) and the best is kept while the sizes stay the same.
                var key = (w, h, yStride, uvOffset, uvStride, data.Length);
                if (nv12Pick == null || nv12Key != key)
                {
                    var scores = CameraFrameMath.ScoreNv12(data, w, h, yStride, uvOffset, uvStride);
                    if (scores.Length == 0) { detail += ", no NV12 layout fits the buffer"; return false; }
                    nv12Pick = scores[0]; nv12Key = key;
                    nv12Summary = "layouts " + string.Join(", ", scores.Select(x => x.Short));
                }
                var c = nv12Pick.Candidate;
                EnsureBuffer(c.Width, c.Height);
                CameraFrameMath.Nv12ToBgra(data, c.Width, c.Height, c.YStride, c.UvOffset, c.UvStride, buffer, CameraFrameMath.UsesBt709(c.Height));
                detail += (honest ? ", planes as described" : ", planes did not fit, packed assumed") + $", NV12 layout {c.Name} read as {c.Size}, {nv12Summary}";
                return true;
            }
            case FramePixelLayout.Yuy2:
            {
                var honest = reported.Equals("Yuy2", StringComparison.OrdinalIgnoreCase);
                var packed = (w + 1) / 2 * 4;
                var stride = honest && p0.Stride >= packed && (long)start + (long)p0.Stride * (h - 1) + packed <= capacity ? p0.Stride : packed;
                CameraFrameMath.Yuy2ToBgra(src.Slice(start), w, h, stride, buffer, CameraFrameMath.UsesBt709(h));
                return true;
            }
            case FramePixelLayout.Other:
                detail += ", not a format Perch reads itself";
                return false;
            default:
                detail += ", buffer too small for " + reported;
                return false;
        }
    }

    /// <summary>
    /// Get at a memory buffer reference's bytes. The projection's object cannot be cast to a COM interface, so its native pointer is asked for IMemoryBufferByteAccess instead
    /// (through the projection's own native object, then through its marshalling helper, then through the runtime's). On success <paramref name="access"/> is owned (Release it).
    /// </summary>
    private static unsafe bool TryGetBytes(Windows.Foundation.IMemoryBufferReference reference, out IntPtr access, out byte* data, out uint capacity, out string how)
    {
        access = IntPtr.Zero; data = null; capacity = 0;
        var errors = "";
        for (var attempt = 0; attempt < 3; attempt++)
        {
            IntPtr unknown = IntPtr.Zero; var owned = false;
            var name = attempt == 0 ? "native object" : attempt == 1 ? "marshaller" : "GetIUnknownForObject";
            try
            {
                if (attempt == 0) { if ((object)reference is WinRT.IWinRTObject native) unknown = native.NativeObject.ThisPtr; }
                else if (attempt == 1) { unknown = WinRT.MarshalInterface<Windows.Foundation.IMemoryBufferReference>.FromManaged(reference); owned = true; }
                else { unknown = Marshal.GetIUnknownForObject(reference); owned = true; }
                if (unknown == IntPtr.Zero) { errors += name + ": no pointer; "; continue; }
                var id = MemoryBufferByteAccessId;
                var hr = Marshal.QueryInterface(unknown, ref id, out var p);
                if (hr < 0 || p == IntPtr.Zero) { errors += name + ": QueryInterface 0x" + hr.ToString("X8") + "; "; continue; }
                byte* d = null; uint c = 0;
                var getBuffer = (delegate* unmanaged[Stdcall]<IntPtr, byte**, uint*, int>)(*(IntPtr**)p)[3];
                hr = getBuffer(p, &d, &c);
                if (hr < 0 || d == null) { Marshal.Release(p); errors += name + ": GetBuffer 0x" + hr.ToString("X8") + "; "; continue; }
                access = p; data = d; capacity = c; how = name;
                return true;
            }
            catch (Exception e) { errors += name + ": " + e.GetType().Name + ": " + e.Message + "; "; }
            finally { if (owned && unknown != IntPtr.Zero) Marshal.Release(unknown); }
        }
        how = errors.TrimEnd(' ', ';');
        return false;
    }

    /// <summary>Write down what the camera really sends and how it was read: the first picture, and again if its kind, size or way of reading changes (a few times at most), with the colour check, so a log shows what to fix if the colours are ever wrong.</summary>
    private void LogFrame(string reported, SoftwareBitmap bitmap, int w, int h, FramePixelLayout layout, string detail, string path, string tried, MediaFrameReference? frame, bool fromSurface, string note, bool produced)
    {
        var signature = $"{reported}/{bitmap.BitmapAlphaMode}/{w}x{h}/{layout}/{path}/{note}";
        if (signature == lastLogged || logged >= 6) return;
        lastLogged = signature; logged++;
        string? frameSubtype = null;
        try { frameSubtype = frame?.Format?.Subtype; } catch { }
        var colour = produced ? CameraFrameMath.CheckColour(buffer, outW, outH).Describe() : "colour check: no picture";
        if (produced && layout == FramePixelLayout.Nv12 && nv12Pick is { } pick) colour += $", Y mean {pick.MeanY}, U mean {pick.MeanU}, V mean {pick.MeanV}";
        Log.Info($"Mirror: picture {w}x{h}{(produced && (outW != w || outH != h) ? $" (decoded and shown as {outW}x{outH})" : "")}, Windows says {reported} ({bitmap.BitmapAlphaMode}), frame subtype {frameSubtype ?? "?"}, reader asked for {requestedSubtype}, source {sourceDescription}, "
                 + $"path {path}, {detail}, treated as {layout}{(fromSurface ? ", copied from a graphics surface" : "")}{(note.Length > 0 ? ", " + note : "")}"
                 + $"{(tried.Length > 0 ? ", other ways: " + tried.TrimEnd(' ', ';') : "")}; {colour}");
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
