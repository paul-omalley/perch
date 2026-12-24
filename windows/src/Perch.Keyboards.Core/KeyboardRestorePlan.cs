namespace Perch.Keyboards.Core;

/// <summary>One Keychron setting a restore writes.</summary>
public abstract record KeychronChange
{
    public sealed record Debounce(int Type, int Milliseconds) : KeychronChange;
    public sealed record SnapClick(int Index, int Type, int First, int Second) : KeychronChange;
    public sealed record LowPower(int BacklightSeconds, int SleepSeconds) : KeychronChange;
}

/// <summary>
/// What bringing a keyboard to a saved state (a History snapshot, or one that arrived from a backup or another machine) would write. Pure: it only compares the two states.
/// The keys, knobs and native actions go through the same checked path a backup file uses (<see cref="Keys"/>: refused if it would put a boot, restart or erase key on the
/// keyboard, protected keys need a typed confirmation, a failure puts back what it had changed, then everything is read again). The rest is listed here so it can be done
/// one value at a time and read back.
/// </summary>
public sealed record KeyboardRestorePlan(
    KeyboardBackup Keys,
    IReadOnlyList<int>? LayoutOptions,
    IReadOnlyList<(string Name, int Value)> MenuChanges,
    IReadOnlyList<KeychronChange> KeychronChanges,
    bool MacrosToWrite)
{
    public bool HasOtherChanges => LayoutOptions != null || MenuChanges.Count > 0 || KeychronChanges.Count > 0 || MacrosToWrite;

    /// <summary>The Mac's rule for a lighting value the keyboard rounded: within this many steps still counts as restored.</summary>
    public const int RoundingTolerance = 4;

    /// <summary>
    /// Why <paramref name="target"/> cannot be put on a keyboard that is in <paramref name="current"/> state, or null: another keyboard, or a different number of layers or keys
    /// (a firmware change, perhaps).
    /// </summary>
    public static string? Refusal(KeyboardState target, KeyboardState current)
    {
        if (target.VendorID != current.VendorID || target.ProductID != current.ProductID) return "That snapshot is for a different keyboard.";
        if ((target.Layers, target.Rows, target.Cols) != (current.Layers, current.Rows, current.Cols))
            return "That snapshot has a different number of layers or keys than the keyboard has now (a firmware change, perhaps), so it cannot be applied.";
        if (target.Codes.Count != target.KeyCount) return "That snapshot's keys are not complete, so it cannot be applied.";
        return null;
    }

    /// <param name="knownMenuNames">The names of the controls this keyboard's definition has: a value for a control it does not have is left alone.</param>
    /// <param name="writeMacros">Whether the macros will be written (the snapshot supplies some, the memory is the same size and macros can be saved on this keyboard).</param>
    public static KeyboardRestorePlan Make(KeyboardState target, KeyboardState current, IReadOnlyCollection<string> knownMenuNames, DateTimeOffset date, bool writeMacros = false)
    {
        var keys = target.ToBackup(string.IsNullOrEmpty(target.Name) ? "keyboard" : target.Name!, date);
        IReadOnlyList<int>? layout = target.LayoutOptions.Count > 0 && target.LayoutOptions.Count == current.LayoutOptions.Count && !target.LayoutOptions.SequenceEqual(current.LayoutOptions)
            ? target.LayoutOptions : null;
        var known = new HashSet<string>(knownMenuNames, StringComparer.Ordinal);
        var menus = new List<(string, int)>();
        foreach (var (name, value) in target.MenuValues.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            if (!known.Contains(name)) continue;
            if (current.MenuValues.TryGetValue(name, out var now) && now == value) continue;
            menus.Add((name, value));
        }
        var chrome = new List<KeychronChange>();
        if (target.Keychron is { } want && current.Keychron is { } have)
        {
            if (want.DebounceType is int t && want.DebounceMilliseconds is int ms && (have.DebounceType != t || have.DebounceMilliseconds != ms))
                chrome.Add(new KeychronChange.Debounce(t, ms));
            for (var i = 0; i < want.SnapClicks.Count; i++)
            {
                var pair = want.SnapClicks[i];
                if (pair.Count != 3 || i >= have.SnapClicks.Count) continue;
                if (!have.SnapClicks[i].SequenceEqual(pair)) chrome.Add(new KeychronChange.SnapClick(i, pair[0], pair[1], pair[2]));
            }
            if (want.BacklightSeconds is int b && want.SleepSeconds is int s && (have.BacklightSeconds != b || have.SleepSeconds != s))
                chrome.Add(new KeychronChange.LowPower(b, s));
        }
        return new KeyboardRestorePlan(keys, layout, menus, chrome, writeMacros);
    }

    /// <summary>
    /// What is left to tell the person after the keyboard has been read again: the differences from the snapshot, apart from a lighting value the keyboard rounded by a few
    /// steps (which still counts as restored, and is counted in <paramref name="rounded"/>).
    /// </summary>
    public static List<StateChange> Remaining(KeyboardState after, KeyboardState target, KeyboardDiffNaming? naming, out int rounded)
    {
        var comparable = new KeyboardState
        {
            Name = target.Name, VendorID = target.VendorID, ProductID = target.ProductID, ProtocolVersion = target.ProtocolVersion, Layers = target.Layers, Rows = target.Rows, Cols = target.Cols,
            Codes = target.Codes, LayoutOptions = target.LayoutOptions, Encoders = target.Encoders, Keychron = target.Keychron, NativeActions = target.NativeActions,
            MenuValues = new SortedDictionary<string, int>(target.MenuValues, StringComparer.Ordinal),
        };
        rounded = 0;
        foreach (var (name, wanted) in target.MenuValues)
            if (after.MenuValues.TryGetValue(name, out var got) && got != wanted && Math.Abs(got - wanted) <= RoundingTolerance) { comparable.MenuValues[name] = got; rounded++; }
        // Values the keyboard did not report this time (a menu that was not read) are not compared: nothing is claimed about them.
        foreach (var name in target.MenuValues.Keys.ToList())
            if (!after.MenuValues.ContainsKey(name)) comparable.MenuValues.Remove(name);
        var shown = new KeyboardState
        {
            VendorID = after.VendorID, ProductID = after.ProductID, ProtocolVersion = after.ProtocolVersion, Layers = after.Layers, Rows = after.Rows, Cols = after.Cols,
            Codes = after.Codes, LayoutOptions = after.LayoutOptions, Encoders = after.Encoders, Keychron = after.Keychron, NativeActions = after.NativeActions,
            MenuValues = new SortedDictionary<string, int>(after.MenuValues.Where(p => target.MenuValues.ContainsKey(p.Key)).ToDictionary(p => p.Key, p => p.Value), StringComparer.Ordinal),
        };
        return KeyboardStateDiff.Between(shown, comparable, naming);
    }
}

/// <summary>What a keyboard restore did: how many things it changed, and whatever still differs once the keyboard was read again.</summary>
public sealed record KeyboardRestoreReport(int Changed, IReadOnlyList<StateChange> Remaining, IReadOnlyList<string> Notes, string? Failure)
{
    public bool Clean => Failure == null && Remaining.Count == 0;

    public static KeyboardRestoreReport Failed(string why) => new(0, Array.Empty<StateChange>(), Array.Empty<string>(), why);

    public string Summary
    {
        get
        {
            if (Failure != null) return Failure;
            var head = Changed == 0 ? "Nothing needed changing." : $"Restored {Changed} {(Changed == 1 ? "change" : "changes")}.";
            if (Remaining.Count == 0) return head + " Read back from the keyboard: it matches." + (Notes.Count == 0 ? "" : " " + string.Join(" ", Notes));
            return head + $" {Remaining.Count} {(Remaining.Count == 1 ? "difference remains" : "differences remain")} after reading it back.";
        }
    }
}

/// <summary>A keyboard's macro memory as a backup seals it (the number of macros and the raw buffer). Memory only: never written to disk in the clear.</summary>
public sealed record KeyboardMacros(int Count, byte[] Data);

/// <summary>Why a keyboard's state changed, so History knows whether to take a "when it connected" snapshot or an "after changes" one.</summary>
public enum KeyboardChangeKind { Read, Edited, AboutToChange }

/// <summary>
/// What the Backup and Sync, History and Health features need from the keyboards feature, without either knowing the other's project. The keyboards feature sets
/// <see cref="KeyboardSync.Source"/> when it starts. Everything here reads, except <see cref="RestoreAsync"/>, which writes only because the person pressed Apply or Restore,
/// only to the keyboard it names, only while that keyboard is unlocked, and reads everything back.
/// </summary>
public interface IKeyboardSyncSource
{
    /// <summary>Kinds (<c>kbd-4f57-4110</c>) of the keyboards Perch can talk to now.</summary>
    IReadOnlyList<string> Connected();
    string TitleOf(string kind);
    /// <summary>What was read from the keyboard this session, or null if it has not been read (Perch reads a keyboard when a page of it is opened, or when asked by <see cref="ReadNow"/>).</summary>
    KeyboardState? CurrentState(string kind);
    /// <summary>The macro memory as last read, in memory only; null if it was not read or this keyboard has none.</summary>
    KeyboardMacros? CurrentMacros(string kind);
    KeyboardDiffNaming NamingFor(string kind);
    /// <summary>Where each key is drawn and which matrix position it is, in key units. Empty if unknown.</summary>
    IReadOnlyList<ViaKey> LayoutOf(string kind) => Array.Empty<ViaKey>();
    /// <summary>A key's cap as the keyboard's Keys page draws it (native action, Alt/GUI swap and layer names included), or "". UI thread only.</summary>
    string CapOf(string kind, int layer, int row, int col) => "";
    /// <summary>Ask for a read of the keyboard (and its lighting and settings values). Writes nothing.</summary>
    void ReadNow(string kind);
    /// <summary>On the UI thread: a keyboard was read or changed.</summary>
    event Action<string, KeyboardChangeKind>? Changed;
    /// <summary>
    /// Put the keyboard back the way <paramref name="target"/> has it, through the checked path (never while locked, a copy of the keys first, each write read back, put back on a
    /// failure), then read it all again and say what still differs. <paramref name="macros"/> are written only if the keyboard can save macros and the memory is the same size.
    /// </summary>
    Task<KeyboardRestoreReport> RestoreAsync(string kind, KeyboardState target, KeyboardMacros? macros);
}

/// <summary>Where the features find each other. Set once, by the keyboards feature, when it starts.</summary>
public static class KeyboardSync
{
    private static IKeyboardSyncSource? source;

    public static IKeyboardSyncSource? Source
    {
        get => source;
        set { source = value; SourceChanged?.Invoke(); }
    }

    /// <summary>Raised when <see cref="Source"/> is set or cleared, so a feature that started first can pick it up.</summary>
    public static event Action? SourceChanged;
}
