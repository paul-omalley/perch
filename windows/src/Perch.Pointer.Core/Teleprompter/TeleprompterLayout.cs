using System.Globalization;

namespace Perch.Pointer.Core.Teleprompter;

// Teleprompter window maths with no UI (a port of TeleprompterLayout.swift): the map from a reading position (a fractional spoken-word index) to a
// height in the laid-out script and back, sentence and section stops, the 3-2-1 count in, the frame clock, progress and time, how often the position
// is saved, and the blocks a stored script shows.

/// <summary>
/// Where each spoken word sits vertically in the laid-out script, collapsed to one entry per line. The height for a position runs smoothly from one
/// line's first word to the next line's first word, so a steady pace scrolls at a steady speed.
/// </summary>
public sealed class ScrollLineMap
{
    public readonly record struct Line(int FirstWord, double Y);

    public IReadOnlyList<Line> Lines { get; }
    public int WordCount { get; }
    /// <summary>The height the position reaches at the very end of the script (just past the last line).</summary>
    public double EndY { get; }

    public static readonly ScrollLineMap Empty = new(Array.Empty<double>(), 0);

    /// <summary>wordYs[i] is the height of word i's line. Heights should never go down; one that does (or is not a number) is held at the line above.</summary>
    public ScrollLineMap(IReadOnlyList<double> wordYs, double endY)
    {
        var lines = new List<Line>();
        var last = double.NegativeInfinity;
        for (var i = 0; i < wordYs.Count; i++)
        {
            var raw = wordYs[i];
            var y = double.IsFinite(raw) ? Math.Max(raw, last) : last;
            if (!double.IsFinite(y)) continue;
            if (lines.Count == 0 || y > last + 0.5) lines.Add(new Line(i, y));
            last = Math.Max(last, y);
        }
        Lines = lines;
        WordCount = lines.Count == 0 ? 0 : wordYs.Count;
        var lastY = lines.Count > 0 ? lines[^1].Y : 0;
        EndY = double.IsFinite(endY) ? Math.Max(endY, lastY) : lastY;
    }

    /// <summary>The height for a position (clamped to the script; NaN is the top).</summary>
    public double YAt(double position)
    {
        if (Lines.Count == 0) return 0;
        var first = Lines[0];
        var p = double.IsNaN(position) ? 0 : Math.Min(Math.Max(position, 0), WordCount);
        var i = LineIndex(p);
        double startWord = Lines[i].FirstWord, startY = Lines[i].Y;
        var (endWord, endHeight) = i + 1 < Lines.Count ? ((double)Lines[i + 1].FirstWord, Lines[i + 1].Y) : ((double)WordCount, EndY);
        if (!(p > startWord) || !(endWord > startWord)) return i == 0 ? Math.Min(startY, first.Y) : startY;
        return startY + (p - startWord) / (endWord - startWord) * (endHeight - startY);
    }

    /// <summary>The position whose height is y (the inverse of YAt), clamped to the script.</summary>
    public double PositionAtY(double y)
    {
        if (Lines.Count == 0 || double.IsNaN(y)) return 0;
        var first = Lines[0];
        if (y <= first.Y) return first.FirstWord;
        if (y >= EndY) return WordCount;
        int lo = 0, hi = Lines.Count - 1;
        while (lo < hi) { var mid = (lo + hi + 1) / 2; if (Lines[mid].Y <= y) lo = mid; else hi = mid - 1; }
        double startWord = Lines[lo].FirstWord, startY = Lines[lo].Y;
        var (endWord, endHeight) = lo + 1 < Lines.Count ? ((double)Lines[lo + 1].FirstWord, Lines[lo + 1].Y) : ((double)WordCount, EndY);
        if (!(endHeight > startY)) return startWord;
        return startWord + (y - startY) / (endHeight - startY) * (endWord - startWord);
    }

    private int LineIndex(double p)
    {
        int lo = 0, hi = Lines.Count - 1;
        while (lo < hi) { var mid = (lo + hi + 1) / 2; if (Lines[mid].FirstWord <= p) lo = mid; else hi = mid - 1; }
        return lo;
    }
}

/// <summary>Stops for the "back a sentence" and "next section" keys, as spoken-word indices.</summary>
public static class ScriptNavigation
{
    public sealed record Section(string Title, int Level, int Word);

    /// <summary>The first word of each spoken block, and each word that follows one ending in . ! ? or … (closing quotes and brackets allowed).</summary>
    public static List<int> SentenceStarts(IEnumerable<ScriptBlock> blocks)
    {
        var starts = new List<int>(); var index = 0;
        foreach (var b in blocks)
        {
            if (!b.IsSpoken) continue;
            var words = ScriptStats.Words(b.Text);
            for (var i = 0; i < words.Length; i++)
            {
                if (i == 0 || EndsSentence(words[i - 1])) starts.Add(index);
                index++;
            }
        }
        return starts;
    }

    /// <summary>The first word of each spoken block (a paragraph).</summary>
    public static List<int> ParagraphStarts(IEnumerable<ScriptBlock> blocks)
    {
        var starts = new List<int>(); var index = 0;
        foreach (var b in blocks)
        {
            if (!b.IsSpoken) continue;
            var count = ScriptStats.Words(b.Text).Length;
            if (count > 0) starts.Add(index);
            index += count;
        }
        return starts;
    }

    /// <summary>Each heading, with the spoken word it leads to.</summary>
    public static List<Section> Sections(IEnumerable<ScriptBlock> blocks)
    {
        var sections = new List<Section>(); var index = 0;
        foreach (var b in blocks)
        {
            if (b.Kind == ScriptBlockKind.Heading) sections.Add(new Section(b.Text, b.Level, index));
            else if (b.IsSpoken) index += ScriptStats.Words(b.Text).Length;
        }
        return sections;
    }

    /// <summary>
    /// Where a jump of <paramref name="steps"/> stops lands from <paramref name="position"/>. Forward goes to the next stop after the position (staying put
    /// when there is none). Back goes to the start of the current stop when at least one word into it, otherwise to the one before (the top when none).
    /// </summary>
    public static double Target(double position, IReadOnlyList<int> stops, int steps, int wordCount)
    {
        var p = double.IsNaN(position) ? 0 : Math.Min(Math.Max(position, 0), Math.Max(wordCount, 0));
        if (steps == 0) return double.IsFinite(position) ? p : 0;
        var n = steps == int.MinValue ? int.MaxValue : Math.Abs(steps);
        if (steps > 0)
        {
            var k = -1;
            for (var x = 0; x < stops.Count; x++) if (stops[x] > p + 0.01) { k = x; break; }
            if (k < 0) return p;
            var i = n - 1 >= stops.Count - k ? stops.Count - 1 : k + n - 1;
            return stops[i];
        }
        var last = -1;
        for (var x = stops.Count - 1; x >= 0; x--) if (stops[x] <= p - 1) { last = x; break; }
        if (last < 0) return 0;
        return stops[n - 1 > last ? 0 : last - (n - 1)];
    }

    private static bool EndsSentence(string word)
    {
        var w = word.TrimEnd('"', '\'', ')', ']', '\u201D', '\u2019');
        if (w.Length == 0) return false;
        var c = w[^1];
        return c is '.' or '!' or '?' or '\u2026';
    }
}

/// <summary>The 3-2-1 count in before a script starts moving.</summary>
public static class TeleprompterCountdown
{
    public const double Seconds = 3;

    /// <summary>The number to show elapsed seconds into the count (3, 2, 1), or null once it is over.</summary>
    public static int? Value(double elapsed)
    {
        if (double.IsNaN(elapsed)) return null;
        var t = Math.Max(elapsed, 0);
        if (t >= Seconds) return null;
        return (int)Seconds - (int)t;
    }
}

/// <summary>The time between two display frames, safe to feed to the pace maths.</summary>
public static class FrameClock
{
    public const double MaxDelta = 0.25;

    public static double Delta(double? previous, double now)
    {
        if (previous is not { } prev || !double.IsFinite(prev) || !double.IsFinite(now)) return 0;
        var d = now - prev;
        if (!double.IsFinite(d) || d <= 0) return 0;
        return Math.Min(d, MaxDelta);
    }
}

/// <summary>How far through the script the reader is, in a fraction and in time at the current pace.</summary>
public readonly record struct TeleprompterProgress(double Fraction, double Elapsed, double Remaining)
{
    public static TeleprompterProgress Of(double position, int wordCount, double totalSeconds)
    {
        if (wordCount <= 0 || !double.IsFinite(position) || !double.IsFinite(totalSeconds) || totalSeconds <= 0)
        {
            var f = wordCount > 0 && double.IsFinite(position) ? Math.Min(Math.Max(position / wordCount, 0), 1) : 0;
            return new(f, 0, 0);
        }
        var fraction = Math.Min(Math.Max(position / wordCount, 0), 1);
        var elapsed = fraction * totalSeconds;
        return new(fraction, elapsed, totalSeconds - elapsed);
    }

    public static double TotalSeconds(int wordCount, int wpm) => wordCount <= 0 || wpm <= 0 ? 0 : (double)wordCount / wpm * 60;

    /// <summary>"m:ss", or "h:mm:ss" from an hour, rounded to the second. Anything negative or not a number is "0:00".</summary>
    public static string Clock(double seconds)
    {
        if (!double.IsFinite(seconds) || seconds <= 0) return "0:00";
        var total = (int)Math.Round(Math.Min(seconds, 359_999), MidpointRounding.AwayFromZero);
        int h = total / 3600, m = total % 3600 / 60, s = total % 60;
        return h > 0 ? string.Format(CultureInfo.InvariantCulture, "{0}:{1:00}:{2:00}", h, m, s) : string.Format(CultureInfo.InvariantCulture, "{0}:{1:00}", m, s);
    }
}

/// <summary>How often the reading position is written back while it moves: at most once per Interval seconds, and only when it changed.</summary>
public sealed class PositionSaveDebounce
{
    public double Interval { get; set; } = 5;
    public double SavedPosition { get; private set; }
    public double SavedAt { get; private set; }

    public PositionSaveDebounce(double position, double time) { SavedPosition = position; SavedAt = time; }

    public bool ShouldSave(double position, double now)
    {
        if (!double.IsFinite(position) || !double.IsFinite(now) || Math.Abs(position - SavedPosition) <= 0.01 || now - SavedAt < Interval) return false;
        MarkSaved(position, now);
        return true;
    }

    public void MarkSaved(double position, double now)
    {
        if (double.IsFinite(position)) SavedPosition = position;
        if (double.IsFinite(now)) SavedAt = now;
    }
}

/// <summary>The blocks a stored script shows: the cleaner's, or with "Use raw text" every paragraph as it is (whitespace collapsed, nothing removed).</summary>
public static class TeleprompterBlocks
{
    public static (string? Title, IReadOnlyList<ScriptBlock> Blocks) Blocks(string raw, bool useRaw, CleanerOptions options)
    {
        if (!useRaw)
        {
            var r = ScriptCleaner.Clean(raw, options);
            return (r.Title, r.Blocks);
        }
        var blocks = new List<ScriptBlock>(); var paragraph = new List<string>();
        void Flush() { if (paragraph.Count > 0) blocks.Add(ScriptBlock.Spoken(string.Join(" ", paragraph))); paragraph.Clear(); }
        var text = raw.Replace("\r\n", "\n").Replace('\r', '\n');
        foreach (var line in text.Split('\n'))
        {
            var words = ScriptStats.Words(line);
            if (words.Length == 0) Flush(); else paragraph.AddRange(words);
        }
        Flush();
        return (null, blocks);
    }
}
