using Perch.Keyboards.Core;
using Perch.Platform;

namespace Perch.Keyboards;

/// <summary>
/// What Backup and Sync, History and Health reach the keyboards through (see <see cref="IKeyboardSyncSource"/>). Reads whatever a keyboard has been read to hold, tells them when
/// one was read or changed, and, only when the person presses Apply or Restore on one of their pages, puts a saved state back through the board's checked restore path.
/// </summary>
internal sealed class KeyboardSyncSource : IKeyboardSyncSource
{
    private readonly Func<IReadOnlyList<KeyboardBoard>> boards;

    public KeyboardSyncSource(Func<IReadOnlyList<KeyboardBoard>> boards) { this.boards = boards; }

    public event Action<string, KeyboardChangeKind>? Changed;

    internal void Raise(string kind, KeyboardChangeKind change)
    {
        try { Changed?.Invoke(kind, change); }
        catch (Exception e) { Log.Warn("Keyboards: a listener for a keyboard change failed: " + e.Message); }
    }

    // The state a keyboard held at the last time it was read or changed. A sync round runs on a background thread and must never walk a board's lists while the window is changing
    // them, so it is given this copy (made on the UI thread, and never altered afterwards); a caller on the UI thread gets the board's state as it is right now.
    private readonly System.Collections.Concurrent.ConcurrentDictionary<string, KeyboardState> published = new();

    private KeyboardBoard? Board(string kind) => boards().FirstOrDefault(b => b.Kind == kind);

    private static bool OnUi => System.Windows.Application.Current?.Dispatcher.CheckAccess() == true;

    /// <summary>On the UI thread: remember how the keyboard is now, for readers on other threads.</summary>
    internal void Publish(KeyboardBoard board)
    {
        if (board.CurrentState() is { } state) published[board.Kind] = state; else published.TryRemove(board.Kind, out _);
    }

    public IReadOnlyList<string> Connected() => boards().Where(b => !b.IsGone).Select(b => b.Kind).ToList();
    public string TitleOf(string kind) => Board(kind)?.Title ?? Perch.Core.Config.DeviceKinds.Title(kind);
    public KeyboardState? CurrentState(string kind)
    {
        if (Board(kind) is not { } board) return null;
        if (!OnUi) return published.GetValueOrDefault(kind);
        Publish(board);
        return published.GetValueOrDefault(kind);
    }
    public KeyboardMacros? CurrentMacros(string kind) => Board(kind)?.CurrentMacros();
    public KeyboardDiffNaming NamingFor(string kind) => Board(kind)?.DiffNaming() ?? new KeyboardDiffNaming();
    public void ReadNow(string kind) => Board(kind)?.ReadEverything();
    public IReadOnlyList<ViaKey> LayoutOf(string kind) =>
        Board(kind) is { } board ? board.Definition.VisibleKeys(board.LayoutOptions) : Array.Empty<ViaKey>();
    public string CapOf(string kind, int layer, int row, int col)
    {
        if (Board(kind) is not { } board) return "";
        var naming = board.NamingForLayer(layer);
        if (board.NativeAt(layer, row, col) is { } native) return RmkLabels.CapFor(native, naming).Main;
        var custom = board.Definition.CustomKeycodes.Select(c => c.ShortName ?? c.Name).ToList();
        return board.Code(layer, row, col) is { } code ? QmkKeycode.Label(board.Shown(code), custom, naming).Main : "";
    }

    public Task<KeyboardRestoreReport> RestoreAsync(string kind, KeyboardState target, KeyboardMacros? macros)
    {
        var board = Board(kind);
        if (board == null || board.IsGone) return Task.FromResult(KeyboardRestoreReport.Failed("Plug the keyboard in by cable first: it has to be connected to be restored."));
        return board.RestoreStateAsync(target, macros, places => KeyboardUi.TypedConfirm("This changes a key you set on purpose",
            $"This would change a key on layer 0 that Perch protects ({places}). On this keyboard the top-right key of layer 0 is a Grave (backtick) key on purpose.", "change layer 0"));
    }
}
