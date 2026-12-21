using System.Text;
using System.Text.RegularExpressions;

namespace Perch.Pointer.Core.Teleprompter;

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

    private static readonly HashSet<string> SilencePhrases = new(StringComparer.Ordinal)
    {
        "you", "thank you", "thanks for watching", "thank you for watching", "thank you so much for watching",
        "please subscribe", "thank you for watching this video",
    };

    private static readonly string[][] SignOffs =
    {
        new[] { "thank", "you", "so", "much", "for", "watching" },
        new[] { "thank", "you", "for", "watching", "this", "video" },
        new[] { "thank", "you", "for", "watching" },
        new[] { "thanks", "for", "watching" },
        new[] { "like", "and", "subscribe" },
        new[] { "please", "subscribe" },
        new[] { "thank", "you" },
    };

    public static string Clean(string hypothesis)
    {
        var s = hypothesis ?? "";
        foreach (var re in Patterns) s = re.Replace(s, " ");
        return string.Join(" ", ScriptStats.SplitWords(s));
    }

    public static bool IsSilenceHallucination(string hypothesis)
    {
        var cleaned = Clean(hypothesis).ToLowerInvariant();
        var sb = new StringBuilder(cleaned.Length);
        foreach (var ch in cleaned) sb.Append(char.IsLetter(ch) ? ch : ' ');
        var phrase = string.Join(" ", ScriptStats.SplitWords(sb.ToString()));
        return SilencePhrases.Contains(phrase);
    }

    public static string? Speech(string hypothesis, Func<IReadOnlyList<string>, bool>? keepSignOff = null)
    {
        keepSignOff ??= _ => false;
        var words = CollapsingLoops(ScriptStats.SplitWords(Clean(hypothesis)));
        var stripped = true;
        while (stripped)
        {
            stripped = false;
            var keys = words.Select(Key).ToList();
            foreach (var phrase in SignOffs)
            {
                if (phrase.Length >= keys.Count) continue;
                var match = true;
                for (var i = 0; i < phrase.Length; i++)
                    if (keys[keys.Count - phrase.Length + i] != phrase[i]) { match = false; break; }
                if (!match || keepSignOff(phrase)) continue;
                words.RemoveRange(words.Count - phrase.Length, phrase.Length);
                while (words.Count > 0 && Key(words[^1]).Length == 0) words.RemoveAt(words.Count - 1);
                stripped = true;
                break;
            }
        }
        var text = string.Join(" ", words);
        if (text.Length == 0) return null;
        var nonEmptyKeys = words.Select(Key).Where(k => k.Length > 0).ToList();
        var joined = string.Join(" ", nonEmptyKeys);
        if (SilencePhrases.Contains(joined) && !(nonEmptyKeys.Count == 1 && nonEmptyKeys[0] == "you") && keepSignOff(nonEmptyKeys))
            return text;
        return IsSilenceHallucination(text) ? null : text;
    }

    internal static string Key(string word)
    {
        var lower = word.ToLowerInvariant();
        var sb = new StringBuilder(lower.Length);
        foreach (var ch in lower) if (char.IsLetter(ch)) sb.Append(ch);
        return sb.ToString();
    }

    internal static List<string> CollapsingLoops(List<string> words)
    {
        var outList = new List<string>(words.Count);
        var i = 0;
        while (i < words.Count)
        {
            var j = i + 1;
            var k = Key(words[i]);
            while (j < words.Count && k.Length > 0 && Key(words[j]) == k) j++;
            if (j - i >= 3) outList.Add(words[i]);
            else for (var x = i; x < j; x++) outList.Add(words[x]);
            i = j;
        }
        return outList;
    }
}

public sealed class RollingSamples
{
    public int Capacity { get; }
    private readonly List<float> storage;
    public long TotalAppended { get; private set; }
    public int Count => storage.Count;

    public RollingSamples(int capacity)
    {
        Capacity = Math.Max(capacity, 1);
        storage = new List<float>(Capacity);
    }

    public void Append(ReadOnlySpan<float> samples)
    {
        TotalAppended += samples.Length;
        if (samples.Length >= Capacity)
        {
            storage.Clear();
            var start = samples.Length - Capacity;
            for (var i = start; i < samples.Length; i++) storage.Add(samples[i]);
            return;
        }
        var overflow = storage.Count + samples.Length - Capacity;
        if (overflow > 0) storage.RemoveRange(0, overflow);
        for (var i = 0; i < samples.Length; i++) storage.Add(samples[i]);
    }

    public float[] Latest(int n)
    {
        if (n <= 0 || storage.Count == 0) return Array.Empty<float>();
        var take = Math.Min(n, storage.Count);
        var outArr = new float[take];
        storage.CopyTo(storage.Count - take, outArr, 0, take);
        return outArr;
    }

    public void Clear() => storage.Clear();

    public static float Rms(ReadOnlySpan<float> samples)
    {
        if (samples.IsEmpty) return 0;
        double sum = 0;
        foreach (var x in samples)
        {
            if (!float.IsFinite(x)) return 0;
            sum += (double)x * x;
        }
        return (float)Math.Sqrt(sum / samples.Length);
    }
}

public sealed class VoiceFollowCore
{
    public readonly record struct Conditions(TeleprompterMode Mode, bool IsRunning, bool IsShowing, bool HasWords);

    public enum Command { Start, Stop, Clear }
    public enum MicrophoneAccess { NotDetermined, Authorised, Denied }

    public abstract record StartStep
    {
        public sealed record Start(string Model) : StartStep;
        public sealed record RequestMicrophone : StartStep;
        public sealed record Fail(string Message) : StartStep;
    }

    public const string NeedsModelMessage = "Download a speech model first";
    public const string NeedsModelFlash = "Download a speech model first (Teleprompter settings, Voice).";
    public const string MicrophoneDeniedMessage = "Voice mode needs the microphone. Allow Perch in Windows Settings > Privacy & security > Microphone.";
    private const int SignOffBehind = 12;
    private const int SignOffAhead = 30;

    private ScriptAligner aligner;
    private List<string> scriptKeys;
    public bool IsListening { get; private set; }
    public int Position => aligner.Position;

    public VoiceFollowCore(IReadOnlyList<string> scriptWords, int position)
    {
        aligner = new ScriptAligner(scriptWords, position);
        scriptKeys = scriptWords.Select(VoiceTranscript.Key).ToList();
    }

    public static bool ShouldListen(Conditions c) => c.Mode == TeleprompterMode.Voice && c.IsRunning && c.IsShowing && c.HasWords;

    public Command? Update(Conditions c, int? anchor = null)
    {
        var want = ShouldListen(c);
        if (want == IsListening) return null;
        IsListening = want;
        if (want && anchor is { } a)
        {
            var ahead = a - aligner.Position;
            if (ahead < 0 || ahead > VoiceEase.LookAheadWords)
                aligner.Reanchor(a);
        }
        return want ? Command.Start : Command.Stop;
    }

    public Command? StopAll()
    {
        if (!IsListening) return null;
        IsListening = false;
        return Command.Stop;
    }

    public void Failed() => IsListening = false;

    public int? Hear(string hypothesis)
    {
        if (!IsListening) return null;
        var text = VoiceTranscript.Speech(hypothesis, ScriptSays);
        return text == null ? null : aligner.Hear(text);
    }

    private bool ScriptSays(IReadOnlyList<string> phrase)
    {
        if (phrase.Count == 0) return false;
        var lo = Math.Max(0, aligner.Position - SignOffBehind);
        var hi = Math.Min(scriptKeys.Count, aligner.Position + SignOffAhead);
        if (hi - lo < phrase.Count) return false;
        for (var start = lo; start <= hi - phrase.Count; start++)
        {
            var ok = true;
            for (var k = 0; k < phrase.Count; k++)
                if (scriptKeys[start + k] != phrase[k]) { ok = false; break; }
            if (ok) return true;
        }
        return false;
    }

    public Command? Moved(int index)
    {
        aligner.Reanchor(index);
        return IsListening ? Command.Clear : null;
    }

    public Command? Load(IReadOnlyList<string> scriptWords, int position)
    {
        aligner = new ScriptAligner(scriptWords, position);
        scriptKeys = scriptWords.Select(VoiceTranscript.Key).ToList();
        return IsListening ? Command.Clear : null;
    }

    public static StartStep DecideStartStep(string? modelToRun, MicrophoneAccess microphone)
    {
        if (modelToRun == null) return new StartStep.Fail(NeedsModelMessage);
        return microphone switch
        {
            MicrophoneAccess.Authorised => new StartStep.Start(modelToRun),
            MicrophoneAccess.NotDetermined => new StartStep.RequestMicrophone(),
            _ => new StartStep.Fail(MicrophoneDeniedMessage),
        };
    }
}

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

    public static double Target(int matched, int wordCount) =>
        Math.Clamp(matched + LookAheadWords, 0, Math.Max(wordCount, 0));
}
