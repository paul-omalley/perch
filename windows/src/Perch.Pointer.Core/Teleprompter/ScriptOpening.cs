using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

public static class ScriptLimits
{
    public const int MaximumTextBytes = 1_000_000;
    public const string TooLongMessage = "That script is too long to load (the limit is 1 MB of text)";

    public static string? Problem(string text) =>
        Encoding.UTF8.GetByteCount(text ?? "") > MaximumTextBytes ? TooLongMessage : null;
}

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
        Options = options.Clone();
    }

    public static BuiltScript Build(string raw, bool useRaw, CleanerOptions options) =>
        new(TeleprompterBlocks.Blocks(raw, useRaw, options).Blocks, useRaw, options);

    public static string TitleFor(string text, CleanerOptions options)
    {
        var (title, blocks) = TeleprompterBlocks.Blocks(text, false, options);
        if (!string.IsNullOrWhiteSpace(title)) return title.Trim();
        var words = ScriptStats.SpokenWords(blocks).Take(6).ToList();
        return words.Count == 0 ? "Untitled script" : string.Join(" ", words);
    }
}

public static class ScriptOpening
{
    public abstract record Pick
    {
        public sealed record MostRecent : Pick;
        public sealed record ById(string Id) : Pick;
        public sealed record Match(string? Name, string? Id) : Pick;
    }

    public enum SourceCheck { Current, Reload, Missing }

    public static (StoredScript? Script, string? Error, string? Code) PickScript(Pick pick, IReadOnlyList<StoredScript> scripts)
    {
        switch (pick)
        {
            case Pick.MostRecent:
                return scripts.Count > 0 ? (scripts[0], null, null) : (null, "The teleprompter's library is empty", "not-found");
            case Pick.ById byId:
            {
                var found = scripts.FirstOrDefault(s => string.Equals(s.Id, byId.Id, StringComparison.OrdinalIgnoreCase));
                return found != null ? (found, null, null) : (null, "That script is not in the library", "not-found");
            }
            case Pick.Match m:
                return TeleprompterAutomation.Match(scripts, m.Name, m.Id);
            default:
                return (null, "That script is not in the library", "not-found");
        }
    }

    public static StoredScript? Existing(string sourcePath, IEnumerable<StoredScript> scripts) =>
        scripts.FirstOrDefault(s => string.Equals(s.SourcePath, sourcePath, StringComparison.OrdinalIgnoreCase));

    public static SourceCheck CheckSource(StoredScript s, DateTimeOffset? fileModified, bool canReimport)
    {
        if (s.SourcePath == null) return SourceCheck.Current;
        if (fileModified == null) return SourceCheck.Missing;
        return canReimport && ScriptLibrary.NeedsReload(s, fileModified) ? SourceCheck.Reload : SourceCheck.Current;
    }
}

public sealed class PendingLibraryWrites
{
    public abstract record Write
    {
        public sealed record Save(StoredScript Script) : Write;
        public sealed record Delete(string Id) : Write;
    }

    private readonly List<Write> writes = new();
    private bool drainAsked;

    public bool IsEmpty => writes.Count == 0;

    public bool Save(StoredScript s)
    {
        var idx = -1;
        for (var i = writes.Count - 1; i >= 0; i--)
        {
            if (writes[i] is Write.Save ws && ws.Script.Id == s.Id) { idx = i; break; }
        }
        var deletedAfter = idx >= 0 && writes.Skip(idx).Any(w => w is Write.Delete d && d.Id == s.Id);
        if (idx >= 0 && !deletedAfter) writes[idx] = new Write.Save(s);
        else writes.Add(new Write.Save(s));
        return AskDrain();
    }

    public bool Delete(string id)
    {
        writes.RemoveAll(w => w is Write.Save ws && ws.Script.Id == id);
        writes.Add(new Write.Delete(id));
        return AskDrain();
    }

    public List<Write> Take()
    {
        var snapshot = new List<Write>(writes);
        writes.Clear();
        drainAsked = false;
        return snapshot;
    }

    private bool AskDrain()
    {
        if (drainAsked) return false;
        drainAsked = true;
        return true;
    }
}
