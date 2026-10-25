using System.Collections.Concurrent;
using System.Windows.Threading;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Hid;
using KeychronProtocol = Perch.Keyboards.Core.Keychron;

namespace Perch.Keyboards;

internal enum BoardChange { Progress, Loaded, Problem, Keys, Layout, Macros, Menus, Keychron, Firmware, Note, Resumed, Vial, Settings, Entries, Battery, Native, Matrix }

/// <summary>What Perch learned about a keyboard that answered as Vial: who it is, and the parts of its definition VIA has no place for.</summary>
internal sealed record VialBoardInfo(VialIdentity Identity, VialExtras Extras, VialDynamicCounts? Counts = null, ErgohavenCapabilities? Capabilities = null, IReadOnlyList<int>? SupportedSettings = null);

/// <summary>What loading a saved layout would do, worked out without touching the keyboard.</summary>
internal sealed class LayoutPreview
{
    public required ResolvedLayout Resolved { get; init; }
    public required LayoutChange Change { get; init; }
    public required List<(int Layer, int Row, int Col, ushort Code)> KeyChanges { get; init; }
    public required List<(int Layer, int Index, bool Clockwise, ushort Code)> KnobChanges { get; init; }
    public bool MacrosChange { get; init; }
    public bool IncludeMacros { get; init; }
    /// <summary>Changes to keys that are protected (layer 0's top-right key on the Alice, or a Grave key on layer 0): not made without a typed confirmation.</summary>
    public List<(int Layer, int Row, int Col)> ProtectedChanges { get; init; } = new();
    /// <summary>RMK native key actions a restore sets (a Vial keyboard that has them). Written after the plain keys.</summary>
    public List<(int Layer, int Row, int Col, byte[] Payload)> NativeSets { get; init; } = new();
}

/// <summary>
/// One VIA keyboard that is plugged in: what it holds (read from it, when a page asks) and the edits Perch makes to it. Every conversation
/// with the keyboard happens on this board's own worker thread, one request at a time, so a keyboard that does not answer can only ever make
/// its own page wait. Nothing is written until the person changes something. Macro contents are only ever held in memory here, for the Macros
/// page, and written back to the keyboard: never logged, never saved to disk.
/// </summary>
internal sealed partial class KeyboardBoard : IDisposable
{
    private readonly IPerchHost host;
    private readonly BlockingCollection<Action> queue = new();
    private readonly Thread worker;
    private HidDevice? device;          // worker thread only
    private HidViaTransport? transport; // worker thread only
    private ViaSession? session;        // worker thread only
    private volatile bool disposed;
    private volatile bool backedUp;

    public string Kind { get; }
    /// <summary>Where Perch keeps its files (the app's data folder).</summary>
    public string DataDir => host.DataDir;
    public int VendorId { get; }
    public int ProductId { get; }
    public string Title { get; }
    public HidInfo Info { get; }
    public ViaDefinition Definition { get; }
    public string DefinitionSource { get; }

    // ---- state (read and changed on the UI thread)

    public ViaDeviceState? State { get; private set; }
    public List<int> LayoutOptions { get; private set; } = new();
    public List<List<MacroAction>> Macros { get; private set; } = new();
    public Dictionary<string, int> MenuValues { get; } = new();
    public bool Loading { get; private set; }
    public bool MenusLoading { get; private set; }
    public bool MacrosSaving { get; private set; }
    public double Progress { get; private set; }
    public string? Problem { get; private set; }
    /// <summary>The last thing worth telling the person (a change that was refused, a backup that was made).</summary>
    public string? Note { get; private set; }
    public string? BackupPath { get; private set; }
    public bool CanUndo => undo.Count > 0;
    public bool CanRestoreMacros => previousMacros != null;
    public ViaSession.KeychronState? Keychron { get; private set; }
    public string? KeychronNote { get; private set; }
    public ViaSession.FirmwareReport? Firmware { get; private set; }
    public int ProtocolVersion => State?.ProtocolVersion ?? 0;
    // A Vial keyboard reports VIA protocol 9 but numbers its keys the current (12) way, so it never gets the "older protocol" warning.
    public bool HasOlderProtocol => !IsVial && ProtocolVersion != 0 && ProtocolVersion < 12;
    public bool IsKeychron => VendorId == KeychronProtocol.VendorId;

    public event Action<BoardChange>? Changed;

    // ---- Vial (only for a keyboard that answered the Vial probe; a plain VIA keyboard never has any of this)

    private readonly VialBoardInfo? vial;
    private readonly VialUnlockMachine unlock = new();
    private DispatcherTimer? unlockTimer;
    private System.Diagnostics.Stopwatch? unlockClock;
    private bool unlockPollInFlight;
    private IReadOnlyList<VialKeyPosition> lockKeys = Array.Empty<VialKeyPosition>();
    private bool lockRefreshInFlight;

    /// <summary>
    /// Why macros cannot be saved on this keyboard, or null if they can: a Vial keyboard of protocol 4 and later reads the same macro bytes Perch writes for VIA, so they are
    /// editable (while unlocked, read back, with Undo); an older Vial protocol is shown but never changed. A plain VIA keyboard is always null.
    /// </summary>
    public string? MacroEditingBlock => vial == null ? null : Vial.MacroEditingBlock(vial.Identity.Protocol);

    public bool IsVial => vial != null;
    public int VialProtocol => vial?.Identity.Protocol ?? 0;
    public string? KeyboardId => vial?.Identity.KeyboardIdHex;
    public VialExtras? VialExtras => vial?.Extras;
    /// <summary>True or false once the keyboard has said; null until then. Writes are refused unless it is true.</summary>
    public bool? Unlocked { get; private set; }
    public VialUnlockPhase UnlockPhase => unlock.Phase;
    public double UnlockProgress => unlock.Progress;
    public string? UnlockFailure => unlock.FailureReason;
    /// <summary>The keys to hold to unlock: from the keyboard's own answer.</summary>
    public IReadOnlyList<VialKeyPosition> UnlockKeys => unlock.IsActive && unlock.Keys.Count > 0 ? unlock.Keys : lockKeys;

    /// <summary>Why a write must be refused because of the lock, or null (always null for a plain VIA keyboard).</summary>
    public string? LockRefusal => Vial.WriteRefusal(IsVial, Unlocked == true);

    // Joined: "undo the entry before this one too" (a pair of layers edited together, or one set of layers copied onto the other).
    // OldNative: the native action the position held before (put back by Undo instead of the plain code).
    private sealed record UndoStep(int Layer, int Row, int Col, ushort Old, bool Joined, byte[]? OldNative = null);
    private readonly Stack<UndoStep> undo = new();
    private byte[]? previousMacros;          // in memory only
    private bool loadStarted;
    private bool menusRequested;

    public KeyboardBoard(IPerchHost host, HidInfo info, ViaDefinition definition, string definitionSource, string kind, string title, VialBoardInfo? vial = null)
    {
        this.host = host; Info = info; Definition = definition; DefinitionSource = definitionSource; Kind = kind; Title = title; this.vial = vial;
        VendorId = info.Vid; ProductId = info.Pid;
        worker = new Thread(Work) { IsBackground = true, Name = "Perch keyboard " + kind };
        worker.Start();
    }

    private void Work()
    {
        foreach (var job in queue.GetConsumingEnumerable())
        {
            try { job(); }
            catch (Exception e) { Log.Error($"Keyboard {Title}: a job failed", e); }
        }
    }

    /// <summary>Hand a job to the worker. False if the keyboard has been let go: the board then says plainly that it is not connected, and every "busy" flag is reset.</summary>
    private bool Post(Action job)
    {
        if (disposed) { OnGone(); return false; }
        try { queue.Add(job); return true; }
        catch (InvalidOperationException) { OnGone(); return false; }
    }

    public const string GoneMessage = "The keyboard is not connected. Plug it in by cable and open this page again.";

    /// <summary>True once the keyboard has been unplugged, restarted or otherwise let go of. A page bound to such a board shows <see cref="GoneMessage"/>.</summary>
    public bool IsGone => disposed;

    private void OnGone()
    {
        Loading = false; MenusLoading = false; MacrosSaving = false;
        Problem = GoneMessage;
        Raise(BoardChange.Problem);
    }

    private void OnUi(Action action)
    {
        if (disposed) return;
        host.RunOnUi(() => { if (!disposed) { try { action(); } catch (Exception e) { Log.Error($"Keyboard {Title}: updating the page failed", e); } } });
    }

    private void Raise(BoardChange change) => Changed?.Invoke(change);

    /// <summary>Opened on the worker, when first needed. Null (with the reason) if Windows will not let Perch have the channel.</summary>
    private ViaSession? OpenSession(out string? problem)
    {
        problem = null;
        if (session != null && device is { IsOpen: true }) return session;
        CloseDevice();
        var d = HidDevice.Open(Info, out var error);
        if (d == null)
        {
            problem = error is 5 or 32
                ? $"Windows would not let Perch open the keyboard's configuration channel (error {error}). Another program may be holding it: close VIA, QMK Toolbox or any other keyboard tool and try again."
                : $"Perch could not open the keyboard's configuration channel (Windows error {error}). Unplug the keyboard, plug it back in by cable and try again.";
            Log.Warn($"Keyboard {Title}: could not open the VIA channel, error {error}");
            return null;
        }
        d.Closed += () => { if (!disposed) { session = null; } };
        device = d;
        transport = new HidViaTransport(d);
        session = new ViaSession(transport);
        return session;
    }

    // ---- reading

    public void EnsureLoaded()
    {
        if (loadStarted || State != null) return;
        Load();
    }

    /// <summary>Read the keyboard (keys, knobs, layout, macros). Writes nothing.</summary>
    public void Load()
    {
        loadStarted = true;
        Loading = true; Problem = null; Progress = 0;
        Raise(BoardChange.Progress);
        var lastProgress = DateTime.MinValue;
        Post(() =>
        {
            var s = OpenSession(out var why);
            if (s == null) { OnUi(() => { Loading = false; Problem = why; Raise(BoardChange.Problem); }); return; }
            try
            {
                var state = s.ReadState(Definition.MatrixRows, Definition.MatrixCols, Definition.EncoderCount, p =>
                {
                    if (DateTime.UtcNow - lastProgress < TimeSpan.FromMilliseconds(120)) return;
                    lastProgress = DateTime.UtcNow;
                    OnUi(() => { Progress = p; Raise(BoardChange.Progress); });
                });
                Log.Info($"Keyboard {Title}: VIA protocol {state.ProtocolVersion}, {state.LayerCount} layers, {state.MacroCount} macros ({state.MacroBufferSize} bytes), {state.Encoders.Count} knob turns read");
                if (state.WriteBlockedReason != null) Log.Warn($"Keyboard {Title}: writes are refused: {state.WriteBlockedReason}");
                if (state.MacroProblem != null) Log.Warn($"Keyboard {Title}: {state.MacroProblem}");
                // A Vial keyboard says whether it is locked (a read), so writes are refused from the first moment if it is.
                var lockStatus = vial != null ? new VialSession(s).ReadLockStatus() : null;
                // RMK's own key actions (a read): which positions hold one, so the keys page can say so instead of showing nothing.
                List<ErgohavenNativeAction>? native = null;
                if (vial?.Capabilities is { } caps && caps.HasFlag(ErgohavenCapabilities.KeyActions))
                    native = new VialSession(s).ReadNativeActions(Definition.MatrixRows, Definition.MatrixCols);
                if (vial != null) Log.Info($"Keyboard {Title}: Vial protocol {vial.Identity.Protocol}, {(lockStatus == null ? "lock state not reported" : lockStatus.Unlocked ? "unlocked" : "locked")}");
                OnUi(() =>
                {
                    state.MacroEditBlock = MacroEditingBlock;
                    State = state;
                    if (vial != null) ApplyLockStatus(lockStatus);
                    if (native != null) { nativeActions = native.ToDictionary(n => (n.Layer, n.Row, n.Col), n => n.Payload); Log.Info($"Keyboard {Title}: {native.Count} RMK native key actions"); }
                    LayoutOptions = Definition.SelectedOptions(state.LayoutOptionsValue);
                    KeyboardDefinitions.RememberOptions(host.DataDir, VendorId, ProductId, LayoutOptions);
                    RememberKeys();
                    Macros = state.MacroBytes == null ? new List<List<MacroAction>>() : ViaMacros.Decode(state.MacroBytes, state.MacroCount);
                    Loading = false; Problem = null; Progress = 1;
                    Raise(BoardChange.Loaded);
                    // The lighting and settings values and a Keychron's own settings are read too (reads only), so History and backups hold the whole keyboard.
                    ReadTheRest();
                });
            }
            catch (ViaProtocolException e)
            {
                Log.Warn($"Keyboard {Title}: {e.Message}");
                OnUi(() => { Loading = false; Problem = e.Message; Raise(BoardChange.Problem); });
            }
        });
    }

    /// <summary>
    /// The computer woke up or was unlocked: the channel the keyboard was read over is probably dead and what was read may be old. Pending changes that were never sent are
    /// dropped, the pages are told to drop anything half done, the channel is let go and the keyboard is read again (only if it had been read before).
    /// </summary>
    public void Resume()
    {
        if (disposed || !loadStarted) return;
        pendingMenu.Clear(); pendingSave.Clear(); debouncePending = lowPowerPending = false; snapPending.Clear();
        flushTimer?.Stop(); saveTimer?.Stop(); keychronTimer?.Stop();
        undo.Clear();
        MacrosSaving = false;
        Raise(BoardChange.Resumed);
        if (!Post(CloseDevice)) return;
        menusRequested = false; keychronAsked = false;
        Load();
    }

    // ---- backup

    private KeyboardBackup? MakeBackup() =>
        State == null ? null : KeyboardBackup.From(Title, VendorId, ProductId, State.Keymap, LayoutOptions, State.Encoders, Definition.EncoderCount, DateTimeOffset.UtcNow, nativeActions);

    /// <summary>The keys, knobs, layout and RMK native actions as they are now, for a file the person saves. Null until the keyboard has been read.</summary>
    public KeyboardBackup? CurrentBackup() => MakeBackup();

    /// <summary>Before the first change of a session, save the keys as they are (never the macros). Worker thread. Returns why not, or null.</summary>
    private string? EnsureBackup(KeyboardBackup? snapshot)
    {
        if (backedUp) return null;
        if (snapshot == null) return "Perch has not read the keyboard's keys yet, so it cannot save a copy of them first.";
        try
        {
            var dir = Path.Combine(host.DataDir, "keyboard-backups");
            Directory.CreateDirectory(dir);
            var path = Path.Combine(dir, $"keyboard-{ViaDefinitionImport.FileKey(VendorId, ProductId)}-{DateTime.Now:yyyyMMdd-HHmmss}.json");
            File.WriteAllText(path, snapshot.ToJson());
            backedUp = true;
            Log.Info($"Keyboard {Title}: saved a copy of the keys to {path}");
            OnUi(() => { BackupPath = path; });
            return null;
        }
        catch (Exception e)
        {
            Log.Warn($"Keyboard {Title}: could not save a backup: {e.Message}");
            return "Perch could not save a copy of your keys first, so it did not change anything: " + e.Message;
        }
    }

    // ---- keys

    private void Tell(string? note) { Note = note; Raise(BoardChange.Note); }

    /// <summary>The keyboard was read but something about it was not confirmed (see <see cref="ViaDeviceState.WriteBlockedReason"/>): say so, and let nothing be written.</summary>
    private bool WritesBlocked()
    {
        if (LockRefusal is { } locked) { Tell(locked); return true; }
        if (State?.WriteBlockedReason is not { } reason) return false;
        Tell(reason);
        return true;
    }

    /// <summary>Forget the last note (a page does this as it is shown, so an old message does not greet the person).</summary>
    public void ClearNote() { Note = null; KeychronNote = null; }

    /// <summary>Where a key or knob turn is, in words. A knob turn is addressed as a key on a negative row: row -1 is the first knob, column 0 its anticlockwise turn.</summary>
    public static string PlaceName(int row, int col) => row < 0 ? $"knob {-row}, turning {(col == 1 ? "right" : "left")}" : $"row {row}, column {col}";

    public static int EncoderRow(int index) => -1 - index;

    /// <summary>The code at a key, or at a knob turn (negative row).</summary>
    public ushort? Code(int layer, int row, int col)
    {
        if (State == null) return null;
        return row < 0 ? (State.Encoders.TryGetValue(new EncoderSlot(layer, -1 - row, col == 1), out var c) ? c : null) : State.Keymap.Code(layer, row, col);
    }

    /// <summary>Keep the keys as last read, so the keyboard can still be looked at when it is on Bluetooth or unplugged.</summary>
    private void RememberKeys()
    {
        if (State != null) KeyboardDefinitions.SaveLastKeys(host.DataDir, VendorId, ProductId, State.Keymap, LayoutOptions);
    }

    /// <summary>Change one key (or knob turn). Written to the keyboard at once, the way VIA does it, then read back; a copy of every key is saved before the first change.</summary>
    public void SetKey(int layer, int row, int col, ushort code, bool recordUndo = true, bool joined = false)
    {
        var st = State;
        if (st == null) return;
        var old = Code(layer, row, col);
        var oldNative = row >= 0 ? NativeAt(layer, row, col) : null;
        // A key that holds a native action is written even when its plain code already reads as the one asked for: the write is what replaces the native action.
        if (old == null || (old == code && oldNative == null)) return;
        if (LockRefusal is { } locked) { Tell(locked); return; }          // a locked Vial keyboard: nothing is sent
        var snapshot = BeforeFirstChange();
        if (!Post(() =>
        {
            var s = OpenSession(out var why);
            if (s == null) { OnUi(() => { Problem = why; Raise(BoardChange.Problem); }); return; }
            var problem = EnsureBackup(snapshot);
            if (problem != null) { OnUi(() => Tell(problem)); return; }
            var result = row < 0
                ? s.SetEncoder(st, Definition.EncoderCount, layer, -1 - row, col == 1, code)
                : s.SetKey(st, layer, row, col, code);
            // Over a native action: it must really be gone, which only the firmware's own scan can say.
            if (result.Ok && oldNative != null)
            {
                var still = new VialSession(s).HasNativeAction(layer, row, col, Definition.MatrixRows, Definition.MatrixCols);
                if (still != false)
                    result = WriteResult.Failure(still == true ? "The key now reads as the plain key, but the keyboard still holds its native action there." : "Perch could not check that the native action was replaced.");
            }
            Log.Info($"Keyboard {Title}: set layer {layer} {PlaceName(row, col)} to 0x{code:X4}{(oldNative != null ? " over a native action" : "")}: {(result.Ok ? "read back" : "not done")}");
            OnUi(() =>
            {
                if (result.Ok)
                {
                    if (row < 0) st.Encoders[new EncoderSlot(layer, -1 - row, col == 1)] = code; else st.Keymap.Set(code, layer, row, col);
                    if (oldNative != null) { nativeActions.Remove((layer, row, col)); Raise(BoardChange.Native); }
                    if (recordUndo) undo.Push(new UndoStep(layer, row, col, old.Value, joined, oldNative));
                    Tell(null);
                    RememberKeys();
                    Raise(BoardChange.Keys);
                    NoteEdited();
                }
                else
                {
                    Tell((result.Message ?? "The keyboard did not accept that change.") + " Its keys have been read again.");
                    Load();
                }
            });
        })) Tell(GoneMessage);
    }

    public void Undo()
    {
        if (undo.Count == 0) return;
        var last = undo.Pop();
        while (true)
        {
            if (last.OldNative != null) SetNativePayload(last.Layer, last.Row, last.Col, last.OldNative, recordUndo: false);
            else SetKey(last.Layer, last.Row, last.Col, last.Old, recordUndo: false);
            if (!last.Joined || undo.Count == 0) break;
            last = undo.Pop();
        }
    }

    public void SetLayoutOptions(IReadOnlyList<int> choices)
    {
        var st = State;
        if (st == null) return;
        if (LockRefusal is { } locked) { Tell(locked); Raise(BoardChange.Layout); return; }
        var snapshot = BeforeFirstChange();
        LayoutOptions = choices.ToList();
        KeyboardDefinitions.RememberOptions(host.DataDir, VendorId, ProductId, LayoutOptions);
        Post(() =>
        {
            var s = OpenSession(out var why);
            if (s == null) { OnUi(() => { Problem = why; Raise(BoardChange.Problem); }); return; }
            var problem = EnsureBackup(snapshot);
            if (problem != null) { OnUi(() => Tell(problem)); return; }
            var result = s.SetLayoutOptions(st, Definition, choices);
            OnUi(() => { if (!result.Ok) { Tell(result.Message); Load(); } else NoteEdited(); Raise(BoardChange.Layout); });
        });
    }

    // ---- macros

    /// <summary>
    /// Write the macros to the keyboard, then read them back to be sure. Only what changed is written, and the bytes of macros that did not change
    /// are never touched. The old macro memory is kept in memory (not on disk) so the last save can be undone.
    /// </summary>
    public void SaveMacros(List<List<MacroAction>> macros, Action<MacroWriteResult> done)
    {
        var st = State;
        if (disposed) { OnGone(); done(new MacroWriteResult(false, GoneMessage, false, null)); return; }
        if (st == null || MacrosSaving) { done(new MacroWriteResult(false, "The keyboard has not been read yet.", false, null)); return; }
        if (LockRefusal is { } locked) { done(new MacroWriteResult(false, locked, false, null)); return; }
        if (MacroEditingBlock is { } block) { done(new MacroWriteResult(false, block, false, null)); return; }
        MacrosSaving = true;
        var snapshot = BeforeFirstChange();
        var copy = macros.Select(m => m.ToList()).ToList();
        Raise(BoardChange.Macros);
        if (!Post(() =>
        {
            var s = OpenSession(out var why);
            MacroWriteResult result;
            if (s == null) result = new MacroWriteResult(false, why, false, null);
            else
            {
                var problem = EnsureBackup(snapshot);
                if (problem != null) result = new MacroWriteResult(false, problem, false, null);
                else
                {
                    var before = st.MacroBytes;
                    result = s.WriteMacros(st, copy.Select(m => (IReadOnlyList<MacroAction>)m).ToList());
                    AfterMacroWrite(st, result, before);
                    // Sizes only: what a macro holds is never written to the log.
                    Log.Info($"Keyboard {Title}: macro save {(result.Ok ? "done and read back" : "failed")}{(result.RolledBack ? ", old macros put back" : "")}");
                }
            }
            OnUi(() =>
            {
                MacrosSaving = false;
                if (st.MacroBytes != null) Macros = ViaMacros.Decode(st.MacroBytes, st.MacroCount);
                Raise(BoardChange.Macros);
                if (result.Ok) NoteEdited();
                done(result);
                // Macro memory that is not known to be what it was (or what was written) is read again, never trusted.
                if (!result.Ok && !result.RolledBack && st.MacroBytes == null) Load();
            });
        }))
        {
            MacrosSaving = false;
            done(new MacroWriteResult(false, GoneMessage, false, null));
        }
    }

    /// <summary>
    /// After a macro write: if it went through, or was put back, the bytes that were read back are what the keyboard holds. If it failed and could not be put back,
    /// nothing is known about the macro memory, so it is forgotten (and any later save refused) until the keyboard has been read again. Worker thread.
    /// </summary>
    private void AfterMacroWrite(ViaDeviceState st, MacroWriteResult result, byte[]? before)
    {
        if (result.Ok || result.RolledBack)
        {
            if (result.BufferNow != null) st.MacroBytes = result.BufferNow;
            if (result.Ok && before != null && result.BufferNow != null && !before.AsSpan().SequenceEqual(result.BufferNow)) previousMacros = before;
        }
        else
        {
            st.MacroBytes = null;
            st.MacroProblem = "The macros were not read back reliably after a failed save, so Perch is reading the keyboard again before it will offer to change them.";
        }
    }

    /// <summary>What saving these macros would do, worked out without touching the keyboard: which slots the person did not edit but whose bytes would be written again.</summary>
    public ViaMacros.MacroPlan? PlanMacros(IReadOnlyList<IReadOnlyList<MacroAction>> macros) =>
        State is { MacroBytes: { } bytes } st ? ViaMacros.Plan(bytes, st.MacroCount, st.MacroBufferSize, macros) : null;

    /// <summary>Put back the macros as they were before the last save of this session.</summary>
    public void RestoreMacros(Action<MacroWriteResult> done)
    {
        if (previousMacros == null || State == null) { done(new MacroWriteResult(false, "There is nothing to put back.", false, null)); return; }
        var back = ViaMacros.Decode(previousMacros, State.MacroCount);
        SaveMacros(back, r => { if (r.Ok) previousMacros = null; done(r); });
    }

    // ---- lighting and settings (menus)

    public void EnsureMenusLoaded()
    {
        if (menusRequested) return;
        LoadMenuValues();
    }

    /// <summary>Read every setting's value (never the firmware actions).</summary>
    public void LoadMenuValues()
    {
        menusRequested = true;
        var controls = ViaMenuModel.SettingControls(Definition);
        if (controls.Count == 0) return;
        MenusLoading = true;
        Raise(BoardChange.Menus);
        Post(() =>
        {
            var s = OpenSession(out var why);
            var found = new Dictionary<string, int>();
            if (s != null)
                foreach (var control in controls)
                    if (s.ReadMenuValue(control) is int v && control.Address != null) found[control.Address.Name] = v;
            Log.Info($"Keyboard {Title}: read {found.Count} of {controls.Count} menu values");
            OnUi(() =>
            {
                MenuValues.Clear();
                foreach (var (k, v) in found) MenuValues[k] = v;
                MenusLoading = false;
                if (s == null) Tell(why);
                Raise(BoardChange.Menus);
            });
        });
    }

    // ---- the Windows / macOS switch

    // Boards with a Windows/macOS switch (the QK Alice Duo's dongle) change one firmware setting when it moves: "swap Alt and GUI". The keymap itself is not
    // touched, so Perch reads that one setting to know which way the switch is, and can undo it when asked.
    public const string SwapName = KeyboardState.SwitchSetting;
    private ViaMenu? swapControl;
    private ViaMenu? SwapControl => swapControl ??= ViaMenuModel.SettingControls(Definition).FirstOrDefault(c => c.Address?.Name == SwapName);
    private DispatcherTimer? swapTimer;

    public bool HasMacSwitch => SwapControl != null;
    /// <summary>True while the board is swapping Alt and the Windows key (its switch is at macOS), so its keys do the opposite of what the keymap says.</summary>
    public bool SwapsAltGui => MenuValues.TryGetValue(SwapName, out var v) && v == 1;
    /// <summary>The code as the keyboard really behaves, for drawing key caps.</summary>
    public ushort Shown(ushort code) => SwapsAltGui && !KeepsLayoutOnMac ? QmkKeycode.SwappingAltGui(code) : code;

    /// <summary>When on, Perch turns the swap off whenever the switch turns it on, so the keys are the same at both switch positions. Perch has to be running to do it.</summary>
    public bool KeepsLayoutOnMac
    {
        get => KeyboardDefinitions.KeepsLayoutOnMac(host.DataDir, VendorId, ProductId);
        set
        {
            KeyboardDefinitions.SetKeepsLayoutOnMac(host.DataDir, VendorId, ProductId, value);
            if (value) PollSwap();
            Raise(BoardChange.Keys);
            Raise(BoardChange.Menus);
        }
    }

    /// <summary>The code to store for a key that should do <paramref name="code"/> now (the swap is its own inverse).</summary>
    public ushort Stored(ushort code) => Shown(code);
    /// <summary>Windows names (Alt, Win), except while the switch is at macOS and "same layout" is off, when the keys are named for the Mac (Option, Command).</summary>
    public KeyNaming Naming => !KeepsLayoutOnMac && HasMacSwitch && SwapsAltGui ? KeyNaming.Mac : KeyNaming.Windows;

    /// <summary>Read the swap setting every few seconds, so the picture follows the switch and "keep my layout" can undo it. One small read each time.</summary>
    public void StartSwapWatch()
    {
        if (disposed || SwapControl == null || swapTimer != null) return;
        host.RunOnUi(() =>
        {
            if (disposed || swapTimer != null) return;
            swapTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
            swapTimer.Tick += (_, _) => PollSwap();
            swapTimer.Start();
            PollSwap();
        });
    }

    private void PollSwap()
    {
        var control = SwapControl;
        if (control?.Address == null || disposed || MenusLoading || pendingMenu.ContainsKey(SwapName)) return;
        var keep = KeepsLayoutOnMac;
        var blocked = State?.WriteBlockedReason != null;
        Post(() =>
        {
            var s = OpenSession(out _);
            if (s == null) return;
            if (s.ReadMenuValue(control) is not int value) return;
            if (value == 1 && keep && !blocked)
            {
                var (ok, now) = s.WriteMenuValue(control, 0);
                if (ok) { s.SaveChannel(control.Address.Channel); value = now ?? 0; Log.Info($"Keyboard {Title}: the switch turned the Alt/GUI swap on; turned it off (same layout at both positions)"); }
            }
            OnUi(() =>
            {
                if (pendingMenu.ContainsKey(SwapName)) return;
                var had = MenuValues.TryGetValue(SwapName, out var old) ? old : -1;
                if (had == value) return;
                MenuValues[SwapName] = value;
                Log.Info($"Keyboard {Title}: the Alt/GUI swap is now {(value == 1 ? "on (macOS)" : "off (Windows)")}");
                Raise(BoardChange.Keys);
                Raise(BoardChange.Menus);
            });
        });
    }

    private readonly Dictionary<string, (ViaMenu Control, int Value)> pendingMenu = new();
    private readonly HashSet<byte> pendingSave = new();
    private DispatcherTimer? flushTimer;
    private DispatcherTimer? saveTimer;

    /// <summary>Change one control. Sent a moment later (changes made while dragging a slider are batched), and stored in the keyboard's memory a moment after the last one, as VIA does.</summary>
    public void SetMenuValue(ViaMenu control, int value)
    {
        if (control.Address == null || State == null || WritesBlocked()) return;
        // A small chip has little memory that can be written, so a value that is already what the keyboard holds is never sent again.
        if (MenuValues.TryGetValue(control.Address.Name, out var current) && current == value && !pendingMenu.ContainsKey(control.Address.Name)) return;
        MenuValues[control.Address.Name] = value;
        pendingMenu[control.Address.Name] = (control, value);
        pendingSave.Add(control.Address.Channel);
        flushTimer ??= MakeTimer(50, FlushMenuWrites);
        flushTimer.Stop(); flushTimer.Start();
        saveTimer ??= MakeTimer(800, FlushMenuSaves);
        saveTimer.Stop(); saveTimer.Start();
    }

    private static DispatcherTimer MakeTimer(int ms, Action tick)
    {
        var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(ms) };
        t.Tick += (_, _) => { t.Stop(); tick(); };
        return t;
    }

    private void FlushMenuWrites()
    {
        flushTimer?.Stop();
        if (pendingMenu.Count == 0) return;
        var batch = pendingMenu.Values.ToList();
        pendingMenu.Clear();
        Post(() =>
        {
            var s = OpenSession(out var why);
            if (s == null) { OnUi(() => Tell(why)); return; }
            var failed = 0;
            var now = new Dictionary<string, int>();
            foreach (var (control, value) in batch)
            {
                var (ok, reads) = s.WriteMenuValue(control, value);
                if (!ok) failed++;
                else if (reads is int r && control.Address != null) now[control.Address.Name] = r;
            }
            // The keyboard rescales some values a little, so what it says it holds is shown (without redrawing a slider that is being dragged).
            OnUi(() =>
            {
                foreach (var (name, v) in now) if (!pendingMenu.ContainsKey(name)) MenuValues[name] = v;
                if (failed > 0) Tell($"The keyboard did not accept {failed} of those changes.");
                if (failed < batch.Count) NoteEdited();
            });
        });
    }

    /// <summary>Store changed settings in the keyboard's memory so they survive unplugging. Also run when the page closes.</summary>
    public void FlushMenuSaves()
    {
        FlushMenuWrites();
        saveTimer?.Stop();
        if (pendingSave.Count == 0) return;
        var channels = pendingSave.OrderBy(c => c).ToList();
        pendingSave.Clear();
        Post(() =>
        {
            var s = OpenSession(out var why);
            if (s == null) return;
            foreach (var channel in channels) s.SaveChannel(channel);
        });
    }

    /// <summary>Run a firmware action (restart, erase settings). The keyboard may stop answering at once, so no reply is waited for twice.</summary>
    public void RunFirmwareAction(ViaMenu control, FirmwareAction action)
    {
        if (WritesBlocked()) return;
        var snapshot = action == FirmwareAction.ClearSettings ? BeforeFirstChange() : null;
        Post(() =>
        {
            var s = OpenSession(out var why);
            if (s == null) { OnUi(() => Tell(why)); return; }
            if (action == FirmwareAction.ClearSettings)
            {
                var problem = EnsureBackup(snapshot);
                if (problem != null) { OnUi(() => Tell(problem)); return; }
            }
            Log.Info($"Keyboard {Title}: firmware action {action}");
            var sent = s.RunFirmwareAction(control);
            // The keyboard is about to restart: let go of its channel so the next read opens it afresh.
            CloseDevice();
            OnUi(() =>
            {
                // Everything read before is out of date now; it is forgotten and read again once the keyboard is back.
                ForgetState();
                Tell(!sent && action != FirmwareAction.Reboot ? "The keyboard did not answer, so it is not clear whether that worked." : action switch
                {
                    FirmwareAction.Reboot => "The keyboard is restarting. It reappears in a few seconds.",
                    FirmwareAction.Bootloader => "The keyboard is in update mode. Unplug it and plug it back in to use it normally.",
                    _ => "The keyboard's settings were erased and it is restarting. Load a saved layout to put your keys back.",
                });
                restartTimer ??= MakeTimer(5000, () => { if (State == null && !disposed) Load(); });
                restartTimer.Stop(); restartTimer.Start();
            });
        });
    }

    private DispatcherTimer? restartTimer;

    private void CloseDevice()
    {
        try { transport?.Dispose(); device?.Dispose(); } catch (Exception e) { Log.Warn("Closing the keyboard's channel failed: " + e.Message); }
        transport = null; device = null; session = null;
    }

    /// <summary>Forget what was read from the keyboard (it restarted, or its settings were erased), so nothing is compared with or written over stale state.</summary>
    private void ForgetState()
    {
        State = null; Macros = new List<List<MacroAction>>(); LayoutOptions = new List<int>(); Keychron = null; keychronAsked = false; Firmware = null;
        MenuValues.Clear(); menusRequested = false; undo.Clear(); previousMacros = null;
        Loading = true; Progress = 0; Problem = null; loadStarted = true;
        Raise(BoardChange.Progress);
    }

    // ---- Keychron and firmware (read only unless a Keychron setting is changed)

    // ---- a Keychron's Mac and Windows layers

    /// <summary>The base layer the keyboard is using now, as the board itself reports it: 0 at the Mac position of its switch, 2 at the Windows position.</summary>
    public int? LiveDefaultLayer { get; private set; }
    private DispatcherTimer? osTimer;
    // PERCH_FAKE_KEYCHRON_OS makes any four-layer board act like a Keychron (live layer 2, Windows) so the page can be tried without one.
    private static bool FakeOs => Environment.GetEnvironmentVariable("PERCH_FAKE_KEYCHRON_OS") != null;

    /// <summary>True for a Keychron with the four layers (Mac, Mac Fn, Windows, Windows Fn).</summary>
    // A Keychron whose firmware does not answer the default-layer question (the Q13 Pro as shipped does not) still has the two sets of layers, so the tools also
    // switch on for a Keychron with four layers and Keychron's own Option and Command keycodes in its definition.
    public bool HasOsLayers => (State?.LayerCount ?? 0) >= 4
        && (FakeOs || Keychron?.Features.HasFlag(KeychronProtocol.Features.DefaultLayer) == true || (IsKeychron && MacModifiers.Count > 0));

    public string LayerTitle(int layer)
    {
        if (!HasOsLayers || KeychronOs.Name(layer, State!.LayerCount) is not { } name) return $"Layer {layer}";
        return $"Layer {layer} · {name}" + (layer == LiveDefaultLayer ? " ●" : "");
    }

    /// <summary>Keys on the Windows layers are named for Windows, the others for the Mac, on a board with the two sets.</summary>
    public KeyNaming NamingForLayer(int layer) => HasOsLayers ? (KeychronOs.IsWindows(layer) ? KeyNaming.Windows : KeyNaming.Mac) : Naming;

    private void StartOsLayerWatch()
    {
        if (FakeOs) { LiveDefaultLayer = 2; Raise(BoardChange.Keys); return; }
        if (disposed || Keychron?.Features.HasFlag(KeychronProtocol.Features.DefaultLayer) != true || osTimer != null) return;
        host.RunOnUi(() =>
        {
            if (disposed || osTimer != null) return;
            osTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
            osTimer.Tick += (_, _) => PollDefaultLayer();
            osTimer.Start();
            PollDefaultLayer();
        });
    }

    /// <summary>One small read-only question every few seconds, so the page follows the switch.</summary>
    private void PollDefaultLayer()
    {
        if (disposed) return;
        Post(() =>
        {
            var s = OpenSession(out _);
            if (s?.ReadDefaultLayer() is not int layer) return;
            OnUi(() =>
            {
                if (LiveDefaultLayer == layer) return;
                LiveDefaultLayer = layer;
                Log.Info($"Keyboard {Title}: the base layer is now {layer} ({(layer >= 2 ? "Windows" : "Mac")} position)");
                Raise(BoardChange.Keys);
            });
        });
    }

    /// <summary>When on, a change to a key on one system's layer is also made on the other's (0 with 2, 1 with 3).</summary>
    public bool MirrorsOsLayers
    {
        get => KeyboardDefinitions.FlagFile(host.DataDir, VendorId, ProductId, "mirror-os-layers");
        set { KeyboardDefinitions.SetFlagFile(host.DataDir, VendorId, ProductId, "mirror-os-layers", value); Raise(BoardChange.Keys); }
    }

    private Dictionary<int, ushort> MacModifiers => KeychronOs.MacModifierIndexes(Definition.CustomKeycodes);

    /// <summary>Change a key, and its twin on the other system's layer too when "edit both together" is on. One Undo takes back both.</summary>
    public void SetKeyEverywhere(int layer, int row, int col, ushort code)
    {
        var count = State?.LayerCount ?? 0;
        if (HasOsLayers && MirrorsOsLayers && row >= 0 && KeychronOs.Partner(layer, count) is int twin
            && KeychronOs.Mirrored(code, layer, count, MacModifiers) is ushort other)
        {
            var changes = Code(layer, row, col) != code;
            SetKey(layer, row, col, code);
            SetKey(twin, row, col, other, joined: changes);
            return;
        }
        SetKey(layer, row, col, code);
    }

    /// <summary>What copying a system's layers (<paramref name="source"/> is 0 for Mac, 2 for Windows; its Fn layer comes with it) onto the other system's would change.</summary>
    public List<KeychronOs.Change> MirrorPlan(int source)
    {
        if (!HasOsLayers || State == null || (source != 0 && source != 2)) return new List<KeychronOs.Change>();
        return KeychronOs.Plan(State.Keymap, source, MacModifiers).Concat(KeychronOs.Plan(State.Keymap, source + 1, MacModifiers)).ToList();
    }

    /// <summary>Make the other system's layers match <paramref name="source"/>'s (base and Fn together). One Undo takes the whole copy back.</summary>
    public void ApplyMirror(int source)
    {
        var changes = MirrorPlan(source);
        for (var i = 0; i < changes.Count; i++) SetKey(changes[i].Layer, changes[i].Row, changes[i].Col, changes[i].Code, joined: i > 0);
        Log.Info($"Keyboard {Title}: copied layers from {(source == 0 ? "Mac" : "Windows")} to the other system, {changes.Count} keys changed");
    }

    public void LoadKeychron()
    {
        if (!IsKeychron) return;
        Post(() =>
        {
            var s = OpenSession(out _);
            var found = s?.ReadKeychron();
            Log.Info($"Keyboard {Title}: Keychron extras " + (found == null ? "not offered" : $"features {(int)found.Features}, misc {(int)found.Misc}, debounce {found.Debounce != null}, snap click pairs {found.SnapClicks.Count}, power saving {found.LowPower != null}"));
            OnUi(() => { Keychron = found; keychronAsked = true; Raise(BoardChange.Keychron); StartOsLayerWatch(); });
        });
    }

    private void SendKeychron(byte[] packet, byte sub, string what, byte[]? follow = null)
    {
        Post(() =>
        {
            var s = OpenSession(out var why);
            if (s == null) { OnUi(() => { KeychronNote = why; Raise(BoardChange.Keychron); }); return; }
            var accepted = s.SendKeychron(packet, sub, follow);
            Log.Info($"Keyboard {Title}: set Keychron {what}: {(accepted ? "accepted" : "refused")}");
            if (!accepted) OnUi(() => { KeychronNote = $"The keyboard did not accept that {what} setting. It has been read again."; LoadKeychron(); });
            else OnUi(NoteEdited);
        });
    }

    private DispatcherTimer? keychronTimer;
    private bool debouncePending, lowPowerPending;
    private readonly HashSet<int> snapPending = new();

    /// <summary>
    /// Change the debounce setting from what it is now (so two quick changes, such as a slider and a list, do not undo each other). Sent a moment after the last
    /// change.
    /// </summary>
    public void UpdateDebounce(Func<KeychronProtocol.Debounce, KeychronProtocol.Debounce> change)
    {
        if (Keychron?.Debounce is not { } now || WritesBlocked()) return;
        var next = change(now);
        if (next == now) return;
        Keychron = Keychron with { Debounce = next };
        debouncePending = true;
        ScheduleKeychron();
    }

    public void UpdateSnapClick(int index, Func<KeychronProtocol.SnapClick, KeychronProtocol.SnapClick> change)
    {
        if (Keychron == null || index < 0 || index >= Keychron.SnapClicks.Count || WritesBlocked()) return;
        var pair = change(Keychron.SnapClicks[index]);
        if (pair == Keychron.SnapClicks[index]) return;
        // The firmware refuses a pair that is on but missing a key.
        if (pair.Type != KeychronProtocol.SnapClickType.Off && (pair.First == 0 || pair.Second == 0))
        {
            var list0 = Keychron.SnapClicks.ToList(); list0[index] = pair; Keychron = Keychron with { SnapClicks = list0 };
            KeychronNote = "Choose both keys for a snap click pair; it is not sent until you have.";
            Raise(BoardChange.Keychron);
            return;
        }
        var list = Keychron.SnapClicks.ToList();
        list[index] = pair;
        Keychron = Keychron with { SnapClicks = list };
        snapPending.Add(index);
        ScheduleKeychron();
    }

    public void UpdateLowPower(Func<KeychronProtocol.LowPower, KeychronProtocol.LowPower> change)
    {
        if (Keychron?.LowPower is not { } now || WritesBlocked()) return;
        var value = change(now);
        if (value == now) return;
        Keychron = Keychron with { LowPower = value };
        if (!value.IsAcceptable)
        {
            KeychronNote = $"The keyboard needs at least {KeychronProtocol.LowPower.MinimumBacklight} seconds before the backlight turns off and {KeychronProtocol.LowPower.MinimumSleep} before it sleeps; it is not sent until it does.";
            Raise(BoardChange.Keychron);
            return;
        }
        lowPowerPending = true;
        ScheduleKeychron();
    }

    private void ScheduleKeychron()
    {
        keychronTimer ??= MakeTimer(350, FlushKeychron);
        keychronTimer.Stop(); keychronTimer.Start();
    }

    /// <summary>Send the Keychron settings changed since the last send, once each, as they are now.</summary>
    private void FlushKeychron()
    {
        keychronTimer?.Stop();
        var k = Keychron;
        if (k == null) { debouncePending = lowPowerPending = false; snapPending.Clear(); return; }
        if (debouncePending && k.Debounce is { } d)
        {
            debouncePending = false;
            SendKeychron(KeychronProtocol.SetDebounce((byte)d.Type, (byte)Math.Clamp(d.Milliseconds, 0, 255)), KeychronProtocol.SetDebounceSub, "debounce");
        }
        foreach (var index in snapPending.OrderBy(i => i).ToList())
            if (index < k.SnapClicks.Count)
                SendKeychron(KeychronProtocol.SetSnapClick(index, new[] { k.SnapClicks[index] }), KeychronProtocol.SetSnapClickSub, "snap click", KeychronProtocol.SaveSnapClick());
        snapPending.Clear();
        if (lowPowerPending && k.LowPower is { } p)
        {
            lowPowerPending = false;
            SendKeychron(KeychronProtocol.SetLowPower(p), KeychronProtocol.SetLowPowerSub, "power saving");
        }
    }

    public void LoadFirmware()
    {
        Post(() =>
        {
            var s = OpenSession(out _);
            if (s == null) return;
            var report = s.ReadFirmware(VendorId == 0x4F57);
            OnUi(() => { Firmware = report; Raise(BoardChange.Firmware); });
        });
    }

    // ---- saved layouts (VIA's file format) and backups

    public string LayoutFileName => new string(Definition.Name.Select(c => char.IsLetterOrDigit(c) ? c : '_').ToArray()).ToLowerInvariant() + ".layout.json";

    /// <summary>The keyboard's keys, knobs and (only if asked) macros as a VIA saved layout. Throws <see cref="ViaLayoutException"/>.</summary>
    public string LayoutText(bool includeMacros)
    {
        var st = State ?? throw ViaLayoutException.NotRead();
        if (st.ProtocolVersion < 12) throw ViaLayoutException.OlderProtocol(st.ProtocolVersion);
        var knobs = Enumerable.Range(0, Definition.EncoderCount).Select(i =>
            Enumerable.Range(0, st.LayerCount).Select(l => (
                st.Encoders.GetValueOrDefault(new EncoderSlot(l, i, false)),
                st.Encoders.GetValueOrDefault(new EncoderSlot(l, i, true)))).ToArray()).ToArray();
        var file = new ViaLayoutFile(Definition.Name, VendorId, ProductId, st.Keymap,
                                     includeMacros ? Macros.Select(m => (IReadOnlyList<MacroAction>)m).ToList() : null, knobs, st.ProtocolVersion);
        return file.Text(Definition.MatrixCols);
    }

    /// <summary>
    /// Check a layout file against the keyboard and say what loading it would change. Nothing is sent. Throws <see cref="ViaLayoutException"/>, including for a
    /// layout that would put a key on that restarts or erases the keyboard (in its keys, its knobs or its macros): those are refused, never offered.
    /// </summary>
    public LayoutPreview PreviewLayout(string json, bool includeMacros)
    {
        var st = State ?? throw ViaLayoutException.NotRead();
        if (st.ProtocolVersion < 12) throw ViaLayoutException.OlderProtocol(st.ProtocolVersion);
        var file = ViaLayoutFile.Read(json);
        var resolved = file.Resolve(VendorId, ProductId, st.Keymap, st.MacroCount, Definition.EncoderCount, includeMacros);
        var macrosChange = false;
        var hazards = new List<ushort>();
        if (resolved.Macros != null)
        {
            if (st.MacroBytes == null || st.MacroEditBlock != null) throw ViaLayoutException.MacroUnstorable(0);
            var before = Macros.Select(m => (IReadOnlyList<MacroAction>)m).ToList();
            var wanted = resolved.Macros.Select(m => (IReadOnlyList<MacroAction>)m).ToList();
            var bytes = ViaMacros.BufferPreserving(wanted, before, st.MacroBytes, st.MacroBufferSize);
            if (bytes == null) throw ViaLayoutException.MacroUnstorable(0);
            macrosChange = !bytes.AsSpan().SequenceEqual(st.MacroBytes);
            for (var i = 0; i < wanted.Count; i++)
                if (i >= before.Count || !MacroAction.ListEquals(wanted[i], before[i])) hazards.AddRange(KeyGuards.HazardsIn(wanted[i]));
        }
        var keyChanges = resolved.Keymap.Differences(st.Keymap);
        var knobChanges = new List<(int, int, bool, ushort)>();
        if (resolved.Encoders != null)
            for (var i = 0; i < resolved.Encoders.Length; i++)
                for (var l = 0; l < resolved.Encoders[i].Length; l++)
                    foreach (var (clockwise, code) in new[] { (false, resolved.Encoders[i][l].Ccw), (true, resolved.Encoders[i][l].Cw) })
                        if (st.Encoders.GetValueOrDefault(new EncoderSlot(l, i, clockwise)) != code) knobChanges.Add((l, i, clockwise, code));
        return Preview(st, resolved, keyChanges, knobChanges, macrosChange, includeMacros, hazards);
    }

    private LayoutPreview Preview(ViaDeviceState st, ResolvedLayout resolved, List<(int Layer, int Row, int Col, ushort Code)> keyChanges,
                                  List<(int, int, bool, ushort)> knobChanges, bool macrosChange, bool includeMacros, List<ushort> macroHazards, NativeRestorePlan? native = null)
    {
        var (hazards, guarded) = KeyGuards.Assess(VendorId, ProductId, Definition, LayoutOptions, st.Keymap, keyChanges, knobChanges.Select(c => c.Item4), macroHazards);
        if (hazards.Count > 0) throw ViaLayoutException.Hazardous(hazards);
        // A plain key written over a native action replaces it, whether the plain code differs or not, so those count too.
        var cleared = native?.NativeCleared ?? keyChanges.Count(c => NativeAt(c.Layer, c.Row, c.Col) != null);
        var sets = native?.NativeSets ?? new List<(int, int, int, byte[])>();
        return new LayoutPreview
        {
            Resolved = resolved, Change = LayoutChange.Between(st.Keymap, resolved.Keymap, knobChanges.Count) with { NativeChanges = sets.Count + cleared }, KeyChanges = keyChanges, KnobChanges = knobChanges,
            MacrosChange = macrosChange, IncludeMacros = includeMacros,
            ProtectedChanges = guarded, NativeSets = sets,
        };
    }

    /// <summary>
    /// Put a checked layout on the keyboard, one key at a time, stopping at the first one the keyboard will not take, and then putting back the keys it had already
    /// changed. A copy of the keys is saved before the first change. The keyboard is read again afterwards so the page shows what it really holds.
    /// <paramref name="done"/> gets a sentence and whether it went well. Changes to protected keys are refused unless <paramref name="protectedConfirmed"/>.
    /// </summary>
    public void ApplyLayout(LayoutPreview preview, bool protectedConfirmed, Action<string, bool> done)
    {
        var st = State;
        if (disposed) { OnGone(); done(GoneMessage, false); return; }
        if (st == null) { done("The keyboard has not been read yet.", false); return; }
        if (LockRefusal is { } locked) { done(locked, false); return; }
        if (st.WriteBlockedReason != null) { done(st.WriteBlockedReason, false); return; }
        if (preview.ProtectedChanges.Count > 0 && !protectedConfirmed) { done("That would change a key Perch protects, and it was not confirmed, so nothing was changed.", false); return; }
        if (preview.Change.IsEmpty && !preview.MacrosChange) { done("The keyboard already matches that layout.", true); return; }
        if (preview.NativeSets.Count > 0 && !CanEditNative) { done("This keyboard does not take native key actions, so nothing was changed.", false); return; }
        var snapshot = BeforeFirstChange();
        var oldKeys = preview.KeyChanges.Select(c => (c.Layer, c.Row, c.Col, Old: st.Keymap.Code(c.Layer, c.Row, c.Col) ?? 0)).ToList();
        var nativeBefore = new Dictionary<(int Layer, int Row, int Col), byte[]>(nativeActions);
        var oldKnobs = preview.KnobChanges.Select(c => (c.Layer, c.Index, c.Clockwise, Old: st.Encoders.GetValueOrDefault(new EncoderSlot(c.Layer, c.Index, c.Clockwise)))).ToList();
        if (!Post(() =>
        {
            var s = OpenSession(out var why);
            if (s == null) { OnUi(() => done(why ?? "The keyboard is not available.", false)); return; }
            var problem = EnsureBackup(snapshot);
            if (problem != null) { OnUi(() => done(problem, false)); return; }
            var total = preview.KeyChanges.Count + preview.KnobChanges.Count + preview.NativeSets.Count;
            var keysDone = 0;
            var knobsDone = 0;
            string? failure = null;
            var vs = vial != null ? new VialSession(s) { Refusal = () => LockRefusal } : null;
            foreach (var c in preview.KeyChanges)
            {
                var r = s.SetKey(st, c.Layer, c.Row, c.Col, c.Code);
                if (!r.Ok) { failure = $"Stopped after {keysDone + knobsDone} of {total} changes: {r.Message}"; break; }
                keysDone++;
                // A plain key over a native action only counts once the firmware has let go of the action.
                if (vs != null && nativeBefore.ContainsKey((c.Layer, c.Row, c.Col)) && vs.HasNativeAction(c.Layer, c.Row, c.Col, Definition.MatrixRows, Definition.MatrixCols) != false)
                {
                    failure = $"Stopped after {keysDone + knobsDone} of {total} changes: the keyboard still holds a native action at layer {c.Layer}, {PlaceName(c.Row, c.Col)}.";
                    break;
                }
            }
            if (failure == null)
                foreach (var c in preview.KnobChanges)
                {
                    var r = s.SetEncoder(st, Definition.EncoderCount, c.Layer, c.Index, c.Clockwise, c.Code);
                    if (!r.Ok) { failure = $"Stopped after {keysDone + knobsDone} of {total} changes: {r.Message}"; break; }
                    knobsDone++;
                }
            var nativeTried = new List<(int Layer, int Row, int Col)>();
            if (failure == null)
                foreach (var n in preview.NativeSets)
                {
                    nativeTried.Add((n.Layer, n.Row, n.Col));
                    var r = vs!.WriteNativeAction(n.Layer, n.Row, n.Col, n.Payload);
                    if (!r.Ok) { failure = $"Stopped after {keysDone + knobsDone + nativeTried.Count - 1} of {total} changes: {r.Message}"; break; }
                }
            var macroNote = "";
            if (failure == null && preview.Resolved.Macros != null && preview.MacrosChange)
            {
                var before = st.MacroBytes;
                var r = s.WriteMacros(st, preview.Resolved.Macros.Select(m => (IReadOnlyList<MacroAction>)m).ToList());
                AfterMacroWrite(st, r, before);
                if (!r.Ok) failure = r.Message; else macroNote = "; macros replaced";
            }
            else if (preview.Resolved.Macros != null) macroNote = "; macros already matched";
            else if (!preview.IncludeMacros) macroNote = "; macros left as they were";

            var rolledBack = "";
            if (failure != null && (keysDone > 0 || knobsDone > 0 || nativeTried.Count > 0))
            {
                // Put back what this load had already changed, in reverse, from the values read just before it started (the same ones the copy saved first holds).
                var stuck = 0;
                for (var i = nativeTried.Count - 1; i >= 0; i--)
                {
                    var n = nativeTried[i];
                    if (nativeBefore.TryGetValue(n, out var before)) { if (!vs!.WriteNativeAction(n.Layer, n.Row, n.Col, before).Ok) stuck++; }
                    else if (st.Keymap.Code(n.Layer, n.Row, n.Col) is ushort plain && !s.SetKey(st, n.Layer, n.Row, n.Col, plain).Ok) stuck++;
                }
                for (var i = knobsDone - 1; i >= 0; i--) { var o = oldKnobs[i]; if (!s.SetEncoder(st, Definition.EncoderCount, o.Layer, o.Index, o.Clockwise, o.Old).Ok) stuck++; }
                for (var i = keysDone - 1; i >= 0; i--) { var o = oldKeys[i]; if (!s.SetKey(st, o.Layer, o.Row, o.Col, o.Old).Ok) stuck++; }
                // A native action that a plain key had replaced goes back too.
                for (var i = keysDone - 1; i >= 0; i--)
                {
                    var c = preview.KeyChanges[i];
                    if (nativeBefore.TryGetValue((c.Layer, c.Row, c.Col), out var was) && !vs!.WriteNativeAction(c.Layer, c.Row, c.Col, was).Ok) stuck++;
                }
                rolledBack = stuck == 0 ? " The keys it had changed were put back."
                                        : $" Perch could not put {stuck} key{(stuck == 1 ? "" : "s")} back; use \"Restore the copy saved this session\" on this page.";
            }
            Log.Info($"Keyboard {Title}: loaded a layout: {keysDone + knobsDone} of {total} key and knob changes{(failure == null ? "" : ", stopped" + (rolledBack.Contains("put back.") ? " and put back" : ""))}");
            OnUi(() =>
            {
                undo.Clear();
                Load();
                if (keysDone + knobsDone + nativeTried.Count > 0 || macroNote.StartsWith("; macros replaced", StringComparison.Ordinal)) NoteEdited();
                done(failure != null ? failure + rolledBack
                     : $"Loaded: {preview.KeyChanges.Count} key{(preview.KeyChanges.Count == 1 ? "" : "s")}"
                       + (preview.KnobChanges.Count > 0 ? $", {preview.KnobChanges.Count} knob setting{(preview.KnobChanges.Count == 1 ? "" : "s")}" : "")
                       + (preview.NativeSets.Count > 0 ? $", {preview.NativeSets.Count} native key action{(preview.NativeSets.Count == 1 ? "" : "s")}" : "")
                       + " changed" + macroNote + ". A copy of how the keys were is saved.", failure == null);
            });
        })) done(GoneMessage, false);
    }

    /// <summary>
    /// The changes needed to put a saved backup's keys (and knobs) back. Throws <see cref="ViaLayoutException"/> if it does not fit this keyboard, or would put a
    /// key on that restarts or erases it.
    /// </summary>
    public LayoutPreview PreviewBackup(KeyboardBackup backup)
    {
        var st = State ?? throw ViaLayoutException.NotRead();
        if (backup.VendorID != VendorId || backup.ProductID != ProductId) throw ViaLayoutException.DifferentKeyboard(backup.Name);
        if (backup.Layers != st.Keymap.Layers || backup.Rows != st.Keymap.Rows || backup.Cols != st.Keymap.Cols)
            throw ViaLayoutException.KeyCount(0, backup.Layers * backup.Rows * backup.Cols, st.Keymap.Layers * st.Keymap.Rows * st.Keymap.Cols);
        var target = backup.ToKeymap();
        var knobChanges = new List<(int, int, bool, ushort)>();
        if (backup.KnobTurns(Definition.EncoderCount) is { } turns)
            foreach (var (slot, code) in turns)
                if (st.Encoders.GetValueOrDefault(slot) != code) knobChanges.Add((slot.Layer, slot.Index, slot.Clockwise, code));
        // RMK native actions in the backup: a position that holds one gets it back and its plain code is left alone; a native key the backup holds plain is replaced.
        var (backupNative, unreadable) = backup.NativeKeyActions();
        if (unreadable > 0) throw ViaLayoutException.NativeUnreadable(unreadable);
        if (backupNative.Count > 0)
        {
            if (!CanEditNative) throw ViaLayoutException.NativeUnsupported(backupNative.Count);
            var refused = backupNative.Values.Select(RmkCodec.Decode).Where(a => a != null && (NativeRefusal(a) != null)).Count();
            if (refused > 0) throw ViaLayoutException.NativeUnsupported(refused);
            var risky = backupNative.Values.Select(RmkCodec.Decode).Where(a => a != null && RmkLabels.IsHazard(a)).Select(a => RmkLabels.Name(a!)).Distinct().ToList();
            if (risky.Count > 0) throw ViaLayoutException.HazardousNative(risky);
        }
        var plan = RmkBackup.Plan(target, st.Keymap, backupNative, nativeActions);
        // What the keys will be once it is done: the plain codes the plan writes, and the rest as they are now.
        var effective = new ViaKeymap(st.Keymap.Layers, st.Keymap.Rows, st.Keymap.Cols, st.Keymap.Codes.ToArray());
        foreach (var k in plan.KeyChanges) effective.Set(k.Code, k.Layer, k.Row, k.Col);
        return Preview(st, new ResolvedLayout { Keymap = effective }, plan.KeyChanges, knobChanges, false, false, new List<ushort>(), plan);
    }

    // ---- Vial: lock state, unlock and lock. Reads are free; Unlock and Lock are only ever sent because the person pressed the button.

    /// <summary>On the UI thread: take the keyboard's word on whether it is locked, and tell the state so writes are refused or allowed.</summary>
    private void ApplyLockStatus(VialLockStatus? status)
    {
        if (vial == null) return;
        if (status != null)
        {
            if (status.UnlockKeys.Count > 0) lockKeys = status.UnlockKeys;
            Unlocked = status.Unlocked;
            unlock.OnLockStatus(status.Unlocked);
        }
        // A lock state that has never been read counts as locked: nothing is written on a guess.
        if (State != null) State.LockedReason = Unlocked == true ? null : Vial.LockedMessage;
        Raise(BoardChange.Vial);
    }

    /// <summary>Read the lock state (a read only). Called on connect and every few seconds while the page is open; skipped while an unlock is under way.</summary>
    public void RefreshLockState()
    {
        if (vial == null || disposed || State == null || lockRefreshInFlight || unlock.IsActive) return;
        lockRefreshInFlight = true;
        if (!Post(() =>
        {
            var s = OpenSession(out _);
            var status = s == null ? null : new VialSession(s).ReadLockStatus();
            OnUi(() => { lockRefreshInFlight = false; if (status != null || Unlocked == null) ApplyLockStatus(status); });
        })) lockRefreshInFlight = false;
    }

    /// <summary>Begin an unlock because the person pressed Unlock: read which keys to hold, tell the keyboard to wait for them, then poll about every 200 ms for up to 60 seconds.</summary>
    public void StartUnlock()
    {
        if (vial == null || disposed || unlock.IsActive) return;
        Post(() =>
        {
            var s = OpenSession(out var why);
            var vs = s == null ? null : new VialSession(s);
            // Which keys to hold is whatever the keyboard says now (a read).
            var status = vs?.ReadLockStatus();
            if (vs == null || status == null) { OnUi(() => { unlock.StartFailed(why ?? "The keyboard did not answer."); Raise(BoardChange.Vial); }); return; }
            if (status.Unlocked) { OnUi(() => ApplyLockStatus(status)); return; }
            OnUi(() => { if (status.UnlockKeys.Count > 0) lockKeys = status.UnlockKeys; unlock.Begin(lockKeys); Raise(BoardChange.Vial); });
            var started = vs.StartUnlock();
            Log.Info($"Keyboard {Title}: unlock started ({(started ? "the keyboard answered" : "no answer")})");
            OnUi(() =>
            {
                if (!started) { unlock.StartFailed("The keyboard did not answer when asked to unlock."); Raise(BoardChange.Vial); return; }
                unlock.StartSent();
                unlockClock = System.Diagnostics.Stopwatch.StartNew();
                unlockPollInFlight = false;
                unlockTimer ??= new DispatcherTimer { Interval = VialUnlockMachine.PollInterval };
                unlockTimer.Tick -= PollUnlock;
                unlockTimer.Tick += PollUnlock;
                unlockTimer.Start();
                Raise(BoardChange.Vial);
            });
        });
    }

    private void PollUnlock(object? sender, EventArgs e)
    {
        if (disposed || !unlock.IsActive) { unlockTimer?.Stop(); return; }
        if (unlockPollInFlight) return;
        unlockPollInFlight = true;
        if (!Post(() =>
        {
            var s = OpenSession(out _);
            var poll = s == null ? null : new VialSession(s).PollUnlock();
            OnUi(() =>
            {
                unlockPollInFlight = false;
                var elapsed = unlockClock?.Elapsed ?? TimeSpan.Zero;
                if (poll == null) unlock.OnNoAnswer(elapsed); else unlock.OnPoll(poll, elapsed);
                if (!unlock.IsActive)
                {
                    unlockTimer?.Stop();
                    if (unlock.Phase == VialUnlockPhase.Unlocked) { Log.Info($"Keyboard {Title}: unlocked"); Unlocked = true; if (State != null) State.LockedReason = null; }
                    else Log.Info($"Keyboard {Title}: unlock did not finish: {unlock.FailureReason}");
                }
                Raise(BoardChange.Vial);
            });
        })) unlockPollInFlight = false;
    }

    /// <summary>Stop waiting for the keys. The keyboard needs no word of it.</summary>
    public void CancelUnlock()
    {
        if (!unlock.IsActive) return;
        unlockTimer?.Stop();
        unlock.Cancel();
        Raise(BoardChange.Vial);
    }

    /// <summary>Lock the keyboard again because the person pressed Lock. Confirmed by reading the lock state afterwards.</summary>
    public void LockKeyboard()
    {
        if (vial == null || disposed) return;
        CancelUnlock();
        Post(() =>
        {
            var s = OpenSession(out var why);
            var vs = s == null ? null : new VialSession(s);
            var ok = vs != null && vs.Lock();
            Log.Info($"Keyboard {Title}: lock {(ok ? "done" : "not confirmed")}");
            OnUi(() =>
            {
                if (ok) { Unlocked = false; unlock.OnLockStatus(false); if (State != null) State.LockedReason = Vial.LockedMessage; Raise(BoardChange.Vial); }
                else { Tell(why ?? "The keyboard did not confirm that it is locked."); RefreshLockState(); }
            });
        });
    }

    // ---- Vial extras: settings, dynamic entries, battery and RMK's native key actions. Reads on a page opening; writes only when the person changes something, and never while locked.

    private VialSession? OpenVial(out string? why)
    {
        var s = OpenSession(out why);
        return s == null ? null : new VialSession(s) { Refusal = () => LockRefusal };
    }

    private Dictionary<(int Layer, int Row, int Col), byte[]> nativeActions = new();
    /// <summary>The RMK native action at a key (the firmware's own encoding), or null if the key holds an ordinary keycode.</summary>
    public byte[]? NativeAt(int layer, int row, int col) => nativeActions.TryGetValue((layer, row, col), out var p) ? p : null;

    /// <summary>The RMK native action at a key read as a key action, or null if the key holds none or Perch does not know the bytes (it keeps them, and says "Native").</summary>
    public RmkKeyAction? NativeDecodedAt(int layer, int row, int col) => NativeAt(layer, row, col) is { } p ? RmkCodec.Decode(p) : null;

    public int NativeCount => nativeActions.Count;

    /// <summary>Does this keyboard take RMK native key actions (capability bit 0x01)? Only then does the key picker have a Native tab.</summary>
    public bool CanEditNative => vial != null && Capabilities is { } c && c.HasFlag(ErgohavenCapabilities.KeyActions);

    /// <summary>Why <paramref name="action"/> cannot be put on a key of this keyboard (the bits it needs are missing, or it does not fit a frame), or null if it can.</summary>
    public string? NativeRefusal(RmkKeyAction action, bool? dynamicCombo = null)
    {
        if (!CanEditNative || Capabilities is not { } caps) return "This keyboard does not take native key actions.";
        var need = dynamicCombo is bool combo ? RmkCapabilityRules.RequiredForDynamic(combo, action) : RmkCapabilityRules.Required(action);
        if ((caps & need) != need) return "This keyboard's firmware does not support " + VialErgohaven.CapabilityText(need & ~caps) + ".";
        try { if (RmkCodec.Encode(action).Length > VialErgohaven.MaxPayload) return "That action is too big for the keyboard to take."; }
        catch (ArgumentException e) { return e.Message; }
        return null;
    }

    /// <summary>
    /// Put an RMK native action on a key: written with <c>07 E8 03</c> only because the person chose it, only while unlocked, and read back to be sure. A copy of every key is
    /// saved before the first change, and Undo puts back what the key held (a plain key, or the native action it had).
    /// </summary>
    public void SetNative(int layer, int row, int col, RmkKeyAction action)
    {
        if (NativeRefusal(action) is { } why) { Tell(why); return; }
        SetNativePayload(layer, row, col, RmkCodec.Encode(action));
    }

    private void SetNativePayload(int layer, int row, int col, byte[] payload, bool recordUndo = true)
    {
        var st = State;
        if (st == null || vial == null || row < 0) return;
        var old = Code(layer, row, col);
        if (old == null) return;
        var oldNative = NativeAt(layer, row, col);
        if (oldNative != null && oldNative.AsSpan().SequenceEqual(payload)) return;
        if (WritesBlocked()) return;
        var snapshot = BeforeFirstChange();
        if (!Post(() =>
        {
            var vs = OpenVial(out var why);
            if (vs == null) { OnUi(() => { Problem = why; Raise(BoardChange.Problem); }); return; }
            var problem = EnsureBackup(snapshot);
            if (problem != null) { OnUi(() => Tell(problem)); return; }
            var result = vs.WriteNativeAction(layer, row, col, payload);
            // Sizes only in the log: never what the action is.
            Log.Info($"Keyboard {Title}: set a native action ({payload.Length} bytes) on layer {layer}, {PlaceName(row, col)}: {(result.Ok ? "read back" : "not done")}");
            OnUi(() =>
            {
                if (result.Ok)
                {
                    nativeActions[(layer, row, col)] = payload;
                    if (recordUndo) undo.Push(new UndoStep(layer, row, col, old.Value, false, oldNative));
                    Tell(null);
                    Raise(BoardChange.Native);
                    Raise(BoardChange.Keys);
                    NoteEdited();
                }
                else
                {
                    Tell((result.Message ?? "The keyboard did not accept that change.") + " Its keys have been read again.");
                    Load();
                }
            });
        })) Tell(GoneMessage);
    }

    // ---- dynamic native actions (a combo's output, a morse entry's tap, hold, double tap and tap-then-hold) and combo layers

    public Dictionary<(bool IsCombo, int Index, int Field), byte[]> DynamicNative { get; } = new();
    public bool DynamicNativeLoaded { get; private set; }
    private bool dynamicNativeLoading;
    public Dictionary<int, int?> ComboLayers { get; } = new();
    private readonly HashSet<int> comboLayersAsked = new();

    public bool HasComboOutputNative => vial != null && Capabilities is { } c && c.HasFlag(ErgohavenCapabilities.KeyActions) && c.HasFlag(ErgohavenCapabilities.ComboOutput);
    public bool HasMorseNative => vial != null && Capabilities is { } c && c.HasFlag(ErgohavenCapabilities.KeyActions) && c.HasFlag(ErgohavenCapabilities.Morse);
    public bool HasComboLayers => vial != null && Capabilities is { } c && c.HasFlag(ErgohavenCapabilities.ComboLayers);

    /// <summary>The dynamic native action of a slot as bytes, or null if the slot has a plain one.</summary>
    public byte[]? DynamicNativeAt(bool isCombo, int index, int field) => DynamicNative.TryGetValue((isCombo, index, isCombo ? 0 : field), out var p) ? p : null;

    /// <summary>Ask the firmware which combo outputs and morse actions are native (a read; the answer lands as <see cref="BoardChange.Entries"/>).</summary>
    public void LoadDynamicNative(bool again = false)
    {
        if (vial == null || disposed || dynamicNativeLoading || !(HasComboOutputNative || HasMorseNative)) return;
        if (DynamicNativeLoaded && !again) return;
        dynamicNativeLoading = true;
        var combos = Math.Min(EntryCount(VialDynamicKind.Combo), 255);
        var morse = Math.Min(EntryCount(VialDynamicKind.TapDance), 255);
        if (!Post(() =>
        {
            var vs = OpenVial(out _);
            var found = vs?.ReadDynamicActions(combos, morse);
            OnUi(() =>
            {
                dynamicNativeLoading = false;
                if (found == null) return;
                DynamicNativeLoaded = true;
                DynamicNative.Clear();
                foreach (var f in found) DynamicNative[(f.IsCombo, f.Index, f.Field)] = f.Payload;
                Log.Info($"Keyboard {Title}: {found.Count} native combo and morse actions");
                Raise(BoardChange.Entries);
            });
        })) dynamicNativeLoading = false;
    }

    /// <summary>Set a combo's native output, or one native action of a morse entry (field 0 tap, 1 hold, 2 double tap, 3 tap then hold). Only because the person chose it; read back.</summary>
    public void SetDynamicNative(bool isCombo, int index, int field, RmkKeyAction action)
    {
        if (vial == null || disposed) return;
        if (!(isCombo ? HasComboOutputNative : HasMorseNative)) { EntriesNote = "This keyboard does not take native actions there."; Raise(BoardChange.Entries); return; }
        if (NativeRefusal(action, isCombo) is { } why) { EntriesNote = why; Raise(BoardChange.Entries); return; }
        if (LockRefusal is { } locked) { EntriesNote = locked; Raise(BoardChange.Entries); return; }
        var payload = RmkCodec.Encode(action);
        Post(() =>
        {
            var vs = OpenVial(out var problem);
            if (vs == null) { OnUi(() => { EntriesNote = problem; Raise(BoardChange.Entries); }); return; }
            var result = vs.WriteDynamicAction(isCombo, index, field, payload);
            Log.Info($"Keyboard {Title}: set a native {(isCombo ? "combo output" : "morse action")} ({payload.Length} bytes): {(result.Ok ? "read back" : "not done")}");
            OnUi(() =>
            {
                if (result.Ok) DynamicNative[(isCombo, index, isCombo ? 0 : field)] = payload;
                EntriesNote = result.Ok ? null : result.Message;
                Raise(BoardChange.Entries);
            });
        });
    }

    /// <summary>Read the layer of the combos on the tab being looked at (a read), once each.</summary>
    public void LoadComboLayers(IEnumerable<int> indexes)
    {
        if (vial == null || disposed || !HasComboLayers) return;
        var wanted = indexes.Where(i => comboLayersAsked.Add(i)).ToList();
        if (wanted.Count == 0) return;
        Post(() =>
        {
            var vs = OpenVial(out _);
            if (vs == null) return;
            foreach (var i in wanted)
            {
                var (ok, layer) = vs.ReadComboLayer(i);
                if (ok) OnUi(() => { ComboLayers[i] = layer; Raise(BoardChange.Entries); });
            }
        });
    }

    /// <summary>Limit a combo to one layer, or none for every layer. Only because the person chose it; read back.</summary>
    public void SetComboLayer(int index, int? layer)
    {
        if (vial == null || disposed || !HasComboLayers) return;
        if (LockRefusal is { } locked) { EntriesNote = locked; Raise(BoardChange.Entries); return; }
        Post(() =>
        {
            var vs = OpenVial(out var problem);
            if (vs == null) { OnUi(() => { EntriesNote = problem; Raise(BoardChange.Entries); }); return; }
            var result = vs.WriteComboLayer(index, layer);
            var (ok, now) = vs.ReadComboLayer(index);
            OnUi(() =>
            {
                if (ok) ComboLayers[index] = now;
                EntriesNote = result.Ok ? null : result.Message;
                Raise(BoardChange.Entries);
            });
        });
    }
    public ErgohavenCapabilities? Capabilities => vial?.Capabilities;
    /// <summary>Does the keyboard report any of Vial's standard settings the Advanced page would draw?</summary>
    public bool HasAdvancedSettings => vial?.SupportedSettings is { } s && VialQmkSettings.ForKeyboard(s.ToList(), vial.Extras.Settings.SelectMany(g => g.Fields.Select(f => f.Qsid))).Count > 0;

    // settings (the definition's own page)

    public Dictionary<int, long> SettingStored { get; } = new();
    public bool SettingsLoading { get; private set; }
    public string? SettingsNote { get; private set; }
    public bool SettingsLoaded { get; private set; }

    public void LoadSettings()
    {
        if (vial == null || disposed) return;
        SettingsLoading = true; SettingsNote = null;
        Raise(BoardChange.Settings);
        var fields = vial.Extras.Settings.SelectMany(g => VialSettings.Drawable(g)).ToList();
        Post(() =>
        {
            var vs = OpenVial(out var why);
            var read = new Dictionary<int, long>();
            if (vs != null)
                foreach (var f in fields)
                    if (!read.ContainsKey(f.Qsid) && vs.ReadStored(f) is long v) read[f.Qsid] = v;
            OnUi(() =>
            {
                SettingsLoading = false; SettingsLoaded = true;
                foreach (var (q, v) in read) SettingStored[q] = v;
                SettingsNote = vs == null ? why : read.Count == 0 && fields.Count > 0 ? "The keyboard did not give any of its settings." : null;
                Raise(BoardChange.Settings);
            });
        });
    }

    /// <summary>The person changed one control. Read, written (other bits of a shared setting kept) and read back.</summary>
    public void SetSetting(VialSettingField field, long value)
    {
        if (vial == null || disposed) return;
        if (LockRefusal is { } locked) { SettingsNote = locked; Raise(BoardChange.Settings); return; }
        Post(() =>
        {
            var vs = OpenVial(out var why);
            if (vs == null) { OnUi(() => { SettingsNote = why; Raise(BoardChange.Settings); }); return; }
            var result = vs.WriteSetting(field, value);
            var now = vs.ReadStored(field);
            Log.Info($"Keyboard {Title}: setting qsid {field.Qsid} changed: {(result.Ok ? "read back" : "not done")}");
            OnUi(() =>
            {
                if (now is long n) SettingStored[field.Qsid] = n;
                SettingsNote = result.Ok ? null : result.Message;
                Raise(BoardChange.Settings);
            });
        });
    }

    // Vial's standard QMK settings (the Advanced page): only the ones the keyboard says it has

    public List<VialSettingGroup> AdvancedGroups { get; private set; } = new();
    public List<int> UnknownSettingIds { get; private set; } = new();
    public bool AdvancedLoading { get; private set; }
    public bool AdvancedLoaded { get; private set; }

    public void LoadAdvanced()
    {
        if (vial == null || disposed || AdvancedLoading) return;
        AdvancedLoading = true; SettingsNote = null;
        Raise(BoardChange.Settings);
        var shown = vial.Extras.Settings.SelectMany(g => g.Fields.Select(f => f.Qsid)).ToList();
        Post(() =>
        {
            var vs = OpenVial(out var why);
            var supported = vs?.ReadSupportedSettings() ?? new List<int>();
            var groups = VialQmkSettings.ForKeyboard(supported, shown);
            var read = new Dictionary<int, long>();
            if (vs != null)
                foreach (var f in groups.SelectMany(g => g.Fields))
                    if (!read.ContainsKey(f.Qsid) && vs.ReadStored(f) is long v) read[f.Qsid] = v;
            OnUi(() =>
            {
                AdvancedLoading = false; AdvancedLoaded = true;
                AdvancedGroups = groups;
                UnknownSettingIds = VialQmkSettings.Unknown(supported);
                foreach (var (q, v) in read) SettingStored[q] = v;
                SettingsNote = vs == null ? why : null;
                Raise(BoardChange.Settings);
            });
        });
    }

    // dynamic entries: tap dance, combos, key overrides, alt repeat

    public int EntryCount(VialDynamicKind kind) => vial?.Counts is { } c ? VialDynamic.Count(c, kind) : 0;
    public Dictionary<(VialDynamicKind Kind, int Index), object> Entries { get; } = new();
    public HashSet<VialDynamicKind> EntriesLoading { get; } = new();
    public string? EntriesNote { get; private set; }

    /// <summary>Slots a page shows at a time (a tab).</summary>
    public const int EntryTabSize = 8;
    private readonly HashSet<(VialDynamicKind, int)> entryTabsAsked = new();

    /// <summary>
    /// Read the slots <paramref name="from"/> to <paramref name="from"/> + <see cref="EntryTabSize"/> that are not held yet, one at a time, telling the page as they arrive,
    /// so a tab fills in while it is looked at and tabs nobody opens are never read.
    /// </summary>
    public void LoadEntries(VialDynamicKind kind, int from = 0)
    {
        if (vial == null || disposed || entryTabsAsked.Contains((kind, from)) || !EntriesLoading.Add(kind)) return;
        entryTabsAsked.Add((kind, from));      // a tab is asked for once: a slot the keyboard would not give is not asked for again in a loop
        EntriesNote = null;
        var count = Math.Min(EntryCount(kind), 255);
        var wanted = Enumerable.Range(from, Math.Max(0, Math.Min(EntryTabSize, count - from))).Where(i => !Entries.ContainsKey((kind, i))).ToList();
        if (wanted.Count == 0) { EntriesLoading.Remove(kind); return; }
        Raise(BoardChange.Entries);
        Post(() =>
        {
            var vs = OpenVial(out var why);
            var missed = 0;
            if (vs == null) { OnUi(() => { EntriesLoading.Remove(kind); EntriesNote = why; Raise(BoardChange.Entries); }); return; }
            foreach (var i in wanted)
            {
                var e = vs.ReadEntry(kind, i);
                if (e == null) missed++;
                var index = i;
                OnUi(() => { if (e != null) Entries[(kind, index)] = e; Raise(BoardChange.Entries); });
            }
            OnUi(() => { EntriesLoading.Remove(kind); if (missed > 0) EntriesNote = $"The keyboard did not give {missed} of the entries on this tab."; Raise(BoardChange.Entries); });
        });
    }

    /// <summary>
    /// The person pressed Save (or Clear) on one entry: written, then read back. A combo or tap dance field that held an RMK native action and whose plain key the person did not
    /// change keeps its native action: if saving the entry took it away, it is written again and checked.
    /// </summary>
    public void SaveEntry(VialDynamicKind kind, int index, object entry)
    {
        if (vial == null || disposed) return;
        if (LockRefusal is { } locked) { EntriesNote = locked; Raise(BoardChange.Entries); return; }
        var before = Entries.GetValueOrDefault((kind, index));
        var keep = new List<(int Field, byte[] Payload)>();
        if (kind is VialDynamicKind.Combo or VialDynamicKind.TapDance && before != null && !VialDynamic.IsEmpty(entry))
        {
            var isCombo = kind == VialDynamicKind.Combo;
            var plainBefore = PlainFields(before);
            var plainNow = PlainFields(entry);
            for (var f = 0; f < plainNow.Length; f++)
                if (plainBefore.Length == plainNow.Length && plainBefore[f] == plainNow[f] && DynamicNativeAt(isCombo, index, f) is { } held) keep.Add((f, held));
        }
        Post(() =>
        {
            var vs = OpenVial(out var why);
            if (vs == null) { OnUi(() => { EntriesNote = why; Raise(BoardChange.Entries); }); return; }
            var result = vs.WriteEntry(kind, index, entry);
            var now = vs.ReadEntry(kind, index);
            var restored = 0;
            string? restoreProblem = null;
            if (result.Ok)
                foreach (var (field, payload) in keep)
                {
                    var isCombo = kind == VialDynamicKind.Combo;
                    var held = vs.ReadDynamicAction(isCombo, index, field, out _);
                    if (held != null && held.AsSpan().SequenceEqual(payload)) continue;
                    var again = vs.WriteDynamicAction(isCombo, index, field, payload);
                    if (again.Ok) restored++; else restoreProblem = "Saving the entry took away a native action, and Perch could not put it back: " + again.Message;
                }
            Log.Info($"Keyboard {Title}: {VialDynamic.Title(kind)} entry {index}: {(result.Ok ? "saved and read back" : "not done")}{(restored > 0 ? $", {restored} native action(s) put back" : "")}");
            OnUi(() =>
            {
                if (now != null) Entries[(kind, index)] = now;
                EntriesNote = result.Ok ? restoreProblem : result.Message;
                Raise(BoardChange.Entries);
                // A plain key saved over a slot may or may not have replaced a native action there: ask the firmware again instead of assuming.
                if (kind is VialDynamicKind.Combo or VialDynamicKind.TapDance) LoadDynamicNative(again: true);
            });
        });
    }

    /// <summary>The plain keycodes of an entry that a native action can stand in for: a combo's output; a tap dance's tap, hold, double tap and tap-then-hold.</summary>
    private static ushort[] PlainFields(object entry) => entry switch
    {
        VialCombo c => new[] { c.Output },
        VialTapDance t => new[] { t.OnTap, t.OnHold, t.OnDoubleTap, t.OnTapHold },
        _ => Array.Empty<ushort>(),
    };

    // battery of each half (Ergohaven)

    public bool HasBattery => vial?.Extras.Entropy.BatteryHalves == true;
    public ErgohavenBattery? Battery { get; private set; }
    private bool batteryInFlight;

    public void RefreshBattery()
    {
        if (!HasBattery || disposed || batteryInFlight) return;
        batteryInFlight = true;
        if (!Post(() =>
        {
            var vs = OpenVial(out _);
            var b = vs?.ReadBattery();
            OnUi(() => { batteryInFlight = false; if (b != null) { Battery = b; Raise(BoardChange.Battery); } });
        })) batteryInFlight = false;
    }

    // ---- the matrix tester (reads only: VIA get keyboard value 0x03, about 30 times a second while its page is open)

    public MatrixTesterState Matrix { get; } = new();
    public bool MatrixRunning { get; private set; }
    public string? MatrixNote { get; private set; }
    /// <summary>How the keyboard lays out its matrix reply. Chosen from the VIA protocol; the page lets the person switch if the lit keys look wrong.</summary>
    public MatrixReplyLayout? MatrixLayoutChoice { get; set; }
    public MatrixReplyLayout MatrixLayout => MatrixLayoutChoice ?? ViaMatrix.LayoutFor(ProtocolVersion);
    private DispatcherTimer? matrixTimer;
    private bool matrixInFlight;
    private int matrixMisses;

    public void StartMatrixTest()
    {
        if (disposed || State == null || MatrixRunning) return;
        MatrixRunning = true; matrixMisses = 0; MatrixNote = null;
        matrixTimer ??= new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(33) };
        matrixTimer.Tick -= PollMatrix;
        matrixTimer.Tick += PollMatrix;
        matrixTimer.Start();
    }

    /// <summary>Stop polling (the page closed). What was seen is kept until the person resets it or closes Perch.</summary>
    public void StopMatrixTest()
    {
        MatrixRunning = false;
        matrixTimer?.Stop();
    }

    public void ResetMatrixTest() { Matrix.Reset(); Raise(BoardChange.Matrix); }

    private void PollMatrix(object? sender, EventArgs e)
    {
        if (disposed || !MatrixRunning) { matrixTimer?.Stop(); return; }
        if (matrixInFlight) return;
        matrixInFlight = true;
        var rows = Definition.MatrixRows; var cols = Definition.MatrixCols; var layout = MatrixLayout;
        if (!Post(() =>
        {
            var s = OpenSession(out _);
            var read = s?.ReadMatrix(rows, cols, layout);
            OnUi(() =>
            {
                matrixInFlight = false;
                if (read == null)
                {
                    if (++matrixMisses == 30) { MatrixNote = "The keyboard is not answering the matrix request. Some firmware does not offer it."; Raise(BoardChange.Matrix); }
                    return;
                }
                matrixMisses = 0;
                if (MatrixNote != null && MatrixNote.StartsWith("The keyboard is not", StringComparison.Ordinal)) MatrixNote = null;
                Matrix.Update(read, cols);
                Raise(BoardChange.Matrix);
            });
        })) matrixInFlight = false;
    }

    // ---- ending

    /// <summary>Let go of the keyboard without making the window wait for it.</summary>
    public void Dispose() => _ = CloseAsync();

    /// <summary>
    /// Store any setting that was changed a moment ago, then let go of the keyboard. The work of letting go runs off the UI thread, and a caller that needs to wait for it
    /// (Perch exiting) waits on the returned task for a short, fixed time only: a keyboard that does not answer cannot hold Perch up.
    /// </summary>
    public Task CloseAsync()
    {
        if (disposed) return Task.CompletedTask;
        FlushMenuSaves();
        FlushKeychron();
        disposed = true;
        flushTimer?.Stop(); saveTimer?.Stop(); keychronTimer?.Stop(); restartTimer?.Stop(); swapTimer?.Stop(); osTimer?.Stop(); unlockTimer?.Stop(); matrixTimer?.Stop();
        try { queue.CompleteAdding(); } catch (ObjectDisposedException) { }
        OnGone();           // pages bound to this board say so, and nothing is left "busy"
        return Task.Run(() =>
        {
            if (Thread.CurrentThread != worker && !worker.Join(2500)) Log.Warn($"Keyboard {Title}: a request was still waiting when Perch let go of it");
            CloseDevice();
        });
    }
}
