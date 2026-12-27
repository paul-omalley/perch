using System.Text.RegularExpressions;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>The cues shown as coloured badges. Any other stage direction keeps the plain style.</summary>
public enum CueKind { Pause, Demo, NextSlide }

public static class Cues
{
    public static CueKind? Kind(string direction)
    {
        var t = direction.Trim().ToLowerInvariant();
        if (Starts(t, "next slide")) return CueKind.NextSlide;
        if (Starts(t, "pause")) return CueKind.Pause;
        if (Starts(t, "demo")) return CueKind.Demo;
        return null;
    }

    private static bool Starts(string text, string word) =>
        text.StartsWith(word, StringComparison.Ordinal) && (text.Length == word.Length || !char.IsLetterOrDigit(text[word.Length]));
}

/// <summary>
/// Following a slideshow by counting clicks: which "# Slide N" the deck should be on. Slides without notes have no heading, so the
/// count is kept apart from the script's position and the script stays where it is on those.
/// </summary>
public static class SlideFollow
{
    private static readonly Regex Title = new(@"^\s*slide\s+(\d{1,4})\b", RegexOptions.IgnoreCase);

    public static int? Number(string heading) => Title.Match(heading) is { Success: true } m ? int.Parse(m.Groups[1].Value) : null;

    /// <summary>The slide the given position is in. At the very top the show is on slide 1, even when the first notes are for a later one.</summary>
    public static int At(IReadOnlyList<ScriptNavigation.Section> sections, double position) =>
        position <= 0.5 ? 1 : Chosen(sections, position);

    /// <summary>The slide of the heading at or before a position the user picked: a section jump or the section menu.</summary>
    public static int Chosen(IReadOnlyList<ScriptNavigation.Section> sections, double position)
    {
        var slide = 1;
        foreach (var s in sections)
            if (Number(s.Title) is { } n && s.Word <= position + 0.5) slide = n;
        return slide;
    }

    /// <summary>One click on or back. Not capped at the last slide with notes: the deck may carry on past it.</summary>
    public static int Step(int slide, int delta) => Math.Max(1, slide + delta);

    /// <summary>Where the slide's notes start, or null when it has none.</summary>
    public static int? Word(IReadOnlyList<ScriptNavigation.Section> sections, int slide)
    {
        foreach (var s in sections)
            if (Number(s.Title) == slide) return s.Word;
        return null;
    }
}
