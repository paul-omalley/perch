using Perch.Pointer.Core;

namespace Perch.Pointer.Overlay;

/// <summary>
/// The Cursor ring as one of the effects that take turns: no windows of its own, it holds the real cursor ring on for as long as the
/// effect lasts (and lets it go when the effect ends), so toggling the effect shows and hides the very same ring.
/// </summary>
internal sealed class RingEffectSession : OverlaySession
{
    private readonly CursorRingService ring;
    private bool held;

    public RingEffectSession(CursorRingService ring, double fadeSeconds) : base(1, fadeSeconds) { this.ring = ring; }

    protected override void Shown() { if (!held) { held = true; ring.PushForced(); } }

    public override void Move(PointD position) { }

    protected override void Closing() { if (held) { held = false; ring.PopForced(); } }
}
