using System.Globalization;
using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

// Voice follow: matches what was just said against the script words near the cursor and moves the cursor forward. A port of ScriptAligner.swift,
// pure and tested. The follower feeds the speech engine's rolling hypothesis into Hear and seeks the run to the result.
//
// Script words are normalised once (case, punctuation, accents, numbers as words or digits) and indexed by token. Each Hear takes only the last few
// normalised words of the transcript and finds chains of matches in a bounded window around Position. The best forward chain wins; bigger moves need
// more evidence; a chain the current place explains as well never pulls the cursor ahead. It never moves backwards on its own: Reanchor is the only way
// back, and it fences off the words already heard. Script text and transcripts are never logged.

public sealed class ScriptAligner
{
    internal const int WindowBehind = 40, WindowAhead = 120, TailWords = 12, TailCharacters = 800, MaxTranscriptGap = 3, MaxScriptGap = 4,
        SmallStep = 4, LongJump = 12, MediumMinMatches = 3, LongJumpMinRun = 4, FenceLength = 4, FenceRevisable = 2;

    /// <summary>Index of the next script word to be read: one past the last matched word. 0 to the word count.</summary>
    public int Position { get; private set; }

    private readonly int count;
    private readonly int[] spanEnd;
    private readonly bool[] isContent;
    private readonly Dictionary<string, int> ids = new();
    private readonly List<List<int>> postings = new();
    private readonly List<List<int>> joinedPostings = new();
    private List<string> lastHeard = new();
    private List<string>? fence;

    /// <summary>True while words heard before the last Reanchor are still being set aside (for tests).</summary>
    internal bool IsFenced => fence != null;

    public ScriptAligner(IReadOnlyList<string> scriptWords, int startIndex = 0)
    {
        var (tokens, spans) = TokeniseWithSpans(scriptWords);
        int Intern(string token)
        {
            if (ids.TryGetValue(token, out var id)) return id;
            id = postings.Count; ids[token] = id; postings.Add(new()); joinedPostings.Add(new());
            return id;
        }
        for (var k = 0; k < tokens.Length; k++) if (tokens[k].Length > 0) postings[Intern(tokens[k])].Add(k);
        for (var k = 0; k < tokens.Length; k++)
        {
            if (tokens[k].Length == 0) continue;
            var next = spans[k] + 1;
            if (next < tokens.Length && tokens[next].Length > 0) joinedPostings[Intern(tokens[k] + tokens[next])].Add(k);
        }
        count = tokens.Length;
        spanEnd = spans;
        isContent = tokens.Select(t => t.Length > 0 && !FunctionWords.Contains(t)).ToArray();
        Position = Math.Min(Math.Max(startIndex, 0), tokens.Length);
    }

    /// <summary>Feeds the latest rolling transcript. Returns the new position when it moved forward, otherwise null.</summary>
    public int? Hear(string transcript)
    {
        var heard = TranscriptTail(transcript, TailWords + FenceLength);
        if (heard.Count == 0) return null;
        try
        {
            if (count == 0) return null;
            var fresh = heard;
            if (fence != null)
            {
                if (End(fence, heard) is { } end) fresh = heard.Skip(end + 1).ToList();
                else fence = null;
            }
            var tail = fresh.Skip(Math.Max(0, fresh.Count - TailWords)).ToList();
            if (tail.Count == 0 || BestMove(tail) is not { } next || next <= Position) return null;
            Position = next;
            return next;
        }
        finally { lastHeard = heard; }
    }

    /// <summary>Moves the cursor to index (clamped), forwards or backwards, and fences off the words heard before, so the rolling text does not pull it back.</summary>
    public void Reanchor(int index)
    {
        Position = Math.Min(Math.Max(index, 0), count);
        fence = lastHeard.Count == 0 ? null : lastHeard.Skip(Math.Max(0, lastHeard.Count - FenceLength)).ToList();
    }

    /// <summary>Normalises one word: lower case, accents and punctuation stripped, numbers unified ("15", "fifteen" and "Fifteen," all give "15").</summary>
    public static string Normalise(string word)
    {
        var lower = Fold(word);
        return Normalise(lower, Stripped(lower));
    }

    private sealed class Match
    {
        public int J0, J1, K0, K1, Score = 1, Run = 1, Ahead;
        public bool Linked;
    }

    private int? BestMove(List<string> tail)
    {
        var m = tail.Count;
        var lo = Math.Max(0, Position - WindowBehind);
        var hi = Math.Min(count, Position + WindowAhead);
        if (lo >= hi) return null;
        var matches = new List<Match>();
        void Add(int j0, int j1, int k0, int k1, bool content)
        {
            if (k1 >= hi) return;
            matches.Add(new Match { J0 = j0, J1 = j1, K0 = k0, K1 = k1, Ahead = content && k0 >= Position ? 1 : 0, Linked = k1 < Position });
        }
        for (var j = 0; j < m; j++)
        {
            if (ids.TryGetValue(tail[j], out var id))
            {
                foreach (var k in Indices(postings[id], lo, hi)) Add(j, j, k, spanEnd[k], isContent[k]);
                foreach (var k in Indices(joinedPostings[id], lo, hi)) { var next = spanEnd[k] + 1; Add(j, j, k, spanEnd[next], isContent[k] || isContent[next]); }
            }
            if (j + 1 < m && ids.TryGetValue(tail[j] + tail[j + 1], out var id2))
                foreach (var k in Indices(postings[id2], lo, hi)) Add(j, j + 1, k, spanEnd[k], isContent[k]);
        }
        if (matches.Count == 0) return null;

        for (var p = 0; p < matches.Count; p++)
        {
            var cur = matches[p];
            for (var q = p - 1; q >= 0 && matches[q].J0 >= cur.J0 - MaxTranscriptGap - 1; q--)
            {
                var prev = matches[q];
                var dj = cur.J0 - prev.J1; var dk = cur.K0 - prev.K1;
                if (dj >= 1 && dj <= MaxTranscriptGap && dk >= 1 && dk <= MaxScriptGap)
                {
                    var score = prev.Score + 1; var ahead = prev.Ahead + cur.Ahead;
                    if (score > cur.Score || (score == cur.Score && ahead > cur.Ahead)) { cur.Score = score; cur.Ahead = ahead; }
                    if (dj == 1 && dk == 1) cur.Run = Math.Max(cur.Run, prev.Run + 1);
                    if (prev.Linked) cur.Linked = true;
                }
            }
        }

        var stayFrom = new int[m + 1];
        foreach (var match in matches) if (match.K1 + 1 <= Position) stayFrom[match.J1] = Math.Max(stayFrom[match.J1], match.Score);
        for (var j = m - 1; j >= 0; j--) stayFrom[j] = Math.Max(stayFrom[j], stayFrom[j + 1]);

        (int Score, int Advance)? best = null;
        foreach (var match in matches)
        {
            var advance = match.K1 + 1 - Position;
            if (advance <= 0) continue;
            if (stayFrom[match.J1] >= match.Score) continue;
            var evidence = match.Ahead >= 1 || match.Linked;
            bool enough = advance > LongJump ? match.Run >= LongJumpMinRun && evidence
                : advance > SmallStep ? match.Run >= 2 && match.Score >= MediumMinMatches && evidence
                : match.Run >= 2;
            if (!enough) continue;
            if (best is { } b && (b.Score > match.Score || (b.Score == match.Score && b.Advance <= advance))) continue;
            best = (match.Score, advance);
        }
        return best is { } r ? Position + r.Advance : null;
    }

    private static IEnumerable<int> Indices(List<int> sorted, int from, int below)
    {
        if (from >= below || sorted.Count == 0) yield break;
        int a = 0, b = sorted.Count;
        while (a < b) { var mid = (a + b) / 2; if (sorted[mid] < from) a = mid + 1; else b = mid; }
        for (var e = a; e < sorted.Count && sorted[e] < below; e++) yield return sorted[e];
    }

    private static int? End(List<string> fence, List<string> heard)
    {
        for (var dropped = 0; dropped <= Math.Min(FenceRevisable, Math.Max(fence.Count - 2, 0)); dropped++)
            if (LastEnd(fence.Take(fence.Count - dropped).ToList(), heard) is { } e) return Math.Min(e + dropped, heard.Count - 1);
        return null;
    }

    private static int? LastEnd(List<string> needle, List<string> hay)
    {
        var n = needle.Count;
        if (n == 0 || n > hay.Count) return null;
        for (var start = hay.Count - n; start >= 0; start--)
        {
            var ok = true;
            for (var i = 0; i < n && ok; i++) ok = hay[start + i] == needle[i];
            if (ok) return start + n - 1;
        }
        return null;
    }

    internal static readonly HashSet<string> Fillers = new() { "um", "umm", "uh", "uhh", "uhm", "erm", "er", "ah", "ahh", "hmm", "hm", "mm", "mmm", "mhm" };

    internal static readonly HashSet<string> FunctionWords = new()
    {
        "a", "an", "the", "and", "or", "but", "so", "then", "if", "of", "to", "in", "on", "at", "by", "for", "from",
        "with", "as", "into", "about", "up", "out", "over", "than", "too", "very", "also", "just", "now", "well",
        "is", "it", "its", "was", "were", "be", "been", "being", "are", "am", "do", "does", "did", "have", "has", "had",
        "i", "im", "we", "you", "youre", "he", "she", "they", "me", "us", "him", "her", "them", "my", "our",
        "your", "their", "this", "that", "thats", "these", "those", "there", "theres", "here", "what", "which", "who",
        "when", "where", "how", "why", "not", "no", "yes", "all", "can", "will", "would", "could", "should", "lets",
        "dont", "like", "get", "got", "go", "going", "really", "okay", "ok", "right", "know", "think", "some", "any", "1",
    };

    /// <summary>The last words normalised words of a transcript, with fillers and bracketed tags removed.</summary>
    internal static List<string> TranscriptTail(string transcript, int words)
    {
        var text = transcript; var cut = false;
        if (transcript.Length > TailCharacters)
        {
            var start = transcript.Length - TailCharacters;
            cut = !char.IsWhiteSpace(transcript[start - 1]);
            text = transcript[start..];
        }
        var cleaned = new StringBuilder(text.Length); var depth = 0;
        foreach (var c in text)
        {
            switch (c)
            {
                case '[': case '(': case '<': case '{': depth++; cleaned.Append(' '); break;
                case ']': case ')': case '>': case '}': depth = Math.Max(0, depth - 1); cleaned.Append(' '); break;
                default: if (depth == 0) cleaned.Append(c); break;
            }
        }
        var raw = ScriptStats.Words(cleaned.ToString()).ToList();
        if (cut && raw.Count > 0 && text.Length > 0 && !char.IsWhiteSpace(text[0])) raw.RemoveAt(0);
        var tokens = Tokenise(raw).Where(t => t.Length > 0 && !Fillers.Contains(t)).ToList();
        return tokens.Skip(Math.Max(0, tokens.Count - words)).ToList();
    }

    internal static string[] Tokenise(IReadOnlyList<string> words) => TokeniseWithSpans(words).Tokens;

    internal static (string[] Tokens, int[] SpanEnd) TokeniseWithSpans(IReadOnlyList<string> words)
    {
        var lowered = words.Select(Fold).ToArray();
        var plain = lowered.Select(Stripped).ToArray();
        var output = new string[words.Count];
        var spans = Enumerable.Range(0, words.Count).ToArray();
        var i = 0;
        while (i < words.Count)
        {
            if (ParseNumber(plain, i) is { } number && number.Next - i >= 2)
            {
                output[i] = number.Value.ToString(CultureInfo.InvariantCulture);
                for (var k = i + 1; k < number.Next; k++) output[k] = "";
                for (var k = i; k < number.Next; k++) spans[k] = number.Next - 1;
                i = number.Next;
            }
            else { output[i] = Normalise(lowered[i], plain[i]); i++; }
        }
        return (output, spans);
    }

    private static string Normalise(string lower, string plain)
    {
        if (lower.Contains('-'))
        {
            var parts = lower.Split('-', StringSplitOptions.RemoveEmptyEntries).Select(Stripped).Where(p => p.Length > 0).ToArray();
            if (parts.Length > 1 && ParseNumber(parts, 0) is { } number && number.Next == parts.Length) return number.Value.ToString(CultureInfo.InvariantCulture);
        }
        if (ParseNumber(new[] { plain }, 0) is { } n) return n.Value.ToString(CultureInfo.InvariantCulture);
        return plain;
    }

    private static string Fold(string word)
    {
        var lower = word.ToLowerInvariant();
        if (lower.All(c => c < 0x80)) return lower;
        var d = lower.Normalize(NormalizationForm.FormD);
        var sb = new StringBuilder(d.Length);
        foreach (var c in d) if (CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark) sb.Append(c);
        return sb.ToString().Normalize(NormalizationForm.FormC);
    }

    private static string Stripped(string word)
    {
        if (word.All(c => (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))) return word;
        var sb = new StringBuilder(word.Length);
        foreach (var c in word) if (char.IsLetter(c) || char.IsNumber(c)) sb.Append(c);
        return sb.ToString();
    }

    private static readonly Dictionary<string, int> Units = new() { ["zero"] = 0, ["one"] = 1, ["two"] = 2, ["three"] = 3, ["four"] = 4, ["five"] = 5, ["six"] = 6, ["seven"] = 7, ["eight"] = 8, ["nine"] = 9 };
    private static readonly Dictionary<string, int> Teens = new() { ["ten"] = 10, ["eleven"] = 11, ["twelve"] = 12, ["thirteen"] = 13, ["fourteen"] = 14, ["fifteen"] = 15, ["sixteen"] = 16, ["seventeen"] = 17, ["eighteen"] = 18, ["nineteen"] = 19 };
    private static readonly Dictionary<string, int> Tens = new() { ["twenty"] = 20, ["thirty"] = 30, ["forty"] = 40, ["fifty"] = 50, ["sixty"] = 60, ["seventy"] = 70, ["eighty"] = 80, ["ninety"] = 90 };

    private readonly record struct Parsed(int Value, int Next);

    private static Parsed? ParseSmall(string[] w, int i)
    {
        if (i >= w.Length) return null;
        if (Tens.TryGetValue(w[i], out var t))
        {
            if (i + 1 < w.Length && Units.TryGetValue(w[i + 1], out var u) && u > 0) return new(t + u, i + 2);
            return new(t, i + 1);
        }
        if (Teens.TryGetValue(w[i], out var v) || Units.TryGetValue(w[i], out v)) return new(v, i + 1);
        return null;
    }

    private static Parsed? ParseGroup(string[] w, int i)
    {
        if (i >= w.Length) return null;
        int value, j;
        if (w[i] == "hundred") { value = 100; j = i + 1; }
        else if (ParseSmall(w, i) is { } small)
        {
            if (!(small.Next < w.Length && w[small.Next] == "hundred" && small.Value >= 1 && small.Value <= 9)) return small;
            value = small.Value * 100; j = small.Next + 1;
        }
        else return null;
        if (j < w.Length && w[j] == "and" && ParseSmall(w, j + 1) is { } rest) return new(value + rest.Value, rest.Next);
        if (ParseSmall(w, j) is { } rest2) return new(value + rest2.Value, rest2.Next);
        return new(value, j);
    }

    private static Parsed? ParseNumber(string[] w, int i)
    {
        if (i >= w.Length) return null;
        if (w[i] == "thousand") return new(1000, i + 1);
        if (ParseGroup(w, i) is not { } group) return null;
        if (!(group.Value >= 1 && group.Next < w.Length && w[group.Next] == "thousand")) return group;
        var value = group.Value * 1000; var j = group.Next + 1;
        if (j < w.Length && w[j] == "and" && ParseGroup(w, j + 1) is { } rest) return new(value + rest.Value, rest.Next);
        if (ParseGroup(w, j) is { } rest2) return new(value + rest2.Value, rest2.Next);
        return new(value, j);
    }
}
