using System.Globalization;
using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// Matches rolling speech transcripts against script words near the cursor and advances the cursor forward.
/// Never moves backwards on its own; <see cref="Reanchor"/> is the only way back.
/// </summary>
public sealed class ScriptAligner
{
    public const int WindowBehind = 40;
    public const int WindowAhead = 120;
    public const int TailWords = 12;
    public const int TailCharacters = 800;
    public const int MaxTranscriptGap = 3;
    public const int MaxScriptGap = 4;
    public const int SmallStep = 4;
    public const int LongJump = 12;
    public const int MediumMinMatches = 3;
    public const int LongJumpMinRun = 4;
    public const int FenceLength = 4;
    public const int FenceRevisable = 2;

    public int Position { get; private set; }
    public bool IsFenced => fence != null;

    private readonly int count;
    private readonly int[] spanEnd;
    private readonly bool[] isContent;
    private readonly Dictionary<string, int> ids = new(StringComparer.Ordinal);
    private readonly List<List<int>> postings = new();
    private readonly List<List<int>> joinedPostings = new();
    private List<string> lastHeard = new();
    private List<string>? fence;

    public ScriptAligner(IReadOnlyList<string> scriptWords, int startIndex = 0)
    {
        var (tokens, spans) = TokeniseWithSpans(scriptWords);
        spanEnd = spans;
        count = tokens.Length;
        isContent = new bool[count];

        int Intern(string token)
        {
            if (ids.TryGetValue(token, out var existing)) return existing;
            var id = postings.Count;
            ids[token] = id;
            postings.Add(new List<int>());
            joinedPostings.Add(new List<int>());
            return id;
        }

        for (var k = 0; k < count; k++)
        {
            if (tokens[k].Length > 0) postings[Intern(tokens[k])].Add(k);
            isContent[k] = tokens[k].Length > 0 && !FunctionWords.Contains(tokens[k]);
        }
        for (var k = 0; k < count; k++)
        {
            if (tokens[k].Length == 0) continue;
            var next = spanEnd[k] + 1;
            if (next < count && tokens[next].Length > 0)
                joinedPostings[Intern(tokens[k] + tokens[next])].Add(k);
        }
        Position = Math.Clamp(startIndex, 0, count);
    }

    public int? Hear(string transcript)
    {
        var heard = TranscriptTail(transcript, TailWords + FenceLength);
        if (heard.Count == 0) return null;
        try
        {
            if (count == 0) return null;
            var freshStart = 0;
            if (fence != null)
            {
                if (EndOfFence(fence, heard) is { } end)
                    freshStart = end + 1;
                else
                    fence = null;
            }
            var freshCount = heard.Count - freshStart;
            if (freshCount <= 0) return null;
            var tailStart = freshStart + Math.Max(0, freshCount - TailWords);
            var tail = heard.GetRange(tailStart, heard.Count - tailStart);
            if (tail.Count == 0 || BestMove(tail) is not { } next || next <= Position) return null;
            Position = next;
            return next;
        }
        finally
        {
            lastHeard = heard;
        }
    }

    public void Reanchor(int index)
    {
        Position = Math.Clamp(index, 0, count);
        fence = lastHeard.Count == 0
            ? null
            : lastHeard.GetRange(Math.Max(0, lastHeard.Count - FenceLength), Math.Min(FenceLength, lastHeard.Count));
    }

    public static string Normalise(string word)
    {
        var lower = Fold(word);
        return Normalise(lower, Stripped(lower));
    }

    private struct Match
    {
        public int J0, J1, K0, K1;
        public int Score, Run, Ahead;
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
            matches.Add(new Match
            {
                J0 = j0, J1 = j1, K0 = k0, K1 = k1,
                Score = 1, Run = 1,
                Ahead = content && k0 >= Position ? 1 : 0,
                Linked = k1 < Position,
            });
        }

        for (var j = 0; j < m; j++)
        {
            if (ids.TryGetValue(tail[j], out var id))
            {
                foreach (var k in IndicesInRange(postings[id], lo, hi))
                    Add(j, j, k, spanEnd[k], isContent[k]);
                foreach (var k in IndicesInRange(joinedPostings[id], lo, hi))
                {
                    var next = spanEnd[k] + 1;
                    Add(j, j, k, spanEnd[next], isContent[k] || isContent[next]);
                }
            }
            if (j + 1 < m && ids.TryGetValue(tail[j] + tail[j + 1], out var pairId))
            {
                foreach (var k in IndicesInRange(postings[pairId], lo, hi))
                    Add(j, j + 1, k, spanEnd[k], isContent[k]);
            }
        }
        if (matches.Count == 0) return null;

        for (var p = 0; p < matches.Count; p++)
        {
            var cur = matches[p];
            var q = p - 1;
            while (q >= 0 && matches[q].J0 >= cur.J0 - MaxTranscriptGap - 1)
            {
                var prev = matches[q];
                var dj = cur.J0 - prev.J1;
                var dk = cur.K0 - prev.K1;
                if (dj is >= 1 and <= MaxTranscriptGap && dk is >= 1 and <= MaxScriptGap)
                {
                    var score = prev.Score + 1;
                    var ahead = prev.Ahead + (isContent[cur.K0] && cur.K0 >= Position ? 1 : 0);
                    if (score > cur.Score || (score == cur.Score && ahead > cur.Ahead))
                    {
                        cur.Score = score;
                        cur.Ahead = ahead;
                    }
                    if (dj == 1 && dk == 1) cur.Run = Math.Max(cur.Run, prev.Run + 1);
                    if (prev.Linked) cur.Linked = true;
                }
                q--;
            }
            matches[p] = cur;
        }

        var stayFrom = new int[m + 1];
        foreach (var match in matches)
            if (match.K1 + 1 <= Position)
                stayFrom[match.J1] = Math.Max(stayFrom[match.J1], match.Score);
        for (var j = m - 1; j >= 0; j--)
            stayFrom[j] = Math.Max(stayFrom[j], stayFrom[j + 1]);

        (int Score, int Advance)? best = null;
        foreach (var match in matches)
        {
            var advance = match.K1 + 1 - Position;
            if (advance <= 0) continue;
            if (stayFrom[match.J1] >= match.Score) continue;
            var evidence = match.Ahead >= 1 || match.Linked;
            bool enough;
            if (advance > LongJump) enough = match.Run >= LongJumpMinRun && evidence;
            else if (advance > SmallStep) enough = match.Run >= 2 && match.Score >= MediumMinMatches && evidence;
            else enough = match.Run >= 2;
            if (!enough) continue;
            if (best is { } b && (b.Score > match.Score || (b.Score == match.Score && b.Advance <= advance))) continue;
            best = (match.Score, advance);
        }
        return best is { } winner ? Position + winner.Advance : null;
    }

    private static IEnumerable<int> IndicesInRange(List<int> sorted, int from, int below)
    {
        if (from >= below || sorted.Count == 0) yield break;
        int a = 0, b = sorted.Count;
        while (a < b)
        {
            var mid = (a + b) / 2;
            if (sorted[mid] < from) a = mid + 1; else b = mid;
        }
        for (var i = a; i < sorted.Count && sorted[i] < below; i++)
            yield return sorted[i];
    }

    private static int? EndOfFence(List<string> fence, List<string> heard)
    {
        var maxDrop = Math.Min(FenceRevisable, Math.Max(fence.Count - 2, 0));
        for (var dropped = 0; dropped <= maxDrop; dropped++)
        {
            var len = fence.Count - dropped;
            if (LastEnd(fence, len, heard) is { } e)
                return Math.Min(e + dropped, heard.Count - 1);
        }
        return null;
    }

    private static int? LastEnd(List<string> needle, int needleLen, List<string> hay)
    {
        if (needleLen <= 0 || needleLen > hay.Count) return null;
        for (var start = hay.Count - needleLen; start >= 0; start--)
        {
            var match = true;
            for (var k = 0; k < needleLen; k++)
                if (hay[start + k] != needle[k]) { match = false; break; }
            if (match) return start + needleLen - 1;
        }
        return null;
    }

    internal static readonly HashSet<string> Fillers = new(StringComparer.Ordinal)
    {
        "um", "umm", "uh", "uhh", "uhm", "erm", "er", "ah", "ahh", "hmm", "hm", "mm", "mmm", "mhm",
    };

    internal static readonly HashSet<string> FunctionWords = new(StringComparer.Ordinal)
    {
        "a", "an", "the", "and", "or", "but", "so", "then", "if", "of", "to", "in", "on", "at", "by", "for", "from",
        "with", "as", "into", "about", "up", "out", "over", "than", "too", "very", "also", "just", "now", "well",
        "is", "it", "its", "was", "were", "be", "been", "being", "are", "am", "do", "does", "did", "have", "has", "had",
        "i", "im", "we", "you", "youre", "he", "she", "they", "me", "us", "him", "her", "them", "my", "our",
        "your", "their", "this", "that", "thats", "these", "those", "there", "theres", "here", "what", "which", "who",
        "when", "where", "how", "why", "not", "no", "yes", "all", "can", "will", "would", "could", "should", "lets",
        "dont", "like", "get", "got", "go", "going", "really", "okay", "ok", "right", "know", "think", "some", "any", "1",
    };

    internal static List<string> TranscriptTail(string transcript, int words)
    {
        var start = Math.Max(0, transcript.Length - TailCharacters);
        var cut = start > 0 && !char.IsWhiteSpace(transcript[start - 1]);
        var text = transcript.AsSpan(start);
        var sb = new StringBuilder(text.Length);
        var depth = 0;
        foreach (var c in text)
        {
            switch (c)
            {
                case '[' or '(' or '<' or '{': depth++; sb.Append(' '); break;
                case ']' or ')' or '>' or '}': depth = Math.Max(0, depth - 1); sb.Append(' '); break;
                default: if (depth == 0) sb.Append(c); break;
            }
        }
        var raw = ScriptStats.SplitWords(sb.ToString());
        if (cut && raw.Count > 0 && (text.Length == 0 || !char.IsWhiteSpace(text[0])))
            raw.RemoveAt(0);
        var tokens = TokeniseWithSpans(raw).Tokens.Where(t => t.Length > 0 && !Fillers.Contains(t)).ToList();
        return tokens.Count <= words ? tokens : tokens.GetRange(tokens.Count - words, words);
    }

    public static (string[] Tokens, int[] SpanEnd) TokeniseWithSpans(IReadOnlyList<string> words)
    {
        var lowered = new string[words.Count];
        var plain = new string[words.Count];
        var outTokens = new string[words.Count];
        var spanEnd = new int[words.Count];
        for (var i = 0; i < words.Count; i++)
        {
            lowered[i] = Fold(words[i]);
            plain[i] = Stripped(lowered[i]);
            outTokens[i] = "";
            spanEnd[i] = i;
        }
        var idx = 0;
        while (idx < words.Count)
        {
            if (ParseNumber(plain, idx) is { } num && num.Next - idx >= 2)
            {
                outTokens[idx] = num.Value.ToString(CultureInfo.InvariantCulture);
                for (var k = idx; k < num.Next; k++) spanEnd[k] = num.Next - 1;
                idx = num.Next;
            }
            else
            {
                outTokens[idx] = Normalise(lowered[idx], plain[idx]);
                idx++;
            }
        }
        return (outTokens, spanEnd);
    }

    private static string Normalise(string lower, string plain)
    {
        if (lower.Contains('-'))
        {
            var parts = lower.Split('-').Select(Stripped).Where(p => p.Length > 0).ToArray();
            if (parts.Length > 1 && ParseNumber(parts, 0) is { } num && num.Next == parts.Length)
                return num.Value.ToString(CultureInfo.InvariantCulture);
        }
        if (ParseNumber(new[] { plain }, 0) is { } single)
            return single.Value.ToString(CultureInfo.InvariantCulture);
        return plain;
    }

    private static string Fold(string word)
    {
        var lower = word.ToLowerInvariant();
        var ascii = true;
        foreach (var ch in lower) if (ch >= 0x80) { ascii = false; break; }
        if (ascii) return lower;
        var norm = lower.Normalize(NormalizationForm.FormD);
        var sb = new StringBuilder(norm.Length);
        foreach (var ch in norm)
            if (CharUnicodeInfo.GetUnicodeCategory(ch) != UnicodeCategory.NonSpacingMark)
                sb.Append(ch);
        return sb.ToString();
    }

    private static string Stripped(string word)
    {
        var sb = new StringBuilder(word.Length);
        foreach (var ch in word)
            if (char.IsLetterOrDigit(ch)) sb.Append(ch);
        return sb.ToString();
    }

    private static readonly Dictionary<string, int> Units = new(StringComparer.Ordinal)
    {
        ["zero"] = 0, ["one"] = 1, ["two"] = 2, ["three"] = 3, ["four"] = 4, ["five"] = 5, ["six"] = 6, ["seven"] = 7, ["eight"] = 8, ["nine"] = 9,
    };
    private static readonly Dictionary<string, int> Teens = new(StringComparer.Ordinal)
    {
        ["ten"] = 10, ["eleven"] = 11, ["twelve"] = 12, ["thirteen"] = 13, ["fourteen"] = 14, ["fifteen"] = 15, ["sixteen"] = 16,
        ["seventeen"] = 17, ["eighteen"] = 18, ["nineteen"] = 19,
    };
    private static readonly Dictionary<string, int> Tens = new(StringComparer.Ordinal)
    {
        ["twenty"] = 20, ["thirty"] = 30, ["forty"] = 40, ["fifty"] = 50, ["sixty"] = 60, ["seventy"] = 70, ["eighty"] = 80, ["ninety"] = 90,
    };

    private static (int Value, int Next)? ParseSmall(IReadOnlyList<string> w, int i)
    {
        if (i >= w.Count) return null;
        if (Tens.TryGetValue(w[i], out var t))
        {
            if (i + 1 < w.Count && Units.TryGetValue(w[i + 1], out var u) && u > 0) return (t + u, i + 2);
            return (t, i + 1);
        }
        if (Teens.TryGetValue(w[i], out var tn)) return (tn, i + 1);
        if (Units.TryGetValue(w[i], out var un)) return (un, i + 1);
        return null;
    }

    private static (int Value, int Next)? ParseGroup(IReadOnlyList<string> w, int i)
    {
        if (i >= w.Count) return null;
        int value, j;
        if (w[i] == "hundred") { value = 100; j = i + 1; }
        else if (ParseSmall(w, i) is { } small)
        {
            if (small.Next >= w.Count || w[small.Next] != "hundred" || small.Value is < 1 or > 9) return small;
            value = small.Value * 100;
            j = small.Next + 1;
        }
        else return null;
        if (j < w.Count && w[j] == "and" && ParseSmall(w, j + 1) is { } r1) return (value + r1.Value, r1.Next);
        if (ParseSmall(w, j) is { } r2) return (value + r2.Value, r2.Next);
        return (value, j);
    }

    private static (int Value, int Next)? ParseNumber(IReadOnlyList<string> w, int i)
    {
        if (i >= w.Count) return null;
        if (w[i] == "thousand") return (1000, i + 1);
        if (ParseGroup(w, i) is not { } group) return null;
        if (group.Value < 1 || group.Next >= w.Count || w[group.Next] != "thousand") return group;
        var value = group.Value * 1000;
        var j = group.Next + 1;
        if (j < w.Count && w[j] == "and" && ParseGroup(w, j + 1) is { } r1) return (value + r1.Value, r1.Next);
        if (ParseGroup(w, j) is { } r2) return (value + r2.Value, r2.Next);
        return (value, j);
    }
}
