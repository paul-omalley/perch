using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Audio;
using Perch.Pointer.Overlay;
using Perch.Pointer.Presenting;

namespace Perch.Pointer.WindowTools;

/// <summary>
/// Runs reversible Scenes on the UI thread: captures the live baseline before entering a scene, applies only the actions that differ,
/// restores everything touched on exit (never closing Workspace apps), and runs opt-in app-triggered activation every 3 seconds when enabled.
/// </summary>
internal sealed class SceneService : IDisposable
{
    private readonly IPerchHost host;
    private readonly Dispatcher ui;
    private readonly PointerRuntime runtime;
    private readonly SceneEngine engine = new();
    private readonly SceneTriggerMachine triggerMachine = new();
    private readonly DispatcherTimer triggerTimer;
    private bool disposed;

    public event Action? Changed;

    public SceneService(IPerchHost host, Dispatcher ui, PointerRuntime runtime)
    {
        this.host = host;
        this.ui = ui;
        this.runtime = runtime;
        triggerTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromSeconds(3) };
        triggerTimer.Tick += (_, _) =>
        {
            try { EvaluateTriggers(); }
            catch (Exception e) { Log.Warn("Scene trigger tick failed: " + e.Message); }
        };
    }

    public SceneStatus Status => engine.Status;
    /// <summary>Why the last scene change could not cover the screen, shown with its message.</summary>
    private string? coverProblem;
    private string WithCoverProblem(string message) => coverProblem == null ? message : message + ". " + coverProblem;

    public void RefreshConfig()
    {
        if (disposed) return;
        var scenes = SceneStore.Read(host.Config);
        var needTimer = scenes.Any(s => s.AutoActivate && s.TriggerApps.Count > 0) ||
                        (engine.Active != null && string.Equals(engine.Active.ActivatedBy, "auto", StringComparison.Ordinal));
        if (needTimer && !triggerTimer.IsEnabled) triggerTimer.Start();
        else if (!needTimer && triggerTimer.IsEnabled) triggerTimer.Stop();
    }

    public SceneLiveState CaptureLive()
    {
        var menu = runtime.Audio.MenuModel();
        var rows = runtime.Audio.DeviceRows();

        var outputs = new List<SceneAudioEndpoint>();
        var seenOut = new HashSet<string>(StringComparer.Ordinal);
        foreach (var r in menu.Outputs) if (seenOut.Add(r.Uid)) outputs.Add(new SceneAudioEndpoint(r.Uid, r.Title));
        foreach (var r in rows.Where(r => r.Connected && r.HasOutput)) if (seenOut.Add(r.Uid)) outputs.Add(new SceneAudioEndpoint(r.Uid, r.Name));

        var inputs = new List<SceneAudioEndpoint>();
        var seenIn = new HashSet<string>(StringComparer.Ordinal);
        foreach (var r in menu.Inputs) if (seenIn.Add(r.Uid)) inputs.Add(new SceneAudioEndpoint(r.Uid, r.Title, r.IsMuted));
        foreach (var r in rows.Where(r => r.Connected && r.HasInput)) if (seenIn.Add(r.Uid)) inputs.Add(new SceneAudioEndpoint(r.Uid, r.Name, r.IsMutedInput));

        var defOut = menu.Outputs.FirstOrDefault(r => r.IsDefault)?.Uid;
        var defInRow = menu.Inputs.FirstOrDefault(r => r.IsDefault);
        var defIn = defInRow?.Uid;
        var defInMuted = defInRow?.IsMuted ?? false;
        if (defIn != null && defInRow == null)
            defInMuted = rows.FirstOrDefault(r => r.Uid == defIn)?.IsMutedInput ?? false;

        return new SceneLiveState(
            KeepAwake: runtime.KeepAwake.IsOn,
            HideDesktop: runtime.Desktop.DesktopHidden,
            FocusDim: runtime.Desktop.DimOn,
            Mirror: runtime.Mirror.IsOn,
            CursorRing: runtime.RingIsOn,
            Keystrokes: runtime.KeystrokesAreOn,
            CursorWrap: runtime.CursorWrapOn,
            AutoHideCursor: runtime.AutoHideCursorOn,
            Spotlight: runtime.SpotlightOn,
            Teleprompter: runtime.Teleprompter.IsShowing,
            AudioOutputUid: defOut,
            AudioInputUid: defIn,
            AudioInputMuted: defInMuted,
            Outputs: outputs,
            Inputs: inputs,
            KeepAwakeSession: CaptureKeepAwake(),
            CoverBoxes: runtime.ZoomTools.Cover.CoversOn);
    }

    private SceneKeepAwakeSession? CaptureKeepAwake()
    {
        var k = runtime.KeepAwake;
        if (!k.IsOn) return null;
        if (k.Mode == "schedule") return new SceneKeepAwakeSession(SceneKeepAwakeKind.Schedule);
        if (k.Mode == "app" && k.WatchedApp is { } app) return new SceneKeepAwakeSession(SceneKeepAwakeKind.WhileOpen, App: app);
        return k.EndsAt is { } end
            ? new SceneKeepAwakeSession(SceneKeepAwakeKind.Until, end)
            : new SceneKeepAwakeSession(SceneKeepAwakeKind.UntilOff);
    }

    private void RestoreKeepAwake(SceneKeepAwakeSession session)
    {
        var k = runtime.KeepAwake;
        switch (session.Kind)
        {
            case SceneKeepAwakeKind.UntilOff:
                k.TurnOn(useDefault: false);
                return;
            case SceneKeepAwakeKind.Until when session.EndsAt is { } end && end > DateTime.Now:
                k.TurnOnUntil(end);
                return;
            case SceneKeepAwakeKind.WhileOpen when session.App is { } app:
                if (k.TurnOnWhileOpen(app)) return;
                break;
        }
        // A schedule takes over again; otherwise the time has passed or the app has closed, and that session is over.
        k.EndForScene(resumeSchedule: session.Kind == SceneKeepAwakeKind.Schedule);
    }

    public (bool Ok, string Message, string? Code) Activate(string idOrName, string by = "manual")
    {
        var scenes = SceneStore.Read(host.Config);
        var (scene, error, code) = SceneNames.Find(idOrName, scenes);
        if (scene == null) return (false, error ?? "Scene not found.", code);

        var transition = engine.Activate(scene, CaptureLive(), by);
        coverProblem = null;
        Apply(transition.Actions, restoringKeepAwake: scene.KeepAwake == null);
        RefreshConfig();
        if (!transition.AlreadyActive)
        {
            FlashHud.Show(WithCoverProblem(transition.Message), coverProblem == null ? 2.4 : 5);
            Changed?.Invoke();
        }
        return (true, WithCoverProblem(transition.Message), null);
    }

    public (bool Ok, string Message) Deactivate(bool manual = true)
    {
        var active = engine.Active;
        if (manual && active != null)
            triggerMachine.SuppressManualExit(active.SceneId, active.ActivatedBy);

        var transition = engine.Deactivate(CaptureLive());
        coverProblem = null;
        Apply(transition.Actions, restoringKeepAwake: true);
        RefreshConfig();
        if (active != null)
        {
            FlashHud.Show(WithCoverProblem(transition.Message), coverProblem == null ? 2.4 : 5);
            Changed?.Invoke();
        }
        return (true, WithCoverProblem(transition.Message));
    }

    public (bool Ok, string Message, string? Code) Toggle(string idOrName)
    {
        var scenes = SceneStore.Read(host.Config);
        var (scene, error, code) = SceneNames.Find(idOrName, scenes);
        if (scene == null) return (false, error ?? "Scene not found.", code);

        if (engine.Active is { } cur && string.Equals(cur.SceneId, scene.Id, StringComparison.OrdinalIgnoreCase))
        {
            var r = Deactivate(manual: true);
            return (r.Ok, r.Message, null);
        }
        return Activate(scene.Id, by: "manual");
    }

    /// <summary><paramref name="restoringKeepAwake"/>: an "off" among the actions puts an earlier state back; the scene itself did not ask for it.</summary>
    private void Apply(IReadOnlyList<SceneAction> actions, bool restoringKeepAwake, bool quitting = false)
    {
        if (actions.Count == 0) return;

        // Batch config-backed toggles so we emit a single config update where possible.
        bool? setWrap = null, setHide = null, setSpotlight = null;
        foreach (var action in actions)
        {
            switch (action)
            {
                case SceneAction.SetKeepAwake ka:
                    if (ka.On) runtime.KeepAwake.TurnOn(ka.Minutes, useDefault: ka.Minutes == null);
                    else if (restoringKeepAwake) runtime.KeepAwake.EndForScene(resumeSchedule: false, startSchedules: !quitting);
                    else if (runtime.KeepAwake.IsOn) runtime.KeepAwake.TurnOff();
                    break;
                case SceneAction.RestoreKeepAwake restore:
                    RestoreKeepAwake(restore.Session);
                    break;
                case SceneAction.SetHideDesktop hd:
                    if (runtime.Desktop.DesktopHidden != hd.On) runtime.Desktop.ToggleDesktop();
                    break;
                case SceneAction.SetFocusDim fd:
                    if (runtime.Desktop.DimOn != fd.On) runtime.Desktop.ToggleDim();
                    break;
                case SceneAction.SetMirror m:
                    if (runtime.Mirror.IsOn != m.On) runtime.Mirror.Toggle();
                    break;
                case SceneAction.SetCursorRing cr:
                    if (runtime.RingIsOn != cr.On) runtime.ToggleRing();
                    break;
                case SceneAction.SetKeystrokes ks:
                    if (runtime.KeystrokesAreOn != ks.On) runtime.ToggleKeystrokes();
                    break;
                case SceneAction.SetCursorWrap cw:
                    setWrap = cw.On;
                    break;
                case SceneAction.SetAutoHideCursor ah:
                    setHide = ah.On;
                    break;
                case SceneAction.SetSpotlight sp:
                    setSpotlight = sp.On;
                    break;
                case SceneAction.SetTeleprompter tp:
                    if (tp.On) runtime.Teleprompter.Show();
                    else runtime.Teleprompter.Hide();
                    break;
                case SceneAction.SetCoverBoxes cb:
                    // A scene that could not cover what it promised must say so.
                    if (runtime.ZoomTools.Cover.CoversOn != cb.On && runtime.ZoomTools.Cover.SetCovers(cb.On) is { Ok: false } problem) coverProblem = problem.Message;
                    break;
                case SceneAction.SetAudioOutput ao:
                    runtime.Audio.ChooseDefault(ao.Uid, AudioScope.Output);
                    break;
                case SceneAction.SetAudioInput ai:
                    runtime.Audio.ChooseDefault(ai.Uid, AudioScope.Input);
                    break;
                case SceneAction.SetAudioInputMute am:
                    runtime.Audio.SetMuted(am.Muted, am.Uid, AudioScope.Input);
                    break;
                case SceneAction.RunWorkspace ws:
                    var (workspace, _) = runtime.Workspaces.Find(ws.WorkspaceId);
                    if (workspace != null) _ = runtime.Workspaces.Start(workspace);
                    break;
            }
        }

        if (setWrap != null || setHide != null || setSpotlight != null)
        {
            var copy = PointerConfig.Copy(host.Config);
            PointerConfig.UpdatePointerTools(copy, p =>
            {
                if (setWrap is { } w) p.WrapEnabled = w;
                if (setHide is { } h) p.HideEnabled = h;
                if (setSpotlight is { } sp) p.SpotlightEnabled = sp;
            });
            host.UpdateConfig(copy);
        }
    }

    private void EvaluateTriggers()
    {
        if (disposed || host.IsPaused) return;
        var scenes = SceneStore.Read(host.Config);
        var running = KeepAwakeService.RunningApps().Select(a => a.Name).ToList();
        var decision = triggerMachine.Evaluate(scenes, running, engine.Status);
        if (decision.Deactivate) Deactivate(manual: false);
        else if (decision.ActivateSceneId is { } id) Activate(id, by: "auto");
    }

    public bool IsActive => engine.Active != null;

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        triggerTimer.Stop();
        if (engine.Active != null)
        {
            try
            {
                var transition = engine.Deactivate(CaptureLive());
                Apply(transition.Actions, restoringKeepAwake: true, quitting: true);
            }
            catch (Exception e) { Log.Warn("Could not restore active scene on shutdown: " + e.Message); }
        }
    }
}
