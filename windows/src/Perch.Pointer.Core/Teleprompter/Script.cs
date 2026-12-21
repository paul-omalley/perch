namespace Perch.Pointer.Core.Teleprompter;

// Teleprompter script model: the cleaned, ordered pieces of a script, and the word and time maths that come from them.
// A port of the Mac's RemapperCore/Teleprompter/Script.swift. Pure and tested. The cleaner that produces blocks is ScriptCleaner.cs.

public enum ScriptBlockKind { Heading, Spoken, Direction }

/// <summary>
/// One piece of a cleaned script. Headings are section markers, <see cref="ScriptBlockKind.Spoken"/> is what is read aloud,
/// and a direction is a stage direction (shown dimmed, skipped by Voice mode and by pace timing).
/// </summary>
public readonly record struct ScriptBlock(ScriptBlockKind Kind, string Text, int Level = 0)
{
    public static ScriptBlock Heading(int level, string text) => new(ScriptBlockKind.Heading, text, level);
    public static ScriptBlock Spoken(string text) => new(ScriptBlockKind.Spoken, text);
    public static ScriptBlock Direction(string text) => new(ScriptBlockKind.Direction, text);
    public bool IsSpoken => Kind == ScriptBlockKind.Spoken;
}

/// <summary>Something the cleaner took out, with the name of the rule that did it (a <see cref="CleanerOptions"/> field name).</summary>
public readonly record struct RemovedItem(string Rule, string Text);

public sealed record CleanResult(string? Title, IReadOnlyList<ScriptBlock> Blocks, IReadOnlyList<RemovedItem> Removed);

/// <summary>Word counts and the time estimate. Only spoken blocks count: headings and directions are not read aloud.</summary>
public static class ScriptStats
{
    internal static readonly char[] Whitespace = { ' ', '\t', '\n', '\r', '\f', '\v', '\u00A0', '\u2028', '\u2029', '\u3000', '\u2002', '\u2003', '\u2009', '\u200A', '\u202F', '\u205F', '\u1680', '\u2000', '\u2001', '\u2004', '\u2005', '\u2006', '\u2007', '\u2008', '\u0085' };

    /// <summary>Splits on any whitespace, dropping empties (Swift's <c>split(whereSeparator: isWhitespace)</c>).</summary>
    public static string[] Words(string text) => text.Split(Whitespace, StringSplitOptions.RemoveEmptyEntries);

    /// <summary>The raw words of the spoken blocks, in order.</summary>
    public static List<string> SpokenWords(IEnumerable<ScriptBlock> blocks)
    {
        var words = new List<string>();
        foreach (var b in blocks) if (b.IsSpoken) words.AddRange(Words(b.Text));
        return words;
    }

    public static int WordCount(IEnumerable<ScriptBlock> blocks) => blocks.Where(b => b.IsSpoken).Sum(b => Words(b.Text).Length);

    /// <summary>Seconds to read the spoken words at <paramref name="wpm"/>. Zero for no words or a pace that is not above zero.</summary>
    public static double Seconds(IEnumerable<ScriptBlock> blocks, int wpm)
    {
        var words = WordCount(blocks);
        if (words <= 0 || wpm <= 0) return 0;
        return (double)words / wpm * 60;
    }
}
