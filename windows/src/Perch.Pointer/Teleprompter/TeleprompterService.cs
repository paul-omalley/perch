using System.Diagnostics;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Native;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Teleprompter;
using Perch.Pointer.Overlay;

namespace Perch.Pointer.Teleprompter;

/// <summary>
/// Owns the live teleprompter: run state, script library and background writer, global hot keys,
/// floating overlay window, and local Whisper.net voice follow.
/// </summary>
internal sealed class TeleprompterService : IDisposable
{
    private sealed class HotKeySlot : IDisposable
    {
        public readonly GlobalHotKey Key = new();
        public HotKeySpec? Registered, Refused;
        public string? Problem;
        private readonly string label;

        public HotKeySlot(string label) { this.label = label; }

        public void Configure(HotKeySpec? wanted)
        {
            switch (HotKeyPlanner.Plan(wanted, Registered, Refused))
            {
                case HotKeyAction.Unregister:
                    Key.Unregister(); Registered = null; Refused = null; Problem = null;
                    break;
                case HotKeyAction.Register:
                    if (Key.Register(wanted!.Value.Modifiers, wanted.Value.Vk))
                    {
                        Registered = wanted; Refused = null; Problem = null;
                        Log.Info($"teleprompter {label} shortcut registered");
                    }
                    else
                    {
                        Registered = null; Refused = wanted; Problem = HotKeyPlanner.ProblemText(Key.LastError);
                    }
                    break;
                default:
                    if (wanted == null) { Refused = null; Problem = null; }
                    break;
            }
        }

        public void Dispose() => Key.Dispose();
    }

    private readonly IPerchHost host;
    private readonly Dispatcher ui;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly Dictionary<string, HotKeySlot> slots = new(StringComparer.Ordinal);
    private TeleprompterSettings settings = new();
    private TeleprompterRun run = new();
    private StoredScript? script;
    private IReadOnlyList<ScriptBlock> blocks = Array.Empty<ScriptBlock>();
    private IReadOnlyList<string> spokenWords = Array.Empty<string>();
    private IReadOnlyList<int> sentenceStops = Array.Empty<int>();
    private IReadOnlyList<int> paragraphStops = Array.Empty<int>();
    private IReadOnlyList<ScriptNavigation.Section> sections = Array.Empty<ScriptNavigation.Section>();
    private int wordCount;
    private ReloadTracker opens;
    private ReloadTracker reloads;
    private bool openPending;
    private int contentVersion;
    private TeleprompterWindow? window;
    private double? countdownStart;
    private bool countedInSinceLoad;
    private double? lastTickTime;
    private bool renderingHooked;
    private PositionSaveDebounce saver = new(0, 0);
    private bool applied;
    private bool disposed;

    // Voice follow
    public WhisperModelStore Models { get; }
    public ScriptLibrary Library { get; }
    private readonly ScriptLibraryWriter writer;
    private readonly string framesFile;
    private VoiceFollowCore voice = new(Array.Empty<string>(), 0);
    private WhisperFollower? follower;
    private string? followerKey;
    private int voiceSession;
    private double? voiceTarget;
    public TeleprompterVoiceStatusText.Status VoiceStatus { get; private set; } = new TeleprompterVoiceStatusText.Status.Idle();

    public event Action? StateChanged;
    /// <summary>Running changed. The second value is true when it stopped because a pause or hide was asked for, and not by itself.</summary>
    public event Action<bool, bool>? RunningChanged;
    private bool stopAsked;
    public event Action? LibraryChanged;
    public event Action<TeleprompterVoiceStatusText.Status>? VoiceStatusChanged;

    private bool lastRunning;

    public bool IsShowing => window?.IsVisible ?? false;
    public bool IsRunning => run.IsRunning || countdownStart != null;
    public bool HasScript => wordCount > 0;
    public TeleprompterMode Mode => run.Mode;
    public StoredScript? CurrentScript => script;
    public string? CurrentTitle => script?.Title;
    public double Position => run.Position;
    public int OpenWordCount => wordCount;
    public TeleprompterSettings Settings => settings;

    public string? ShortcutProblem(string name) => slots.TryGetValue(name, out var s) ? s.Problem : null;

    public TeleprompterService(IPerchHost host, Dispatcher ui)
    {
        this.host = host;
        this.ui = ui;
        var root = Path.Combine(Paths.DataDir, "teleprompter");
        Library = new ScriptLibrary(root);
        writer = new ScriptLibraryWriter(Library);
        Models = new WhisperModelStore(Path.Combine(Paths.DataDir, "whisper-models"));
        framesFile = Path.Combine(Paths.DataDir, "teleprompter-frames.json");

        foreach (var name in TeleprompterSettings.KeyNames)
        {
            var slot = new HotKeySlot(name);
            var keyName = name;
            slot.Key.Pressed += () => HandleShortcut(keyName);
            slots[name] = slot;
        }
    }

    public void Apply(TeleprompterSettings newSettings)
    {
        if (disposed) return;
        var old = settings;
        settings = newSettings.Clamped();
        if (!applied)
        {
            applied = true;
            run = new TeleprompterRun(settings.Mode);
            Task.Run(() => Library.PruneRecents(DateTimeOffset.UtcNow));
            Models.Warm();
        }
        else if (old.Mode != settings.Mode)
        {
            countdownStart = null;
            run.SetMode(settings.Mode);
        }

        foreach (var name in TeleprompterSettings.KeyNames)
        {
            var k = settings.Keys.TryGetValue(name, out var v) ? v : null;
            var spec = k != null ? HotKeySpec.From(k.KeyCode, k.Modifiers) : null;
            slots[name].Configure(spec);
        }

        if (!old.Cleaner.Equals(settings.Cleaner) && script != null)
            RequestRebuild();
        if (old.VoiceModel != settings.VoiceModel || old.MicrophoneID != settings.MicrophoneID)
            ReleaseFollower();

        ApplyToWindow();
        Refresh();
    }

    public void EnsureOnScreen() => window?.EnsureOnScreen();

    public void CancelIfRunning()
    {
        if (!IsRunning) return;
        StopMoving();
        SavePosition();
        Refresh();
    }

    public void Show()
    {
        if (disposed) return;
        if (script == null && !openPending)
            RequestOpen(new ScriptOpening.Pick.MostRecent(), showAfter: false, null);
        var w = EnsureWindow();
        if (!w.IsVisible) w.PresentOnPointerMonitor();
        Refresh();
    }

    public void Hide()
    {
        StopMoving();
        SavePosition();
        if (window is { IsVisible: true }) window.Hide();
        stopAsked = true;
        Refresh();
        stopAsked = false;
    }

    public void Toggle()
    {
        if (IsShowing) Hide(); else Show();
    }

    public void Play()
    {
        if (wordCount <= 0)
        {
            FlashHud.Show(openPending && script == null ? "The script is still loading" : "Nothing to read");
            return;
        }
        if (!IsShowing) Show();
        if (IsRunning) return;

        if (run.Mode == TeleprompterMode.Voice)
        {
            if (!PrepareVoice()) return;
            countedInSinceLoad = true;
            run.Play();
            Refresh();
            return;
        }

        if (run.Mode == TeleprompterMode.Pace && run.Position >= wordCount)
            run.Seek(0, wordCount);
        if (run.Mode == TeleprompterMode.Pace && settings.Countdown && !countedInSinceLoad)
        {
            countedInSinceLoad = true;
            countdownStart = clock.Elapsed.TotalSeconds;
        }
        else
        {
            countedInSinceLoad = true;
            run.Play();
        }
        Refresh();
    }

    public void Pause()
    {
        StopMoving();
        SavePosition();
        stopAsked = true;
        Refresh();
        stopAsked = false;
    }

    public void TogglePlay()
    {
        if (IsRunning) Pause(); else Play();
    }

    public void SetSpeed(int wpm)
    {
        var clamped = Math.Clamp(wpm, TeleprompterSettings.MinWpm, TeleprompterSettings.MaxWpm);
        if (clamped != settings.Wpm)
        {
            var next = settings.Clone();
            next.Wpm = clamped;
            Commit(next);
        }
        window?.ShowToast($"{clamped} words a minute");
    }

    public void Faster() => SetSpeed(TeleprompterRun.Stepped(settings.Wpm, 1));
    public void Slower() => SetSpeed(TeleprompterRun.Stepped(settings.Wpm, -1));

    public void JumpSentences(int steps)
    {
        if (wordCount <= 0) return;
        Seek(ScriptNavigation.Target(run.Position, sentenceStops, steps, wordCount));
    }

    public void Step(int steps)
    {
        if (wordCount <= 0) return;
        var stops = settings.ClickerStepsBySentence ? sentenceStops : paragraphStops;
        Seek(ScriptNavigation.Target(run.Position, stops, steps, wordCount));
    }

    public void JumpSections(int steps)
    {
        if (wordCount <= 0) return;
        var stops = sections.Select(s => s.Word).Where(w => w < wordCount).Distinct().OrderBy(w => w).ToList();
        Seek(ScriptNavigation.Target(run.Position, stops, steps, wordCount));
        slide = SlideFollow.Chosen(sections, run.Position);       // jumping by section also corrects the slide count
    }

    public void StartFromTop()
    {
        if (wordCount <= 0) return;
        Seek(TeleprompterRun.Top);
        slide = SlideFollow.At(sections, run.Position);
    }

    public void GoToEnd()
    {
        if (wordCount <= 0) return;
        Seek(TeleprompterRun.End(wordCount));
    }

    public void SetMode(TeleprompterMode mode)
    {
        var enteringVoice = mode == TeleprompterMode.Voice && run.Mode != TeleprompterMode.Voice;
        if (enteringVoice && VoiceUnavailable() is { } problem)
        {
            ReportVoice(problem);
            return;
        }
        var wasRunning = IsRunning;
        var next = settings.Clone();
        next.Mode = mode;
        if (mode != run.Mode) countdownStart = null;
        if (enteringVoice) StopMoving();
        run.SetMode(mode);
        Commit(next);
        if (enteringVoice && wasRunning) Play();
    }

    public void ToggleVoice() => SetMode(run.Mode == TeleprompterMode.Voice ? run.ModeBeforeVoice : TeleprompterMode.Voice);

    public void ToggleClickThrough()
    {
        var next = settings.Clone();
        next.ClickThrough = !next.ClickThrough;
        Commit(next);
        FlashHud.Show(next.ClickThrough
            ? "Teleprompter: clicks now pass through. Press the shortcut again to use the window."
            : "Teleprompter: the window takes clicks again");
    }

    public Task<string?> OpenByIdAsync(string id) =>
        RunOpenAsync(new ScriptOpening.Pick.ById(id), showAfter: true);

    public Task<(StoredScript? Script, string? Error, string? Code)> OpenMatchAsync(string? name, string? id)
    {
        var tcs = new TaskCompletionSource<(StoredScript?, string?, string?)>(TaskCreationOptions.RunContinuationsAsynchronously);
        ui.BeginInvoke(() => RequestOpen(new ScriptOpening.Pick.Match(name, id), showAfter: true, (s, err, code) => tcs.SetResult((s, err, code))));
        return tcs.Task;
    }

    public Task<string?> ImportFileAsync(string path, string? titleOverride = null)
    {
        var tcs = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        ui.BeginInvoke(() => RequestFileOpen(path, titleOverride, (_, err, _) => tcs.SetResult(err)));
        return tcs.Task;
    }

    public Task<string?> LoadTextAsync(string text, string? titleOverride)
    {
        var tcs = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        ui.BeginInvoke(() => RequestTextOpen(text, titleOverride, (_, err, _) => tcs.SetResult(err)));
        return tcs.Task;
    }

    public string? PasteClipboard()
    {
        string? text;
        try { text = ScriptImporter.ClipboardText(); }
        catch (Exception e) { return e.Message; }
        if (text == null) return "There is no text on the clipboard to paste";
        RequestTextOpen(text, ImportText.TitleFromText(text), (_, err, _) =>
        {
            if (err != null) FlashHud.Show(err);
        });
        return null;
    }

    public void UpdateScript(string id, Action<StoredScript> change)
    {
        if (script != null && string.Equals(script.Id, id, StringComparison.OrdinalIgnoreCase))
        {
            var beforeRaw = script.UseRaw;
            change(script);
            Persist(run.Position);
            if (script.UseRaw != beforeRaw) RequestRebuild();
            Refresh();
            LibraryChanged?.Invoke();
            return;
        }
        var w = writer;
        var lib = Library;
        Task.Run(() =>
        {
            w.WaitUntilWritten();
            var stored = lib.Load(id);
            if (stored == null) return;
            change(stored);
            w.Save(stored);
            Post(() => LibraryChanged?.Invoke());
        });
    }

    public void DeleteScript(string id)
    {
        if (script != null && string.Equals(script.Id, id, StringComparison.OrdinalIgnoreCase))
        {
            reloads.Invalidate();
            StopMoving();
            script = null;
            contentVersion++;
            Install(BuiltScript.Empty);
        }
        if (openPending) { opens.Invalidate(); openPending = false; }
        writer.Delete(id);
        Refresh();
        LibraryChanged?.Invoke();
    }

    public void ReloadFromFile(string id)
    {
        if (script != null && string.Equals(script.Id, id, StringComparison.OrdinalIgnoreCase))
        {
            if (script.SourcePath is { } path)
                RequestFileOpen(path, script.Title, (_, err, _) => { if (err != null) FlashHud.Show(err); });
            return;
        }
        var lib = Library;
        var w = writer;
        var opts = settings.Cleaner.Clone();
        Task.Run(() =>
        {
            w.WaitUntilWritten();
            var stored = lib.Load(id);
            if (stored?.SourcePath is not { } path) return;
            try
            {
                var imported = ScriptImporter.ImportFile(path);
                var oldWords = BuiltScript.Build(stored.Raw, stored.UseRaw, opts).SpokenWords;
                var newWords = BuiltScript.Build(imported.Raw, stored.UseRaw, opts).SpokenWords;
                stored.Position = PositionCarry.PositionAfterReloading(oldWords, newWords, stored.Position);
                stored.Raw = imported.Raw;
                stored.SourceModified = File.GetLastWriteTimeUtc(path);
                w.Save(stored);
                Post(() => LibraryChanged?.Invoke());
            }
            catch (Exception e)
            {
                Post(() => FlashHud.Show("Could not read the script's file again (" + e.Message + ")"));
            }
        });
    }

    public void ClearNeedsModelPrompt()
    {
        if (TeleprompterVoiceStatusText.IsNeedsModel(VoiceStatus))
            SetVoiceStatus(new TeleprompterVoiceStatusText.Status.Idle());
    }

    public async Task<CaptureCheck.Result> TestCaptureAsync() =>
        await CaptureCheck.RunAsync(settings.ExcludeFromCapture, window?.Handle ?? IntPtr.Zero);

    private Task<string?> RunOpenAsync(ScriptOpening.Pick pick, bool showAfter)
    {
        var tcs = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        ui.BeginInvoke(() => RequestOpen(pick, showAfter, (_, err, _) => tcs.SetResult(err)));
        return tcs.Task;
    }

    private void RequestOpen(ScriptOpening.Pick pick, bool showAfter, Action<StoredScript?, string?, string?>? done)
    {
        SavePosition();
        var ticket = opens.Begin("");
        openPending = true;
        var opts = settings.Cleaner.Clone();
        var lib = Library;
        var w = writer;
        Task.Run(() =>
        {
            w.WaitUntilWritten();
            var (picked, err, code) = ScriptOpening.PickScript(pick, lib.List());
            if (picked == null)
            {
                Post(() => FinishOpenError(ticket, err ?? "That script is not in the library", code, done));
                return;
            }
            var built = BuiltScript.Build(picked.Raw, picked.UseRaw, opts);
            Post(() => FinishOpenSuccess(ticket, picked, built, pickedFromLibrary: true, carryFromOpen: false, showAfter, done));
        });
    }

    private void RequestTextOpen(string text, string? titleOverride, Action<StoredScript?, string?, string?>? done)
    {
        if (ScriptLimits.Problem(text) is { } tooLong)
        {
            done?.Invoke(null, tooLong, "validation-failed");
            return;
        }
        SavePosition();
        var ticket = opens.Begin("");
        openPending = true;
        var opts = settings.Cleaner.Clone();
        Task.Run(() =>
        {
            var title = string.IsNullOrWhiteSpace(titleOverride) ? BuiltScript.TitleFor(text, opts) : titleOverride.Trim();
            var s = new StoredScript(title: title, raw: text);
            var built = BuiltScript.Build(s.Raw, false, opts);
            Post(() => FinishOpenSuccess(ticket, s, built, pickedFromLibrary: false, carryFromOpen: false, showAfter: true, done));
        });
    }

    private void RequestFileOpen(string path, string? titleOverride, Action<StoredScript?, string?, string?>? done)
    {
        SavePosition();
        var ticket = opens.Begin("");
        openPending = true;
        var opts = settings.Cleaner.Clone();
        var openCopy = script?.Clone();
        var lib = Library;
        var w = writer;
        Task.Run(() =>
        {
            try
            {
                var full = Path.GetFullPath(path);
                if (!File.Exists(full))
                {
                    Post(() => FinishOpenError(ticket, "There is no file at that path", "not-found", done));
                    return;
                }
                var modified = new DateTimeOffset(File.GetLastWriteTimeUtc(full), TimeSpan.Zero);
                var imported = ScriptImporter.ImportFile(full);
                var title = string.IsNullOrWhiteSpace(titleOverride) ? imported.Title : titleOverride.Trim();
                w.WaitUntilWritten();
                var fromOpen = openCopy != null && string.Equals(openCopy.SourcePath, full, StringComparison.OrdinalIgnoreCase);
                var existing = fromOpen ? openCopy : ScriptOpening.Existing(full, lib.List());
                var s = new StoredScript(title: title, raw: imported.Raw, sourcePath: full, sourceModified: modified);
                var carry = false;
                if (existing != null)
                {
                    s.Id = existing.Id;
                    s.Title = string.IsNullOrWhiteSpace(titleOverride) ? existing.Title : title;
                    s.Pinned = existing.Pinned;
                    s.UseRaw = existing.UseRaw;
                    if (fromOpen)
                    {
                        carry = true;
                    }
                    else
                    {
                        var oldWords = BuiltScript.Build(existing.Raw, existing.UseRaw, opts).SpokenWords;
                        var newWords = BuiltScript.Build(imported.Raw, s.UseRaw, opts).SpokenWords;
                        s.Position = PositionCarry.PositionAfterReloading(oldWords, newWords, existing.Position);
                    }
                }
                var built = BuiltScript.Build(s.Raw, s.UseRaw, opts);
                Post(() => FinishOpenSuccess(ticket, s, built, pickedFromLibrary: false, carryFromOpen: carry, showAfter: true, done));
            }
            catch (Exception e)
            {
                Post(() => FinishOpenError(ticket, e.Message, "validation-failed", done));
            }
        });
    }

    private void FinishOpenError(ReloadTracker.Ticket ticket, string error, string? code, Action<StoredScript?, string?, string?>? done)
    {
        if (!opens.IsLatest(ticket)) { done?.Invoke(null, "Another script was opened first", "busy"); return; }
        openPending = false;
        Refresh();
        done?.Invoke(null, error, code);
    }

    private void FinishOpenSuccess(ReloadTracker.Ticket ticket, StoredScript nextScript, BuiltScript built, bool pickedFromLibrary, bool carryFromOpen, bool showAfter, Action<StoredScript?, string?, string?>? done)
    {
        if (!opens.IsLatest(ticket)) { done?.Invoke(null, "Another script was opened first", "busy"); return; }
        openPending = false;
        if (pickedFromLibrary && script != null && string.Equals(script.Id, nextScript.Id, StringComparison.OrdinalIgnoreCase))
        {
            if (showAfter) Show(); else Refresh();
            done?.Invoke(script, null, null);
            return;
        }
        StopMoving();
        SavePosition();
        if (carryFromOpen && script != null && string.Equals(script.Id, nextScript.Id, StringComparison.OrdinalIgnoreCase))
            nextScript.Position = PositionCarry.PositionAfterReloading(spokenWords, built.SpokenWords, run.Position);
        nextScript.LastOpened = DateTimeOffset.UtcNow;
        script = nextScript;
        reloads.Invalidate();
        contentVersion++;
        countedInSinceLoad = false;
        Install(built);
        run.LoadScript(nextScript.Position);
        run.Seek(nextScript.Position, wordCount);
        VoiceMoved();
        Persist(run.Position);
        if (!built.Options.Equals(settings.Cleaner)) RequestRebuild();
        if (showAfter) Show(); else Refresh();
        LibraryChanged?.Invoke();
        done?.Invoke(nextScript, null, null);
    }

    private void RequestRebuild()
    {
        if (script == null) return;
        contentVersion++;
        var version = contentVersion;
        var id = script.Id;
        var raw = script.Raw;
        var useRaw = script.UseRaw;
        var opts = settings.Cleaner.Clone();
        Task.Run(() =>
        {
            var built = BuiltScript.Build(raw, useRaw, opts);
            Post(() =>
            {
                if (version != contentVersion || script == null || script.Id != id) return;
                var carried = PositionCarry.PositionAfterReloading(spokenWords, built.SpokenWords, run.Position);
                Install(built);
                run.Seek(carried, wordCount);
                VoiceMoved();
                SavePosition();
                Refresh();
            });
        });
    }

    private void Install(BuiltScript built)
    {
        blocks = built.Blocks;
        spokenWords = built.SpokenWords;
        wordCount = built.WordCount;
        sentenceStops = built.SentenceStops;
        paragraphStops = built.ParagraphStops;
        sections = built.Sections;
        slideStale = true;       // the caller sets the position after this
        run.Seek(run.Position, wordCount);
        voiceTarget = null;
        ApplyVoiceCommand(voice.Load(spokenWords, (int)run.Position));
        window?.SetScript(blocks, sections);
    }

    private void Seek(double target)
    {
        run.Seek(target, wordCount);
        VoiceMoved();
        Refresh();
    }

    private void Nudge(double words)
    {
        if (!double.IsFinite(words) || words == 0) return;
        run.Nudge(words, wordCount);
        VoiceMoved();
        Refresh();
    }

    private void StopMoving()
    {
        countdownStart = null;
        run.Pause();
    }

    private void OnRendering(object? sender, EventArgs e)
    {
        var now = clock.Elapsed.TotalSeconds;
        var dt = FrameClock.Delta(lastTickTime, now);
        lastTickTime = now;
        if (dt <= 0) return;

        if (countdownStart is { } start && TeleprompterCountdown.Value(now - start) == null)
        {
            countdownStart = null;
            run.Play();
        }
        var wasRunning = run.IsRunning;
        run.Advance(dt, settings.Wpm, wordCount);
        if (wasRunning && !run.IsRunning) SavePosition();

        if (voiceTarget is { } target)
        {
            if (run.Mode == TeleprompterMode.Voice && run.IsRunning && target > run.Position)
            {
                run.Seek(VoiceEase.Step(run.Position, target, dt), wordCount);
                if (run.Position >= target) voiceTarget = null;
            }
            else
            {
                voiceTarget = null;
            }
        }
        Refresh();
    }

    private void Refresh()
    {
        SyncVoice();
        var gliding = voiceTarget != null && run.IsRunning && run.Mode == TeleprompterMode.Voice;
        var moving = IsShowing && (countdownStart != null || (run.IsRunning && run.Mode == TeleprompterMode.Pace) || gliding);
        SetRendering(moving);
        SyncSlideHook();

        if (window != null)
        {
            var total = TeleprompterProgress.TotalSeconds(wordCount, settings.Wpm);
            int? countdown = countdownStart is { } cs ? TeleprompterCountdown.Value(clock.Elapsed.TotalSeconds - cs) : null;
            var d = new TeleprompterDisplayState(
                run.Position, IsRunning, run.Mode, settings.Wpm, countdown,
                new TeleprompterProgress(run.Position, wordCount, total),
                wordCount > 0, openPending && script == null, script?.Title);
            window.UpdateDisplay(d);
            if (saver.ShouldSave(run.Position, clock.Elapsed.TotalSeconds))
                Persist(run.Position, markSaved: false);
        }
        StateChanged?.Invoke();
        var runningNow = IsRunning;
        if (runningNow != lastRunning)
        {
            lastRunning = runningNow;
            RunningChanged?.Invoke(runningNow, stopAsked);
        }
    }

    private void SetRendering(bool on)
    {
        if (on == renderingHooked) return;
        renderingHooked = on;
        if (on)
        {
            lastTickTime = clock.Elapsed.TotalSeconds;
            CompositionTarget.Rendering += OnRendering;
        }
        else
        {
            CompositionTarget.Rendering -= OnRendering;
            lastTickTime = null;
        }
    }

    // ---- Voice

    private string? VoiceUnavailable() =>
        WhisperModelCatalog.ModelToRun(settings.VoiceModel, Models.Installed) == null
            ? VoiceFollowCore.NeedsModelMessage : null;

    private bool PrepareVoice()
    {
        var model = WhisperModelCatalog.ModelToRun(settings.VoiceModel, Models.Installed);
        if (model == null) { ReportVoice(VoiceFollowCore.NeedsModelMessage); return false; }
        var key = model + "\n" + settings.MicrophoneID;
        if (follower == null || followerKey != key)
        {
            ReleaseFollower();
            var modelPath = Models.PathFor(model);
            if (modelPath == null) { ReportVoice(VoiceFollowCore.NeedsModelMessage); return false; }
            var f = new WhisperFollower(model, modelPath, Post)
            {
                OnTranscript = Heard,
                OnStatus = FollowerStatus,
            };
            follower = f;
            followerKey = key;
        }
        return true;
    }

    private void SyncVoice()
    {
        var cond = new VoiceFollowCore.Conditions(run.Mode, run.IsRunning, IsShowing, wordCount > 0);
        if (VoiceFollowCore.ShouldListen(cond) && !voice.IsListening && follower == null && !PrepareVoice())
            StopMoving();
        ApplyVoiceCommand(voice.Update(cond, (int)run.Position));
        if (follower != null && (run.Mode != TeleprompterMode.Voice || !IsShowing))
            ReleaseFollower();
    }

    private void ApplyVoiceCommand(VoiceFollowCore.Command? cmd)
    {
        if (cmd is not { } c) return;
        switch (c)
        {
            case VoiceFollowCore.Command.Start:
                if (follower == null) { voice.Failed(); return; }
                voiceSession++;
                var mySession = voiceSession;
                var mic = settings.MicrophoneID;
                var f = follower;
                voiceTarget = null;
                _ = Task.Run(async () =>
                {
                    try { await f.StartAsync(mic).ConfigureAwait(false); }
                    catch (Exception e) { Post(() => { if (mySession == voiceSession) VoiceFailed(e.Message); }); }
                });
                break;
            case VoiceFollowCore.Command.Stop:
                voiceSession++;
                voiceTarget = null;
                follower?.Stop();
                break;
            case VoiceFollowCore.Command.Clear:
                follower?.ClearHypothesis();
                break;
        }
    }

    private void ReleaseFollower()
    {
        ApplyVoiceCommand(voice.StopAll());
        voiceSession++;
        follower?.Dispose();
        follower = null;
        followerKey = null;
    }

    private void VoiceMoved()
    {
        voiceTarget = null;
        ApplyVoiceCommand(voice.Moved((int)run.Position));
    }

    private void Heard(string text)
    {
        if (run.Mode != TeleprompterMode.Voice || !run.IsRunning) return;
        if (voice.Hear(text) is not { } matched) return;
        var target = VoiceEase.Target(matched, wordCount);
        if (target <= run.Position) return;
        voiceTarget = target;
        Refresh();
    }

    private void FollowerStatus(TeleprompterVoiceStatusText.Status status)
    {
        if (status is TeleprompterVoiceStatusText.Status.Failed f && voice.IsListening)
        {
            VoiceFailed(f.Message);
            return;
        }
        SetVoiceStatus(status);
    }

    private void VoiceFailed(string message)
    {
        voice.Failed();
        voiceSession++;
        voiceTarget = null;
        follower?.Stop();
        StopMoving();
        SavePosition();
        ReportVoice(message);
        Refresh();
    }

    private void ReportVoice(string message)
    {
        SetVoiceStatus(new TeleprompterVoiceStatusText.Status.Failed(message));
        FlashHud.Show(message == VoiceFollowCore.NeedsModelMessage ? VoiceFollowCore.NeedsModelFlash : message);
    }

    private void SetVoiceStatus(TeleprompterVoiceStatusText.Status status)
    {
        if (status.Equals(VoiceStatus)) return;
        VoiceStatus = status;
        VoiceStatusChanged?.Invoke(status);
    }

    // ---- Saving & Settings

    private void SavePosition()
    {
        if (script == null || Math.Abs(script.Position - run.Position) <= 0.001) return;
        Persist(run.Position);
    }

    private void Persist(double position, bool markSaved = true)
    {
        if (script == null) return;
        script.Position = position;
        if (markSaved) saver.MarkSaved(position, clock.Elapsed.TotalSeconds);
        writer.Save(script);
    }

    private void Commit(TeleprompterSettings next)
    {
        settings = next.Clamped();
        var copy = PointerConfig.Copy(host.Config);
        PointerConfig.UpdateTeleprompter(copy, t =>
        {
            t.Mode = settings.Mode;
            t.Wpm = settings.Wpm;
            t.ClickThrough = settings.ClickThrough;
        });
        host.UpdateConfig(copy);
        ApplyToWindow();
        Refresh();
    }

    private void ApplyToWindow() => window?.ApplySettings(settings);

    private TeleprompterWindow EnsureWindow()
    {
        if (window != null) return window;
        var w = new TeleprompterWindow(framesFile) { OnAction = HandleWindowAction };
        w.ApplySettings(settings);
        w.SetScript(blocks, sections);
        window = w;
        return w;
    }

    // MARK: Following slides

    private SlideKeyHook? slideHook;
    private int slide = 1;
    private bool slideStale;

    private void CountFromPosition()
    {
        if (!slideStale) return;
        slideStale = false;
        slide = SlideFollow.At(sections, run.Position);
    }

    /// <summary>Watch the slide keys only while the option is on, the window shows and the script has slide headings.</summary>
    private void SyncSlideHook()
    {
        var wanted = !disposed && settings.FollowSlides && IsShowing && sections.Any(s => SlideFollow.Number(s.Title) != null);
        if (wanted) CountFromPosition();
        if (wanted && slideHook == null)
        {
            slide = SlideFollow.At(sections, run.Position);
            slideHook = new SlideKeyHook(ui, FollowSlide);
        }
        else if (!wanted && slideHook != null)
        {
            slideHook.Dispose();
            slideHook = null;
        }
    }

    private void FollowSlide(int delta)
    {
        if (slideHook == null) return;
        CountFromPosition();
        var next = SlideFollow.Step(slide, delta);
        if (next == slide) return;
        slide = next;
        if (SlideFollow.Word(sections, next) is { } word) Seek(word);
    }

    private void HandleShortcut(string name)
    {
        switch (name)
        {
            case "show": Toggle(); break;
            case "playPause": TogglePlay(); break;
            case "faster": Faster(); break;
            case "slower": Slower(); break;
            case "back": JumpSentences(-1); break;
            case "nextSection": JumpSections(1); break;
            case "voice": ToggleVoice(); break;
            case "clickThrough": ToggleClickThrough(); break;
        }
    }

    private void HandleWindowAction(TeleprompterUiAction action)
    {
        switch (action)
        {
            case TeleprompterUiAction.PlayPause: TogglePlay(); break;
            case TeleprompterUiAction.Slower: Slower(); break;
            case TeleprompterUiAction.Faster: Faster(); break;
            case TeleprompterUiAction.Close: Hide(); break;
            case TeleprompterUiAction.SetMode m: SetMode(m.Mode); break;
            case TeleprompterUiAction.JumpSection s when s.Index >= 0 && s.Index < sections.Count:
                Seek(sections[s.Index].Word);
                slide = SlideFollow.Chosen(sections, run.Position);
                break;
            case TeleprompterUiAction.Nudge n: Nudge(n.Words); break;
            case TeleprompterUiAction.Top: StartFromTop(); break;
            case TeleprompterUiAction.End: GoToEnd(); break;
            case TeleprompterUiAction.Paste:
                if (PasteClipboard() is { } err) FlashHud.Show(err);
                break;
            case TeleprompterUiAction.ImportFile f:
                _ = ImportFileAsync(f.Path).ContinueWith(t => { if (t.Result is { } e) Post(() => FlashHud.Show(e)); });
                break;
            case TeleprompterUiAction.LoadText t:
                _ = LoadTextAsync(t.Text, null).ContinueWith(r => { if (r.Result is { } e) Post(() => FlashHud.Show(e)); });
                break;
        }
    }

    private void Post(Action a)
    {
        if (disposed) return;
        try { ui.BeginInvoke(a); } catch { }
    }

    public void Dispose()
    {
        slideHook?.Dispose();
        slideHook = null;
        if (disposed) return;
        disposed = true;
        reloads.Invalidate();
        opens.Invalidate();
        openPending = false;
        contentVersion++;
        SetRendering(false);
        StopMoving();
        ReleaseFollower();
        SavePosition();
        writer.WaitUntilWritten(3000);
        writer.Dispose();
        foreach (var s in slots.Values) s.Dispose();
        slots.Clear();
        if (window != null)
        {
            try { window.Close(); } catch { }
            window = null;
        }
    }
}
