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

    /// <summary>The slide the given position is in: the last slide heading at or before it, else 1.</summary>
    public static int At(IReadOnlyList<ScriptNavigation.Section> sections, double position)
    {
        var slide = 1;
        foreach (var s in sections)
            if (Number(s.Title) is { } n && s.Word <= position + 0.5) slide = n;
        return slide;
    }

    /// <summary>One click on or back, from the first slide to the last one the script has notes for.</summary>
    public static int Step(IReadOnlyList<ScriptNavigation.Section> sections, int slide, int delta)
    {
        var last = 1;
        foreach (var s in sections)
            if (Number(s.Title) is { } n) last = Math.Max(last, n);
        return Math.Clamp(slide + delta, 1, last);
    }

    /// <summary>Where the slide's notes start, or null when it has none.</summary>
    public static int? Word(IReadOnlyList<ScriptNavigation.Section> sections, int slide)
    {
        foreach (var s in sections)
            if (Number(s.Title) == slide) return s.Word;
        return null;
    }
}
