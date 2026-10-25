using System.Globalization;
using System.Text;
using System.Text.Json;

namespace Perch.Keyboards.Core;

public enum TypingLimit { Seconds15, Seconds30, Seconds60, Seconds120, Words10, Words25, Words50, Words100 }

/// <summary>What the person chose for a test.</summary>
public sealed record TypingOptions(TypingLimit Limit, bool Numbers, bool Punctuation, bool Symbols, bool Adaptive)
{
    public bool IsTimed => Limit is TypingLimit.Seconds15 or TypingLimit.Seconds30 or TypingLimit.Seconds60 or TypingLimit.Seconds120;
    public int Seconds => Limit switch { TypingLimit.Seconds15 => 15, TypingLimit.Seconds30 => 30, TypingLimit.Seconds60 => 60, TypingLimit.Seconds120 => 120, _ => 0 };
    public int WordCount => Limit switch { TypingLimit.Words10 => 10, TypingLimit.Words25 => 25, TypingLimit.Words50 => 50, TypingLimit.Words100 => 100, _ => 0 };

    public string Label => (IsTimed ? $"{Seconds} seconds" : $"{WordCount} words") + (Symbols ? ", symbols" : "") + (Numbers ? ", numbers" : "") + (Punctuation ? ", punctuation" : "") + (Adaptive ? ", adaptive" : "");
}

/// <summary>
/// Builds the text to type. A seeded <see cref="Random"/> makes it repeatable (and testable); the per-key error counts that make the adaptive mode lean towards the keys the person
/// gets wrong are only counts per character, never text.
/// </summary>
public static class TypingWordGenerator
{
    /// <summary>Snippets for the symbols mode (programmers): brackets, operators and the shapes of identifiers, written for Perch.</summary>
    public static readonly string[] SymbolTokens =
    {
        "{}", "()", "[]", "<>", "=>", "->", "!=", "==", "===", "<=", ">=", "&&", "||", "++", "--", "+=", "-=", "*=", "::", "...", "//", "/*", "*/", ";", "$value", "@name", "#id",
        "x = 1;", "i++;", "a[i]", "f(x)", "if (a)", "for (;;)", "{ a: 1 }", "user_name", "getValue()", "isReady", "MAX_SIZE", "tmp_1", "a && b", "a || b", "!done", "~mask", "x ^ y", "n % 2",
        "\"text\"", "'c'", "`tpl`", "path/to/file", "C:\\temp", "key=value", "a ? b : c", "a, b, c", "x -> y", "<div>", "</p>", "%d", "\\n", "0x1F", "#!/bin/sh", "@@", "&ref", "*ptr", "_id", "a_b_c",
    };

    public static List<string> Generate(TypingOptions options, int count, Random rng, IReadOnlyDictionary<char, double>? weakKeys = null)
    {
        var words = new List<string>(count);
        for (var i = 0; i < count; i++)
        {
            string w;
            if (options.Symbols && rng.NextDouble() < 0.6) w = Pick(SymbolTokens, rng, weakKeys, options.Adaptive);
            else w = Pick(TypingWords.All, rng, weakKeys, options.Adaptive);
            if (options.Numbers && rng.NextDouble() < 0.15) w = rng.Next(0, 10000).ToString(CultureInfo.InvariantCulture);
            words.Add(w);
        }
        if (options.Punctuation) AddPunctuation(words, rng);
        return words;
    }

    private static void AddPunctuation(List<string> words, Random rng)
    {
        var capital = true;
        for (var i = 0; i < words.Count; i++)
        {
            var w = words[i];
            if (w.Length == 0 || !char.IsLetter(w[0])) { continue; }
            if (capital) { w = char.ToUpperInvariant(w[0]) + w[1..]; capital = false; }
            var r = rng.NextDouble();
            if (i == words.Count - 1 || r < 0.08) { w += rng.NextDouble() < 0.8 ? "." : "?"; capital = true; }
            else if (r < 0.2) w += ",";
            else if (r < 0.24) w += ";";
            words[i] = w;
        }
    }

    /// <summary>How much more often a word is picked: 1 for a word of keys the person gets right, more for each key they get wrong.</summary>
    public static double Weight(string word, IReadOnlyDictionary<char, double>? weakKeys)
    {
        if (weakKeys == null || weakKeys.Count == 0) return 1;
        var w = 1.0;
        foreach (var c in word.Distinct())
            if (weakKeys.TryGetValue(char.ToLowerInvariant(c), out var e)) w += 6 * Math.Clamp(e, 0, 1);
        return w;
    }

    private static string Pick(string[] list, Random rng, IReadOnlyDictionary<char, double>? weakKeys, bool adaptive)
    {
        if (!adaptive || weakKeys == null || weakKeys.Count == 0) return list[rng.Next(list.Length)];
        var weights = list.Select(w => Weight(w, weakKeys)).ToArray();
        var pick = rng.NextDouble() * weights.Sum();
        for (var i = 0; i < list.Length; i++) { pick -= weights[i]; if (pick <= 0) return list[i]; }
        return list[^1];
    }
}

public enum TypingCharState { Untyped, Correct, Wrong }

/// <summary>The scores of a finished (or stopped) test.</summary>
public sealed record TypingResult(double Wpm, double RawWpm, double Accuracy, double Consistency, double Seconds, int CorrectChars, int TypedChars, int Keystrokes, int WrongKeystrokes,
    IReadOnlyDictionary<char, int> ErrorsByKey, IReadOnlyDictionary<char, int> KeystrokesByKey);

/// <summary>
/// One typing test: the target text, what has been typed, and the scores. Time is passed in (milliseconds on any steady clock), so it is tested without waiting.
/// A wrong key still moves the caret; Backspace takes the last character back. The clock starts at the first key. Only counts are kept per key, never what was typed as text.
/// </summary>
public sealed class TypingSession
{
    private readonly string target;
    private readonly List<char> typed = new();
    private long? startMs;
    private long lastMs;
    private int keystrokes, wrongKeystrokes;
    private readonly Dictionary<char, int> errors = new(), strokes = new();
    private readonly List<int> secondTotals = new();     // characters typed (all) by the end of each whole second
    private bool stopped;

    public TypingSession(string text, TypingOptions options) { target = text; Options = options; }

    public TypingOptions Options { get; }
    public string Target => target;
    public int Caret => typed.Count;
    public bool Started => startMs != null;

    public bool IsFinished => stopped || (Started && Options.IsTimed && lastMs - startMs!.Value >= Options.Seconds * 1000L) || (!Options.IsTimed && typed.Count >= target.Length);

    public TypingCharState StateAt(int index) =>
        index >= typed.Count ? TypingCharState.Untyped : typed[index] == target[index] ? TypingCharState.Correct : TypingCharState.Wrong;

    /// <summary>Seconds left in a timed test (the whole limit before the first key).</summary>
    public double SecondsLeft(long nowMs) => !Options.IsTimed ? 0 : Started ? Math.Max(0, Options.Seconds - (nowMs - startMs!.Value) / 1000.0) : Options.Seconds;

    /// <summary>Type a character. Ignored once finished or past the end of the text.</summary>
    public void Type(char c, long nowMs)
    {
        Tick(nowMs);
        if (IsFinished || typed.Count >= target.Length) return;
        startMs ??= nowMs;
        lastMs = nowMs;
        var expected = target[typed.Count];
        keystrokes++;
        var key = char.ToLowerInvariant(expected);
        strokes[key] = strokes.GetValueOrDefault(key) + 1;
        if (c != expected) { wrongKeystrokes++; errors[key] = errors.GetValueOrDefault(key) + 1; }
        typed.Add(c);
        Sample(nowMs);
    }

    public void Backspace(long nowMs)
    {
        Tick(nowMs);
        if (IsFinished || typed.Count == 0) return;
        typed.RemoveAt(typed.Count - 1);
        lastMs = nowMs;
    }

    /// <summary>Move the clock on (a timer calls this): a timed test ends when its time is up.</summary>
    public void Tick(long nowMs)
    {
        if (!Started || stopped) return;
        lastMs = Math.Max(lastMs, nowMs);
        if (Options.IsTimed && lastMs - startMs!.Value >= Options.Seconds * 1000L) { lastMs = startMs.Value + Options.Seconds * 1000L; Sample(lastMs); stopped = true; }
        else Sample(lastMs);
    }

    public void Stop(long nowMs) { Tick(nowMs); stopped = true; }

    private void Sample(long nowMs)
    {
        var whole = (int)((nowMs - startMs!.Value) / 1000);
        while (secondTotals.Count < whole) secondTotals.Add(typed.Count);
    }

    public TypingResult Result()
    {
        var seconds = Started ? Math.Max(0.001, (lastMs - startMs!.Value) / 1000.0) : 0.001;
        var correct = Enumerable.Range(0, typed.Count).Count(i => typed[i] == target[i]);
        var minutes = seconds / 60;
        var wpm = correct / 5.0 / minutes;
        var raw = typed.Count / 5.0 / minutes;
        var accuracy = keystrokes == 0 ? 0 : 100.0 * (keystrokes - wrongKeystrokes) / keystrokes;
        return new TypingResult(Math.Round(wpm, 1), Math.Round(raw, 1), Math.Round(accuracy, 1), Math.Round(Consistency(), 1), Math.Round(seconds, 2), correct, typed.Count, keystrokes, wrongKeystrokes,
            new Dictionary<char, int>(errors), new Dictionary<char, int>(strokes));
    }

    /// <summary>100 for an even pace, lower the more the per-second speed swings (one minus the spread over the mean, held to 0 to 100).</summary>
    private double Consistency()
    {
        var perSecond = new List<double>();
        var previous = 0;
        foreach (var total in secondTotals) { perSecond.Add((total - previous) * 12.0); previous = total; }   // characters a second as words a minute: x 60 / 5
        if (perSecond.Count < 2) return perSecond.Count == 0 ? 0 : 100;
        var mean = perSecond.Average();
        if (mean <= 0) return 0;
        var sd = Math.Sqrt(perSecond.Sum(v => (v - mean) * (v - mean)) / perSecond.Count);
        return Math.Clamp(100 * (1 - sd / mean), 0, 100);
    }
}

/// <summary>One finished test as it is kept: the scores only, never the text.</summary>
public sealed record TypingHistoryEntry(DateTime When, string Label, double Wpm, double RawWpm, double Accuracy, double Consistency, double Seconds);

/// <summary>What is stored locally: the last results, and per-key counts (strokes and errors) that steer the adaptive mode. Never any typed text.</summary>
public sealed class TypingStore
{
    public const int MaxHistory = 50;
    public List<TypingHistoryEntry> History { get; set; } = new();
    public Dictionary<string, int> Strokes { get; set; } = new();
    public Dictionary<string, int> Errors { get; set; } = new();
    /// <summary>Whether the on-screen keyboard (the next key lit) is shown under the text. On by default, as on the Mac.</summary>
    public bool ShowKeyboard { get; set; } = true;

    public void Add(TypingResult result, TypingOptions options, DateTime when)
    {
        History.Insert(0, new TypingHistoryEntry(when, options.Label, result.Wpm, result.RawWpm, result.Accuracy, result.Consistency, result.Seconds));
        if (History.Count > MaxHistory) History.RemoveRange(MaxHistory, History.Count - MaxHistory);
        foreach (var (k, v) in result.KeystrokesByKey) Strokes[k.ToString()] = Strokes.GetValueOrDefault(k.ToString()) + v;
        foreach (var (k, v) in result.ErrorsByKey) Errors[k.ToString()] = Errors.GetValueOrDefault(k.ToString()) + v;
    }

    /// <summary>For each key with enough strokes to judge, its error rate (0 to 1): the weights for the adaptive mode.</summary>
    public Dictionary<char, double> WeakKeys(int minStrokes = 5) =>
        Errors.Where(e => e.Key.Length == 1 && Strokes.GetValueOrDefault(e.Key) >= minStrokes && e.Value > 0)
            .ToDictionary(e => e.Key[0], e => Math.Min(1.0, (double)e.Value / Strokes[e.Key]));

    public string ToJson() => JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true });

    public static TypingStore FromJson(string? json)
    {
        try { return string.IsNullOrWhiteSpace(json) ? new TypingStore() : JsonSerializer.Deserialize<TypingStore>(json) ?? new TypingStore(); }
        catch (JsonException) { return new TypingStore(); }
    }

    public void ClearKeyCounts() { Strokes.Clear(); Errors.Clear(); }
}
