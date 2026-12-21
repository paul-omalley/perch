namespace Perch.Pointer.Core.Teleprompter;

/// <summary>Prevents a stale background open or file reload from landing on a newer script.</summary>
public struct ReloadTracker
{
    public readonly record struct Ticket(int Generation, string ScriptId);

    private int generation;

    public Ticket Begin(string scriptId)
    {
        generation++;
        return new Ticket(generation, scriptId);
    }

    public void Invalidate() => generation++;

    public readonly bool IsLatest(Ticket ticket) => ticket.Generation == generation;

    public readonly bool Accepts(Ticket ticket, string? openScriptId) =>
        ticket.Generation == generation && string.Equals(ticket.ScriptId, openScriptId, StringComparison.Ordinal);
}
