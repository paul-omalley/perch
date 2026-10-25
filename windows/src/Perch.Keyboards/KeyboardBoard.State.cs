using Perch.Keyboards.Core;
using Perch.Platform;

namespace Perch.Keyboards;

/// <summary>
/// The keyboard as a whole, for History, Backup and Sync: what it holds right now (<see cref="CurrentState"/>), and putting it back the way a saved state had it
/// (<see cref="RestoreStateAsync"/>). The second goes through the same checked paths a saved layout and a keys backup use (never while locked, nothing that restarts or erases the
/// keyboard, protected keys only with a typed confirmation, each write read back, a failure puts back what it had changed) and then reads everything again to say what still differs.
/// </summary>
internal sealed partial class KeyboardBoard
{
    private bool keychronAsked;

    /// <summary>Raised on the UI thread after something was written to the keyboard and read back (a key, a knob, the layout, the macros, a lighting or Keychron value).</summary>
    public event Action? Edited;

    /// <summary>Raised on the UI thread just before the first change of a session is sent, so History can keep the whole keyboard (keys, knobs, lighting, native actions: never macros) as it was.</summary>
    public event Action? AboutToChange;

    /// <summary>
    /// The copy of the keys to save before the first change of a session (null once it has been saved). History is told first, so its "before a change" snapshot holds the keyboard as it is
    /// now, lighting and all. UI thread.
    /// </summary>
    private KeyboardBackup? BeforeFirstChange()
    {
        if (backedUp) return null;
        try { AboutToChange?.Invoke(); }
        catch (Exception e) { Log.Warn($"Keyboard {Title}: telling History about the first change failed: " + e.Message); }
        return MakeBackup();
    }

    private void NoteEdited()
    {
        try { Edited?.Invoke(); }
        catch (Exception e) { Log.Warn($"Keyboard {Title}: telling History about a change failed: " + e.Message); }
    }

    /// <summary>After the keys are read: the lighting and settings values and a Keychron's own settings too (reads only), so History and backups hold the whole keyboard.</summary>
    private void ReadTheRest()
    {
        if (disposed) return;
        EnsureMenusLoaded();
        if (IsKeychron && !keychronAsked) LoadKeychron();
    }

    /// <summary>True once the keys, the lighting and settings values and (for a Keychron) its extras have all been read, so <see cref="CurrentState"/> is the whole keyboard.</summary>
    public bool StateComplete => State != null && !Loading && !MenusLoading && menusRequested && (!IsKeychron || keychronAsked);

    /// <summary>Everything read from this keyboard (never the macros), or null until all of it has been read. The same JSON shape the Mac keeps in its History.</summary>
    public KeyboardState? CurrentState()
    {
        var st = State;
        if (st == null || disposed || !StateComplete) return null;
        KeychronSnapshot? chrome = null;
        if (Keychron is { } k)
            chrome = new KeychronSnapshot
            {
                DebounceType = k.Debounce is { } d ? (int)d.Type : null, DebounceMilliseconds = k.Debounce?.Milliseconds,
                SnapClicks = k.SnapClicks.Select(c => new List<int> { (int)c.Type, c.First, c.Second }).ToList(),
                BacklightSeconds = k.LowPower?.BacklightSeconds, SleepSeconds = k.LowPower?.SleepSeconds,
            };
        return new KeyboardState
        {
            VendorID = VendorId, ProductID = ProductId, ProtocolVersion = st.ProtocolVersion, Layers = st.Keymap.Layers, Rows = st.Keymap.Rows, Cols = st.Keymap.Cols,
            Codes = st.Keymap.Codes.ToList(), LayoutOptions = LayoutOptions.ToList(), MacroCount = st.MacroCount,
            Encoders = KeyboardState.EncoderList(st.Encoders, Definition.EncoderCount, st.Keymap.Layers),
            MenuValues = new SortedDictionary<string, int>(MenuValues, StringComparer.Ordinal),
            Keychron = chrome, NativeActions = KeyboardState.NativeList(nativeActions, CanEditNative),
        };
    }

    /// <summary>The macro memory as last read, in memory only (it can hold passwords: it goes nowhere but into a backup sealed with a passphrase). Null if there is none to give.</summary>
    public KeyboardMacros? CurrentMacros() =>
        State is { MacroBytes: { } bytes, MacroCount: > 0 } st && bytes.Any(b => b != 0) ? new KeyboardMacros(st.MacroCount, (byte[])bytes.Clone()) : null;

    /// <summary>The names a description of this keyboard's keys needs: its own keycodes and the titles of its lighting controls.</summary>
    public KeyboardDiffNaming DiffNaming()
    {
        var titles = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var c in Definition.Menus.SelectMany(m => m.Controls))
            if (c.Address != null) titles.TryAdd(c.Address.Name, c.Label);
        return new KeyboardDiffNaming { CustomKeycodes = Definition.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList(), MenuTitles = titles, Naming = Naming };
    }

    /// <summary>Read the whole keyboard if it has not been read this session (a read only).</summary>
    public void ReadEverything()
    {
        EnsureLoaded();
        if (State != null && !Loading) ReadTheRest();
    }

    // ---- putting it back

    private async Task<bool> Until(Func<bool> done, TimeSpan limit)
    {
        var until = DateTime.UtcNow + limit;
        while (!done())
        {
            if (disposed || DateTime.UtcNow > until) return done();
            await Task.Delay(120).ConfigureAwait(true);
        }
        return true;
    }

    /// <summary>A job on the worker, and a task for what it found. Never throws for a keyboard that went away: the task then holds <paramref name="gone"/>.</summary>
    private Task<T> OnWorker<T>(Func<ViaSession, T> job, T gone)
    {
        var tcs = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!Post(() =>
        {
            T result;
            try { var s = OpenSession(out _); result = s == null ? gone : job(s); }
            catch (Exception e) { Log.Warn($"Keyboard {Title}: a restore step failed: " + e.Message); result = gone; }
            tcs.TrySetResult(result);
        })) tcs.TrySetResult(gone);
        return tcs.Task;
    }

    /// <summary>Wait for the worker to get to everything sent before this, and for the page-side results of it.</summary>
    private async Task Barrier()
    {
        var tcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!Post(() => OnUi(() => tcs.TrySetResult()))) return;
        await Task.WhenAny(tcs.Task, Task.Delay(TimeSpan.FromSeconds(30))).ConfigureAwait(true);
    }

    /// <summary>
    /// Put the keyboard back the way <paramref name="wanted"/> has it, then read it all again and say what still differs. Call on the UI thread. Refuses while the keyboard is locked,
    /// when the saved state is for another keyboard or another shape, or when it would put a key on that restarts or erases the keyboard. <paramref name="confirmProtected"/> is asked
    /// (with the places, in words) before a protected key is changed; saying no changes nothing. <paramref name="macros"/> are written only if this keyboard saves macros, they differ,
    /// and the memory is the same size.
    /// </summary>
    public async Task<KeyboardRestoreReport> RestoreStateAsync(KeyboardState wanted, KeyboardMacros? macros, Func<string, bool> confirmProtected)
    {
        if (disposed) return KeyboardRestoreReport.Failed(GoneMessage);
        EnsureLoaded();
        if (!await Until(() => StateComplete || (State == null && !Loading && Problem != null), TimeSpan.FromSeconds(45)).ConfigureAwait(true))
            return KeyboardRestoreReport.Failed("The keyboard's settings have not been read yet. Try again in a moment.");
        if (State == null) return KeyboardRestoreReport.Failed(Problem ?? "The keyboard's settings have not been read yet.");
        if (LockRefusal is { } locked) { Tell(locked); return KeyboardRestoreReport.Failed(locked); }
        var st = State;
        if (st.WriteBlockedReason is { } blocked) return KeyboardRestoreReport.Failed(blocked);
        if (CurrentState() is not { } current) return KeyboardRestoreReport.Failed("The keyboard's settings have not been read yet. Try again in a moment.");

        // The setting the keyboard's own Windows/macOS switch changes is left as the switch has it.
        var target = wanted.WithoutMenuValues(SwapName);
        if (KeyboardRestorePlan.Refusal(target, current) is { } why) return KeyboardRestoreReport.Failed(why);

        var notes = new List<string>();
        var writeMacros = false;
        List<List<MacroAction>>? wantedMacros = null;
        if (macros != null)
        {
            if (MacroEditingBlock is { } noMacros) notes.Add("The macros were left as they are: " + noMacros);
            else if (st.MacroBytes == null) notes.Add("The macros were left as they are: this keyboard's macro memory was not read reliably.");
            else if (macros.Data.Length != st.MacroBufferSize || macros.Count != st.MacroCount) notes.Add("The macros were left as they are: they are a different size from this keyboard's macro memory.");
            else if (!macros.Data.AsSpan().SequenceEqual(st.MacroBytes))
            {
                wantedMacros = ViaMacros.Decode(macros.Data, st.MacroCount);
                var hazards = KeyGuards.HazardsIn(wantedMacros.SelectMany(m => m));
                if (hazards.Count > 0) return KeyboardRestoreReport.Failed("Those macros would send a key that restarts the keyboard or erases its settings, so Perch will not put them on it.");
                writeMacros = true;
            }
        }

        var known = ViaMenuModel.SettingControls(Definition).Where(c => c.Address != null).Select(c => c.Address!.Name).Distinct().ToList();
        var plan = KeyboardRestorePlan.Make(target, current, known, DateTimeOffset.UtcNow, writeMacros);
        LayoutPreview preview;
        try { preview = PreviewBackup(plan.Keys); }
        catch (ViaLayoutException e) { return KeyboardRestoreReport.Failed(e.Message); }

        var protectedOk = false;
        if (preview.ProtectedChanges.Count > 0)
        {
            var places = string.Join("; ", preview.ProtectedChanges.Select(c => $"layer {c.Layer}, {PlaceName(c.Row, c.Col)}"));
            if (!confirmProtected(places)) return KeyboardRestoreReport.Failed("Nothing was changed: a key Perch protects would have changed, and it was not confirmed.");
            protectedOk = true;
        }

        var changes = 0;
        if (!preview.Change.IsEmpty)
        {
            var tcs = new TaskCompletionSource<(string Message, bool Ok)>(TaskCreationOptions.RunContinuationsAsynchronously);
            ApplyLayout(preview, protectedOk, (message, ok) => tcs.TrySetResult((message, ok)));
            var (msg, ok) = await tcs.Task.ConfigureAwait(true);
            if (!ok) return new KeyboardRestoreReport(changes, Array.Empty<StateChange>(), notes, msg);
            changes += preview.Change.KeyChanges + preview.Change.KnobChanges + preview.Change.NativeChanges;
            await Until(() => !Loading, TimeSpan.FromSeconds(45)).ConfigureAwait(true);        // ApplyLayout reads the keyboard again
        }

        if (plan.LayoutOptions != null)
        {
            SetLayoutOptions(plan.LayoutOptions);
            await Barrier().ConfigureAwait(true);
            changes++;
        }

        if (writeMacros && wantedMacros != null)
        {
            var tcs = new TaskCompletionSource<MacroWriteResult>(TaskCreationOptions.RunContinuationsAsynchronously);
            SaveMacros(wantedMacros, r => tcs.TrySetResult(r));
            var result = await tcs.Task.ConfigureAwait(true);
            if (!result.Ok) return new KeyboardRestoreReport(changes, Array.Empty<StateChange>(), notes, result.Message ?? "The macros could not be written.");
            changes++;
        }

        if (plan.MenuChanges.Count > 0 || plan.KeychronChanges.Count > 0)
        {
            var (written, problems) = await OnWorker(s => KeyboardRestoreWriter.WriteValues(s, Definition, plan), (0, 0)).ConfigureAwait(true);
            changes += written;
            if (problems > 0) notes.Add($"{problems} {(problems == 1 ? "setting was" : "settings were")} not accepted by the keyboard.");
            NoteEdited();
            await Task.Delay(1000).ConfigureAwait(true);          // let what was stored settle before it is read back
        }

        // Read everything back and compare.
        menusRequested = false; keychronAsked = false;
        Load();
        if (!await Until(() => StateComplete, TimeSpan.FromSeconds(60)).ConfigureAwait(true) || CurrentState() is not { } after)
            return new KeyboardRestoreReport(changes, Array.Empty<StateChange>(), notes, "The keyboard did not answer when it was read back.");
        var left = KeyboardRestorePlan.Remaining(after, target, DiffNaming(), out var rounded);
        if (rounded > 0) notes.Add($"{rounded} lighting {(rounded == 1 ? "value was" : "values were")} rounded a step or two by the keyboard.");
        Log.Info($"Keyboard {Title}: restored a saved state: {changes} changes, {left.Count} differences left after reading it back");
        return new KeyboardRestoreReport(changes, left, notes, null);
    }
}
