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

    /// <summary>
    /// Makes the camera for Mirror. Perch.Mirror (which needs the Windows 10 camera APIs) sets this when the app starts, so this project does not
    /// have to be built against them. Null means the Mirror cannot show a camera.
    /// </summary>
    public static Func<Presenting.ICameraSource>? CameraFactory { get; set; }

    /// <summary>The presenting tools, for the tray menu: whether each is on, and a way to turn it on or off.</summary>
    public static bool KeepAwakeOn => Current?.KeepAwake.IsOn ?? false;
    public static DateTime? KeepAwakeEndsAt => Current?.KeepAwake.EndsAt;
    public static void ToggleKeepAwake() => Current?.ToggleKeepAwake();
    public static bool KeepAwakeDisplaySleep => Current?.KeepAwakeDisplaySleep ?? false;
    public static void ToggleKeepAwakeDisplaySleep() => Current?.ToggleKeepAwakeDisplaySleep();
    public static void KeepAwakeFor(int? minutes) { var rt = Current; if (rt == null) return; rt.KeepAwake.TurnOn(minutes, useDefault: false); Overlay.FlashHud.Show(minutes is { } m ? "Keep Awake on for " + KeepAwakeSettings.Title(m) : "Keep Awake on"); }
    /// <summary>How Keep Awake is on, in words ("until 5:00 pm, 2h 5m left", "while Teams is running"); "off" when it is not.</summary>
    public static string KeepAwakeDescription => Current?.KeepAwake.Description ?? "off";
    /// <summary>Turn Keep Awake on until a typed time such as "5pm". Returns an error to show, or null when it worked.</summary>
    public static string? KeepAwakeUntil(string typed)
    {
        var rt = Current; if (rt == null) return "Perch is not ready yet.";
        if (KeepAwakeSchedules.ParseTime(typed, DateTime.Now) is not { } end) return "That is not a time I can read. Try 5pm, 5:30 pm or 17:30.";
        rt.KeepAwake.TurnOnUntil(end);
        Overlay.FlashHud.Show("Keep Awake on, " + rt.KeepAwake.Description);
        return null;
    }
    /// <summary>Turn Keep Awake on while an app is running. Returns an error to show, or null when it worked.</summary>
    public static string? KeepAwakeWhile(int pid)
    {
        var rt = Current; if (rt == null) return "Perch is not ready yet.";
        if (!rt.KeepAwake.TurnOnWhileRunning(pid)) return "That app has already quit.";
        Overlay.FlashHud.Show("Keep Awake on, " + rt.KeepAwake.Description);
        return null;
    }
    public static IReadOnlyList<(int Pid, string Name, string Title)> KeepAwakeApps() => Perch.Pointer.Presenting.KeepAwakeService.RunningApps();
    /// <summary>Automation: turn Keep Awake on for the usual time (or off), with a short message on screen.</summary>
    public static void KeepAwakeUsual() { var rt = Current; if (rt == null) return; rt.KeepAwake.TurnOn(); Overlay.FlashHud.Show("Keep Awake on, " + rt.KeepAwake.Description); }
    public static void KeepAwakeOff() { var rt = Current; if (rt == null) return; if (rt.KeepAwake.IsOn) { rt.KeepAwake.TurnOff(); Overlay.FlashHud.Show("Keep Awake off"); } }
    public static void SetFocusDim(bool on) { if (FocusDimOn != on) ToggleFocusDim(); }
    public static void SetHideDesktop(bool on) { if (DesktopHidden != on) ToggleHideDesktop(); }
    public static void SetMirror(bool on) { if (MirrorOn != on) ToggleMirror(); }
    public static void SetKeystrokes(bool on) { if (KeystrokesOn != on) ToggleKeystrokes(); }
    public static void SetCursorRing(bool on) { if (CursorRingOn != on) ToggleCursorRing(); }
    public static void SetCursorWrap(bool on) { if (CursorWrapOn != on) ToggleCursorWrap(); }
    public static void SetAutoHideCursor(bool on) { if (AutoHideCursorOn != on) ToggleAutoHideCursor(); }
    public static void SetSpotlight(bool on) { if (SpotlightOn != on) ToggleSpotlight(); }
    /// <summary>A short message in the corner of the screen (a refused link, a command that did something).</summary>
    public static void Flash(string message) => Overlay.FlashHud.Show(message);
    public static bool DesktopHidden => Current?.Desktop.DesktopHidden ?? false;
    public static void ToggleHideDesktop() => Current?.ToggleHideDesktop();
    public static bool FocusDimOn => Current?.Desktop.DimOn ?? false;
    public static void ToggleFocusDim() => Current?.ToggleFocusDim();
    public static bool MirrorOn => Current?.Mirror.IsOn ?? false;
    public static void ToggleMirror() => Current?.ToggleMirror();

    /// <summary>The pointer tools. Whether each is on is a setting (all off to begin with); the tray menu, Home, buttons and automation switch them.</summary>
    public static bool CursorWrapOn => Current?.CursorWrapOn ?? false;
    public static bool AutoHideCursorOn => Current?.AutoHideCursorOn ?? false;
    public static bool SpotlightOn => Current?.SpotlightOn ?? false;
    public static void ToggleCursorWrap() => Current?.ToggleCursorWrap();
    public static void ToggleAutoHideCursor() => Current?.ToggleAutoHideCursor();
    public static void ToggleSpotlight() => Current?.ToggleSpotlight();
    /// <summary>Shine the spotlight on the pointer now (automation, and the Try it button), whether or not the double tap is switched on.</summary>
    public static void ShowSpotlight() => Current?.Tools.ShowSpotlight();
    /// <summary>Show the Mouse Jump map now.</summary>
    public static void ShowMouseJump() => Current?.Tools.ShowJump();

    // ---- Always On Top and Workspaces (the window tools)

    /// <summary>True while any window is pinned on top.</summary>
    public static bool AlwaysOnTopOn => Current?.Pins.Any ?? false;
    /// <summary>"2 windows" while some are pinned, else null.</summary>
    public static string? AlwaysOnTopDetail => Current?.Pins.Detail;
    /// <summary>The pinned windows, for the page and the tray menu.</summary>
    public static IReadOnlyList<(long Handle, string Label)> PinnedWindows => Current?.Pins.Entries ?? Array.Empty<(long, string)>();

    /// <summary>Pin the front window, or unpin it when it is pinned (the tray menu, Home, buttons). Says what happened on screen. Returns the message.</summary>
    public static string ToggleAlwaysOnTop()
    {
        var rt = Current; if (rt == null) return "Perch is not ready yet.";
        var r = rt.Pins.Toggle();
        Overlay.FlashHud.Show(r.Message, 2.2);
        return r.Message;
    }

    /// <summary>Automation: on pins the front window, off lets every pinned window go, toggle pins or unpins the front window. Ok is false (a mistake of the request, with the reason) when nothing could be done.</summary>
    public static (bool Ok, string Message) AlwaysOnTop(string verb)
    {
        var rt = Current; if (rt == null) return (false, "Perch is not ready yet.");
        switch (verb)
        {
            case "off":
            {
                var n = rt.Pins.UnpinAll();
                var text = n == 0 ? "No windows were pinned" : n == 1 ? "Unpinned 1 window" : $"Unpinned {n} windows";
                if (n > 0) Overlay.FlashHud.Show(text, 2.2);
                return (true, text);
            }
            case "on":
            {
                var r = rt.Pins.PinFront();
                if (r.Ok) Overlay.FlashHud.Show(r.Message, 2.2);
                return (r.Ok, r.Message);
            }
            default:
            {
                var r = rt.Pins.Toggle();
                Overlay.FlashHud.Show(r.Message, 2.2);
                return (r.Ok, r.Message);
            }
        }
    }

    /// <summary>Let every pinned window go (the tray menu and the page).</summary>
    public static void UnpinAll() { var rt = Current; if (rt == null) return; if (rt.Pins.UnpinAll() > 0) Overlay.FlashHud.Show("Unpinned every window", 2.2); }

    // ---- Zoom, Draw and the break timer

    /// <summary>True while a still zoom or a drawing is on screen.</summary>
    public static bool ZoomShowing => Current?.ZoomTools.ZoomShowing ?? false;
    /// <summary>Draw is on.</summary>
    public static bool DrawShowing => Current?.ZoomTools.DrawShowing ?? false;
    /// <summary>The break timer for the automation API: phase (idle, running, expired), seconds left, seconds over. Read on the UI thread.</summary>
    public static (string Phase, int? SecondsLeft, int? OverSeconds) BreakState() => Current?.ZoomTools.BreakState() ?? ("idle", null, null);
    /// <summary>What turned Keep Awake on, for the automation API: manual, app or schedule.</summary>
    public static string KeepAwakeMode => Current?.KeepAwake.Mode ?? "manual";
    /// <summary>Why Keep Awake is on but not holding the PC awake right now, or the app it waits for (read on the UI thread).</summary>
    public static string? KeepAwakeReason => Current?.KeepAwake is { IsOn: true } k ? k.PausedFor ?? (k.Mode == "app" && k.WatchedApp != null ? $"while {k.WatchedApp} is running" : k.Mode == "schedule" ? "by schedule" : null) : null;
    /// <summary>
    /// The cameras Windows lists, and the one Mirror is set to use (null for the usual one). It only lists: a camera is never opened, so nothing asks for permission and no light comes on.
    /// The list Mirror found last is used when there is one; otherwise the camera source is asked once (up to 3 seconds).
    /// </summary>
    public static async Task<(IReadOnlyList<(string Id, string Name)> Cameras, string? Selected)> MirrorCamerasAsync(Perch.Core.Config.AppConfig config)
    {
        var known = Current?.Mirror.Cameras;
        IReadOnlyList<(string Id, string Name)> list = (known ?? Array.Empty<Perch.Pointer.Presenting.CameraInfo>()).Select(c => (c.Id, c.Name)).ToList();
        if (list.Count == 0 && CameraFactory is { } factory)
        {
            try
            {
                await using var probe = factory();
                var found = await probe.ListAsync().WaitAsync(TimeSpan.FromSeconds(3)).ConfigureAwait(false);
                list = found.Select(c => (c.Id, c.Name)).ToList();
            }
            catch (Exception e) when (e is TimeoutException or InvalidOperationException or System.Runtime.InteropServices.COMException or UnauthorizedAccessException) { }
        }
        return (list, PointerConfig.Mirror(config).CameraID);
    }
    /// <summary>True while the break timer is on screen.</summary>
    public static bool BreakRunning => Current?.ZoomTools.BreakRunning ?? false;
    /// <summary>Starts the still zoom (ends it when it is showing). Ok is false, with the reason, when it could not.</summary>
    public static (bool Ok, string Message) ShowZoom() => Current?.ZoomTools.ShowZoom() ?? (false, "Perch is not ready yet.");
    public static (bool Ok, string Message) ShowDraw() => Current?.ZoomTools.ShowDraw() ?? (false, "Perch is not ready yet.");
    public static (bool Ok, string Message) ToggleLiveDraw() => Current?.ZoomTools.ToggleLive() ?? (false, "Perch is not ready yet.");
    public static (bool Ok, string Message) ToggleCovers() => Current?.ZoomTools.Cover.ToggleCovers() ?? (false, "Perch is not ready yet.");
    public static (bool Ok, string Message) ToggleCoverEdit() => Current?.ZoomTools.Cover.ToggleEdit() ?? (false, "Perch is not ready yet.");
    public static (bool Ok, string Message) ToggleCurtain() => Current?.ZoomTools.Cover.ToggleCurtain() ?? (false, "Perch is not ready yet.");
    public static bool CoversOn => Current?.ZoomTools.Cover.CoversOn ?? false;
    public static bool CurtainOn => Current?.ZoomTools.Cover.CurtainOn ?? false;
    public static (bool Ok, string Message) ToggleLiveDrawThrough() => Current?.ZoomTools.ToggleLiveThrough() ?? (false, "Perch is not ready yet.");
    public static LiveDrawMode LiveDrawState => Current?.ZoomTools.LiveMode ?? LiveDrawMode.Off;
    /// <summary>Starts the break timer for the given minutes (the setting's when null). <paramref name="toggle"/>: starting it while it runs ends it (the tray and buttons); automation starts it again instead.</summary>
    public static (bool Ok, string Message) StartBreak(int? minutes, bool toggle) => Current?.ZoomTools.StartBreak(minutes, toggle) ?? (false, "Perch is not ready yet.");
    public static (bool Ok, string Message) StopBreak() => Current?.ZoomTools.StopBreak() ?? (true, "No break is running");

    /// <summary>The saved workspaces (id and name), for the tray menu.</summary>
    public static IReadOnlyList<(string Id, string Name)> WorkspaceList() =>
        Current?.Workspaces.List().Select(w => (w.Id, w.Name)).ToList() ?? new List<(string, string)>();

    public static bool WorkspaceRunning => Current?.Workspaces.IsRunning ?? false;

    /// <summary>Run a workspace by id or name in the background. Returns an error to show, or null when it has started (what it did is shown on screen when it ends).</summary>
    public static string? RunWorkspace(string idOrName)
    {
        var rt = Current; if (rt == null) return "Perch is not ready yet.";
        var (workspace, error) = rt.Workspaces.Find(idOrName);
        if (workspace == null) return error;
        return rt.Workspaces.Start(workspace);
    }

    /// <summary>Whether Keystrokes is on.</summary>
    public static bool KeystrokesOn => Current?.KeystrokesAreOn ?? false;

    /// <summary>Turn Keystrokes on or off (the tray menu).</summary>
    public static void ToggleKeystrokes() => Current?.ToggleKeystrokes();

    /// <summary>Turn "show the cursor ring at all times" on or off (the tray menu).</summary>
    public static void ToggleCursorRing() => Current?.ToggleRing();

    // ---- Audio switching and persistent mute

    private static Audio.AudioService? audioSubscribed;
    private static event Action? audioChanged;
    public static event Action? AudioChanged
    {
        add { SyncAudioSub(); audioChanged += value; }
        remove { audioChanged -= value; }
    }
    private static void SyncAudioSub()
    {
        var cur = Current?.Audio;
        if (ReferenceEquals(cur, audioSubscribed)) return;
        if (audioSubscribed != null) audioSubscribed.Changed -= RelayAudioChanged;
        audioSubscribed = cur;
        if (audioSubscribed != null) audioSubscribed.Changed += RelayAudioChanged;
    }
    private static void RelayAudioChanged() => audioChanged?.Invoke();

    public static bool AudioAvailable => Current?.Audio != null;
    public static Perch.Pointer.Core.Audio.AudioMenuModel AudioMenu() => Current?.Audio.MenuModel() ?? Perch.Pointer.Core.Audio.AudioMenuModel.Empty;
    public static IReadOnlyList<Perch.Pointer.Core.Audio.AudioPageRow> AudioRows() => Current?.Audio.DeviceRows() ?? Array.Empty<Perch.Pointer.Core.Audio.AudioPageRow>();
    public static (bool Ok, string Message, System.Text.Json.Nodes.JsonNode? Value, string? Code) AudioCommand(string verb, string? device, string? scope) =>
        Current?.Audio.Command(verb, device, scope) ?? (false, "Audio is not available.", null, "unsupported");
    public static string ChooseAudioDefault(string uid, Perch.Pointer.Core.Audio.AudioScope scope) => Current?.Audio.ChooseDefault(uid, scope) ?? "Could not change device";
    public static string SetAudioMuted(bool muted, string uid, Perch.Pointer.Core.Audio.AudioScope scope) => Current?.Audio.SetMuted(muted, uid, scope) ?? "Could not change device";

    public static string? TalkShortcutProblem => Current?.Mic.TalkShortcutProblem;
    public static string? MuteShortcutProblem => Current?.Mic.MuteShortcutProblem;

    // ---- Teleprompter

    public static bool TeleprompterAvailable => Current?.Teleprompter != null;
    public static bool TeleprompterShowing => Current?.Teleprompter.IsShowing ?? false;
    public static bool TeleprompterRunning => Current?.Teleprompter.IsRunning ?? false;
    public static Perch.Pointer.Core.Teleprompter.TeleprompterMode TeleprompterMode => Current?.Teleprompter.Mode ?? Perch.Pointer.Core.Teleprompter.TeleprompterMode.Manual;
    public static string? TeleprompterScriptTitle => Current?.Teleprompter.CurrentTitle;
    public static (bool Showing, bool Running, Perch.Pointer.Core.Teleprompter.TeleprompterMode Mode, string? Script) TeleprompterSnapshot() =>
        Current?.Teleprompter is { } tp ? (tp.IsShowing, tp.IsRunning, tp.Mode, tp.CurrentTitle) : (false, false, Perch.Pointer.Core.Teleprompter.TeleprompterMode.Manual, null);

    public static void TeleprompterShow() => Current?.Teleprompter.Show();
    public static void TeleprompterHide() => Current?.Teleprompter.Hide();
    public static void TeleprompterToggle() => Current?.Teleprompter.Toggle();
    public static void TeleprompterPlay() => Current?.Teleprompter.Play();
    public static void TeleprompterPause() => Current?.Teleprompter.Pause();
    public static void TeleprompterTogglePlay() => Current?.Teleprompter.TogglePlay();
    public static void TeleprompterSetSpeed(int wpm) => Current?.Teleprompter.SetSpeed(wpm);
    public static void TeleprompterFaster() => Current?.Teleprompter.Faster();
    public static void TeleprompterSlower() => Current?.Teleprompter.Slower();
    public static void TeleprompterJumpSentences(int steps) => Current?.Teleprompter.JumpSentences(steps);
    public static void TeleprompterJumpSections(int steps) => Current?.Teleprompter.JumpSections(steps);
    public static void TeleprompterStep(int steps) => Current?.Teleprompter.Step(steps);

    public static async Task<(bool Ok, string Message, string? Code)> OpenTeleprompterScriptAsync(string? name, string? id)
    {
        var tp = Current?.Teleprompter;
        if (tp == null) return (false, "Perch is not ready yet.", null);
        var (script, error, code) = await tp.OpenMatchAsync(name, id).ConfigureAwait(false);
        return script != null ? (true, $"Opened {script.Title}", null) : (false, error ?? "That script is not in the library.", code);
    }

    public static async Task<(bool Ok, string Message, string? Code)> LoadTeleprompterFileAsync(string path, string? title)
    {
        var tp = Current?.Teleprompter;
        if (tp == null) return (false, "Perch is not ready yet.", null);
        var err = await tp.ImportFileAsync(path, title).ConfigureAwait(false);
        return err == null ? (true, "Loaded script", null) : (false, err, err.Contains("no file", StringComparison.OrdinalIgnoreCase) ? "not-found" : "validation-failed");
    }

    public static void LoadTeleprompterText(string text, string? title)
    {
        var tp = Current?.Teleprompter;
        if (tp != null) _ = tp.LoadTextAsync(text, title);
    }

    // ---- Scenes

    public static SceneStatus ActiveScene => Current?.Scenes.Status ?? new SceneStatus(false);
    public static IReadOnlyList<(string Id, string Name, string Icon)> SceneList() =>
        Current != null ? SceneStore.Read(Current.Host.Config).Select(s => (s.Id, s.Name, s.SafeIcon)).ToList() : Array.Empty<(string, string, string)>();
    public static (bool Ok, string Message, string? Code) ActivateScene(string idOrName) =>
        Current?.Scenes.Activate(idOrName, by: "manual") ?? (false, "Perch is not ready yet.", null);
    public static (bool Ok, string Message) DeactivateScene() =>
        Current?.Scenes.Deactivate(manual: true) ?? (true, "No scene is active");
    public static (bool Ok, string Message, string? Code) ToggleScene(string idOrName) =>
        Current?.Scenes.Toggle(idOrName) ?? (false, "Perch is not ready yet.", null);

    // ---- Talk Timer

    public static TalkTimerStatus TalkTimerStatus => Current?.TalkTimer.Status ?? TalkTimerStatus.Idle;
    public static int TalkTimerDefaultMinutes => Current != null ? PointerConfig.TalkTimer(Current.Host.Config).DurationMinutes : 30;
    public static (bool Ok, string Message) StartTalkTimer(int? minutes = null) =>
        Current?.TalkTimer.Start(minutes) ?? (false, "Perch is not ready yet.");
    public static (bool Ok, string Message) StopTalkTimer() =>
        Current?.TalkTimer.Stop() ?? (true, "Talk timer is already off");
    public static (bool Ok, string Message) PauseTalkTimer() =>
        Current?.TalkTimer.Pause() ?? (true, "Talk timer is not running");
    public static (bool Ok, string Message) ResumeTalkTimer() =>
        Current?.TalkTimer.Resume() ?? (true, "Talk timer is not paused");
    public static (bool Ok, string Message) ToggleTalkTimer(int? minutes = null) =>
        Current?.TalkTimer.Toggle(minutes) ?? (false, "Perch is not ready yet.");
    public static (bool Ok, string Message) AdjustTalkTimer(int minutes) =>
        Current?.TalkTimer.Adjust(minutes) ?? (false, "Perch is not ready yet.");

    // ---- Desk KVM

    public static DeskKvmStatus DeskKvmStatus => Current?.DeskKvm.Status ?? DeskKvmStatus.Empty;
    public static Task RefreshDeskKvmMonitorsAsync() => Current?.DeskKvm.RefreshMonitorsAsync() ?? Task.CompletedTask;
    public static Task<(bool Ok, string Message)> SetDeskKvmBrightnessAsync(int value, string? display = null) =>
        Current?.DeskKvm.SetBrightnessAsync(value, display) ?? Task.FromResult((false, "Perch is not ready yet."));
    public static Task<(bool Ok, string Message)> SetDeskKvmContrastAsync(int value, string? display = null) =>
        Current?.DeskKvm.SetContrastAsync(value, display) ?? Task.FromResult((false, "Perch is not ready yet."));
    public static Task<(bool Ok, string Message)> SetDeskKvmInputAsync(string source, string? display = null) =>
        Current?.DeskKvm.SetInputAsync(source, display) ?? Task.FromResult((false, "Perch is not ready yet."));
    public static Task<(bool Ok, string Message)> SwitchDeskKvmHostAsync(int channel, string? device = null) =>
        Current?.DeskKvm.SwitchHostAsync(channel, device) ?? Task.FromResult((false, "Perch is not ready yet."));
    public static Task<(bool Ok, string Message)> RunDeskKvmPresetAsync(string query) =>
        Current?.DeskKvm.RunPresetAsync(query) ?? Task.FromResult((false, "Perch is not ready yet."));

    /// <summary>The settings every mouse starts from, as pages of their own: effects (with the cursor ring), pointer speed, and the wheel.</summary>
    public IEnumerable<PerchPage> GlobalPages()
    {
        yield return new EffectsPage(shared: true);
        yield return new PointerPage(PointerPage.Part.Speed, shared: true);
        yield return new PointerPage(PointerPage.Part.Wheel, shared: true);
        yield return new KeystrokesPage();
        yield return new KeepAwakePage();
        yield return new DesktopPage();
        yield return new MirrorPage();
        yield return new AudioPage();
        yield return new TeleprompterPage();
        yield return new TalkTimerPage();
        yield return new DeskKvmPage();
        yield return new KeyboardPage();
        yield return new PointerToolsPage();
        yield return new AlwaysOnTopPage();
        yield return new ScenesPage();
        yield return new WorkspacesPage();
        yield return new ZoomDrawPage();
    }
}
