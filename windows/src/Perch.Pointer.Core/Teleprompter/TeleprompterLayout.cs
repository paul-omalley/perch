using System.Globalization;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>Maps fractional spoken-word indices to vertical positions and back.</summary>
public sealed class ScrollLineMap
{
    public readonly record struct Line(int FirstWord, double Y);

    public IReadOnlyList<Line> Lines { get; }
    public int WordCount { get; }
    public double EndY { get; }

    public static readonly ScrollLineMap Empty = new(Array.Empty<double>(), 0);

    public ScrollLineMap(IReadOnlyList<double> wordYs, double endY)
    {
        var lines = new List<Line>();
        var last = double.NegativeInfinity;
        for (var i = 0; i < wordYs.Count; i++)
        {
            var raw = wordYs[i];
            var y = double.IsFinite(raw) ? Math.Max(raw, last) : last;
            if (!double.IsFinite(y)) continue;
            if (lines.Count == 0 || y > last + 0.5)
                lines.Add(new Line(i, y));
            last = Math.Max(last, y);
        }
        Lines = lines;
        WordCount = lines.Count == 0 ? 0 : wordYs.Count;
        var lastY = lines.Count > 0 ? lines[^1].Y : 0;
        EndY = double.IsFinite(endY) ? Math.Max(endY, lastY) : lastY;
    }

    public double YAt(double position)
    {
        if (Lines.Count == 0) return 0;
        var p = double.IsNaN(position) ? 0 : Math.Clamp(position, 0, WordCount);
        var i = LineIndex(p);
        var startWord = (double)Lines[i].FirstWord;
        var startY = Lines[i].Y;
        var (endWord, endHeight) = i + 1 < Lines.Count ? ((double)Lines[i + 1].FirstWord, Lines[i + 1].Y) : ((double)WordCount, EndY);
        if (p <= startWord || endWord <= startWord) return i == 0 ? Math.Min(startY, Lines[0].Y) : startY;
        return startY + (p - startWord) / (endWord - startWord) * (endHeight - startY);
    }

    public double PositionAtY(double y)
    {
        if (Lines.Count == 0 || double.IsNaN(y)) return 0;
        if (y <= Lines[0].Y) return Lines[0].FirstWord;
        if (y >= EndY) return WordCount;
        int lo = 0, hi = Lines.Count - 1;
        while (lo < hi)
        {
            var mid = (lo + hi + 1) / 2;
            if (Lines[mid].Y <= y) lo = mid; else hi = mid - 1;
        }
        var startWord = (double)Lines[lo].FirstWord;
        var startY = Lines[lo].Y;
        var (endWord, endHeight) = lo + 1 < Lines.Count ? ((double)Lines[lo + 1].FirstWord, Lines[lo + 1].Y) : ((double)WordCount, EndY);
        return endHeight <= startY ? startWord : startWord + (y - startY) / (endHeight - startY) * (endWord - startWord);
    }

    private int LineIndex(double p)
    {
        int lo = 0, hi = Lines.Count - 1;
        while (lo < hi)
        {
            var mid = (lo + hi + 1) / 2;
            if (Lines[mid].FirstWord <= p) lo = mid; else hi = mid - 1;
        }
        return lo;
    }
}

public static class ScriptNavigation
{
    public sealed record Section(string Title, int Level, int Word);

    private static readonly HashSet<char> Closers = new() { '"', '\'', ')', ']', '\u201D', '\u2019' };

    public static List<int> SentenceStarts(IEnumerable<ScriptBlock> blocks)
    {
        var starts = new List<int>();
        var index = 0;
        foreach (var block in blocks)
        {
            if (block is not ScriptBlock.Spoken s) continue;
            var words = ScriptStats.SplitWords(s.Text);
            for (var i = 0; i < words.Count; i++)
            {
                if (i == 0 || EndsSentence(words[i - 1])) starts.Add(index);
                index++;
            }
        }
        return starts;
    }

    public static List<int> ParagraphStarts(IEnumerable<ScriptBlock> blocks)
    {
        var starts = new List<int>();
        var index = 0;
        foreach (var block in blocks)
        {
            if (block is not ScriptBlock.Spoken s) continue;
            var count = ScriptStats.CountWords(s.Text);
            if (count > 0) starts.Add(index);
            index += count;
        }
        return starts;
    }

    public static List<Section> Sections(IEnumerable<ScriptBlock> blocks)
    {
        var sections = new List<Section>();
        var index = 0;
        foreach (var block in blocks)
        {
            switch (block)
            {
                case ScriptBlock.Heading h: sections.Add(new Section(h.Text, h.Level, index)); break;
                case ScriptBlock.Spoken s: index += ScriptStats.CountWords(s.Text); break;
            }
        }
        return sections;
    }

    public static double Target(double position, IReadOnlyList<int> stops, int steps, int wordCount)
    {
        var p = double.IsNaN(position) ? 0 : Math.Clamp(position, 0, Math.Max(wordCount, 0));
        if (steps == 0) return double.IsFinite(position) ? p : 0;
        var n = steps == int.MinValue ? int.MaxValue : Math.Abs(steps);
        if (steps > 0)
        {
            var k = -1;
            for (var i = 0; i < stops.Count; i++)
                if (stops[i] > p + 0.01) { k = i; break; }
            if (k < 0) return p;
            var idx = n - 1 >= stops.Count - k ? stops.Count - 1 : k + n - 1;
            return stops[idx];
        }
        var back = -1;
        for (var i = stops.Count - 1; i >= 0; i--)
            if (stops[i] <= p - 1) { back = i; break; }
        if (back < 0) return 0;
        return stops[n - 1 > back ? 0 : back - (n - 1)];
    }

    private static bool EndsSentence(string word)
    {
        var end = word.Length;
        while (end > 0 && Closers.Contains(word[end - 1])) end--;
        if (end == 0) return false;
        var c = word[end - 1];
        return c is '.' or '!' or '?' or '\u2026';
    }
}

public static class TeleprompterCountdown
{
    public const double Seconds = 3.0;

    public static int? Value(double elapsed)
    {
        if (double.IsNaN(elapsed)) return null;
        var t = Math.Max(elapsed, 0);
        if (t >= Seconds) return null;
        return (int)Seconds - (int)t;
    }
}

public static class FrameClock
{
    public const double MaxDelta = 0.25;

    public static double Delta(double? previous, double now)
    {
        if (previous is not { } p || !double.IsFinite(p) || !double.IsFinite(now)) return 0;
        var d = now - p;
        return double.IsFinite(d) && d > 0 ? Math.Min(d, MaxDelta) : 0;
    }
}

public readonly struct TeleprompterProgress : IEquatable<TeleprompterProgress>
{
    public double Fraction { get; }
    public double Elapsed { get; }
    public double Remaining { get; }

    public TeleprompterProgress(double position, int wordCount, double totalSeconds)
    {
        if (wordCount <= 0 || !double.IsFinite(position) || !double.IsFinite(totalSeconds) || totalSeconds <= 0)
        {
            Fraction = wordCount > 0 && double.IsFinite(position) ? Math.Clamp(position / wordCount, 0, 1) : 0;
            Elapsed = 0;
            Remaining = 0;
            return;
        }
        Fraction = Math.Clamp(position / wordCount, 0, 1);
        Elapsed = Fraction * totalSeconds;
        Remaining = totalSeconds - Elapsed;
    }

    public static double TotalSeconds(int wordCount, int wpm) =>
        wordCount > 0 && wpm > 0 ? wordCount / (double)wpm * 60.0 : 0.0;

    public static string Clock(double seconds)
    {
        if (!double.IsFinite(seconds) || seconds <= 0) return "0:00";
        var total = (int)Math.Round(Math.Min(seconds, 359_999));
        int h = total / 3600, m = (total % 3600) / 60, s = total % 60;
        return h > 0
            ? string.Format(CultureInfo.InvariantCulture, "{0}:{1:00}:{2:00}", h, m, s)
            : string.Format(CultureInfo.InvariantCulture, "{0}:{1:00}", m, s);
    }

    public bool Equals(TeleprompterProgress other) => Fraction == other.Fraction && Elapsed == other.Elapsed && Remaining == other.Remaining;
    public override bool Equals(object? obj) => obj is TeleprompterProgress p && Equals(p);
    public override int GetHashCode() => HashCode.Combine(Fraction, Elapsed, Remaining);
}

public struct PositionSaveDebounce
{
    public double Interval { get; set; }
    public double SavedPosition { get; private set; }
    public double SavedAt { get; private set; }

    public PositionSaveDebounce(double savedPosition, double atTime, double interval = 5.0)
    {
        Interval = interval;
        SavedPosition = savedPosition;
        SavedAt = atTime;
    }

    public bool ShouldSave(double position, double now)
    {
        if (!double.IsFinite(position) || !double.IsFinite(now) || Math.Abs(position - SavedPosition) <= 0.01 || now - SavedAt < Interval)
            return false;
        MarkSaved(position, now);
        return true;
    }

    public void MarkSaved(double position, double now)
    {
        if (double.IsFinite(position)) SavedPosition = position;
        if (double.IsFinite(now)) SavedAt = now;
    }
}

public static class TeleprompterBlocks
{
    public static (string? Title, List<ScriptBlock> Blocks) Blocks(string raw, bool useRaw, CleanerOptions options)
    {
        if (!useRaw)
        {
            var r = ScriptCleaner.Clean(raw, options);
            return (r.Title, r.Blocks.ToList());
        }
        var blocks = new List<ScriptBlock>();
        var paragraph = new List<string>();
        void Flush()
        {
            if (paragraph.Count > 0)
            {
                blocks.Add(new ScriptBlock.Spoken(string.Join(" ", paragraph)));
                paragraph.Clear();
            }
        }
        var text = raw.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
        foreach (var line in text.Split('\n'))
        {
            var words = ScriptStats.SplitWords(line);
            if (words.Count == 0) Flush();
            else paragraph.AddRange(words);
        }
        Flush();
        return (null, blocks);
    }
}
