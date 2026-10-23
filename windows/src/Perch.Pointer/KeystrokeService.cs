using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;

namespace Perch.Pointer;

/// <summary>
/// Keystrokes: watches the keyboard (the keyboard hook tells it about every key but never swallows or changes one), shows the keys as key caps on
/// screen, and plays keyboard sounds. Nothing typed is ever kept: a key goes into the model that decides what is showing, and is forgotten when it
/// fades. While a password field has the keyboard (or Windows cannot say), nothing is shown or heard at all.
/// </summary>
internal sealed class KeystrokeService : IPointerFilter, IKeyObserver, IDisposable
{
    private sealed class Surface
    {
        public required OverlayWindow Window;
        public required KeyCapsLayer Layer;
    }

    [DllImport("user32.dll")] private static extern uint MapVirtualKeyW(uint code, uint mapType);

    private readonly Dispatcher ui;
    private readonly Func<IReadOnlyList<MonitorInfo>> monitors;
    private readonly KeystrokeModel model = new();
    private readonly KeySoundPlayer sound = new();
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly Dictionary<int, Surface> surfaces = new();
    private readonly DispatcherTimer expiry;
    private PasswordFocusWatcher? passwords;
    private KeystrokeSettings settings = new();
    private volatile bool wanted;
    private KeystrokeDisplay? shown;
    private bool cleanupQueued;

    public KeystrokeService(Dispatcher ui, Func<IReadOnlyList<MonitorInfo>> monitors)
    {
        this.ui = ui; this.monitors = monitors;
        expiry = new DispatcherTimer(DispatcherPriority.Normal, ui);
        expiry.Tick += (_, _) => { expiry.Stop(); Refresh(); };
    }

    // ---- IPointerFilter (it only listens to the keyboard, so it does nothing with the pointer)

    public bool WantsMoves => false;
    public bool OnMove(int x, int y, string? device) => false;
    public bool OnWheel(int delta, bool horizontal, string? device) => false;
    public bool OnButton(int hidBit, bool down, string? device) => false;

    // ---- IKeyObserver (hook thread: queue the key and return)

    public bool WantsKeys => wanted;

    public void OnAnyKey(ushort vk, uint scanCode, bool down, bool repeat)
    {
        try { ui.BeginInvoke(DispatcherPriority.Normal, new Action(() => Handle(vk, down, repeat))); }
        catch { /* shutting down */ }
    }

    // ---- settings

    public bool IsOn => settings.Enabled;

    public void Apply(KeystrokeSettings s)
    {
        var was = settings.Enabled;
        settings = s.Clamped();
        model.Mode = settings.DisplayMode;
        model.Duration = settings.Duration;
        wanted = settings.Enabled;
        if (!settings.Enabled)
        {
            if (was) Stop();
            return;
        }
        passwords ??= StartPasswordWatcher();
        sound.SetRunning(settings.SoundEnabled);
        if (settings.SoundEnabled) sound.Use(settings.SoundPack);
        // A change to the look takes effect on what is showing now.
        foreach (var surface in surfaces.Values) surface.Layer.Clear();
        shown = null;
        Refresh();
    }

    private static PasswordFocusWatcher StartPasswordWatcher() { var w = new PasswordFocusWatcher(); w.Start(); return w; }

    private void Stop()
    {
        model.Reset();
        expiry.Stop();
        sound.SetRunning(false);
        passwords?.Dispose(); passwords = null;
        DropWindows();
    }

    public void Dispose() { wanted = false; Stop(); }

    // ---- keys

    private double Now => clock.Elapsed.TotalSeconds;

    private static string? CharFor(int vk)
    {
        var c = MapVirtualKeyW((uint)vk, 2);
        if (c == 0 || (c & 0x80000000) != 0) return null;
        return ((char)c).ToString();
    }

    private void Handle(ushort vk, bool down, bool repeat)
    {
        if (!settings.Enabled || vk is 0 or 0xFF or 0xE7) return;
        // Nothing is shown or heard while a password field has the keyboard.
        if (passwords?.PasswordFocusedOrUnknown ?? true)
        {
            if (shown != null) { model.Reset(); Refresh(); }
            return;
        }
        var now = Now;
        if (KeyCaps.IsModifier(vk))
        {
            if (!repeat) Play(vk, down);
            if (settings.ShowKeys) { model.Modifier(vk, down, now); Refresh(); }
            return;
        }
        if (!down) { Play(vk, false); return; }
        if (!repeat) Play(vk, true);
        if (settings.ShowKeys) { model.KeyDown(vk, CharFor(vk), now, repeat); Refresh(); }
    }

    private void Play(int vk, bool down)
    {
        if (!settings.SoundEnabled || (!down && !settings.KeyUpSounds)) return;
        if (settings.ReturnBell && KeyboardSoundPacks.IsReturnKey(vk) && sound.HasBell)
        {
            sound.PlayBell(down, settings.SoundVolume);            // the bell takes the place of Return's usual sound
            return;
        }
        sound.Play(vk, down, settings.SoundVolume, settings.SoundSpread);
    }

    /// <summary>A few keys, so a pack can be heard from the settings page without turning anything on.</summary>
    public void TrySound(KeystrokeSettings s)
    {
        sound.SetRunning(true);
        sound.Use(s.SoundPack);
        var keys = new[] { 0x48, 0x45, 0x54, 0x4B, 0x20, 0x0D };            // h e t k space enter
        for (var i = 0; i < keys.Length; i++)
        {
            var vk = keys[i];
            var t = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = TimeSpan.FromMilliseconds(150 + 120 * i) };
            t.Tick += (_, _) =>
            {
                t.Stop();
                sound.Play(vk, true, s.SoundVolume, s.SoundSpread);
                var up = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = TimeSpan.FromMilliseconds(70) };
                up.Tick += (_, _) => { up.Stop(); if (s.KeyUpSounds) sound.Play(vk, false, s.SoundVolume, s.SoundSpread); };
                up.Start();
            };
            t.Start();
        }
        var end = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = TimeSpan.FromSeconds(1.6) };
        end.Tick += (_, _) => { end.Stop(); if (!(settings.Enabled && settings.SoundEnabled)) sound.SetRunning(false); };
        end.Start();
    }

    /// <summary>The typewriter bell once, so it can be heard from the settings page without turning anything on.</summary>
    public void TryBell(KeystrokeSettings s)
    {
        sound.SetRunning(true);
        var ring = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = TimeSpan.FromMilliseconds(150) };
        ring.Tick += (_, _) => { ring.Stop(); sound.PlayBell(true, s.SoundVolume); };
        ring.Start();
        var end = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = TimeSpan.FromSeconds(1.5) };
        end.Tick += (_, _) => { end.Stop(); if (!(settings.Enabled && settings.SoundEnabled)) sound.SetRunning(false); };
        end.Start();
    }

    // ---- showing

    /// <summary>Make the screens show what the model says, and come back when it is time for it to go.</summary>
    private void Refresh()
    {
        var now = Now;
        var display = settings.ShowKeys ? model.Display(now) : null;
        expiry.Stop();
        if (display != null && model.TimeLeft(now) is { } left) { expiry.Interval = TimeSpan.FromSeconds(left + 0.02); expiry.Start(); }
        if (display == null && shown == null) return;
        shown = display;
        if (display == null)
        {
            foreach (var surface in surfaces.Values) surface.Layer.Hide();
            QueueCleanup();
            return;
        }
        var targets = Targets();
        foreach (var (id, surface) in surfaces) if (!targets.Contains(id)) surface.Layer.Hide();
        foreach (var id in targets)
        {
            if (!surfaces.TryGetValue(id, out var surface)) surface = Make(id);
            if (surface == null) continue;
            surface.Layer.Configure(settings, System.Windows.SystemParameters.WindowGlassColor, () => PlacingArea(surface.Window));
            surface.Layer.Show(display);
        }
    }

    private HashSet<int> Targets()
    {
        var list = monitors();
        var ids = new HashSet<int>();
        if (list.Count == 0) return ids;
        switch (settings.Screens)
        {
            case KeystrokeScreens.All: for (var i = 0; i < list.Count; i++) ids.Add(i); break;
            case KeystrokeScreens.Main: ids.Add(Math.Max(list.ToList().FindIndex(m => m.Primary), 0)); break;
            default:
                var (x, y) = PointerNative.Cursor();
                var at = list.ToList().FindIndex(m => x >= m.X && x < m.X + m.Width && y >= m.Y && y < m.Y + m.Height);
                ids.Add(Math.Max(at, 0));
                break;
        }
        return ids;
    }

    /// <summary>Where the key caps may sit on a screen: inside a margin, with extra room at the bottom for the taskbar.</summary>
    private Rect PlacingArea(OverlayWindow window)
    {
        var w = window.Surface.Width; var h = window.Surface.Height;
        if (double.IsNaN(w) || w <= 0) return Rect.Empty;
        const double margin = 28, taskbar = 52;
        var bottom = margin + (settings.Position.Vertical() <= 0 ? taskbar : 0);
        return new Rect(margin, margin, Math.Max(w - margin * 2, 10), Math.Max(h - margin - bottom, 10));
    }

    private Surface? Make(int id)
    {
        try
        {
            var list = monitors();
            if (id >= list.Count) return null;
            var window = new OverlayWindow(list[id]);
            window.Present();
            window.FadeTo(1, 0);
            var surface = new Surface { Window = window, Layer = new KeyCapsLayer(window.Surface) };
            surfaces[id] = surface;
            return surface;
        }
        catch (Exception e) { Log.Warn("Keystrokes could not make an overlay: " + e.Message); return null; }
    }

    /// <summary>Take the windows off screen a moment after the last key has faded, so nothing sits over the screen for no reason.</summary>
    private void QueueCleanup()
    {
        if (cleanupQueued) return;
        cleanupQueued = true;
        var t = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromSeconds(0.5) };
        t.Tick += (_, _) => { t.Stop(); cleanupQueued = false; if (shown == null) DropWindows(); };
        t.Start();
    }

    private void DropWindows()
    {
        foreach (var surface in surfaces.Values)
        {
            try { surface.Layer.Detach(); surface.Window.CloseQuietly(); } catch (Exception e) { Log.Warn("Could not close a Keystrokes overlay: " + e.Message); }
        }
        surfaces.Clear();
    }

    /// <summary>The screens changed: overlays made for the old layout are thrown away and made again when needed.</summary>
    public void ScreensChanged() { DropWindows(); shown = null; if (settings.Enabled) Refresh(); }
}
