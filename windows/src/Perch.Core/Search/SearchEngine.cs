namespace Perch.Core.Search;

public static class SearchSynonyms
{
    /// <summary>
    /// What people type, and the words Perch uses for it. A match through one of these counts a little less than the word itself.
    /// An entry's own keywords do most of this work; these are for the words that apply across many entries. The same table as the Mac's.
    /// </summary>
    public static readonly IReadOnlyDictionary<string, string[]> Table = new Dictionary<string, string[]>
    {
        ["dpi"] = new[] { "cpi", "pointer speed", "resolution", "sensitivity" },
        ["cpi"] = new[] { "dpi", "pointer speed", "resolution" },
        ["sensitivity"] = new[] { "dpi", "cpi", "pointer speed" },
        ["resolution"] = new[] { "dpi", "cpi" },
        ["speed"] = new[] { "pointer speed", "dpi" },
        ["zoom"] = new[] { "magnifier", "lens", "zoom and draw", "magnify" },
        ["magnify"] = new[] { "magnifier", "zoom", "lens" },
        ["magnifier"] = new[] { "zoom", "lens", "magnify" },
        ["lens"] = new[] { "magnifier", "zoom" },
        ["wrap"] = new[] { "cursor wrap", "edge" },
        ["edge"] = new[] { "cursor wrap" },
        ["cursor"] = new[] { "pointer" },
        ["pointer"] = new[] { "cursor" },
        ["mouse"] = new[] { "pointer", "device" },
        ["sleep"] = new[] { "keep awake", "awake" },
        ["caffeinate"] = new[] { "keep awake" },
        ["awake"] = new[] { "keep awake" },
        ["webcam"] = new[] { "mirror", "camera" },
        ["camera"] = new[] { "mirror" },
        ["selfie"] = new[] { "mirror" },
        ["ink"] = new[] { "draw", "pen" },
        ["annotate"] = new[] { "draw", "pen" },
        ["whiteboard"] = new[] { "draw" },
        ["pen"] = new[] { "draw" },
        ["timer"] = new[] { "break timer", "break" },
        ["countdown"] = new[] { "break timer" },
        ["pomodoro"] = new[] { "break timer" },
        ["dark"] = new[] { "appearance", "theme" },
        ["light"] = new[] { "appearance", "theme" },
        ["theme"] = new[] { "appearance" },
        ["login"] = new[] { "open at login", "startup" },
        ["startup"] = new[] { "open at login", "login" },
        ["typeface"] = new[] { "font" },
        ["battery"] = new[] { "health" },
        ["backup"] = new[] { "sync", "restore" },
        ["restore"] = new[] { "backup" },
        ["sync"] = new[] { "backup" },
        ["reverse"] = new[] { "invert", "direction", "natural" },
        ["natural"] = new[] { "direction", "invert", "reverse" },
        ["invert"] = new[] { "reverse", "direction" },
        ["scroll"] = new[] { "wheel", "scrolling" },
        ["wheel"] = new[] { "scroll", "scrolling" },
        ["hotkey"] = new[] { "shortcut" },
        ["keybinding"] = new[] { "shortcut" },
        ["shortcut"] = new[] { "hotkey" },
        ["swipe"] = new[] { "gesture", "gestures" },
        ["gesture"] = new[] { "swipe", "trackpad" },
        ["vibration"] = new[] { "haptic", "haptic feedback" },
        ["buzz"] = new[] { "haptic" },
        ["haptics"] = new[] { "haptic", "haptic feedback" },
        ["firmware"] = new[] { "update", "flash" },
        ["flash"] = new[] { "firmware" },
        ["layout"] = new[] { "workspace", "workspaces" },
        ["arrange"] = new[] { "workspace", "workspaces" },
        ["pin"] = new[] { "always on top", "float" },
        ["float"] = new[] { "always on top" },
        ["spotlight"] = new[] { "find my pointer" },
        ["locate"] = new[] { "find my pointer" },
        ["lost"] = new[] { "find my pointer" },
        ["highlight"] = new[] { "find my pointer", "spotlight" },
        ["hide"] = new[] { "hide desktop", "auto hide" },
        ["dim"] = new[] { "focus dim" },
        ["focus"] = new[] { "focus dim" },
        ["sound"] = new[] { "keyboard sound", "volume" },
        ["volume"] = new[] { "sound" },
        ["clicky"] = new[] { "keyboard sound" },
        ["keys"] = new[] { "keystrokes", "key caps" },
        ["present"] = new[] { "presenting" },
        ["presentation"] = new[] { "presenting" },
        ["screen"] = new[] { "presenting", "display" },
        ["display"] = new[] { "screen" },
        ["password"] = new[] { "passphrase" },
        ["automation"] = new[] { "shortcuts", "stream deck", "links" },
        ["streamdeck"] = new[] { "stream deck", "automation" },
        ["ring"] = new[] { "cursor ring" },
        ["circle"] = new[] { "cursor ring", "find my pointer" },
    };

    public static IReadOnlyList<string> Expansions(string word) => Table.TryGetValue(word, out var list) ? list : Array.Empty<string>();
}

public static class SearchEngine
{
    // How much a field counts for: the title most, other words less, the place least.
    private const double TitleWeight = 1.0, KeywordWeight = 0.75, BreadcrumbWeight = 0.4, SynonymWeight = 0.85;

    private sealed class Prepared
    {
        public required SearchEntry Entry;
        public required string Title;
        public required string[] TitleWords;
        public required (string Text, string[] Words)[] Keywords;
        public required string Crumb;
        public required string[] CrumbWords;
    }

    private static string[] Split(string normalised) => normalised.Length == 0 ? Array.Empty<string>() : normalised.Split(' ', StringSplitOptions.RemoveEmptyEntries);

    private static Prepared Prepare(SearchEntry entry)
    {
        var t = SearchText.Normalise(entry.Title);
        var crumb = SearchText.Normalise(string.Join(" ", entry.Breadcrumb));
        return new Prepared
        {
            Entry = entry, Title = t, TitleWords = Split(t),
            Keywords = entry.Keywords.Select(k => { var n = SearchText.Normalise(k); return (n, Split(n)); }).ToArray(),
            Crumb = crumb, CrumbWords = Split(crumb),
        };
    }

    /// <summary>How well one word (or phrase) matches one field, 0 for not at all.</summary>
    private static double Score(string q, string text, string[] words)
    {
        if (q.Length == 0 || text.Length == 0) return 0;
        if (q.Contains(' '))
        {
            // A phrase: the whole field, a run of whole words, or just inside it.
            if (text == q) return 100;
            if ((" " + text + " ").Contains(" " + q + " ", StringComparison.Ordinal)) return 85;
            if (text.Contains(q, StringComparison.Ordinal)) return 60;
            return 0;
        }
        if (words.Contains(q)) return 100;
        if (words.Any(w => w.StartsWith(q, StringComparison.Ordinal))) return q.Length == 1 ? 40 : 80;
        if (q.Length >= 2 && text.Contains(q, StringComparison.Ordinal)) return 55;
        if (q.Length < 3) return 0;
        // Typos: one slip in a short word, two in a long one, against whole words or the start of one.
        var allowed = q.Length >= 7 ? 2 : (q.Length >= 4 ? 1 : 0);
        var best = 0.0;
        if (allowed > 0)
        {
            foreach (var w in words)
            {
                var whole = SearchText.EditDistance(q, w);
                if (whole <= allowed) best = Math.Max(best, 48 - whole * 10.0);
                if (w.Length > q.Length)
                {
                    var start = w[..q.Length];
                    var d = SearchText.EditDistance(q, start);
                    if (d <= allowed) best = Math.Max(best, 44 - d * 10.0);
                }
            }
        }
        // Letters in order ("ptr" for pointer), only when the word is not much longer than what was typed.
        if (best == 0 && q.Length >= 3 && words.Any(w => w.Length <= q.Length * 3 && SearchText.IsSubsequence(q, w))) best = 24;
        return best;
    }

    private static double TokenScore(string q, Prepared p)
    {
        double Best(string word, double weight)
        {
            var s = Score(word, p.Title, p.TitleWords) * TitleWeight;
            foreach (var k in p.Keywords) s = Math.Max(s, Score(word, k.Text, k.Words) * KeywordWeight);
            s = Math.Max(s, Score(word, p.Crumb, p.CrumbWords) * BreadcrumbWeight);
            return s * weight;
        }
        var result = Best(q, 1);
        foreach (var alt in SearchSynonyms.Expansions(q)) result = Math.Max(result, Best(alt, SynonymWeight));
        return result;
    }

    /// <summary>
    /// The things that match <paramref name="query"/>, best first. Every word typed has to match something (so a longer query narrows it). An empty
    /// query gives <see cref="Suggestions"/>. <paramref name="recents"/> are entry ids, newest first: a recent item rises a little, so what you chose
    /// before is easy to choose again.
    /// </summary>
    public static List<SearchResult> Search(string query, IReadOnlyList<SearchEntry> entries, IReadOnlyList<string>? recents = null, int limit = 12)
    {
        recents ??= Array.Empty<string>();
        var recentList = recents.ToList();
        var tokens = SearchText.Words(query);
        if (tokens.Count == 0) return Suggestions(entries, recents, limit);
        var whole = string.Join(" ", tokens);
        var found = new List<(SearchResult Result, int Order)>();
        for (var i = 0; i < entries.Count; i++)
        {
            var entry = entries[i];
            var p = Prepare(entry);
            var total = 0.0;
            var ok = true;
            foreach (var t in tokens)
            {
                var s = TokenScore(t, p);
                if (s <= 0) { ok = false; break; }
                total += s;
            }
            if (!ok) continue;
            var score = total / tokens.Count;
            if (p.Title == whole) score += 60;
            else if (p.Title.StartsWith(whole, StringComparison.Ordinal)) score += 30;
            else if (p.TitleWords.Length > 0 && tokens[0].Length > 1 && p.TitleWords[0].StartsWith(tokens[0], StringComparison.Ordinal)) score += 8;
            if (p.Keywords.Any(k => k.Text == whole)) score += 22;        // the query is exactly one of its other names
            score += entry.Kind switch
            {
                SearchEntryKind.Page => 6, SearchEntryKind.Setting => 3, SearchEntryKind.Device => 4, _ => 0,
            };
            var r = recentList.IndexOf(entry.Id);
            if (r >= 0) score += Math.Max(26 - r * 3.0, 6);
            found.Add((new SearchResult(entry, score, Highlights(query, entry.Title)), i));
        }
        return found
            .OrderByDescending(f => f.Result.Score)
            .ThenBy(f => f.Result.Entry.Title.Length)
            .ThenBy(f => f.Order)
            .Take(Math.Max(limit, 0))
            .Select(f => f.Result)
            .ToList();
    }

    /// <summary>What to show before anything is typed: what was chosen lately, then the pages.</summary>
    public static List<SearchResult> Suggestions(IReadOnlyList<SearchEntry> entries, IReadOnlyList<string> recents, int limit = 12)
    {
        var output = new List<SearchResult>();
        var seen = new HashSet<string>();
        foreach (var id in recents)
        {
            var e = entries.FirstOrDefault(x => x.Id == id);
            if (e != null && seen.Add(id)) output.Add(new SearchResult(e, 1000 - output.Count, Array.Empty<TextRange>()));
        }
        foreach (var e in entries)
        {
            if (e.Kind != SearchEntryKind.Page || seen.Contains(e.Id)) continue;
            seen.Add(e.Id);
            output.Add(new SearchResult(e, 100 - output.Count, Array.Empty<TextRange>()));
        }
        return output.Take(Math.Max(limit, 0)).ToList();
    }

    /// <summary>
    /// Where the typed words appear in the title, as character offsets, to set the matched letters in bold. Only plain text matches are marked
    /// (case and accents do not matter).
    /// </summary>
    public static List<TextRange> Highlights(string query, string title)
    {
        var folded = SearchText.FoldEach(title).ToList();
        var haystack = new string(folded.Select(f => f.Folded).ToArray());
        var ranges = new List<TextRange>();
        foreach (var token in SearchText.Words(query))
        {
            if (token.Length == 0) continue;
            var at = haystack.IndexOf(token, StringComparison.Ordinal);
            if (at < 0) continue;
            ranges.Add(new TextRange(folded[at].Index, folded[at + token.Length - 1].Index + 1));
        }
        // Merge the ones that touch or overlap.
        var merged = new List<TextRange>();
        foreach (var r in ranges.OrderBy(r => r.Start))
        {
            if (merged.Count > 0 && r.Start <= merged[^1].End) merged[^1] = new TextRange(merged[^1].Start, Math.Max(merged[^1].End, r.End));
            else merged.Add(r);
        }
        return merged;
    }
}

/// <summary>The entries chosen most recently, newest first. Kept short; saved as a line of text by the app.</summary>
public sealed class SearchRecents : IEquatable<SearchRecents>
{
    public const int Limit = 8;
    private List<string> ids;

    public SearchRecents(IEnumerable<string>? ids = null) { this.ids = Unique(ids ?? Array.Empty<string>()).Take(Limit).ToList(); }

    /// <summary>Read from the line of text <see cref="Encoded"/> gives (null or empty is none).</summary>
    public static SearchRecents FromEncoded(string? encoded) =>
        new((encoded ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries));

    public IReadOnlyList<string> Ids => ids;

    private static IEnumerable<string> Unique(IEnumerable<string> list)
    {
        var seen = new HashSet<string>();
        foreach (var id in list) if (seen.Add(id)) yield return id;
    }

    /// <summary>Puts the entry first (a repeat moves up rather than appearing twice).</summary>
    public void Record(string id)
    {
        ids.RemoveAll(x => x == id);
        ids.Insert(0, id);
        if (ids.Count > Limit) ids.RemoveRange(Limit, ids.Count - Limit);
    }

    public void Remove(string id) => ids.RemoveAll(x => x == id);

    /// <summary>Without the ones that no longer exist (a deleted workspace, a forgotten device).</summary>
    public List<string> Existing(IEnumerable<SearchEntry> entries)
    {
        var known = entries.Select(e => e.Id).ToHashSet();
        return ids.Where(known.Contains).ToList();
    }

    /// <summary>One line of text for the preference: the ids, one per line.</summary>
    public string Encoded => string.Join("\n", ids);

    public bool Equals(SearchRecents? other) => other != null && ids.SequenceEqual(other.ids);
    public override bool Equals(object? obj) => Equals(obj as SearchRecents);
    public override int GetHashCode() => ids.Count;
}
