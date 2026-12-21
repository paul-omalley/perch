using System.Text.RegularExpressions;

namespace Perch.Pointer.Core.Teleprompter;

// Voice mode's decisions, pure so they are tested (a port of VoiceFollow.swift): what counts as speech in a Whisper hypothesis, the rolling audio
// buffer the follower transcribes from, and when the service starts, stops or clears the microphone stream. Nothing here logs text.

public static class VoiceTranscript
{
    private static readonly Regex[] Patterns =
    {
        new(@"<\|[^|>]{0,40}\|>", RegexOptions.Compiled),
        new(@"\[[^\[\]\n]{0,60}\]", RegexOptions.Compiled),
        new(@"\([^()\n]{0,60}\)", RegexOptions.Compiled),
        new(@"\*[^*\n]{1,40}\*", RegexOptions.Compiled),
        new(@">>", RegexOptions.Compiled),
    };

    /// <summary>The hypothesis with Whisper's non-speech output removed (special tokens, bracketed tags, starred sounds, >>). Spaces collapsed.</summary>
    public static string Clean(string hypothesis)
    {
        var s = hypothesis;
        foreach (var p in Patterns) s = p.Replace(s, " ");
        return string.Join(" ", ScriptStats.Words(s));
    }

    /// <summary>True when the whole hypothesis is one of the phrases Whisper invents over silence.</summary>
    public static bool IsSilenceHallucination(string hypothesis)
    {
        var letters = new string(Clean(hypothesis).ToLowerInvariant().Select(c => char.IsLetter(c) ? c : ' ').ToArray());
        return SilencePhrases.Contains(string.Join(" ", letters.Split(' ', StringSplitOptions.RemoveEmptyEntries)));
    }

    /// <summary>
    /// The text worth giving the aligner, or null for silence, tags only or a silence hallucination. Loops of 3 or more identical words become one; a
    /// sign-off Whisper invents at the end is cut after at least one real word, unless keepSignOff says the script says it near the place.
    /// </summary>
    public static string? Speech(string hypothesis, Func<IReadOnlyList<string>, bool>? keepSignOff = null)
    {
        keepSignOff ??= _ => false;
        var words = CollapsingLoops(Clean(hypothesis).Split(' ', StringSplitOptions.RemoveEmptyEntries).ToList());
        var stripped = true;
        while (stripped)
        {
            stripped = false;
            var keys = words.Select(Key).ToList();
            foreach (var phrase in SignOffs)
            {
                if (phrase.Length >= keys.Count || !keys.Skip(keys.Count - phrase.Length).SequenceEqual(phrase) || keepSignOff(phrase)) continue;
                words.RemoveRange(words.Count - phrase.Length, phrase.Length);
                while (words.Count > 0 && Key(words[^1]).Length == 0) words.RemoveAt(words.Count - 1);
                stripped = true;
                break;
            }
        }
        var text = string.Join(" ", words);
        if (text.Length == 0) return null;
        var k2 = words.Select(Key).Where(k => k.Length > 0).ToList();
        if (SilencePhrases.Contains(string.Join(" ", k2)) && !(k2.Count == 1 && k2[0] == "you") && keepSignOff(k2)) return text;
        return IsSilenceHallucination(text) ? null : text;
    }

    /// <summary>A word for comparing: lower case, letters only.</summary>
    internal static string Key(string word) => new(word.ToLowerInvariant().Where(char.IsLetter).ToArray());

    internal static List<string> CollapsingLoops(List<string> words)
    {
        var output = new List<string>(); var i = 0;
        while (i < words.Count)
        {
            var j = i + 1; var k = Key(words[i]);
            while (j < words.Count && k.Length > 0 && Key(words[j]) == k) j++;
            if (j - i >= 3) output.Add(words[i]); else output.AddRange(words.GetRange(i, j - i));
            i = j;
        }
        return output;
    }

    internal static readonly HashSet<string> SilencePhrases = new()
    {
        "you", "thank you", "thanks for watching", "thank you for watching", "thank you so much for watching", "please subscribe", "thank you for watching this video",
    };

    internal static readonly string[][] SignOffs = new[]
    {
        "thank you so much for watching", "thank you for watching this video", "thank you for watching", "thanks for watching", "like and subscribe", "please subscribe", "thank you",
    }.Select(p => p.Split(' ')).ToArray();
}

/// <summary>The newest audio samples, at most Capacity of them (16 kHz mono floats). Not thread safe: the follower guards it with a lock.</summary>
public sealed class RollingSamples
{
    public int Capacity { get; }
    private readonly List<float> storage;
    public long TotalAppended { get; private set; }

    public RollingSamples(int capacity) { Capacity = Math.Max(capacity, 1); storage = new List<float>(Capacity); }

    public int Count => storage.Count;

    public void Append(IReadOnlyList<float> samples)
    {
        TotalAppended += samples.Count;
        if (samples.Count >= Capacity) { storage.Clear(); storage.AddRange(samples.Skip(samples.Count - Capacity)); return; }
        var overflow = storage.Count + samples.Count - Capacity;
        if (overflow > 0) storage.RemoveRange(0, overflow);
        storage.AddRange(samples);
    }

    public float[] Latest(int n) => n <= 0 ? Array.Empty<float>() : storage.Skip(Math.Max(0, storage.Count - n)).ToArray();

    public void Clear() => storage.Clear();

    /// <summary>Root mean square loudness; 0 for no samples or any sample that is not finite.</summary>
    public static float Rms(IReadOnlyList<float> samples)
    {
        if (samples.Count == 0) return 0;
        float sum = 0;
        foreach (var x in samples) { if (!float.IsFinite(x)) return 0; sum += x * x; }
        return MathF.Sqrt(sum / samples.Count);
    }
}

/// <summary>
/// When the microphone listens and what reaches the aligner. Listen only in Voice mode, while running, with the window showing and words to read.
/// Every manual move re-anchors the aligner and, while listening, clears the rolling hypothesis. Text arriving while not listening is dropped.
/// </summary>
public sealed class VoiceFollowCore
{
    public readonly record struct Conditions(TeleprompterMode Mode, bool IsRunning, bool IsShowing, bool HasWords);
    public enum Command { Start, Stop, Clear }
    public enum MicrophoneAccess { NotDetermined, Authorised, Denied }
    public readonly record struct StartStep(string? Model, bool RequestMicrophone, string? Failure);

    public const string NeedsModelMessage = "Download a speech model first";
    public const string NeedsModelFlash = "Download a speech model first (Teleprompter settings, Voice).";
    public const string MicrophoneDeniedMessage = "Voice mode needs the microphone. Allow Perch in Windows Settings > Privacy & security > Microphone (Let desktop apps access your microphone).";

    internal const int SignOffBehind = 12, SignOffAhead = 30;

    private ScriptAligner aligner;
    private string[] scriptKeys;
    public bool IsListening { get; private set; }
    public int Position => aligner.Position;

    public VoiceFollowCore(IReadOnlyList<string> scriptWords, int position)
    {
        aligner = new ScriptAligner(scriptWords, position);
        scriptKeys = scriptWords.Select(VoiceTranscript.Key).ToArray();
    }

    public static bool ShouldListen(Conditions c) => c.Mode == TeleprompterMode.Voice && c.IsRunning && c.IsShowing && c.HasWords;

    /// <summary>The command that brings the microphone in line, or null. On a start the aligner follows from anchor unless the run is only a glide ahead.</summary>
    public Command? Update(Conditions c, int? anchor = null)
    {
        var want = ShouldListen(c);
        if (want == IsListening) return null;
        IsListening = want;
        if (want && anchor is { } a)
        {
            var ahead = a - aligner.Position;
            if (ahead < 0 || ahead > VoiceEase.LookAheadWords) aligner.Reanchor(a);
        }
        return want ? Command.Start : Command.Stop;
    }

    public Command? StopAll() { if (!IsListening) return null; IsListening = false; return Command.Stop; }

    public void Failed() => IsListening = false;

    public int? Hear(string hypothesis)
    {
        if (!IsListening || VoiceTranscript.Speech(hypothesis, ScriptSays) is not { } text) return null;
        return aligner.Hear(text);
    }

    private bool ScriptSays(IReadOnlyList<string> phrase)
    {
        if (phrase.Count == 0) return false;
        var lo = Math.Max(0, aligner.Position - SignOffBehind);
        var hi = Math.Min(scriptKeys.Length, aligner.Position + SignOffAhead);
        if (hi - lo < phrase.Count) return false;
        for (var start = lo; start <= hi - phrase.Count; start++)
        {
            var ok = true;
            for (var i = 0; i < phrase.Count && ok; i++) ok = scriptKeys[start + i] == phrase[i];
            if (ok) return true;
        }
        return false;
    }

    public Command? Moved(int index) { aligner.Reanchor(index); return IsListening ? Command.Clear : null; }

    public Command? Load(IReadOnlyList<string> scriptWords, int position)
    {
        aligner = new ScriptAligner(scriptWords, position);
        scriptKeys = scriptWords.Select(VoiceTranscript.Key).ToArray();
        return IsListening ? Command.Clear : null;
    }

    /// <summary>What starting Voice mode does first. The microphone is only ever asked for once there is a model to listen with.</summary>
    public static StartStep StartStepFor(string? modelToRun, MicrophoneAccess microphone)
    {
        if (modelToRun == null) return new(null, false, NeedsModelMessage);
        return microphone switch
        {
            MicrophoneAccess.Authorised => new(modelToRun, false, null),
            MicrophoneAccess.NotDetermined => new(null, true, null),
            _ => new(null, false, MicrophoneDeniedMessage),
        };
    }
}

/// <summary>How the window follows the voice: each match sets a target a couple of words ahead and the place glides towards it frame by frame.</summary>
public static class VoiceEase
{
    public const double TimeConstant = 0.25;
    public const double SnapDistance = 0.01;
    public const int LookAheadWords = 2;

    public static double Step(double current, double target, double dt)
    {
        if (!double.IsFinite(dt) || dt <= 0 || !double.IsFinite(current) || !double.IsFinite(target)) return current;
        var remaining = (target - current) * Math.Exp(-dt / TimeConstant);
        return Math.Abs(remaining) < SnapDistance ? target : target - remaining;
    }

    public static double Target(int matched, int wordCount) => Math.Min(Math.Max(matched + LookAheadWords, 0), Math.Max(wordCount, 0));
}
