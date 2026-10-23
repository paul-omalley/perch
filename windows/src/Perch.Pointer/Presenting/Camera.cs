using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>A camera Windows knows about.</summary>
public sealed record CameraInfo(string Id, string Name);

/// <summary>The picture quality asked of a camera (see <see cref="CameraFormatChoice"/>).</summary>
public sealed record CameraRequest(MirrorQuality Quality, int FrameRate)
{
    public static CameraRequest Automatic { get; } = new(MirrorQuality.Auto, 0);
}

/// <summary>What a camera turned out to offer once it was opened: all its formats, and the one chosen with the words for it (null when the camera kept its own choice).</summary>
public sealed record CameraStartInfo(IReadOnlyList<CameraFormat> Formats, CameraPick? Pick);

/// <summary>One picture from the camera: 4 bytes a pixel (blue, green, red, alpha), top row first. The array is reused for the next frame once the callback returns.</summary>
public sealed record CameraFrame(int Width, int Height, int Stride, byte[] Pixels);

/// <summary>
/// Where Mirror's pictures come from. The real one (Perch.Mirror, which needs the Windows 10 APIs for cameras) is plugged in at start-up
/// through <see cref="PointerFeature.CameraFactory"/>, so the rest of the feature does not depend on them.
/// </summary>
public interface ICameraSource : IAsyncDisposable
{
    Task<IReadOnlyList<CameraInfo>> ListAsync();

    /// <summary>Open a camera (null for the usual one), asking for the resolution and frame rate in <paramref name="request"/> as nearly as the camera allows, and call <paramref name="onFrame"/> for each picture, from any thread, until stopped. Throws if it cannot be opened. Says which formats the camera has and which it chose.</summary>
    Task<CameraStartInfo> StartAsync(string? cameraId, CameraRequest request, Action<CameraFrame> onFrame);

    Task StopAsync();
}

/// <summary>The camera could not be used because Windows says apps may not (the privacy setting is off).</summary>
public sealed class CameraAccessDeniedException : Exception
{
    public CameraAccessDeniedException(string message, Exception? inner = null) : base(message, inner) { }
}
