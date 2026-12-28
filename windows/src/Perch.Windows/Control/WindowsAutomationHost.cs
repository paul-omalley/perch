using System.Globalization;
using System.Text.Json.Nodes;
using System.Windows;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Macros;
using Perch.Macros.Core;
using Perch.Platform;
using Perch.Pointer;
using Perch.Pointer.Core;
using Perch.Windows.Engine;

namespace Perch.Windows.Control;

/// <summary>
/// Runs automation commands against the live app. The server calls it from its own threads; everything here is put on the UI thread first,
/// because the services (Keep Awake, Focus Dim, the overlays) belong to it.
/// </summary>
internal sealed class WindowsAutomationHost : IAutomationHost
{
    private readonly PerchEngine engine;

    public WindowsAutomationHost(PerchEngine engine) { this.engine = engine; }

    private static Task<T> OnUi<T>(Func<T> work)
    {
        var dispatcher = Application.Current?.Dispatcher;
        if (dispatcher == null) return Task.FromException<T>(new InvalidOperationException("Perch is not ready yet."));
        var tcs = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        dispatcher.BeginInvoke(() =>
        {
            try { tcs.SetResult(work()); }
            catch (Exception e) { tcs.SetException(e); }
        });
        return tcs.Task;
    }

    public Task<AutomationState> SnapshotAsync() => OnUi(Snapshot);

    /// <summary>The state now, for a caller already on the UI thread (Home reads it once a second to light its tiles).</summary>
    public AutomationState SnapshotNow() => Snapshot();

    /// <summary>Runs a command now, for a caller already on the UI thread (a Home tile, a result chosen in Search). Never throws.</summary>
    public AutomationResult RunNow(AutomationInvocation invocation)
    {
        try { return Execute(invocation); }
        catch (Exception e) { Log.Error("Automation command failed: " + invocation.Command, e); return AutomationResult.Failed("That failed: " + e.Message); }
    }

    public Task<AutomationResult> ExecuteAsync(AutomationInvocation invocation) =>
        Perch.Pointer.Core.Teleprompter.TeleprompterAutomation.RunsInBackground(invocation)
            ? ExecuteTeleprompterBackgroundAsync(invocation)
            : invocation.Command.StartsWith("desk-kvm.", StringComparison.Ordinal)
                ? ExecuteDeskKvmBackgroundAsync(invocation)
                : OnUi(() =>
                {
                    try { return Execute(invocation); }
                    catch (Exception e) { Log.Error("Automation command failed: " + invocation.Command, e); return AutomationResult.Failed("That failed: " + e.Message); }
                });

    private static async Task<AutomationResult> ExecuteDeskKvmBackgroundAsync(AutomationInvocation inv)
    {
        try
        {
            var verb = inv.Command["desk-kvm.".Length..];
            switch (verb)
            {
                case "read":
                    await PointerFeature.RefreshDeskKvmMonitorsAsync().ConfigureAwait(false);
                    var st = PointerFeature.DeskKvmStatus;
                    var count = st.Monitors.Count(m => m.DdcSupported);
                    return AutomationResult.Done(count == 0
                        ? "No DDC/CI monitors detected"
                        : $"{count} DDC/CI {(count == 1 ? "monitor" : "monitors")} detected");
                case "brightness":
                {
                    if (inv.Number("value") is not { } bv) return AutomationResult.Bad("value is a number.", "validation-failed");
                    return Outcome(await PointerFeature.SetDeskKvmBrightnessAsync((int)Math.Round(bv), inv.String("display")).ConfigureAwait(false));
                }
                case "contrast":
                {
                    if (inv.Number("value") is not { } cv) return AutomationResult.Bad("value is a number.", "validation-failed");
                    return Outcome(await PointerFeature.SetDeskKvmContrastAsync((int)Math.Round(cv), inv.String("display")).ConfigureAwait(false));
                }
                case "input":
                {
                    var source = inv.String("source");
                    if (string.IsNullOrWhiteSpace(source)) return AutomationResult.Bad("desk-kvm.input needs source.", "validation-failed");
                    return Outcome(await PointerFeature.SetDeskKvmInputAsync(source, inv.String("display")).ConfigureAwait(false));
                }
                case "host":
                {
                    if (inv.Number("channel") is not { } ch) return AutomationResult.Bad("desk-kvm.host needs channel.", "validation-failed");
                    return Outcome(await PointerFeature.SwitchDeskKvmHostAsync((int)Math.Round(ch), inv.String("device")).ConfigureAwait(false));
                }
                case "preset":
                {
                    var which = inv.String("id") is { Length: > 0 } id ? id : inv.String("name") ?? "";
                    if (string.IsNullOrWhiteSpace(which)) return AutomationResult.Bad("desk-kvm.preset needs an id or a name.", "validation-failed");
                    return Outcome(await PointerFeature.RunDeskKvmPresetAsync(which).ConfigureAwait(false));
                }
                default:
                    return AutomationResult.Bad($"Desk KVM has no \"{verb}\".");
            }
        }
        catch (Exception e)
        {
            Log.Error("Automation command failed: " + inv.Command, e);
            return AutomationResult.Failed("That failed: " + e.Message);
        }
    }

    private static async Task<AutomationResult> ExecuteTeleprompterBackgroundAsync(AutomationInvocation inv)
    {
        try
        {
            if (inv.Command == "teleprompter.open")
            {
                var (ok, message, code) = await PointerFeature.OpenTeleprompterScriptAsync(inv.String("name"), inv.String("id")).ConfigureAwait(false);
                return ok ? AutomationResult.Done(message) : AutomationResult.Bad(message, code);
            }
            if (inv.Command == "teleprompter.load")
            {
                var path = Perch.Pointer.Core.Teleprompter.TeleprompterAutomation.FilePath(inv);
                if (path == null) return AutomationResult.Bad("file needs the full path of the file.");
                var (ok, message, code) = await PointerFeature.LoadTeleprompterFileAsync(path, inv.String("title")).ConfigureAwait(false);
                return ok ? AutomationResult.Done(message) : AutomationResult.Bad(message, code);
            }
            return AutomationResult.Bad($"Unknown command \"{inv.Command}\".");
        }
        catch (Exception e)
        {
            Log.Error("Automation command failed: " + inv.Command, e);
            return AutomationResult.Failed("That failed: " + e.Message);
        }
    }

    // ---- state

    private AutomationState Snapshot()
    {
        var c = engine.Config;
        var awake = PointerFeature.KeepAwakeOn;
        var ends = PointerFeature.KeepAwakeEndsAt;
        var settings = new Dictionary<string, JsonNode?>();
        foreach (var (key, _, _) in Automation.Settings) settings[key] = ReadSetting(c, key);
        return new AutomationState
        {
            Version = Diagnose.Version, Platform = "windows", Paused = engine.IsPaused,
            KeepAwake = new AutomationFeature(awake, awake ? PointerFeature.KeepAwakeDescription : null, awake && ends is { } e ? new DateTimeOffset(e).ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture) : null),
            FocusDim = new AutomationFeature(PointerFeature.FocusDimOn),
            HideDesktop = new AutomationFeature(PointerFeature.DesktopHidden),
            Mirror = new AutomationFeature(PointerFeature.MirrorOn),
            Keystrokes = new AutomationFeature(PointerFeature.KeystrokesOn),
            CursorRing = new AutomationFeature(PointerFeature.CursorRingOn),
            CursorWrap = new AutomationFeature(PointerFeature.CursorWrapOn),
            AutoHideCursor = new AutomationFeature(PointerFeature.AutoHideCursorOn),
            Spotlight = new AutomationFeature(PointerFeature.SpotlightOn),
            AlwaysOnTop = new AutomationFeature(PointerFeature.AlwaysOnTopOn, PointerFeature.AlwaysOnTopDetail),
            Scene = PointerFeature.ActiveScene,
            TalkTimer = PointerFeature.TalkTimerStatus,
            DeskKvm = PointerFeature.DeskKvmStatus,
            Settings = settings,
        };
    }

    // ---- commands

    private AutomationResult Execute(AutomationInvocation inv)
    {
        var dot = inv.Command.IndexOf('.');
        var feature = inv.Command[..dot];
        var verb = inv.Command[(dot + 1)..];
        switch (feature)
        {
            case "keep-awake": return KeepAwake(verb, inv);
            case "focus-dim": return Toggle("Focus Dim", verb, PointerFeature.FocusDimOn, PointerFeature.SetFocusDim, () => PointerFeature.FocusDimOn);
            case "hide-desktop": return Toggle("Hide Desktop", verb, PointerFeature.DesktopHidden, PointerFeature.SetHideDesktop, () => PointerFeature.DesktopHidden);
            case "mirror": return Toggle("Mirror", verb, PointerFeature.MirrorOn, PointerFeature.SetMirror, () => PointerFeature.MirrorOn);
            case "keystrokes": return Toggle("Keystrokes", verb, PointerFeature.KeystrokesOn, PointerFeature.SetKeystrokes, () => PointerFeature.KeystrokesOn);
            case "key-caps": return KeyboardPart("Key Caps", verb, k => k.ShowKeys, (k, on) => k.ShowKeys = on);
            case "key-sound": return KeyboardPart("Keyboard Sound", verb, k => k.SoundEnabled, (k, on) => k.SoundEnabled = on);
            case "cursor-ring": return Toggle("Cursor ring", verb, PointerFeature.CursorRingOn, PointerFeature.SetCursorRing, () => PointerFeature.CursorRingOn);
            case "cursor-wrap": return Toggle("Cursor Wrap", verb, PointerFeature.CursorWrapOn, PointerFeature.SetCursorWrap, () => PointerFeature.CursorWrapOn);
            case "auto-hide-cursor": return Toggle("Auto Hide Cursor", verb, PointerFeature.AutoHideCursorOn, PointerFeature.SetAutoHideCursor, () => PointerFeature.AutoHideCursorOn);
            case "spotlight" when verb == "show":
                PointerFeature.ShowSpotlight();
                return AutomationResult.Done("Find my pointer shown");
            case "spotlight": return Toggle("Find my pointer", verb, PointerFeature.SpotlightOn, PointerFeature.SetSpotlight, () => PointerFeature.SpotlightOn);
            case "mouse-jump" when verb == "show":
                PointerFeature.ShowMouseJump();
                return AutomationResult.Done("Mouse Jump shown");
            case "always-on-top": return AlwaysOnTop(verb);
            case "scene": return RunScene(verb, inv);
            case "talk-timer": return RunTalkTimer(verb, inv);
            case "audio":
            {
                var (ok, message, value, code) = PointerFeature.AudioCommand(verb, inv.String("device"), inv.String("scope"));
                return ok ? AutomationResult.Done(message, value) : code == "internal" ? AutomationResult.Failed(message) : AutomationResult.Bad(message, code);
            }
            case "desk-kvm":
                _ = Task.Run(() => ExecuteDeskKvmBackgroundAsync(inv));
                return AutomationResult.Done($"Running {inv.Command}");
            case "workspace": return RunWorkspace(inv);
            case "zoom" when verb == "show": return Outcome(PointerFeature.ShowZoom());
            case "draw" when verb == "show": return Outcome(PointerFeature.ShowDraw());
            case "cover" when verb == "toggle": return Outcome(PointerFeature.ToggleCovers());
            case "cover" when verb == "edit": return Outcome(PointerFeature.ToggleCoverEdit());
            case "cover" when verb == "curtain": return Outcome(PointerFeature.ToggleCurtain());
            case "draw" when verb == "live": return Outcome(PointerFeature.ToggleLiveDraw());
            case "draw" when verb == "through": return Outcome(PointerFeature.ToggleLiveDrawThrough());
            case "break" when verb == "start": return Outcome(PointerFeature.StartBreak(inv.Has("minutes") ? (int)Math.Round(inv.Number("minutes")!.Value) : null, toggle: false));
            case "break" when verb == "stop": return Outcome(PointerFeature.StopBreak());
            case "teleprompter": return Teleprompter(verb, inv);
            case "perch": return Pause(verb);
            case "setting": return verb == "get" ? GetSetting(inv) : SetSetting(inv);
            case "action": return RunAction(inv.String("id")!);
            case "macro": return RunMacro(inv.String("id")!);
            default: return AutomationResult.Bad($"Unknown command \"{inv.Command}\".");
        }
    }

    private static AutomationResult Teleprompter(string verb, AutomationInvocation inv)
    {
        switch (verb)
        {
            case "show":
                PointerFeature.TeleprompterShow();
                return AutomationResult.Done("Teleprompter shown");
            case "hide":
                PointerFeature.TeleprompterHide();
                return AutomationResult.Done("Teleprompter hidden");
            case "toggle":
                PointerFeature.TeleprompterToggle();
                return AutomationResult.Done(PointerFeature.TeleprompterShowing ? "Teleprompter shown" : "Teleprompter hidden");
            case "play":
                PointerFeature.TeleprompterPlay();
                return AutomationResult.Done("Teleprompter playing");
            case "pause":
                PointerFeature.TeleprompterPause();
                return AutomationResult.Done("Teleprompter paused");
            case "toggle-play":
                PointerFeature.TeleprompterTogglePlay();
                return AutomationResult.Done(PointerFeature.TeleprompterRunning ? "Teleprompter playing" : "Teleprompter paused");
            case "speed":
            {
                if (Perch.Pointer.Core.Teleprompter.TeleprompterAutomation.Wpm(inv) is not { } wpm)
                    return AutomationResult.Bad("wpm is a number of words a minute (60 to 300).", "validation-failed");
                PointerFeature.TeleprompterSetSpeed(wpm);
                return AutomationResult.Done($"Teleprompter speed set to {wpm} wpm");
            }
            case "jump":
                switch (Perch.Pointer.Core.Teleprompter.TeleprompterAutomation.Jump(inv))
                {
                    case Perch.Pointer.Core.Teleprompter.TeleprompterAutomation.JumpMove.Sentences s:
                        PointerFeature.TeleprompterJumpSentences(s.Steps);
                        return AutomationResult.Done($"Jumped {s.Steps} {(Math.Abs(s.Steps) == 1 ? "sentence" : "sentences")}");
                    case Perch.Pointer.Core.Teleprompter.TeleprompterAutomation.JumpMove.Sections s:
                        PointerFeature.TeleprompterJumpSections(s.Steps);
                        return AutomationResult.Done($"Jumped {s.Steps} {(Math.Abs(s.Steps) == 1 ? "section" : "sections")}");
                    default:
                        return AutomationResult.Bad("teleprompter.jump needs sentences or sections (a whole number, negative to go back).", "validation-failed");
                }
            case "load":
            {
                if (inv.String("text") is not { } text)
                    return AutomationResult.Bad("teleprompter.load needs a file (its full path) or some text.", "validation-failed");
                PointerFeature.LoadTeleprompterText(text, inv.String("title"));
                return AutomationResult.Done("Loaded script");
            }
            default:
                return AutomationResult.Bad($"Teleprompter has no \"{verb}\".");
        }
    }

    /// A mode that could not start (a break is on, Windows would not copy the screen) is a mistake of the request with the reason in words.
    private static AutomationResult Outcome((bool Ok, string Message) r) => r.Ok ? AutomationResult.Done(r.Message) : AutomationResult.Bad(r.Message);

    private static AutomationResult Toggle(string name, string verb, bool isOn, Action<bool> set, Func<bool> after)
    {
        var want = verb switch { "on" => true, "off" => false, "toggle" => !isOn, _ => (bool?)null };
        if (want == null) return AutomationResult.Bad($"{name} has no \"{verb}\".");
        if (want == isOn) return AutomationResult.Done($"{name} is already {(isOn ? "on" : "off")}");
        set(want.Value);
        return AutomationResult.Done($"{name} {(want.Value ? "on" : "off")}");
    }

    /// Key caps and keyboard sounds on their own. On means the Keystrokes master switch is on and this part is on; turning one on turns the
    /// master switch on, turning one off leaves the master switch and the other part alone.
    private AutomationResult KeyboardPart(string name, string verb, Func<KeystrokeSettings, bool> part, Action<KeystrokeSettings, bool> set)
    {
        var k = PointerConfig.Keystrokes(engine.Config);
        var isOn = k.Enabled && part(k);
        var want = verb switch { "on" => true, "off" => false, "toggle" => !isOn, _ => (bool?)null };
        if (want == null) return AutomationResult.Bad($"{name} has no \"{verb}\".");
        if (want == isOn) return AutomationResult.Done($"{name} is already {(isOn ? "on" : "off")}");
        var copy = PointerConfig.Copy(engine.Config);
        PointerConfig.UpdateKeystrokes(copy, s => { set(s, want.Value); if (want.Value) s.Enabled = true; });
        engine.UpdateConfig(copy);
        return AutomationResult.Done($"{name} {(want.Value ? "on" : "off")}");
    }

    /// on pins the front window, off lets every pinned window go, toggle pins or unpins the front window. A window that cannot be pinned (Perch's own, the
    /// taskbar, one that already stays on top by itself) is a mistake of the request, with the reason in words.
    private static AutomationResult AlwaysOnTop(string verb)
    {
        if (verb is not ("on" or "off" or "toggle")) return AutomationResult.Bad($"Always On Top has no \"{verb}\".");
        var (ok, message) = PointerFeature.AlwaysOnTop(verb);
        return ok ? AutomationResult.Done(message) : AutomationResult.Bad(message);
    }

    /// Starts the workspace and returns at once: opening apps can take longer than a command line or a link will wait. What it did is shown on screen when it ends.
    private static AutomationResult RunWorkspace(AutomationInvocation inv)
    {
        var which = inv.String("id") is { Length: > 0 } id ? id : inv.String("name") ?? "";
        var error = PointerFeature.RunWorkspace(which);
        return error == null ? AutomationResult.Done($"Running the workspace {which.Trim()}") : AutomationResult.Bad(error);
    }

    private static AutomationResult RunScene(string verb, AutomationInvocation inv)
    {
        if (verb == "off")
        {
            var (_, message) = PointerFeature.DeactivateScene();
            return AutomationResult.Done(message);
        }
        var which = inv.String("id") is { Length: > 0 } id ? id : inv.String("name") ?? "";
        if (verb == "on")
        {
            var (ok, message, code) = PointerFeature.ActivateScene(which);
            return ok ? AutomationResult.Done(message) : AutomationResult.Bad(message, code);
        }
        if (verb == "toggle")
        {
            var (ok, message, code) = PointerFeature.ToggleScene(which);
            return ok ? AutomationResult.Done(message) : AutomationResult.Bad(message, code);
        }
        return AutomationResult.Bad($"Scenes have no \"{verb}\".");
    }

    private static AutomationResult RunTalkTimer(string verb, AutomationInvocation inv)
    {
        int? minutes = inv.Number("minutes") is { } m ? (int)Math.Round(m) : null;
        return verb switch
        {
            "start" => Outcome(PointerFeature.StartTalkTimer(minutes)),
            "stop" => Outcome(PointerFeature.StopTalkTimer()),
            "pause" => Outcome(PointerFeature.PauseTalkTimer()),
            "resume" => Outcome(PointerFeature.ResumeTalkTimer()),
            "toggle" => Outcome(PointerFeature.ToggleTalkTimer(minutes)),
            "adjust" => minutes is { } adj
                ? Outcome(PointerFeature.AdjustTalkTimer(adj))
                : AutomationResult.Bad("talk-timer.adjust needs minutes.", "missing-argument"),
            _ => AutomationResult.Bad($"Talk Timer has no \"{verb}\"."),
        };
    }

    private AutomationResult KeepAwake(string verb, AutomationInvocation inv)
    {
        switch (verb)
        {
            case "off":
                if (!PointerFeature.KeepAwakeOn) return AutomationResult.Done("Keep Awake is already off");
                PointerFeature.KeepAwakeOff();
                return AutomationResult.Done("Keep Awake off");
            case "toggle":
                if (PointerFeature.KeepAwakeOn) { PointerFeature.KeepAwakeOff(); return AutomationResult.Done("Keep Awake off"); }
                PointerFeature.KeepAwakeUsual();
                return AutomationResult.Done("Keep Awake on, " + PointerFeature.KeepAwakeDescription);
            case "on":
                if (inv.Has("minutes"))
                {
                    var minutes = (int)Math.Round(inv.Number("minutes")!.Value);
                    PointerFeature.KeepAwakeFor(minutes);
                    return AutomationResult.Done("Keep Awake on for " + KeepAwakeSettings.Title(minutes));
                }
                if (inv.String("until") is { } until)
                {
                    if (PointerFeature.KeepAwakeUntil(until) is { } error) return AutomationResult.Bad(error);
                    return AutomationResult.Done("Keep Awake on, " + PointerFeature.KeepAwakeDescription);
                }
                if (inv.String("app") is { } app)
                {
                    var matches = PointerFeature.KeepAwakeApps().Where(a => a.Name.Contains(app, StringComparison.OrdinalIgnoreCase) || a.Title.Contains(app, StringComparison.OrdinalIgnoreCase)).ToList();
                    var exact = matches.Where(a => string.Equals(a.Name, app, StringComparison.OrdinalIgnoreCase)).ToList();
                    var pick = exact.Count > 0 ? exact : matches;
                    if (pick.Count == 0) return AutomationResult.Bad($"There is no open app called \"{app}\".");
                    if (PointerFeature.KeepAwakeWhile(pick[0].Pid) is { } error) return AutomationResult.Bad(error);
                    return AutomationResult.Done("Keep Awake on, " + PointerFeature.KeepAwakeDescription);
                }
                PointerFeature.KeepAwakeUsual();
                return AutomationResult.Done("Keep Awake on, " + PointerFeature.KeepAwakeDescription);
            default:
                return AutomationResult.Bad($"Keep Awake has no \"{verb}\".");
        }
    }

    private AutomationResult Pause(string verb)
    {
        var want = verb switch { "pause" => true, "resume" => false, "toggle" => !engine.IsPaused, _ => (bool?)null };
        if (want == null) return AutomationResult.Bad($"Perch has no \"{verb}\".");
        if (want == engine.IsPaused) return AutomationResult.Done(engine.IsPaused ? "Perch is already paused" : "Perch is already running");
        engine.SetPaused(want.Value);
        PointerFeature.Flash(want.Value ? "Perch paused" : "Perch resumed");
        return AutomationResult.Done(want.Value ? "Perch paused" : "Perch resumed");
    }

    private AutomationResult RunAction(string id)
    {
        var spec = ActionCatalog.SpecFor(id);
        if (spec == null || ActionCatalog.Entry(id) == null) return AutomationResult.Bad($"There is no action called \"{id}\".", "not-found");
        if (engine.RunOnce(spec) is { } why) return AutomationResult.Bad($"{id} cannot run here: {why}");
        return AutomationResult.Done($"Ran {ActionCatalog.Title(spec)}");
    }

    private AutomationResult RunMacro(string idOrName)
    {
        var macros = MacroStore.Read(engine.Config);
        var macro = MacroStore.Find(macros, idOrName) ?? macros.FirstOrDefault(m => string.Equals(m.Name, idOrName, StringComparison.OrdinalIgnoreCase));
        if (macro == null) return AutomationResult.Bad($"There is no macro called \"{idOrName}\".", "not-found");
        if (macro.IsUnreadable) return AutomationResult.Bad("The macro cannot run here: it could not be read.");
        if (MacrosFeature.Paused) return AutomationResult.Busy("Perch is paused.");
        // The same press a bound control makes, but its answer is kept: a full player is reported, not "Ran".
        return MacrosFeature.RunLegacy(macro) switch
        {
            MacroDownOutcome.Busy => AutomationResult.Busy("Too many macros are running."),
            null => AutomationResult.Bad("The macro cannot run here: the Macros feature is not running."),
            _ => AutomationResult.Done($"Ran the macro {macro.Name}"),
        };
    }

    // ---- settings

    private static JsonNode? ReadSetting(AppConfig c, string key) => key switch
    {
        "scroll.direction" => JsonValue.Create(PointerConfig.SharedWheel(c).ScrollDirection switch
        {
            ScrollDirectionPreference.Natural => "natural", ScrollDirectionPreference.Traditional => "traditional", _ => "system",
        }),
        "scroll.smooth" => JsonValue.Create(PointerConfig.SharedWheel(c).SmoothScroll?.Enabled ?? false),
        "pointer.slowFactor" => JsonValue.Create(PointerConfig.SharedPointerSpeed(c).Factor),
        "keep-awake.allowScreenSaver" => JsonValue.Create(PointerConfig.KeepAwake(c).AllowScreenSaver),
        "focus-dim.mode" => JsonValue.Create(PointerConfig.Desktop(c).DimMode == DimMode.ActiveWindow ? "activeWindow" : "allWindows"),
        "focus-dim.strength" => JsonValue.Create(PointerConfig.Desktop(c).DimStrength),
        "keystrokes.showKeys" => JsonValue.Create(PointerConfig.Keystrokes(c).ShowKeys),
        "keystrokes.sound" => JsonValue.Create(PointerConfig.Keystrokes(c).SoundEnabled),
        "keystrokes.volume" => JsonValue.Create(PointerConfig.Keystrokes(c).SoundVolume),
        "keystrokes.returnBell" => JsonValue.Create(PointerConfig.Keystrokes(c).ReturnBell),
        _ => null,
    };

    private AutomationResult GetSetting(AutomationInvocation inv)
    {
        var key = inv.String("key")!;
        var value = ReadSetting(engine.Config, key);
        if (value == null) return AutomationResult.Bad($"Unknown setting \"{key}\".");
        return AutomationResult.Done($"{key} is {AutomationCli.ValueText(value)}", value);
    }

    private AutomationResult SetSetting(AutomationInvocation inv)
    {
        var key = inv.String("key")!;
        var (value, error) = Automation.CheckedSetting(key, inv.Args["value"]);
        if (error != null || value == null) return AutomationResult.Bad(error?.Message ?? "That value is not allowed.");
        var copy = PointerConfig.Copy(engine.Config);
        switch (key)
        {
            case "scroll.direction":
                PointerConfig.UpdateSharedWheel(copy, w => w.ScrollDirection = value.GetValue<string>() switch
                {
                    "natural" => ScrollDirectionPreference.Natural, "traditional" => ScrollDirectionPreference.Traditional, _ => ScrollDirectionPreference.FollowSystem,
                });
                break;
            case "scroll.smooth":
                PointerConfig.UpdateSharedWheel(copy, w =>
                {
                    var smooth = w.SmoothScroll ?? new SmoothScrollSettings();
                    smooth.Enabled = value.GetValue<bool>();
                    w.SmoothScroll = smooth;
                });
                break;
            case "pointer.slowFactor":
            {
                var speed = PointerConfig.SharedPointerSpeed(copy).Clone();
                speed.Factor = value.GetValue<double>();
                copy.SetSection(PointerConfig.PointerSpeedSection, speed);
                break;
            }
            case "keep-awake.allowScreenSaver": PointerConfig.UpdateKeepAwake(copy, k => k.AllowScreenSaver = value.GetValue<bool>()); break;
            case "focus-dim.mode": PointerConfig.UpdateDesktop(copy, d => d.DimMode = value.GetValue<string>() == "activeWindow" ? DimMode.ActiveWindow : DimMode.AllWindowsOfActiveApp); break;
            case "focus-dim.strength": PointerConfig.UpdateDesktop(copy, d => d.DimStrength = value.GetValue<double>()); break;
            case "keystrokes.showKeys": PointerConfig.UpdateKeystrokes(copy, k => k.ShowKeys = value.GetValue<bool>()); break;
            case "keystrokes.sound": PointerConfig.UpdateKeystrokes(copy, k => k.SoundEnabled = value.GetValue<bool>()); break;
            case "keystrokes.volume": PointerConfig.UpdateKeystrokes(copy, k => k.SoundVolume = value.GetValue<double>()); break;
            case "keystrokes.returnBell": PointerConfig.UpdateKeystrokes(copy, k => k.ReturnBell = value.GetValue<bool>()); break;
            default: return AutomationResult.Bad($"Unknown setting \"{key}\".");
        }
        engine.UpdateConfig(copy);
        return AutomationResult.Done($"{key} is {AutomationCli.ValueText(value)}", value);
    }
}
