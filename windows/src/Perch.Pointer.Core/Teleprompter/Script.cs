namespace Perch.Pointer.Core.Teleprompter;

/// <summary>One piece of a cleaned script. Headings are section markers, Spoken is read aloud, Direction is a stage direction.</summary>
public abstract record ScriptBlock
{
    public sealed record Heading(int Level, string Text) : ScriptBlock;
    public sealed record Spoken(string Text) : ScriptBlock;
    public sealed record Direction(string Text) : ScriptBlock;
}

/// <summary>Something the cleaner removed, paired with the rule name so nothing disappears silently.</summary>
public sealed record RemovedItem(string Rule, string Text);

public sealed record CleanResult(string? Title, IReadOnlyList<ScriptBlock> Blocks, IReadOnlyList<RemovedItem> Removed);

/// <summary>Word counts and time estimates. Only Spoken blocks count.</summary>
public static class ScriptStats
{
    public static List<string> SplitWords(string text) =>
        text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).ToList();

    public static List<string> SpokenWords(IEnumerable<ScriptBlock> blocks)
    {
        var words = new List<string>();
        foreach (var block in blocks)
            if (block is ScriptBlock.Spoken s)
                words.AddRange(SplitWords(s.Text));
        return words;
    }

    public static int WordCount(IEnumerable<ScriptBlock> blocks)
    {
        var n = 0;
        foreach (var block in blocks)
            if (block is ScriptBlock.Spoken s)
                n += CountWords(s.Text);
        return n;
    }

    public static int CountWords(string text)
    {
        var count = 0;
        var inWord = false;
        foreach (var ch in text)
        {
            if (char.IsWhiteSpace(ch))
            {
                inWord = false;
            }
            else if (!inWord)
            {
                inWord = true;
                count++;
            }
        }
        return count;
    }

    public static double Seconds(IEnumerable<ScriptBlock> blocks, int wpm)
    {
        var words = WordCount(blocks);
        return words > 0 && wpm > 0 ? words / (double)wpm * 60.0 : 0.0;
    }
}
