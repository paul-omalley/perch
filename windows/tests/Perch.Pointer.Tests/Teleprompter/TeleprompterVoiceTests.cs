using Perch.Pointer.Core.Teleprompter;
using Xunit;
using C = Perch.Pointer.Core.Teleprompter.VoiceFollowCore.Conditions;

namespace Perch.Pointer.Tests.Teleprompter;

// A port of the Mac's TeleprompterVoiceTests.swift (the catalogue tests are the Windows catalogue's: whisper.cpp files instead of WhisperKit folders).
public class TeleprompterVoiceTests
{
    [Fact]
    public void TranscriptsAreCleaned()
    {
        Assert.Equal("Good morning everyone, and thanks for joining.", VoiceTranscript.Speech("  Good morning everyone, and thanks for joining.  "));
        Assert.Equal("", VoiceTranscript.Clean("[BLANK_AUDIO]"));
        Assert.Equal("Let's start with the symptom.", VoiceTranscript.Clean("(music) Let's start with the symptom."));
        Assert.Equal("So the first question is simple.", VoiceTranscript.Clean("So the first [Music] question is simple."));
        Assert.Equal("Where is the time going?", VoiceTranscript.Clean(">> Where is the time going?"));
        Assert.Equal("The fix took one line.", VoiceTranscript.Clean("<|startoftranscript|><|en|> The fix took one line.<|endoftext|>"));
        Assert.Equal("Nobody added an index.", VoiceTranscript.Clean("*coughs* Nobody added an index."));
        Assert.Equal("", VoiceTranscript.Clean("(upbeat music)\n[ Silence ]\n"));
        Assert.Null(VoiceTranscript.Speech("[BLANK_AUDIO] (silence)"));
        Assert.Equal("the release (added a new column", VoiceTranscript.Clean("the release (added a new column"));
    }

    [Fact]
    public void SilenceHallucinationsAreDroppedOnlyWhenTheyAreTheWholeHypothesis()
    {
        foreach (var h in new[] { "Thanks for watching!", "thank you.", " You ", "Thank you for watching.", "you", "THANK YOU", "[BLANK_AUDIO] Thank you." }) Assert.Null(VoiceTranscript.Speech(h));
        Assert.Equal("Thank you, and I am happy to take questions.", VoiceTranscript.Speech("Thank you, and I am happy to take questions."));
        Assert.Equal("you can find the cause", VoiceTranscript.Speech("you can find the cause"));
        Assert.Equal("thanks for joining", VoiceTranscript.Speech("thanks for joining"));
    }

    [Fact]
    public void SignOffsAndLoopsAreTidied()
    {
        Assert.Equal("and that is our roadmap.", VoiceTranscript.Speech("and that is our roadmap. Thank you for watching this video."));
        Assert.Equal("the release went out.", VoiceTranscript.Speech("the release went out. Please subscribe."));
        Assert.Equal("the fix took one line.", VoiceTranscript.Speech("the fix took one line. Thanks for watching! Please subscribe"));
        Assert.Equal("the fix took one line,", VoiceTranscript.Speech("the fix took one line, thank you."));
        Assert.Equal("thank you for watching the latency graph with me", VoiceTranscript.Speech("thank you for watching the latency graph with me"));
        Func<IReadOnlyList<string>, bool> expected = p => p.SequenceEqual(new[] { "thank", "you" });
        Assert.Equal("the whole story and thank you", VoiceTranscript.Speech("the whole story and thank you", expected));
        Assert.Equal("Thank you.", VoiceTranscript.Speech("Thank you.", expected));
        Assert.Equal("the whole story.", VoiceTranscript.Speech("the whole story. Thanks for watching", expected));
        Assert.Null(VoiceTranscript.Speech("you", _ => true));
        Assert.Equal("the checkout page", VoiceTranscript.Speech("the the the the checkout page"));
        Assert.Equal("it was very very slow", VoiceTranscript.Speech("it was very very slow"));
        Assert.Equal("slow,", VoiceTranscript.Speech("slow, slow. Slow slow"));
        Assert.Null(VoiceTranscript.Speech("you you you"));
    }

    [Fact]
    public void TheCatalogueHasTheMacsIdsAndOnlyThoseMakePaths()
    {
        Assert.Equal(new[] { "tiny.en", "base.en", "small.en", "large-v3-turbo" }, WhisperModelCatalog.Models.Select(m => m.Id));
        Assert.All(WhisperModelCatalog.Models, m => Assert.True(m.DisplayName.Length > 0 && m.ApproximateMegabytes > 0 && m.Url.StartsWith("https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-")));
        Assert.Equal("small.en", WhisperModelCatalog.RecommendedId);
        Assert.True(WhisperModelCatalog.IsValid("base.en"));
        foreach (var bad in new[] { "", "base", "../base.en", "base.en/..", "BASE.EN", "ggml-base.en.bin", "small.en ", "large-v3" })
        {
            Assert.False(WhisperModelCatalog.IsValid(bad));
            Assert.Null(WhisperModelCatalog.RelativePath(bad));
        }
        Assert.Equal("ggml-base.en.bin", WhisperModelCatalog.RelativePath("base.en"));
    }

    [Fact]
    public void ChoosingTheModelToRun()
    {
        var r = WhisperModelCatalog.RecommendedId;
        Assert.Equal(r, WhisperModelCatalog.ModelToRun("", new[] { r, "tiny.en" }));
        Assert.Equal("tiny.en", WhisperModelCatalog.ModelToRun("", new[] { "base.en", "tiny.en" }));
        Assert.Null(WhisperModelCatalog.ModelToRun("", Array.Empty<string>()));
        Assert.Equal("base.en", WhisperModelCatalog.ModelToRun("base.en", new[] { "base.en", r }));
        Assert.Null(WhisperModelCatalog.ModelToRun("base.en", new[] { r }));
        Assert.Equal(r, WhisperModelCatalog.ModelToRun("../x", new[] { r }));
        Assert.Null(WhisperModelCatalog.ModelToRun("", new[] { "weird" }));
        Assert.Equal("about 147 MB", WhisperModelCatalog.SizeDescription(146_700_000));
        Assert.Equal("about 1.6 GB", WhisperModelCatalog.SizeDescription(1_638_500_000));
        Assert.Equal("under 1 MB", WhisperModelCatalog.SizeDescription(400_000));
        Assert.Null(WhisperModelCatalog.SizeDescription(-5));
    }

    [Fact]
    public void RollingSamplesKeepTheNewest()
    {
        var r = new RollingSamples(5);
        r.Append(new float[] { 1, 2, 3 });
        r.Append(new float[] { 4, 5, 6, 7 });
        Assert.Equal(new float[] { 3, 4, 5, 6, 7 }, r.Latest(10));
        Assert.Equal(new float[] { 6, 7 }, r.Latest(2));
        Assert.Equal(5, r.Count);
        Assert.Equal(7, r.TotalAppended);
        var c = new RollingSamples(4);
        c.Append(new float[] { 1, 2, 3 }); c.Clear();
        Assert.True(c.Latest(4).Length == 0 && c.Count == 0);
        c.Append(new float[] { 9 });
        Assert.Equal(new float[] { 9 }, c.Latest(4));
        var h = new RollingSamples(3);
        h.Append(Enumerable.Range(0, 1000).Select(i => (float)i).ToArray());
        Assert.Equal(new float[] { 997, 998, 999 }, h.Latest(3));
        Assert.True(h.Latest(0).Length == 0 && h.Latest(-1).Length == 0);
        Assert.Equal(0, RollingSamples.Rms(Array.Empty<float>()));
        Assert.Equal(0.5f, RollingSamples.Rms(new[] { 0.5f, -0.5f, 0.5f, -0.5f }));
        Assert.Equal(0, RollingSamples.Rms(new[] { float.NaN, 1 }));
    }

    private static readonly string[] Words = "Good morning everyone and thanks for joining today I want to walk you through how a small team can find the cause of a slow checkout page".Split(' ');
    private static readonly C On = new(TeleprompterMode.Voice, true, true, true);
    private static readonly C Off = new(TeleprompterMode.Voice, false, true, true);

    private static VoiceFollowCore Listening(int position = 0) { var v = new VoiceFollowCore(Words, position); v.Update(On); return v; }

    [Fact]
    public void ListensOnlyWhenRunningInVoiceWithTheWindowShowing()
    {
        Assert.True(VoiceFollowCore.ShouldListen(On));
        Assert.False(VoiceFollowCore.ShouldListen(Off));
        Assert.False(VoiceFollowCore.ShouldListen(new C(TeleprompterMode.Voice, true, false, true)));
        Assert.False(VoiceFollowCore.ShouldListen(new C(TeleprompterMode.Voice, true, true, false)));
        Assert.False(VoiceFollowCore.ShouldListen(new C(TeleprompterMode.Pace, true, true, true)));
        Assert.False(VoiceFollowCore.ShouldListen(new C(TeleprompterMode.Manual, true, true, true)));
    }

    [Fact]
    public void StartAndStopAreAskedForOnlyOnChanges()
    {
        var v = new VoiceFollowCore(Words, 0);
        Assert.Equal(VoiceFollowCore.Command.Start, v.Update(On));
        Assert.Null(v.Update(On));
        Assert.Equal(VoiceFollowCore.Command.Stop, v.Update(Off));
        Assert.Null(v.Update(Off));
        Assert.Equal(VoiceFollowCore.Command.Start, v.Update(On));
        Assert.Equal(VoiceFollowCore.Command.Stop, v.Update(new C(TeleprompterMode.Manual, true, true, true)));
        Assert.Equal(VoiceFollowCore.Command.Start, v.Update(On));
        Assert.Equal(VoiceFollowCore.Command.Stop, v.Update(new C(TeleprompterMode.Voice, true, false, true)));
        Assert.False(v.IsListening);
        var s = Listening();
        Assert.Equal(VoiceFollowCore.Command.Stop, s.StopAll());
        Assert.Null(s.StopAll());
    }

    [Fact]
    public void HeardSpeechMovesTheCursorOnlyWhileListening()
    {
        var v = Listening();
        Assert.Equal(7, v.Hear("Good morning everyone and thanks for joining"));
        Assert.Null(v.Hear("[BLANK_AUDIO]"));
        Assert.Null(v.Hear("Thank you."));
        var idle = new VoiceFollowCore(Words, 0);
        Assert.Null(idle.Hear("Good morning everyone and thanks for joining"));
        Assert.Equal(0, idle.Position);
    }

    [Fact]
    public void NudgesReanchorAndClearWhileListening()
    {
        var v = Listening();
        Assert.Equal(8, v.Hear("Good morning everyone and thanks for joining today"));
        Assert.Equal(VoiceFollowCore.Command.Clear, v.Moved(0));
        Assert.Equal(0, v.Position);
        Assert.Null(v.Hear("Good morning everyone and thanks for joining today"));
        Assert.Equal(0, v.Position);

        var p = Listening();
        p.Hear("Good morning everyone and thanks for joining");
        p.Update(Off);
        Assert.Null(p.Moved(20));
        Assert.Equal(20, p.Position);
        p.Update(On);
        Assert.Equal(25, p.Hear("can find the cause of a slow"));

        var same = Listening();
        same.Hear("Good morning everyone and thanks for joining");
        Assert.Equal(VoiceFollowCore.Command.Clear, same.Moved(7));
        Assert.Null(same.Hear("Good morning everyone and thanks for joining"));
        Assert.Equal(13, same.Hear("and thanks for joining today I want to walk you"));

        var idle = new VoiceFollowCore(Words, 7);
        Assert.Null(idle.Moved(7));
        Assert.Null(idle.Moved(3));
        Assert.Equal(3, idle.Position);
    }

    [Fact]
    public void ANudgeBackOntoTheMatchedWordIsNotUndoneByTheSameSpeech()
    {
        var v = Listening();
        Assert.Equal(7, v.Hear("Good morning everyone and thanks for joining"));
        Assert.Equal(9, VoiceEase.Target(7, Words.Length));
        Assert.Equal(VoiceFollowCore.Command.Clear, v.Moved(7));
        Assert.Null(v.Hear("Good morning everyone and thanks for joining"));
        Assert.Null(v.Hear("morning everyone and thanks for joining"));
        Assert.Equal(7, v.Position);
    }

    [Fact]
    public void ANewScriptRebuildsTheAlignerAndAnchorsFollowTheRun()
    {
        var v = Listening();
        v.Hear("Good morning everyone and thanks for joining");
        Assert.Equal(VoiceFollowCore.Command.Clear, v.Load(new[] { "Thank", "you", "all", "for", "coming", "along", "this", "afternoon" }, 2));
        Assert.Equal(2, v.Position);
        Assert.Equal(6, v.Hear("Thank you all for coming along"));

        var a = new VoiceFollowCore(Words, 0);
        Assert.Equal(VoiceFollowCore.Command.Start, a.Update(On, 20));
        Assert.Equal(20, a.Position);
        Assert.Equal(26, a.Hear("the cause of a slow checkout"));

        var g = Listening();
        g.Hear("Good morning everyone and thanks for joining");
        g.Update(Off, 9);
        Assert.Equal(VoiceFollowCore.Command.Start, g.Update(On, 9));
        Assert.Equal(7, g.Position);
        g.Update(Off, 15); g.Update(On, 15);
        Assert.Equal(15, g.Position);
        g.Update(Off, 2); g.Update(On, 2);
        Assert.Equal(2, g.Position);

        var m = new VoiceFollowCore(Words, 0);
        Assert.Null(m.Update(new C(TeleprompterMode.Pace, true, true, true), 12));
        Assert.Equal(0, m.Position);
        Assert.Equal(VoiceFollowCore.Command.Start, m.Update(On, 18));
        Assert.Equal(18, m.Position);
    }

    [Fact]
    public void AHallucinatedSignOffIsNotFollowedButAScriptedOneIs()
    {
        var v = new VoiceFollowCore("So that is the whole story and thank you".Split(' '), 4);
        v.Update(On, 4);
        Assert.Equal(9, v.Hear("the whole story and thank you"));
        Assert.Equal(7, Listening().Hear("Good morning everyone and thanks for joining. Thanks for watching!"));
        var f = Listening();
        f.Failed();
        Assert.False(f.IsListening);
        Assert.Null(f.Hear("Good morning everyone and thanks for joining"));
        Assert.Equal(VoiceFollowCore.Command.Start, f.Update(On));
    }

    [Fact]
    public void MicrophoneAccessDecidesTheFirstStep()
    {
        Assert.Equal(new VoiceFollowCore.StartStep("base.en", false, null), VoiceFollowCore.StartStepFor("base.en", VoiceFollowCore.MicrophoneAccess.Authorised));
        Assert.Equal(new VoiceFollowCore.StartStep(null, true, null), VoiceFollowCore.StartStepFor("base.en", VoiceFollowCore.MicrophoneAccess.NotDetermined));
        Assert.Equal(VoiceFollowCore.MicrophoneDeniedMessage, VoiceFollowCore.StartStepFor("base.en", VoiceFollowCore.MicrophoneAccess.Denied).Failure);
        Assert.Equal(VoiceFollowCore.NeedsModelMessage, VoiceFollowCore.StartStepFor(null, VoiceFollowCore.MicrophoneAccess.NotDetermined).Failure);
        Assert.Equal("Download a speech model first", VoiceFollowCore.NeedsModelMessage);
    }

    [Fact]
    public void EasingIsFrameRateIndependentAndNeverOvershoots()
    {
        var next = VoiceEase.Step(10, 20, 1.0 / 60);
        Assert.True(next > 10 && next < 20);
        double a = 10, b = 10;
        for (var i = 0; i < 60; i++) a = VoiceEase.Step(a, 20, 1.0 / 60);
        for (var i = 0; i < 120; i++) b = VoiceEase.Step(b, 20, 1.0 / 120);
        Assert.True(Math.Abs(a - b) < 0.001);
        Assert.True(a > 19);
        Assert.Equal(20, VoiceEase.Step(19.995, 20, 1.0 / 60));
        Assert.Equal(20, VoiceEase.Step(10, 20, 100));
        Assert.Equal(20, VoiceEase.Step(20, 20, 1.0 / 60));
        Assert.Equal(10, VoiceEase.Step(10, 20, 0));
        Assert.Equal(10, VoiceEase.Step(10, 20, -1));
        Assert.Equal(10, VoiceEase.Step(10, 20, double.NaN));
        Assert.Equal(10, VoiceEase.Step(10, double.PositiveInfinity, 1.0 / 60));
        Assert.Equal(10 + VoiceEase.LookAheadWords, VoiceEase.Target(10, 100));
        Assert.Equal(100, VoiceEase.Target(99, 100));
        Assert.Equal(0, VoiceEase.Target(0, 0));
    }
}
