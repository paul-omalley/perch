namespace Perch.Pointer.Presenting;

/// <summary>A camera Windows knows about.</summary>
public sealed record CameraInfo(string Id, string Name);

/// <summary>One picture from the camera: 4 bytes a pixel (blue, green, red, alpha), top row first. The array is reused for the next frame once the callback returns.</summary>
public sealed record CameraFrame(int Width, int Height, int Stride, byte[] Pixels);

/// <summary>
/// Where Mirror's pictures come from. The real one (Perch.Mirror, which needs the Windows 10 APIs for cameras) is plugged in at start-up
/// through <see cref="PointerFeature.CameraFactory"/>, so the rest of the feature does not depend on them.
/// </summary>
public interface ICameraSource : IAsyncDisposable
{
    Task<IReadOnlyList<CameraInfo>> ListAsync();

    /// <summary>Open a camera (null for the usual one) and call <paramref name="onFrame"/> for each picture, from any thread, until stopped. Throws if it cannot be opened.</summary>
    Task StartAsync(string? cameraId, Action<CameraFrame> onFrame);

    Task StopAsync();
}

/// <summary>The camera could not be used because Windows says apps may not (the privacy setting is off).</summary>
public sealed class CameraAccessDeniedException : Exception
{
    public CameraAccessDeniedException(string message, Exception? inner = null) : base(message, inner) { }
}
