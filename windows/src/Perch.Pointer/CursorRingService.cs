using System.Diagnostics;
using System.Windows;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;

namespace Perch.Pointer;

/// <summary>
/// The cursor ring and its magnifier. The ring follows the real pointer in one small window, reacts to the left and right buttons
/// (read with GetAsyncKeyState, so there is no hook to keep in step and a missed release cannot leave it stuck), and hides, pulses and
/// ripples as its settings say. It shows while "at all times" is on or while the Cursor ring effect is running (<see cref="PushForced"/>).
/// The lens opens while the chosen key is held, or while a button or key bound to "Cursor ring magnifier" is, and takes the ring's
/// colour and shape. All of it runs on the UI thread.
/// </summary>
internal sealed class CursorRingService
{
    private const int VkLButton = 0x01, VkRButton = 0x02;
    private const ushort VkMask = 0xE8;
    private const double RippleSeconds = 0.55;

    private readonly Func<IReadOnlyList<MonitorInfo>> monitors;
    private readonly Action<bool, ScrollZoomMode>? lensChanged;
    private readonly Action<double>? zoomChanged;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly DispatcherTimer timer;
    private readonly RingMotion motion = new();
    private readonly Spring pulse = new(1);
    private readonly double[] rippleStart = { -1, -1 };
    private readonly HashSet<string> holders = new();
    private RingSettings settings = new();
    private RingWindow? window;
    private int forced;
    private bool wasLeft, wasRight, keyHeld;
    private (int X, int Y) lastCursor = (int.MinValue, 0);
    private double lastMove, lastPulse, lastTick, alpha;
    private double lastWindowScale = 1;
    private MagnifierSession? lens;
    // What is on screen now, so a tick where nothing changed draws nothing (and the timer can slow down: see RingPacing).
    private readonly record struct FrameKey(int X, int Y, double WindowScale, double Alpha, double Scale, double Tilt, double Pulse, Color Colour);
    private FrameKey drawn;
    private bool haveDrawn, redraw = true;
    private double lastRaise;

    public CursorRingService(Func<IReadOnlyList<MonitorInfo>> monitors, Action<bool, ScrollZoomMode>? lensChanged, Action<double>? zoomChanged = null)
    {
        this.zoomChanged = zoomChanged;
        this.monitors = monitors;
        this.lensChanged = lensChanged;
        timer = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(RingPacing.ActiveMs) };
        timer.Tick += (_, _) => Tick();
        pulse.Stiffness = 300; pulse.Damping = 14;
    }

    public bool LensOpen => lens != null;
    public bool IsOn => settings.AlwaysOn;
    private bool RingWanted => settings.AlwaysOn || forced > 0;
    // The magnifier belongs to the ring: with the ring off (neither shown at all times nor running as the chosen effect) nothing opens it.
    private bool WantsKey => RingWanted && settings.MagnifierEnabled && settings.MagnifierKey.VirtualKey() != 0;
    private bool WantsTimer => RingWanted || lens != null || holders.Count > 0;

    public void Apply(RingSettings s)
    {
        var old = settings;
        settings = s.Clamped();
        if (!settings.MagnifierEnabled || old.MagnifierKey != settings.MagnifierKey) EndLens();
        window?.Apply(settings);
        redraw = true;
        Refresh();
    }

    public void PushForced() { forced++; redraw = true; Refresh(); if (settings.Pulse == PulseBehavior.Animated) pulse.Kick(14); }
    public void PopForced() { forced = Math.Max(forced - 1, 0); Refresh(); }

    private void Refresh()
    {
        if (RingWanted)
        {
            if (window == null)
            {
                window = new RingWindow();
                window.Apply(settings);
                window.Present();
                haveDrawn = false;
            }
            redraw = true;
            lastMove = clock.Elapsed.TotalSeconds;
        }
        else
        {
            if (window != null) { window.Dismiss(); window = null; alpha = 0; }
            holders.Clear();
            EndLens();
        }
        SetPace(false);
        if (WantsTimer && !timer.IsEnabled) { lastTick = clock.Elapsed.TotalSeconds; timer.Start(); }
        else if (!WantsTimer && timer.IsEnabled) timer.Stop();
    }

    private static void Blocked() => FlashHud.Show("Turn the cursor ring on to use its magnifier");

    /// <summary>Let go of every button and key that was holding the lens open (paused, resumed from sleep): a release may have been lost.</summary>
    public void ReleaseHolds()
    {
        holders.Clear();
        if (!keyHeld) EndLens();
        Refresh();
    }

    public void Stop()
    {
        timer.Stop();
        EndLens();
        window?.Dismiss(); window = null;
        forced = 0;
        holders.Clear();
    }

    // ---- the frame

    private static bool Down(int vk) => (PointerNative.GetAsyncKeyState(vk) & 0x8000) != 0;

    private void SetPace(bool rest)
    {
        var ms = RingPacing.IntervalMs(rest);
        if (timer.Interval.TotalMilliseconds != ms) timer.Interval = TimeSpan.FromMilliseconds(ms);
    }

    private bool RippleActive() => rippleStart[0] >= 0 || rippleStart[1] >= 0;

    private void Tick()
    {
        try
        {
            var now = clock.Elapsed.TotalSeconds;
            var dt = Math.Min(now - lastTick, 0.1);
            lastTick = now;
            PollLensKey();
            if (window == null) { SetPace(true); return; }

            var (x, y) = PointerNative.Cursor();
            if (x != lastCursor.X || y != lastCursor.Y) { lastCursor = (x, y); lastMove = now; }
            var sinceMove = now - lastMove;

            // The buttons are read, not counted: a release that happens anywhere (even in another app) is seen here.
            var left = Down(VkLButton); var right = Down(VkRButton);
            if ((wasLeft || wasRight) && !left && !right && settings.Ripple) StartRipple(now);
            wasLeft = left; wasRight = right;
            motion.Aim(settings, left, right);
            motion.Step(dt);
            pulse.Target = 1;
            pulse.Step(dt);

            var ringShown = lens == null;
            var target = ringShown ? settings.AlphaFor(sinceMove) : 0;
            var wasHidden = alpha < 0.02 && target > 0.02;
            alpha += (target - alpha) * (1 - Math.Exp(-dt / (target > alpha ? 0.05 : 0.12)));
            if (Math.Abs(target - alpha) < 0.004) alpha = target;
            if (wasHidden && settings.Pulse == PulseBehavior.Animated) pulse.Kick(12);
            if (settings.AttentionInterval is { } every && ringShown && sinceMove > every && now - lastPulse > every) { lastPulse = now; pulse.Kick(14); }

            var scale = ScaleAt(x, y);
            lastWindowScale = scale;
            var colour = ColourFor(left, right);
            var key = new FrameKey(x, y, scale, alpha, motion.Scale.Value, motion.Tilt.Value, pulse.Value, colour);
            if (window.TakeDpiChange()) redraw = true;
            var changed = redraw || !haveDrawn || key != drawn;
            var rippling = RippleActive();
            if (changed || rippling)
            {
                window.PlaceAt(x, y, scale);
                window.Opacity = alpha;
                window.Draw(motion.Scale.Value, motion.Tilt.Value, colour, pulse.Value);
                DrawRipples(now, colour);
                drawn = key; haveDrawn = true; redraw = false;
            }
            else if (now - lastRaise > RingPacing.RaiseEverySeconds)
            {
                // While it moves the ring puts itself on top of other topmost windows every frame; at rest it still does, twice a second.
                window.Raise();
                lastRaise = now;
            }

            var attention = ringShown ? RingPacing.SecondsToAttention(settings.AttentionInterval, sinceMove, now - lastPulse) : null;
            SetPace(RingPacing.CanRest(changed, left || right, rippling, motion.Settled && pulse.Settled, alpha == target, attention));
        }
        catch (Exception e) { Log.Warn("Cursor ring frame failed: " + e.Message); }
    }

    private double ScaleAt(int x, int y)
    {
        foreach (var m in monitors()) if (x >= m.X && x < m.X + m.Width && y >= m.Y && y < m.Y + m.Height) return Math.Max(m.Scale, 0.5);
        return lastWindowScale;
    }

    private void StartRipple(double now)
    {
        var i = rippleStart[0] < 0 || now - rippleStart[0] > RippleSeconds ? 0 : 1;
        rippleStart[i] = now;
    }

    private void DrawRipples(double now, Color colour)
    {
        if (window == null) return;
        for (var i = 0; i < rippleStart.Length; i++)
        {
            if (rippleStart[i] < 0) continue;
            var progress = (now - rippleStart[i]) / RippleSeconds;
            if (progress >= 1) { rippleStart[i] = -1; window.DrawRipple(i, 1, colour, 1); continue; }
            window.DrawRipple(i, progress, colour, motion.Scale.Value);
        }
    }

    private Color BaseColour() => settings.UseAccent ? SystemParameters.WindowGlassColor : ToColour(settings.Color);

    private Color ColourFor(bool left, bool right)
    {
        if (left && settings.LeftClickColorEnabled) return ToColour(settings.LeftClickColor);
        if (right && settings.RightClickColorEnabled) return ToColour(settings.RightClickColor);
        return BaseColour();
    }

    private static Color ToColour(RGBA c) =>
        Color.FromRgb((byte)Math.Round(Math.Clamp(c.R, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.G, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.B, 0, 1) * 255));

    private static RGBA FromColour(Color c) => new(c.R / 255.0, c.G / 255.0, c.B / 255.0);

    // ---- the lens

    private void PollLensKey()
    {
        if (!WantsKey) { if (keyHeld) { keyHeld = false; if (holders.Count == 0) EndLens(); } return; }
        var held = Down(settings.MagnifierKey.VirtualKey());
        if (held == keyHeld) return;
        keyHeld = held;
        if (held) { if (settings.MagnifierKey.NeedsMenuMask()) MaskMenu(); StartLens(); }
        else if (holders.Count == 0) EndLens();
    }

    /// <summary>
    /// Alt (and the Windows key) pressed and let go with nothing in between opens the window's menu bar (or Start). The lens is read from the key's
    /// state, so Windows still sees that lone press. A key it does not know (VK_E8, unassigned, sent as Perch's own so Perch's hooks ignore it)
    /// pressed in between makes it a chord and no menu opens: the same mask AutoHotkey and PowerToys use.
    /// </summary>
    private static void MaskMenu()
    {
        try { InputSender.Tap(new ushort[] { VkMask }); }
        catch (Exception e) { Log.Warn("Could not stop the lens key from opening a menu: " + e.Message); }
    }

    /// <summary>A bound button or key went down: open the lens, and keep it open until every holder has let go.</summary>
    public void LensDown(string holder)
    {
        if (!settings.MagnifierEnabled) return;
        if (!RingWanted) { Blocked(); return; }
        holders.Add(holder);
        Refresh();
        StartLens();
    }

    public void LensUp(string holder)
    {
        holders.Remove(holder);
        if (holders.Count == 0 && !keyHeld) EndLens();
        Refresh();
    }

    public void LensToggle()
    {
        if (!settings.MagnifierEnabled) return;
        if (!RingWanted && lens == null) { Blocked(); return; }
        if (lens != null || holders.Count > 0) { holders.Clear(); EndLens(); Refresh(); }
        else { holders.Add("toggle"); Refresh(); StartLens(); }
    }

    /// <summary>The lens as an effect session would build it: sized from the ring's lens length on the pointer's screen.</summary>
    public EffectSettings LensSettings(PointD pointer)
    {
        var list = monitors();
        var m = list.FirstOrDefault(m => pointer.X >= m.X && pointer.X < m.X + m.Width && pointer.Y >= m.Y && pointer.Y < m.Y + m.Height);
        var heightPx = m.Height > 0 ? m.Height : (list.Count > 0 ? list[0].Height : 1080);
        var scale = m.Height > 0 ? m.Scale : 1;
        return new EffectSettings
        {
            MagnifierDiameterPercent = Math.Clamp(settings.MagnifierLength * scale / heightPx * 100, 5, 100),
            Magnification = settings.MagnifierScale,
            MagnifierColor = settings.UseAccent ? FromColour(SystemParameters.WindowGlassColor) : settings.Color.Clone(),
            MagnifierShape = LensShapes.Matching(settings.Shape),
            MagnifierCrisp = settings.MagnifierQuality == MagnifierQuality.Crisp,
            MagnifierLive = true,
            LiveFrameRate = 30,
            FadeDuration = 0.12,
        };
    }

    private void StartLens()
    {
        if (lens != null) return;
        try
        {
            var (x, y) = PointerNative.Cursor();
            var position = new PointD(x, y);
            var session = new MagnifierSession(LensSettings(position), position, monitors(), () => { var (px, py) = PointerNative.Cursor(); return new PointD(px, py); });
            if (!session.HasPicture) { session.Hide(false); FlashHud.Show("The magnifier could not copy the screen"); return; }
            lens = session;
            session.Show(position);
            lensChanged?.Invoke(true, settings.MagnifierScrollZoom);
        }
        catch (Exception e) { Log.Error("Could not open the cursor ring's lens", e); lens = null; }
    }

    private void EndLens()
    {
        var s = lens;
        lens = null;
        if (s == null) return;
        try { s.Hide(true); } catch (Exception e) { Log.Warn("The lens did not close cleanly: " + e.Message); }
        lensChanged?.Invoke(false, settings.MagnifierScrollZoom);
    }

    /// <summary>The wheel (or a two-finger scroll) changed the lens's zoom: positive notches zoom in.</summary>
    public void ZoomLens(double steps)
    {
        if (lens is not { } l) return;
        l.ZoomBy(steps);
        zoomChanged?.Invoke(Math.Round(l.Zoom, 2));      // the setting follows what the wheel did
    }

    /// <summary>How the wheel treats the ring's lens (from its settings).</summary>
    public ScrollZoomMode ScrollMode => settings.MagnifierScrollZoom;
}
