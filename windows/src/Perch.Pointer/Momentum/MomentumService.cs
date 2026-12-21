using Perch.Core.Config;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Momentum;

namespace Perch.Pointer.Momentum;

/// <summary>Coordinates cursor coast, wheel flywheel, trackball scroll glide, and trackpad inertia scrolling.</summary>
internal sealed class MomentumService : IDisposable
{
    private readonly IPerchHost host;
    private readonly Func<IReadOnlyList<RectD>> boundsProvider;
    private MomentumInputs? lastInputs;

    public ScrollGlideDriver ScrollGlide { get; } = new();
    public WheelFlywheelDriver Flywheel { get; } = new();
    public CursorCoastDriver Coast { get; }
    public TrackpadScrollDriver PadScroll { get; }

    public bool AnyEnabled { get; private set; }
    public bool BallGlideActive => ScrollGlide.BallGlideActive;
    public bool AnyGlideActive => ScrollGlide.IsActive || Flywheel.IsActive || Coast.IsActive;

    public MomentumService(IPerchHost host, Func<IReadOnlyList<RectD>> boundsProvider)
    {
        this.host = host;
        this.boundsProvider = boundsProvider;
        Coast = new CursorCoastDriver(boundsProvider, () => IsAppDisabled("trackpad"));
        PadScroll = new TrackpadScrollDriver(ScrollGlide, () => IsAppDisabled("trackpad"));
        TouchpadContactBridge.Frame += OnPadFrame;
        TouchpadContactBridge.Reset += OnPadReset;
        TouchpadContactBridge.MomentumWantsPad = () => MomentumPadRules.MomentumWantsPad(host.Config);
    }

    private bool IsAppDisabled(string? device)
    {
        var m = PointerConfig.Momentum(host.Config, device);
        return MomentumAppList.Contains(host.CurrentApp, m.DisabledApps);
    }

    public void Apply(AppConfig config)
    {
        AnyEnabled = MomentumPadRules.MomentumWantsPad(config)
            || WheelFlywheelRules.AnyEnabled(config)
            || PointerConfig.SharedWheel(config).Momentum?.Scroll.Enabled == true
            || PointerConfig.DeviceSettingsKinds(config).Any(k => PointerConfig.OwnMomentum(config, k) is { } m && (m.Cursor.Enabled || m.Scroll.Enabled));
        var inputs = new MomentumInputs(config);
        if (inputs.Equals(lastInputs)) return;
        lastInputs = inputs;
        var pad = PointerConfig.Momentum(config, "trackpad");
        Coast.Configure(pad.Cursor);
        PadScroll.Configure(pad.Scroll);
        if (!pad.Scroll.Enabled) PadScroll.Reset();
        if (!WheelFlywheelRules.AnyEnabled(config)) Flywheel.Cancel();
    }

    public void OnBallOutput(int horizontal, int vertical) => ScrollGlide.RecordBallOutput(horizontal, vertical);

    public void OnScrollModeEnded(string? device, bool quiet = false)
    {
        if (string.IsNullOrEmpty(device)) { ScrollGlide.ResetBallTracker(); return; }
        var m = PointerConfig.Momentum(host.Config, device);
        if (!m.Scroll.Enabled || !m.Scroll.KeepGlidingAfterBallRelease) { ScrollGlide.ResetBallTracker(); return; }
        ScrollGlide.TryLaunchFromBall(m.Scroll, MomentumAppList.Contains(host.CurrentApp, m.DisabledApps), quiet);
    }

    public void OnBallRawMove() => ScrollGlide.OnBallRawMove();

    public bool TryHandleWheel(int delta, bool horizontal, string? device)
    {
        ScrollGlide.OnWheel();
        PadScroll.OnWheel(delta, horizontal);
        var plan = WheelFlywheelRules.Plan(host.Config, device, new WheelEventTraits(false, false, Input.PointerNative.AnyModifierDown()), host.CurrentApp);
        if (plan == null || device == null) return false;
        Flywheel.AddWheel(device, horizontal ? 0 : delta / 120.0, horizontal ? delta / 120.0 : 0, plan);
        return true;
    }

    public void OnMouseButton(bool down)
    {
        Coast.OnMouseButton(down);
        if (down)
        {
            ScrollGlide.OnMouseButton();
            Flywheel.OnMouseButton();
        }
    }

    public void OnKeyDown() => Coast.OnKeyDown();

    private void OnPadFrame(TouchpadContactFrame frame)
    {
        Coast.OnPadFrame(frame);
        PadScroll.OnPadFrame(frame);
    }

    private void OnPadReset()
    {
        Coast.Cancel();
        PadScroll.Reset();
    }

    public void CancelAll()
    {
        Coast.Cancel();
        Flywheel.Cancel();
        ScrollGlide.Cancel();
        PadScroll.Reset();
    }

    public void Dispose()
    {
        TouchpadContactBridge.Frame -= OnPadFrame;
        TouchpadContactBridge.Reset -= OnPadReset;
        TouchpadContactBridge.MomentumWantsPad = null;
        CancelAll();
        Coast.Dispose();
        Flywheel.Dispose();
        ScrollGlide.Dispose();
    }
}
