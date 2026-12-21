namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// Keeps a background re-import of a script's source file from being applied to the wrong script. Opening a script takes a ticket; when the
/// re-import finishes, its result is applied only if its ticket is still the latest and the script open now is the one it was for. (The Mac's ReloadTracker.)
/// </summary>
public sealed class ReloadTracker
{
    public readonly record struct Ticket(int Generation, string ScriptId);

    private int generation;

    /// <summary>A ticket for a re-import of <paramref name="scriptId"/>. Every earlier ticket is stale from now on.</summary>
    public Ticket Begin(string scriptId) { generation++; return new Ticket(generation, scriptId); }

    /// <summary>Makes every ticket stale (the window was closed, or Perch is quitting).</summary>
    public void Invalidate() => generation++;

    public bool IsLatest(Ticket ticket) => ticket.Generation == generation;

    public bool Accepts(Ticket ticket, string? openScriptId) => ticket.Generation == generation && ticket.ScriptId == openScriptId;
}
