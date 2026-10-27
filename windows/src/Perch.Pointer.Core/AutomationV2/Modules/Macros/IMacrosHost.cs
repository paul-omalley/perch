using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// What the macros area needs from the app (contract section 15.1). Macros cross this line as JSON in the shared file format (docs/perch-macros-format.md), so the pure module never sees
// the app's Macro class and the Mac module (MacroApi.swift) does the same sums on the same shapes. Every method may be called from any thread; the app's implementation hops to the UI thread
// itself. Mirrors Sources/RemapperCore/AutomationV2/Modules/Macros/MacrosHost.swift.

/// <summary>What an edit of the macro list did, as the module describes it.</summary>
public sealed class MacroEdit
{
    /// <summary>The whole new list in file order, or null when nothing changed (a dry run, or a no-op).</summary>
    public List<JsonObject>? NewList { get; init; }
    /// <summary>The reply's data.</summary>
    public required JsonObject Data { get; init; }
    /// <summary>When set, the app offers Undo for the edit with this message (a delete, a replacing import), exactly as its Macros page does.</summary>
    public string? UndoMessage { get; init; }
    /// <summary>Macros to stop before the list changes (a deleted macro stops playing, as it does in the app).</summary>
    public List<string> Stop { get; init; } = new();
    /// <summary>What to tell event clients: <c>{action, id, name}</c> for each macro that changed.</summary>
    public List<JsonObject> Changes { get; init; } = new();
}

/// <summary>Why a run did not start (or that it did).</summary>
public enum MacroRunStartKind { Started, Busy, Empty, Paused, NeedsPermission }

public sealed record MacroRunStart(MacroRunStartKind Kind, string? Permission = null)
{
    public static readonly MacroRunStart Started = new(MacroRunStartKind.Started);
    public static readonly MacroRunStart Busy = new(MacroRunStartKind.Busy);
    public static readonly MacroRunStart Empty = new(MacroRunStartKind.Empty);
    public static readonly MacroRunStart Paused = new(MacroRunStartKind.Paused);
}

/// <summary>How a keyboard macro's action is shown. <c>Type</c> is text, tap, down, up, delay or raw.</summary>
public sealed record KeyboardMacroAction(string Type, string? Text = null, int? Keycode = null, string? Key = null, int? Ms = null, IReadOnlyList<int>? Bytes = null);

/// <summary>A connected VIA or Vial keyboard and the macros read from it.</summary>
public sealed record KeyboardBoardInfo(string Id, string Name, int VendorId, int ProductId, bool MacrosRead, int? MacroCount, int? MacroBufferSize, IReadOnlyList<IReadOnlyList<KeyboardMacroAction>> Slots);

public interface IMacrosHost
{
    /// <summary>The saved macros in file order, each as the shared file format's JSON object. Throws an <see cref="ApiFailure"/> when the saved list cannot be read.</summary>
    IReadOnlyList<JsonObject> Macros();
    /// <summary>How many bindings play each macro, by lower-case id.</summary>
    IReadOnlyDictionary<string, int> BindingCounts();
    /// <summary>A new lower-case UUID for a macro.</summary>
    string NewMacroId();
    /// <summary>
    /// Change the list on the UI thread, through the same host call the Macros page uses (one config change; the revision and <c>setting.changed</c> follow from that).
    /// <paramref name="body"/> sees the current list and binding counts and says what to do (it throws an <see cref="ApiFailure"/> to refuse); with <paramref name="apply"/> false nothing is written (a dry run).
    /// </summary>
    MacroEdit Edit(string source, bool apply, Func<IReadOnlyList<JsonObject>, IReadOnlyDictionary<string, int>, MacroEdit> body);

    /// <summary>Lower-case ids of the macros playing now (from any cause).</summary>
    ISet<string> RunningIds();
    /// <summary>
    /// Start a macro the way a wheel notch would. <paramref name="onStep"/> hears the step (1-based), how many there are and its type word; <paramref name="onEnd"/> is told once, after everything held is let go,
    /// with <c>completed</c>, <c>stopped</c> or <c>time-limit</c>, the passes and the milliseconds.
    /// </summary>
    MacroRunStart StartRun(JsonObject macro, Action<int, int, string> onStep, Action<string, int, int> onEnd);
    /// <summary>Stop one macro now and let go of everything it holds, before this returns. True when it was playing.</summary>
    bool StopRun(string id);
    /// <summary>Stop everything, as the app's Stop all macros does. Returns how many were playing.</summary>
    int StopAllRuns();

    /// <summary>The connected keyboards with their macros, in a stable order.</summary>
    IReadOnlyList<KeyboardBoardInfo> Keyboards();
}
