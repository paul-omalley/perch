using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Pages;

namespace Perch.Pointer;

/// <summary>Scroll mode, slow pointer, smooth scrolling, gestures, activation gate and the highlighter and magnifier effects.</summary>
public sealed class PointerFeature : IPerchFeature
{
    private PointerRuntime? runtime;
    private IPerchHost? host;

    // The planners are registered as soon as the feature exists, which is before the engine starts resolving bindings, so a binding
    // made on the Mac (effects, pointerSpeed, scrollMode, gesture) is planned as runnable from the very first lookup.
    static PointerFeature() => PointerKinds.Register();

    public string Id => PointerKinds.FeatureId;
    public event Action? DevicesChanged { add { } remove { } }

    internal static PointerRuntime? Current { get; private set; }

    public void Start(IPerchHost host)
    {
        this.host = host;
        runtime = new PointerRuntime(host);
        Current = runtime;
        runtime.Start();
    }

    public void Stop()
    {
        try { runtime?.Stop(); }
        finally { Current = null; runtime = null; }
    }

    /// <summary>The devices belong to other features; this one only adds pages to them.</summary>
    public IReadOnlyList<DeviceInfo> Devices() => Array.Empty<DeviceInfo>();

    public IEnumerable<PerchPage> PagesFor(DeviceInfo device)
    {
        if (device.Class != DeviceClass.Mouse) yield break;
        if (device.Kind == "trackpad") yield break;      // a touchpad has no wheel, ball or highlighter button to tune
        yield return new PointerPage();
        yield return new EffectsPage();
    }

    /// <summary>Whether "show the cursor ring at all times" is on.</summary>
    public static bool CursorRingOn => Current?.RingIsOn ?? false;

    /// <summary>Whether Keystrokes is on.</summary>
    public static bool KeystrokesOn => Current?.KeystrokesAreOn ?? false;

    /// <summary>Turn Keystrokes on or off (the tray menu).</summary>
    public static void ToggleKeystrokes() => Current?.ToggleKeystrokes();

    /// <summary>Turn "show the cursor ring at all times" on or off (the tray menu).</summary>
    public static void ToggleCursorRing() => Current?.ToggleRing();

    /// <summary>The settings every mouse starts from, as pages of their own: effects (with the cursor ring), pointer speed, and the wheel.</summary>
    public IEnumerable<PerchPage> GlobalPages()
    {
        yield return new EffectsPage(shared: true);
        yield return new PointerPage(PointerPage.Part.Speed, shared: true);
        yield return new PointerPage(PointerPage.Part.Wheel, shared: true);
        yield return new KeystrokesPage();
    }
}
