using System.Runtime.InteropServices;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>What one call to <see cref="DimLayers.Present"/> did: how many windows it moved, shown or hidden in its one batch, and how long that took.</summary>
internal readonly record struct DimBatch(int WindowsMoved, double Milliseconds);

/// <summary>
/// Focus Dim's screen: for every monitor, a pool of small tint windows (flat colour, window alpha) and, for the Blur styles, a frost window under each, one
/// pair per rectangle of the screen outside the bright windows (<see cref="FocusDimLook.BlurRectsIn"/>, the same rectangles for both). The compositor does
/// the dimming and the blur on the graphics card, so moving a bright window only moves a few windows and repaints nothing. Every change to every monitor
/// goes out as ONE <c>BeginDeferWindowPos</c> / <c>EndDeferWindowPos</c> batch, so the tint and the frost on all monitors change in the same frame and a
/// window crossing from one monitor to the next never finds the other side not ready. Only windows whose rectangle changed are in the batch
/// (<see cref="RectSlots"/> keeps each rectangle on the window that already carried it). Windows not needed are hidden, not destroyed, and a few hidden spares are
/// kept ready per monitor (made just after the first look is up, not in the middle of a drag), so a rectangle count that goes up (a bright window reaching a screen
/// edge) takes a window that exists. The pool is kept when the dimming fades away; every window is closed when Focus Dim is switched off, the monitors change or this is disposed.
/// Fading in and out is the windows' alpha, stepped by a timer that only runs during a fade. Used on the UI thread only.
/// </summary>
internal sealed class DimLayers : IDisposable
{
    [DllImport("user32.dll")] private static extern IntPtr BeginDeferWindowPos(int count);
    [DllImport("user32.dll")] private static extern IntPtr DeferWindowPos(IntPtr hdwp, IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] private static extern bool EndDeferWindowPos(IntPtr hdwp);

    private const uint SwpNoSize = 0x1, SwpNoMove = 0x2, SwpNoZOrder = 0x4, SwpNoActivate = 0x10, SwpNoCopyBits = 0x100, SwpShowWindow = 0x40, SwpHideWindow = 0x80;
    private const int SpareWindows = 4;                      // hidden windows kept ready per monitor for the next time there are more rectangles

    private sealed class TintPiece
    {
        public IntPtr Hwnd;
        public bool Shown;
        public (int Left, int Top, int Right, int Bottom) Rect;   // in monitor pixels; only meaningful while Shown
        public int Alpha = -1;
    }

    private sealed class MonitorLayer
    {
        public required MonitorInfo Monitor;
        public readonly RectSlots Slots = new();
        public readonly List<TintPiece> Tints = new();
        public readonly List<BlurPiece> Blurs = new();
        public bool SparesFailed;                          // Windows would not make the spare windows: stop asking for them (until the layers are rebuilt)
    }

    private readonly struct Op
    {
        public Op(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags) { Hwnd = hwnd; After = after; X = x; Y = y; W = w; H = h; Flags = flags; }
        public readonly IntPtr Hwnd, After;
        public readonly int X, Y, W, H;
        public readonly uint Flags;
    }

    private readonly Dispatcher ui;
    private readonly List<MonitorLayer> layers = new();
    private bool blurBroken, warnedLater, disposed, spareFillQueued;

    // The fade: 0 is clear, 1 is the full strength of the look. It is stepped here so the tint and frost of every window fade together.
    private double fadeLevel, fadeFrom, fadeTarget, fadeStartedAt, fadeLength;
    private bool fading;
    private DispatcherTimer? fadeTimer;
    private readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();

    // What the windows are showing now (so a fade tick can set their alphas again without the caller).
    private DimStyle style;
    private double strength, blurRadius;

    public DimLayers(Dispatcher ui) { this.ui = ui; }

    /// <summary>True when frost windows are in use (the style wants them and Windows has not refused the blur; the first frost window made is the test).</summary>
    public bool BlurActive => FocusDimLook.NeedsBlur(style) && !blurBroken;

    /// <summary>Windows refused the blur: Focus Dim only dims until the layers are made again.</summary>
    public bool BlurRefused => blurBroken;

    /// <summary>The windows in the pools (tint and frost), shown or not.</summary>
    public int WindowCount => layers.Sum(l => l.Tints.Count + l.Blurs.Count);

    /// <summary>
    /// Show the dimming: the whole of every monitor except <paramref name="holes"/> (screen pixels), at the strength of the look, fading to full when
    /// <paramref name="show"/> turns true and away when it turns false (the rectangles then stay as they were while it fades). Everything that changed goes in one batch.
    /// </summary>
    public DimBatch Present(IReadOnlyList<MonitorInfo> monitors, IReadOnlyList<(double X, double Y, double W, double H)> holes, bool show, DimStyle style,
        double strength, double blurRadius, (byte R, byte G, byte B) colour, double fadeSeconds, bool force)
    {
        if (disposed) return default;
        var started = System.Diagnostics.Stopwatch.GetTimestamp();
        var wasBlurStyle = FocusDimLook.NeedsBlur(this.style);
        this.style = style; this.strength = strength; this.blurRadius = blurRadius;
        if (layers.Count != monitors.Count || !layers.Select(l => l.Monitor).SequenceEqual(monitors)) Rebuild(monitors);
        if (!FocusDimLook.NeedsBlur(style) || blurBroken) DropFrost();
        else if (!wasBlurStyle) blurBroken = false;

        SetFade(show ? 1 : 0, fadeSeconds, force);
        var ops = new List<Op>();

        // 1. Which rectangle goes on which window (not while fading away: those stay as they are, then go).
        var visible = show || fadeLevel > 0;
        var changes = new List<(MonitorLayer Layer, List<SlotChange> Changes)>();
        foreach (var layer in layers)
        {
            if (show)
            {
                var rects = FocusDimLook.BlurRectsIn(holes, layer.Monitor.X, layer.Monitor.Y, layer.Monitor.Width, layer.Monitor.Height);
                changes.Add((layer, layer.Slots.Update(rects)));
            }
            else if (!visible)
                changes.Add((layer, layer.Slots.Update(Array.Empty<(int, int, int, int)>())));
        }

        // 2. Enough windows for them, and the frost refused or not.
        foreach (var (layer, list) in changes) EnsureWindows(layer, layer.Slots.InUse);
        var look = FocusDimLook.For(style, strength, blurRadius, BlurActive);
        if (!look.UsesBlur) DropFrost();
        var recoloured = NativeFill.SetTintColour(layers.SelectMany(l => l.Tints).Select(t => t.Hwnd).FirstOrDefault(), colour.R, colour.G, colour.B);
        var tintAlpha = AlphaOf(look.TintOpacity * fadeLevel);
        var frostAlpha = AlphaOf(look.BlurOpacity * fadeLevel);

        // 3. One batch for the lot: frost under tint where a pair comes up, moves and sizes for the rest, hides for what is no longer needed.
        var repaint = new List<IntPtr>();
        foreach (var (layer, list) in changes)
        {
            foreach (var change in list)
            {
                var tint = change.Slot < layer.Tints.Count ? layer.Tints[change.Slot] : null;
                var frost = change.Slot < layer.Blurs.Count && look.UsesBlur ? layer.Blurs[change.Slot] : null;
                if (change.Visible)
                {
                    var r = change.Rect;
                    int x = layer.Monitor.X + r.Left, y = layer.Monitor.Y + r.Top, w = r.Right - r.Left, h = r.Bottom - r.Top;
                    if (frost != null) AddShow(ops, frost.Hwnd, frost.Shown, frost.Rect, x, y, w, h, repaint, frostAlpha, a => frost.SetAlpha(a));
                    if (tint != null) AddShow(ops, tint.Hwnd, tint.Shown, tint.Rect, x, y, w, h, repaint, tintAlpha, a => SetTintAlpha(tint, a));
                }
                else
                {
                    if (frost is { Shown: true }) ops.Add(HideOp(frost.Hwnd));
                    if (tint is { Shown: true }) ops.Add(HideOp(tint.Hwnd));
                }
            }
        }

        // 4. Alphas of what is showing (a fade, a new strength or blur amount).
        ApplyAlphas(tintAlpha, frostAlpha, look.UsesBlur);

        var moved = ops.Count;
        Commit(ops);
        MarkPlaced(changes, look.UsesBlur);
        foreach (var hwnd in repaint) NativeFill.Update(hwnd);
        if (recoloured) foreach (var t in layers.SelectMany(l => l.Tints)) if (t.Shown) NativeFill.PaintNow(t.Hwnd);
        TrimPools(changes);
        if (!show && fadeLevel <= 0) HideEverything();

        return new DimBatch(moved, (System.Diagnostics.Stopwatch.GetTimestamp() - started) * 1000.0 / System.Diagnostics.Stopwatch.Frequency);
    }

    // ---- placing

    private void AddShow(List<Op> ops, IntPtr hwnd, bool shown, (int Left, int Top, int Right, int Bottom) was, int x, int y, int w, int h, List<IntPtr> repaint, byte alpha, Action<byte> setAlpha)
    {
        // A window coming up gets its alpha first (so it never flashes at an old strength) and goes to the top of the topmost windows, frost before tint.
        var flags = SwpNoActivate | SwpNoCopyBits;
        IntPtr after = IntPtr.Zero;
        if (!shown) { setAlpha(alpha); flags |= SwpShowWindow; after = PointerNative.HWND_TOPMOST; }
        else
        {
            flags |= SwpNoZOrder;
            if (was.Right - was.Left == w && was.Bottom - was.Top == h) flags |= SwpNoSize;   // a pure move repaints nothing
        }
        if (!shown || was.Right - was.Left != w || was.Bottom - was.Top != h) repaint.Add(hwnd);
        ops.Add(new Op(hwnd, after, x, y, w, h, flags));
    }

    private static Op HideOp(IntPtr hwnd) => new(hwnd, IntPtr.Zero, 0, 0, 0, 0, SwpNoMove | SwpNoSize | SwpNoZOrder | SwpNoActivate | SwpHideWindow);

    /// <summary>All the moves in one batch. If Windows will not batch them they are made one by one, so the screen is never left half done.</summary>
    private static void Commit(List<Op> ops)
    {
        if (ops.Count == 0) return;
        var hdwp = BeginDeferWindowPos(ops.Count);
        foreach (var o in ops)
        {
            if (hdwp == IntPtr.Zero) break;
            hdwp = DeferWindowPos(hdwp, o.Hwnd, o.After, o.X, o.Y, o.W, o.H, o.Flags);
        }
        if (hdwp != IntPtr.Zero && EndDeferWindowPos(hdwp)) return;
        foreach (var o in ops) PointerNative.SetWindowPos(o.Hwnd, o.After, o.X, o.Y, o.W, o.H, o.Flags);
    }

    private void MarkPlaced(List<(MonitorLayer Layer, List<SlotChange> Changes)> changes, bool frostInUse)
    {
        foreach (var (layer, list) in changes)
            foreach (var change in list)
            {
                var tint = change.Slot < layer.Tints.Count ? layer.Tints[change.Slot] : null;
                var frost = change.Slot < layer.Blurs.Count ? layer.Blurs[change.Slot] : null;
                if (tint != null) { tint.Shown = change.Visible; if (change.Visible) tint.Rect = change.Rect; }
                if (frost != null && frostInUse) { frost.Shown = change.Visible; if (change.Visible) frost.Rect = change.Rect; }
                else if (frost != null && !frostInUse) frost.Shown = false;
            }
    }

    /// <summary>
    /// Keep the pool to the windows in use plus <see cref="SpareWindows"/> hidden spares per monitor, closing any hidden windows beyond that. Done after the batch, so
    /// nothing in it names a window that is gone. The spares themselves are made a moment later, when the UI thread is idle (<see cref="FillSpares"/>).
    /// </summary>
    private void TrimPools(List<(MonitorLayer Layer, List<SlotChange> Changes)> changes)
    {
        var missing = false;
        foreach (var (layer, _) in changes)
        {
            var keep = Math.Max(layer.Slots.Trim(layer.SparesFailed ? 0 : SpareWindows), 1);
            while (layer.Tints.Count > keep) { NativeFill.Destroy(layer.Tints[^1].Hwnd); layer.Tints.RemoveAt(layer.Tints.Count - 1); }
            while (layer.Blurs.Count > keep) { layer.Blurs[^1].Close(); layer.Blurs.RemoveAt(layer.Blurs.Count - 1); }
            if (layer.Tints.Count < layer.Slots.Count || (BlurActive && layer.Blurs.Count < layer.Slots.Count)) missing = true;
        }
        if (missing && !spareFillQueued)
        {
            spareFillQueued = true;
            ui.BeginInvoke(DispatcherPriority.ApplicationIdle, new Action(FillSpares));
        }
    }

    /// <summary>Make the hidden spare windows (tint, and frost while the style wants it) up to the size of every pool. They are never shown here.</summary>
    private void FillSpares()
    {
        spareFillQueued = false;
        if (disposed) return;
        try
        {
            foreach (var layer in layers)
            {
                EnsureWindows(layer, layer.Slots.Count);
                if (layer.Tints.Count < layer.Slots.Count) { layer.SparesFailed = true; layer.Slots.Trim(0); }   // Windows would not make them: go without
            }
        }
        catch (Exception e) { Log.Warn("Focus Dim: could not make the spare windows: " + e.Message); }
    }

    private void HideEverything()
    {
        var ops = new List<Op>();
        foreach (var layer in layers)
        {
            foreach (var t in layer.Tints) if (t.Shown) { ops.Add(HideOp(t.Hwnd)); t.Shown = false; }
            foreach (var b in layer.Blurs) if (b.Shown) { ops.Add(HideOp(b.Hwnd)); b.Shown = false; }
            layer.Slots.Reset();                       // forgets the rectangles, keeps the (hidden) windows for the next Focus Dim on
        }
        Commit(ops);
    }

    // ---- the pools

    /// <summary>Make windows until the pool has <paramref name="needed"/> (the ones that carry a rectangle now; the spares are made by <see cref="FillSpares"/>).</summary>
    private void EnsureWindows(MonitorLayer layer, int needed)
    {
        while (layer.Tints.Count < needed)
        {
            try
            {
                var hwnd = NativeFill.MakeTint();
                layer.Tints.Add(new TintPiece { Hwnd = hwnd });
            }
            catch (Exception e) { Log.Warn("Focus Dim: could not make a dimming window: " + e.Message); break; }
        }
        if (!FocusDimLook.NeedsBlur(style) || blurBroken) return;
        while (layer.Blurs.Count < needed)
        {
            var piece = BlurPiece.Create(layer.Monitor);
            if (piece == null)
            {
                if (layers.All(l => l.Blurs.Count == 0))
                {
                    Log.Info("Focus Dim: Windows would not blur the screen here, so it only dims");
                    blurBroken = true;
                }
                else if (!warnedLater) { warnedLater = true; Log.Warn("Focus Dim: Windows would not blur one more frosted window, so part of the screen is only dimmed"); }
                break;
            }
            layer.Blurs.Add(piece);
        }
        if (blurBroken) DropFrost();
    }

    private void DropFrost()
    {
        foreach (var layer in layers)
        {
            if (layer.Blurs.Count == 0) continue;
            var ops = new List<Op>();
            foreach (var b in layer.Blurs) { if (b.Shown) ops.Add(HideOp(b.Hwnd)); b.Shown = false; }
            Commit(ops);
            foreach (var b in layer.Blurs) b.Close();
            layer.Blurs.Clear();
        }
    }

    private void Rebuild(IReadOnlyList<MonitorInfo> monitors)
    {
        DestroyAll();
        foreach (var m in monitors) layers.Add(new MonitorLayer { Monitor = m });
        fadeLevel = 0; fadeTarget = 0; fading = false; fadeTimer?.Stop();
    }

    private void DestroyAll()
    {
        foreach (var layer in layers)
        {
            foreach (var t in layer.Tints) NativeFill.Destroy(t.Hwnd);
            foreach (var b in layer.Blurs) b.Close();
        }
        layers.Clear();
    }

    // ---- alpha and the fade

    private static byte AlphaOf(double opacity) => (byte)Math.Round(Math.Clamp(opacity, 0, 1) * 255);

    private static void SetTintAlpha(TintPiece t, byte a)
    {
        if (t.Alpha == a) return;
        t.Alpha = a;
        try { NativeFill.SetAlpha(t.Hwnd, a); } catch (Exception e) { Log.Warn("Focus Dim: could not set the strength: " + e.Message); }
    }

    private void ApplyAlphas(byte tintAlpha, byte frostAlpha, bool frostInUse)
    {
        foreach (var layer in layers)
        {
            foreach (var t in layer.Tints) if (t.Shown) SetTintAlpha(t, tintAlpha);
            if (frostInUse) foreach (var b in layer.Blurs) if (b.Shown) b.SetAlpha(frostAlpha);
        }
    }

    private void SetFade(double target, double seconds, bool force)
    {
        if (target == fadeTarget)
        {
            if (force && fadeLevel != target) { fadeLevel = target; StopFade(); }
            return;
        }
        fadeTarget = target;
        if (seconds <= 0.002) { fadeLevel = target; StopFade(); return; }
        fadeFrom = fadeLevel; fadeStartedAt = clock.Elapsed.TotalSeconds; fadeLength = seconds; fading = true;
        fadeTimer ??= new DispatcherTimer(DispatcherPriority.Render, ui) { Interval = TimeSpan.FromMilliseconds(16) };
        fadeTimer.Tick -= FadeTick;
        fadeTimer.Tick += FadeTick;
        fadeTimer.Start();
    }

    private void StopFade() { fading = false; fadeTimer?.Stop(); }

    private void FadeTick(object? sender, EventArgs e)
    {
        if (!fading || disposed) { StopFade(); return; }
        var t = Math.Clamp((clock.Elapsed.TotalSeconds - fadeStartedAt) / fadeLength, 0, 1);
        var eased = t < 0.5 ? 2 * t * t : 1 - Math.Pow(-2 * t + 2, 2) / 2;          // slow at both ends, as the old fade was
        fadeLevel = fadeFrom + (fadeTarget - fadeFrom) * eased;
        try
        {
            var look = FocusDimLook.For(style, strength, blurRadius, BlurActive);
            ApplyAlphas(AlphaOf(look.TintOpacity * fadeLevel), AlphaOf(look.BlurOpacity * fadeLevel), look.UsesBlur);
            if (t >= 1)
            {
                StopFade();
                if (fadeTarget <= 0) HideEverything();
            }
        }
        catch (Exception ex) { Log.Warn("Focus Dim could not fade: " + ex.Message); StopFade(); }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        StopFade();
        DestroyAll();
    }
}
