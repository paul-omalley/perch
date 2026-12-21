using System.Diagnostics;
using Perch.Pointer.Core.Teleprompter;
using Xunit;

namespace Perch.Pointer.Tests.Teleprompter;

// A port of the Mac's TeleprompterAlignerTests.swift. Scripted transcripts stand in for the speech engine's rolling hypothesis (the latest text each time).
public class TeleprompterAlignerTests
{
    private const string Fixture = "Good morning everyone, and welcome to today's enablement session. Over the next 15 minutes we will walk through how observability helps teams find problems before customers notice them. Let's start with a simple question: what happens when a checkout page slows down at two in the morning? Most teams find out from an angry email, a support ticket, or a sudden drop in revenue. By then the damage is done, and that is why it matters. Monitoring tells you that something is wrong. Observability helps you understand why it is wrong, where it started, and who needs to fix it. Think of metrics, traces and logs as three views of the same story. Metrics show the shape of the problem over time. Traces follow a single request as it moves between services. Logs capture the detail that explains each step. When those three views are connected, an engineer can jump from a spike on a dashboard straight to the slow database call that caused it. That saves hours of guessing, and that is why it matters. Now let's look at a real example from a retail customer in Melbourne. Their mobile app had a latency problem that only appeared on weekends. The team had dashboards everywhere but nothing tied them together. After they connected their traces to their logs, they found a background job competing with shoppers for the same database. The fix took twenty minutes once they could see it. Before that, the problem had been open for three months. Here is the part I want you to remember. Tools alone do not solve problems. People solve problems when they can see the whole picture quickly. Our job in the field is to help customers build that habit, one service at a time. In the next section we will practise telling this story in your own words, so grab a partner and pick one example from your accounts. Remember that every customer is different, so listen first, ask what keeps their engineers awake at night, and only then show the part of the platform that answers it. Thanks for your time, and let's get started.";

    private static readonly List<string> Words = ScriptStats.SpokenWords(new[] { ScriptBlock.Spoken(Fixture) });

    private static string Lowered(string w) => new(w.ToLowerInvariant().Where(c => char.IsLetter(c) || char.IsNumber(c) || c == '\'').ToArray());

    /// <summary>What Whisper tends to hand back: lower case, no punctuation.</summary>
    private static string Spoken(int from, int to) => string.Join(" ", Words.Skip(from).Take(to - from).Select(Lowered));

    private static int? IndexOf(string phrase, int from = 0)
    {
        var target = phrase.Split(' ').Select(ScriptAligner.Normalise).ToList();
        var norm = Words.Select(ScriptAligner.Normalise).ToList();
        for (var i = from; i <= norm.Count - target.Count; i++) if (norm.Skip(i).Take(target.Count).SequenceEqual(target)) return i;
        return null;
    }

    /// <summary>Feeds the cumulative transcript base + each word of the range in turn, checking the position never goes backwards.</summary>
    private static List<int?> Read(ScriptAligner aligner, int from, int to, string @base = "")
    {
        var results = new List<int?>(); var last = aligner.Position;
        for (var end = from + 1; end <= to; end++)
        {
            var text = string.Join(" ", new[] { @base, Spoken(from, end) }.Where(s => s.Length > 0));
            results.Add(aligner.Hear(text));
            Assert.True(aligner.Position >= last);
            last = aligner.Position;
        }
        return results;
    }

    [Fact] public void FixtureIsAboutThreeHundredWords() => Assert.True(Words.Count >= 300);

    [Fact]
    public void SteadyReadingAdvancesMonotonically()
    {
        var aligner = new ScriptAligner(Words); var last = 0;
        for (var i = 0; i <= Words.Count + 2; i++)
        {
            var heard = Math.Max(0, Math.Min(Words.Count, i - 2));
            var moved = aligner.Hear(Spoken(0, heard));
            Assert.True(aligner.Position >= last);
            Assert.True(aligner.Position <= heard, "never ahead of what has been said");
            if (heard >= 4) Assert.True(aligner.Position >= heard - 3, "keeps up with steady reading");
            if (moved is { } m) Assert.True(m == aligner.Position && m > last);
            last = aligner.Position;
        }
        Assert.True(aligner.Position >= Words.Count - 3);
    }

    [Fact]
    public void SkippedSentenceWithinWindowRecovers()
    {
        var aligner = new ScriptAligner(Words);
        Read(aligner, 0, 40);
        Assert.Equal(40, aligner.Position);
        var results = Read(aligner, 50, 56, Spoken(0, 40));
        Assert.Equal(56, aligner.Position);
        Assert.Contains(results.Take(4), r => r != null);
        Read(aligner, 58, 62, Spoken(0, 40) + " " + Spoken(50, 56));
        Assert.Equal(62, aligner.Position);
    }

    [Fact]
    public void AdLibThenReturnHolds()
    {
        var aligner = new ScriptAligner(Words);
        Read(aligner, 0, 30);
        Assert.Equal(30, aligner.Position);
        var text = Spoken(0, 30);
        foreach (var word in new[] { "oops", "hang", "on", "a", "sec" })
        {
            text += " " + word;
            Assert.Null(aligner.Hear(text));
            Assert.Equal(30, aligner.Position);
        }
        Read(aligner, 30, 36, text);
        Assert.Equal(36, aligner.Position);
    }

    [Fact]
    public void RepeatedPhraseDoesNotJumpToLaterOccurrence()
    {
        const string phrase = "and that is why it matters";
        var first = IndexOf(phrase)!.Value;
        var second = IndexOf(phrase, first + 1)!.Value;
        Assert.True(second - first < 110);
        var reading = new ScriptAligner(Words);
        Read(reading, 0, first + 6);
        Assert.Equal(first + 6, reading.Position);
        var fresh = new ScriptAligner(Words, first - 3);
        Assert.Equal(first + 6, fresh.Hear(phrase));
        Assert.Null(reading.Hear(Spoken(0, first + 6) + " " + phrase));
        Assert.Equal(first + 6, reading.Position);
    }

    [Fact]
    public void LongJumpNeedsFourConsecutiveWords()
    {
        var target = IndexOf("background job competing with")!.Value;
        var aligner = new ScriptAligner(Words, target - 30);
        Assert.Null(aligner.Hear(Spoken(target, target + 2)));
        Assert.Null(aligner.Hear(Spoken(target, target + 3)));
        Assert.Equal(target - 30, aligner.Position);
        Assert.Equal(target + 4, aligner.Hear(Spoken(target, target + 4)));
    }

    [Fact]
    public void MediumJumpNeedsThreeWords()
    {
        var target = IndexOf("background job competing with")!.Value;
        var aligner = new ScriptAligner(Words, target - 8);
        Assert.Null(aligner.Hear(Spoken(target, target + 2)));
        Assert.Equal(target + 3, aligner.Hear(Spoken(target, target + 3)));
    }

    [Fact]
    public void NeverMovesBackwardsOnItsOwn()
    {
        var aligner = new ScriptAligner(Words);
        Read(aligner, 0, 120);
        Assert.Equal(120, aligner.Position);
        Assert.Null(aligner.Hear(Spoken(100, 112)));
        Assert.Null(aligner.Hear(Spoken(20, 40)));
        Assert.Equal(120, aligner.Position);
    }

    [Fact]
    public void ReanchorMovesBackwards()
    {
        var aligner = new ScriptAligner(Words);
        Read(aligner, 0, 100);
        aligner.Reanchor(10);
        Assert.Equal(10, aligner.Position);
        Assert.Null(aligner.Hear(Spoken(0, 100)));
        Assert.Equal(10, aligner.Position);
        Read(aligner, 10, 16, Spoken(0, 100));
        Assert.Equal(16, aligner.Position);
        aligner.Reanchor(-5);
        Assert.Equal(0, aligner.Position);
        aligner.Reanchor(100_000);
        Assert.Equal(Words.Count, aligner.Position);
    }

    [Fact]
    public void ReanchorSurvivesSilenceFillersAndTags()
    {
        var aligner = new ScriptAligner(Words);
        Read(aligner, 0, 100);
        aligner.Reanchor(10);
        Assert.Null(aligner.Hear("um"));
        Assert.Null(aligner.Hear(""));
        Assert.Null(aligner.Hear("[BLANK_AUDIO]"));
        Assert.True(aligner.IsFenced);
        Assert.Null(aligner.Hear(Spoken(0, 100)));
        Assert.Equal(10, aligner.Position);
    }

    [Fact]
    public void ReanchorToleratesTwoRevisedWords()
    {
        var aligner = new ScriptAligner(Words);
        Read(aligner, 0, 100);
        aligner.Reanchor(10);
        var revised = Spoken(0, 98) + " the spikes";
        Assert.Null(aligner.Hear(revised));
        Assert.Equal(10, aligner.Position);
        Read(aligner, 10, 16, revised);
        Assert.Equal(16, aligner.Position);
    }

    [Fact]
    public void ReadingAfterNudgeAdvancesAndFenceExpires()
    {
        var aligner = new ScriptAligner(Words);
        Read(aligner, 0, 100);
        aligner.Reanchor(10);
        Assert.True(aligner.IsFenced);
        var results = Read(aligner, 10, 30, Spoken(0, 100));
        Assert.Contains(results.Take(3), r => r != null);
        Assert.Equal(30, aligner.Position);
        Assert.False(aligner.IsFenced);
    }

    private static readonly List<string> VendorScript = ScriptStats.SpokenWords(new[] { ScriptBlock.Spoken("We checked the logs first. The vendor said it was fine and then we found the leak in the cache layer.") });

    [Fact]
    public void FunctionWordAdLibDoesNotRaceAhead()
    {
        foreach (var heard in new[] { "and then we", "we checked the logs first and then we", "so and then we went" })
        {
            var aligner = new ScriptAligner(VendorScript, 5);
            Assert.Null(aligner.Hear(heard));
            Assert.Equal(5, aligner.Position);
        }
        foreach (var (text, heard) in new[] { ("Start here. Our team reviewed every alert before one of the outages hit.", "one of the"), ("Start here. Our team reviewed every alert because it is a busy week.", "it is a") })
        {
            var aligner = new ScriptAligner(ScriptStats.SpokenWords(new[] { ScriptBlock.Spoken(text) }), 2);
            Assert.Null(aligner.Hear(heard));
            Assert.Equal(2, aligner.Position);
        }
    }

    [Fact] public void MediumJumpWithARareWordStillMoves() => Assert.Equal(11, new ScriptAligner(VendorScript, 5).Hear("it was fine"));

    private static readonly List<string> FunctionWordScript = ScriptStats.SpokenWords(new[] { ScriptBlock.Spoken("Our story starts here. It is one of the things that we do and then we go on to what it is that they do, and so it is that we are here now with all of them in the room.") });

    private static (List<int> Lags, int Final) ChunkedLags(List<string> script, int step)
    {
        var spoken = script.Select(Lowered).ToList();
        var aligner = new ScriptAligner(script); var said = 0; var lags = new List<int>();
        while (said < script.Count)
        {
            said = Math.Min(script.Count, said + step);
            aligner.Hear(string.Join(" ", spoken.Take(said)));
            lags.Add(said - aligner.Position);
        }
        return (lags, aligner.Position);
    }

    [Theory]
    [InlineData(5)]
    [InlineData(6)]
    public void ChunksThroughFunctionWordsKeepUp(int step)
    {
        var (lags, final) = ChunkedLags(FunctionWordScript, step);
        Assert.True(lags.All(l => l == 0), "lags " + string.Join(",", lags));
        Assert.Equal(FunctionWordScript.Count, final);
    }

    [Fact]
    public void FortyWordSkipRecoversOnFourthWord()
    {
        var aligner = new ScriptAligner(Words);
        Read(aligner, 0, 40);
        var results = Read(aligner, 80, 86, Spoken(0, 40));
        Assert.All(results.Take(3), r => Assert.Null(r));
        Assert.Equal(84, results[3]);
        Assert.Equal(86, aligner.Position);
    }

    private static List<string> W(string text) => ScriptStats.SpokenWords(new[] { ScriptBlock.Spoken(text) });

    [Fact]
    public void MultiWordNumberKeepsAlignment()
    {
        var aligner = new ScriptAligner(W("We moved one thousand two hundred and fifty hosts in two days across three regions"));
        Assert.Equal(8, aligner.Hear("we moved 1250"));
        Assert.Equal(9, aligner.Hear("we moved 1250 hosts"));
        Assert.Equal(10, aligner.Hear("we moved 1250 hosts in"));
        Assert.Equal(12, aligner.Hear("we moved 1250 hosts in two days"));
    }

    [Fact]
    public void FourWordNumberKeepsAlignment()
    {
        var aligner = new ScriptAligner(W("Latency dropped from three hundred and forty milliseconds to 85"));
        Assert.Equal(7, aligner.Hear("latency dropped from 340"));
        Assert.Equal(8, aligner.Hear("latency dropped from 340 milliseconds"));
    }

    [Fact]
    public void NumbersAndPunctuationNormalise()
    {
        Assert.Equal(ScriptAligner.Normalise("fifteen"), ScriptAligner.Normalise("15"));
        Assert.Equal("15", ScriptAligner.Normalise("Fifteen,"));
        Assert.Equal("25", ScriptAligner.Normalise("twenty-five"));
        Assert.Equal("99", ScriptAligner.Normalise("ninety-nine"));
        Assert.Equal("0", ScriptAligner.Normalise("zero"));
        Assert.Equal("1000", ScriptAligner.Normalise("1,000"));
        Assert.Equal("1000", ScriptAligner.Normalise("thousand"));
        Assert.Equal("100", ScriptAligner.Normalise("hundred"));
        Assert.Equal("datadogs", ScriptAligner.Normalise("Datadog's"));
        Assert.Equal("hello", ScriptAligner.Normalise("\u201CHello!\u201D"));
        Assert.Equal("cafe", ScriptAligner.Normalise("Caf\u00E9"));
        Assert.Equal("wellknown", ScriptAligner.Normalise("well-known"));
        Assert.Equal("", ScriptAligner.Normalise("\u2014"));
        var script = W("We moved 15 services and 1,200 hosts in twenty-five days, about 120 a week.");
        Assert.Equal(script.Count, new ScriptAligner(script).Hear("we moved fifteen services and one thousand two hundred hosts in 25 days about one hundred and twenty a week"));
    }

    [Fact]
    public void SpokenNumberPhrasesMatchDigits()
    {
        var script = W("Latency dropped from three hundred and forty milliseconds to 85 in 2 weeks.");
        Assert.Equal(script.Count, new ScriptAligner(script).Hear("latency dropped from 340 milliseconds to eighty-five in two weeks"));
    }

    [Fact]
    public void FillerWordsAreIgnored()
    {
        var script = W("So we cut our costs by half last year.");
        Assert.Equal(script.Count, new ScriptAligner(script).Hear("um so we uh cut our costs erm by half last year"));
    }

    [Fact]
    public void MisheardNameStillFollows()
    {
        var script = W("Thanks to Siobhan Nguyen and the Melbourne team for the demo today.");
        Assert.Equal(script.Count, new ScriptAligner(script).Hear("thanks to shivon win and the melbourne team for the demo today"));
    }

    [Fact]
    public void MergedAndSplitWordsMatch()
    {
        var script = W("Log in to the Datadog dashboard and open the service map.");
        Assert.Equal(script.Count, new ScriptAligner(script).Hear("login to the data dog dashboard and open the service map"));
    }

    [Fact]
    public void RepeatedLastWordsDoNotRaceAhead()
    {
        var aligner = new ScriptAligner(W("The team had dashboards everywhere but nothing tied them together."));
        Assert.Equal(3, aligner.Hear("the team had"));
        Assert.Null(aligner.Hear("the team had the team had"));
        Assert.Equal(3, aligner.Position);
        Assert.Equal(5, aligner.Hear("the team had the team had dashboards everywhere"));
    }

    [Fact]
    public void RevisedHypothesisNeverMovesBackAndRepeatsAreIdempotent()
    {
        var aligner = new ScriptAligner(W("The team had dashboards everywhere but nothing tied them together."));
        Assert.Equal(5, aligner.Hear("the team had dashboards everywhere"));
        Assert.Null(aligner.Hear("the team had dashboards everywhere"));
        Assert.Null(aligner.Hear("the team had dashboard"));
        Assert.Equal(5, aligner.Position);
        Assert.Equal(7, aligner.Hear("the team had dashboards everywhere but nothing"));
    }

    [Fact]
    public void EmptyScriptAndEmptyTranscriptAreSafe()
    {
        var empty = new ScriptAligner(Array.Empty<string>());
        Assert.Equal(0, empty.Position);
        Assert.Null(empty.Hear("hello there"));
        Assert.Null(empty.Hear(""));
        empty.Reanchor(5);
        Assert.Equal(0, empty.Position);
        var aligner = new ScriptAligner(Words);
        Assert.Null(aligner.Hear(""));
        Assert.Null(aligner.Hear("   \n\t "));
        Assert.Null(aligner.Hear("um uh"));
        Assert.Null(aligner.Hear("[BLANK_AUDIO]"));
        Assert.Equal(0, aligner.Position);
        var punctuationOnly = new ScriptAligner(new[] { "\u2014", "...", "!" });
        Assert.Null(punctuationOnly.Hear("hello"));
        Assert.Equal(0, punctuationOnly.Position);
    }

    [Fact]
    public void ScriptShorterThanWindow()
    {
        var script = W("Thanks everyone, see you next week.");
        var aligner = new ScriptAligner(script);
        Assert.Equal(2, aligner.Hear("thanks everyone"));
        Assert.Equal(6, aligner.Hear("thanks everyone see you next week"));
        Assert.Null(aligner.Hear("thanks everyone see you next week bye"));
        Assert.Equal(6, new ScriptAligner(script, 99).Position);
        Assert.Equal(0, new ScriptAligner(script, -3).Position);
    }

    [Fact]
    public void TenThousandWordScriptStaysFast()
    {
        var script = new List<string>();
        while (script.Count < 10_000) script.AddRange(Words);
        script = script.Take(10_000).ToList();
        var spoken = script.Select(Lowered).ToList();
        var watch = Stopwatch.StartNew();
        var aligner = new ScriptAligner(script);
        for (var call = 0; call < 1_000; call++)
        {
            var end = (call + 1) * 10;
            aligner.Hear(string.Join(" ", spoken.Skip(Math.Max(0, end - 30)).Take(end - Math.Max(0, end - 30))));
        }
        Assert.True(watch.Elapsed < TimeSpan.FromMilliseconds(1500), "took " + watch.Elapsed);
        Assert.True(aligner.Position >= 9_990);
    }
}
