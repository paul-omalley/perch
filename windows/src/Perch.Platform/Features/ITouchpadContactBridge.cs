namespace Perch.Platform.Features;

/// <summary>One Precision Touchpad contact frame published across features without circular project references.</summary>
public readonly record struct TouchpadContactFrame(int FingerCount, double CentroidX, double CentroidY, double Timestamp);

/// <summary>Static bridge letting Perch.Touchpad stream contact frames to Perch.Pointer Momentum drivers.</summary>
public static class TouchpadContactBridge
{
    public static event Action<TouchpadContactFrame>? Frame;
    public static event Action? Reset;
    public static Func<bool>? MomentumWantsPad { get; set; }

    public static void Publish(TouchpadContactFrame frame) => Frame?.Invoke(frame);
    public static void PublishReset() => Reset?.Invoke();
}
