namespace Perch.Pointer.Core.Teleprompter;

// The pure parts of opening and saving teleprompter scripts off the UI thread (a port of ScriptOpening.swift): a script built once, which script an
// open means, whether a sourced script's file is read again, and the coalescing writer's order. Script text is never logged here.

/// <summary>A script's text built once for the window: the blocks, the spoken words, the sentence, paragraph and section stops.</summary>
public sealed class BuiltScript
{
    public IReadOnlyList<ScriptBlock> Blocks { get; }
    public IReadOnlyList<string> SpokenWords { get; }
    public IReadOnlyList<int> SentenceStops { get; }
    public IReadOnlyList<int> ParagraphStops { get; }
    public IReadOnlyList<ScriptNavigation.Section> Sections { get; }
    public bool UseRaw { get; }
    public CleanerOptions Options { get; }
    public int WordCount => SpokenWords.Count;

    public static readonly BuiltScript Empty = new(Array.Empty<ScriptBlock>(), false, new CleanerOptions());

    public BuiltScript(IReadOnlyList<ScriptBlock> blocks, bool useRaw, CleanerOptions options)
    {
        Blocks = blocks;
        SpokenWords = ScriptStats.SpokenWords(blocks);
        SentenceStops = ScriptNavigation.SentenceStarts(blocks);
        ParagraphStops = ScriptNavigation.ParagraphStarts(blocks);
        Sections = ScriptNavigation.Sections(blocks);
        UseRaw = useRaw;
        Options = options;
    }

    /// <summary>Cleans raw (or keeps it as it is with Use raw text) and works out everything the window needs. Call it off the UI thread.</summary>
    public static BuiltScript Build(string raw, bool useRaw, CleanerOptions options) => new(TeleprompterBlocks.Blocks(raw, useRaw, options).Blocks, useRaw, options);

    /// <summary>A pasted or loaded script's name: the note's own title, else its first six spoken words, else "Untitled script".</summary>
    public static string TitleFor(string text, CleanerOptions options)
    {
        var r = TeleprompterBlocks.Blocks(text, false, options);
        if (r.Title?.Trim() is { Length: > 0 } t) return t;
        var words = ScriptStats.SpokenWords(r.Blocks).Take(6).ToList();
        return words.Count == 0 ? "Untitled script" : string.Join(" ", words);
    }
}

/// <summary>Which script an open means, and whether its file is read again.</summary>
public static class ScriptOpening
{
    public enum PickKind { MostRecent, Id, Match }
    public readonly record struct Pick(PickKind Kind, string? Id = null, string? Name = null)
    {
        public static Pick MostRecent => new(PickKind.MostRecent);
        public static Pick ById(string id) => new(PickKind.Id, id);
        public static Pick Matching(string? name, string? id) => new(PickKind.Match, id, name);
    }

    /// <summary>The script a pick means among the library (most recently opened first), or the problem.</summary>
    public static (StoredScript? Script, TeleprompterProblem? Problem) Choose(Pick pick, IReadOnlyList<StoredScript> scripts)
    {
        switch (pick.Kind)
        {
            case PickKind.MostRecent:
                return scripts.Count > 0 ? (scripts[0], null) : (null, new TeleprompterProblem("The teleprompter library is empty: import or paste a script first.", "not-found"));
            case PickKind.Id:
                var s = scripts.FirstOrDefault(x => string.Equals(x.Id, pick.Id, StringComparison.OrdinalIgnoreCase));
                return s != null ? (s, null) : (null, new TeleprompterProblem("That script is no longer in the library.", "not-found"));
            default:
                return TeleprompterAutomation.Match(scripts, pick.Name, pick.Id);
        }
    }

    /// <summary>The library entry an import of the file at sourcePath updates (its title, pin, Use raw text and place stay), if any.</summary>
    public static StoredScript? Existing(string sourcePath, IEnumerable<StoredScript> scripts) =>
        scripts.FirstOrDefault(s => string.Equals(s.SourcePath, sourcePath, StringComparison.OrdinalIgnoreCase));

    public enum SourceCheck { Current, Reload, Missing }

    /// <summary>What to do about a script's source file, given its modification time now (null when the file is missing).</summary>
    public static SourceCheck Check(StoredScript s, DateTimeOffset? fileModified, bool canReimport)
    {
        if (s.SourcePath == null) return SourceCheck.Current;
        if (fileModified == null) return SourceCheck.Missing;
        return canReimport && ScriptLibrary.NeedsReload(s, fileModified) ? SourceCheck.Reload : SourceCheck.Current;
    }
}

/// <summary>
/// The library writes waiting for the background writer: a save replaces that script's earlier waiting save (latest wins) and keeps its place; a
/// delete drops the script's waiting saves and is queued in order, so a save made after a delete is written after it.
/// </summary>
public sealed class PendingLibraryWrites
{
    public abstract record Write;
    public sealed record SaveWrite(StoredScript Script) : Write;
    public sealed record DeleteWrite(string Id) : Write;

    private readonly List<Write> writes = new();
    private bool drainAsked;

    public bool IsEmpty => writes.Count == 0;

    /// <summary>Queues a save. True when the caller must ask for a drain.</summary>
    public bool Save(StoredScript s)
    {
        var i = writes.FindLastIndex(w => w is SaveWrite sw && sw.Script.Id == s.Id);
        if (i >= 0 && !writes.Skip(i).Any(w => w is DeleteWrite d && d.Id == s.Id)) writes[i] = new SaveWrite(s);
        else writes.Add(new SaveWrite(s));
        return AskDrain();
    }

    /// <summary>Queues a delete, dropping the script's waiting saves. True when the caller must ask for a drain.</summary>
    public bool Delete(string id)
    {
        writes.RemoveAll(w => w is SaveWrite sw && sw.Script.Id == id);
        writes.Add(new DeleteWrite(id));
        return AskDrain();
    }

    /// <summary>Everything waiting, in order; the next write asks for a drain again.</summary>
    public List<Write> Take()
    {
        var all = new List<Write>(writes);
        writes.Clear(); drainAsked = false;
        return all;
    }

    private bool AskDrain() { if (drainAsked) return false; drainAsked = true; return true; }
}
