using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Teleprompter;
using Xunit;

namespace Perch.Pointer.Tests;

public class TeleprompterTests
{
    [Fact]
    public void SettingsRoundTripAndClamp()
    {
        var s = new TeleprompterSettings
        {
            Mode = TeleprompterMode.Voice,
            Wpm = 999,
            Opacity = 0.01,
            FontSize = 500,
            LineSpacing = 9.0,
            SideMargin = -50,
            Mirror = true,
            GuideBand = false,
            ClickThrough = true,
            ExcludeFromCapture = false,
            Countdown = false,
            SnapToTop = true,
            ClickerStepsBySentence = false,
            VoiceModel = "small.en",
            MicrophoneID = "mic-1",
            Keys = new Dictionary<string, TeleprompterKey>(StringComparer.Ordinal)
            {
                ["show"] = new(49, new[] { "CONTROL", "bad", "shift", "control" }),
                ["unknown"] = new(1, new[] { "command" }),
            },
        };
        var clamped = s.Clamped();
        Assert.Equal(TeleprompterSettings.MaxWpm, clamped.Wpm);
        Assert.Equal(TeleprompterSettings.MinOpacity, clamped.Opacity);
        Assert.Equal(TeleprompterSettings.MaxFontSize, clamped.FontSize);
        Assert.Equal(TeleprompterSettings.MaxLineSpacing, clamped.LineSpacing);
        Assert.Equal(TeleprompterSettings.MinSideMargin, clamped.SideMargin);
        Assert.Single(clamped.Keys);
        Assert.Equal(new[] { "control", "shift" }, clamped.Keys["show"].Modifiers);

        var json = JsonSerializer.Serialize(clamped);
        Assert.Contains("\"microphoneID\":\"mic-1\"", json);
        var back = JsonSerializer.Deserialize<TeleprompterSettings>(json);
        Assert.NotNull(back);
        Assert.Equal(clamped, back);
    }

    [Fact]
    public void CleanerAndStatsStripMarkupAndKeepSpokenText()
    {
        const string raw = "---\ntitle: Demo Talk\n---\n# Intro\n%% secret comment %%\n[pause] Hello **world** from [[notes|Perch]] #tag\n## Related\n- ignored link\n";
        var res = ScriptCleaner.Clean(raw, new CleanerOptions());
        Assert.Equal("Demo Talk", res.Title);
        var spoken = ScriptStats.SpokenWords(res.Blocks);
        Assert.Equal(new[] { "Hello", "world", "from", "Perch" }, spoken);
        Assert.Contains(res.Removed, r => r.Rule == "frontMatter");
        Assert.Contains(res.Removed, r => r.Rule == "comments");
        Assert.Contains(res.Blocks, b => b is ScriptBlock.Direction d && d.Text == "pause");
        Assert.Contains(res.Removed, r => r.Rule == "relatedSections");
    }

    [Fact]
    public void TextExtractionAndImportSupportHandleDocxOdtPptxAndHtml()
    {
        const string docx = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Hello</w:t></w:r><w:r><w:t> world</w:t></w:r></w:p></w:body></w:document>";
        Assert.Equal(new[] { "Hello world" }, TextExtraction.DocxParagraphs(Encoding.UTF8.GetBytes(docx)));

        const string odt = "<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\"><office:body><office:text><text:p>First line</text:p><text:h>Heading</text:h></office:text></office:body></office:document-content>";
        Assert.Equal(new[] { "First line", "Heading" }, TextExtraction.OdtParagraphs(Encoding.UTF8.GetBytes(odt)));

        Assert.Equal("A & B < C", TextExtraction.DecodeEntities("A &amp; B &lt; C"));
        Assert.Equal(ImportFormat.Pdf, ImportFormatDetector.Detect("pdf"));
        Assert.Equal(ImportFormat.Odt, ImportFormatDetector.Detect(".ODT"));
        Assert.False(ZipPathGuard.IsSafe("../evil.xml"));
        Assert.True(ZipPathGuard.IsSafe("word/document.xml"));
        Assert.False(XmlGuard.IsSafe(Encoding.UTF8.GetBytes("<!DOCTYPE foo>")));
        Assert.Equal("my_talk", ImportText.TitleFromFilename("my_talk.md"));
        Assert.Equal("Hello & bye", ImportText.StripTags("<p>Hello &amp; <b>bye</b></p>"));
    }

    [Fact]
    public void RunLayoutCountdownAndProgressBehaveConsistently()
    {
        var run = new TeleprompterRun(TeleprompterMode.Manual);
        run.Play();
        run.Advance(1.0, 120, 100);
        Assert.Equal(0.0, run.Position);

        run.SetMode(TeleprompterMode.Pace);
        run.Advance(1.0, 120, 100);
        Assert.Equal(2.0, run.Position, 3);
        run.ToggleVoice();
        Assert.Equal(TeleprompterMode.Voice, run.Mode);
        run.ToggleVoice();
        Assert.Equal(TeleprompterMode.Pace, run.Mode);

        Assert.Equal(150, TeleprompterRun.WpmForFinishingIn(2.0, 300));
        Assert.Equal(3, TeleprompterCountdown.Value(0.1));
        Assert.Equal(1, TeleprompterCountdown.Value(2.5));
        Assert.Null(TeleprompterCountdown.Value(3.0));
        Assert.Equal(FrameClock.MaxDelta, FrameClock.Delta(1.0, 10.0));

        var map = new ScrollLineMap(new[] { 0.0, 0.0, 40.0, 40.0 }, 80.0);
        Assert.Equal(20.0, map.YAt(1.0), 3);
        Assert.Equal(1.0, map.PositionAtY(20.0), 3);

        var prog = new TeleprompterProgress(50, 100, TeleprompterProgress.TotalSeconds(100, 100));
        Assert.Equal(0.5, prog.Fraction, 3);
        Assert.Equal("0:30", TeleprompterProgress.Clock(prog.Remaining));
        Assert.Equal("1:00", TeleprompterProgress.Clock(60));

        var debounce = new PositionSaveDebounce(0, 0, 5.0);
        Assert.False(debounce.ShouldSave(0.5, 2.0));
        Assert.True(debounce.ShouldSave(2.0, 6.0));
        debounce.MarkSaved(2.0, 6.0);
        Assert.Equal(2.0, debounce.SavedPosition);
    }

    [Fact]
    public void PlacementAndCaptureProbeUseTopLeftCoordinates()
    {
        var screen = new PrompterRect(0, 0, 1920, 1080);
        var snapped = TeleprompterPlacement.DefaultFrame(screen, snapToTop: true);
        Assert.Equal(0, snapped.Y);
        Assert.Equal(960, snapped.MidX, 0);

        var encoded = TeleprompterPlacement.Encode(snapped);
        Assert.Equal(snapped, TeleprompterPlacement.Decode(encoded));
        Assert.Equal(0, TeleprompterPlacement.BestDisplay(snapped, new[] { screen, new PrompterRect(1920, 0, 1920, 1080) }));

        var strip = CaptureProbe.StripFrame(snapped);
        var px = CaptureProbe.PixelRect(strip, screen, 1920, 1080);
        Assert.Equal(strip.X, px.X, 1);
        Assert.Equal(strip.Y, px.Y, 1);
        Assert.True(CaptureProbe.IsMagenta(255, 0, 255));
        Assert.Equal(CaptureProbe.Presence.Absent, CaptureProbe.ClassifyPresence(0, 100));
        Assert.IsType<CaptureProbe.Step.CaptureTest>(CaptureProbe.NextStep(false, null, Array.Empty<CaptureProbe.Presence>()));
        Assert.IsType<CaptureProbe.Step.Done>(CaptureProbe.NextStep(false, null, new[] { CaptureProbe.Presence.Present }));
    }

    [Fact]
    public void ScriptLibraryReloadTrackerPositionCarryAndPendingWritesWork()
    {
        var tmp = Path.Combine(Path.GetTempPath(), "perch-tp-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            var lib = new ScriptLibrary(tmp);
            var id = Guid.NewGuid().ToString("D");
            var s = new StoredScript(id, "Keynote", "Hello everyone today we launch Perch", null, null, false, 3.0, true, DateTimeOffset.UtcNow);
            lib.Save(s);
            var loaded = lib.Load(id);
            Assert.NotNull(loaded);
            Assert.Equal("Keynote", loaded!.Title);
            Assert.Single(lib.List());
            lib.Delete(id);
            Assert.Empty(lib.List());
        }
        finally
        {
            if (Directory.Exists(tmp)) Directory.Delete(tmp, true);
        }

        var oldWords = new[] { "alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta" };
        var newWords = new[] { "intro", "one", "alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta" };
        Assert.Equal(2.0, PositionCarry.PositionAfterReloading(oldWords, newWords, 0.0), 3);

        var tracker = new ReloadTracker();
        var t1 = tracker.Begin("a");
        var t2 = tracker.Begin("a");
        Assert.False(tracker.Accepts(t1, "a"));
        Assert.True(tracker.Accepts(t2, "a"));
        Assert.False(tracker.Accepts(t2, "b"));

        var pending = new PendingLibraryWrites();
        var script1 = new StoredScript("s1", "One", "text", null, null, false, 0, false, DateTimeOffset.UtcNow);
        var script2 = script1.Clone();
        script2.Position = 12;
        Assert.True(pending.Save(script1));
        Assert.False(pending.Save(script2));
        var taken = pending.Take();
        var only = Assert.Single(taken);
        Assert.Equal(12, Assert.IsType<PendingLibraryWrites.Write.Save>(only).Script.Position);
    }

    [Fact]
    public void AlignerVoiceFollowAndWhisperCatalogBehaveAsExpected()
    {
        var words = new[] { "Good", "morning", "everyone", "welcome", "to", "the", "annual", "product", "keynote", "today" };
        var aligner = new ScriptAligner(words, 0);
        var hit = aligner.Hear("good morning everyone welcome");
        Assert.NotNull(hit);
        Assert.True(hit >= 2);

        Assert.Null(VoiceTranscript.Speech("thank you for watching"));
        Assert.Equal("hello world", VoiceTranscript.Speech("[music] hello world thank you"));

        var ring = new RollingSamples(4);
        ring.Append(new float[] { 1, 2, 3, 4, 5, 6 });
        Assert.Equal(new float[] { 3, 4, 5, 6 }, ring.Latest(4));
        Assert.True(RollingSamples.Rms(new float[] { 0.5f, -0.5f }) > 0.4f);

        var core = new VoiceFollowCore(words, 0);
        Assert.Equal(VoiceFollowCore.Command.Start, core.Update(new(TeleprompterMode.Voice, true, true, true)));
        Assert.Equal(VoiceFollowCore.Command.Stop, core.Update(new(TeleprompterMode.Manual, true, true, true)));
        Assert.IsType<VoiceFollowCore.StartStep.Fail>(VoiceFollowCore.DecideStartStep(null, VoiceFollowCore.MicrophoneAccess.Authorised));
        Assert.IsType<VoiceFollowCore.StartStep.Start>(VoiceFollowCore.DecideStartStep("small.en", VoiceFollowCore.MicrophoneAccess.Authorised));
        Assert.True(VoiceEase.Step(0, 10, 0.25) > 5);

        Assert.Equal(new[] { "tiny.en", "base.en", "small.en", "large-v3-turbo" }, WhisperModelCatalog.Models.Select(m => m.Id));
        Assert.Equal("small.en", WhisperModelCatalog.RecommendedId);
        Assert.All(WhisperModelCatalog.Models, m => Assert.StartsWith("https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-", m.DownloadUrl));
        Assert.EndsWith(".bin", WhisperModelCatalog.ModelFileName("small.en"));
    }

    [Fact]
    public void AutomationAndPageTextValidateStrictly()
    {
        Assert.Equal(300, TeleprompterAutomation.Wpm(new AutomationInvocation("teleprompter.speed", JsonNode.Parse("""{"wpm":500}""")!.AsObject())));
        Assert.NotNull(TeleprompterAutomation.Problem(new AutomationInvocation("teleprompter.speed", new JsonObject())));
        Assert.NotNull(TeleprompterAutomation.Problem(new AutomationInvocation("teleprompter.jump", new JsonObject { ["sentences"] = 1.5 })));
        Assert.NotNull(TeleprompterAutomation.Problem(new AutomationInvocation("teleprompter.jump", new JsonObject { ["sentences"] = 1.0, ["sections"] = 1.0 })));
        Assert.Equal(new TeleprompterAutomation.JumpMove.Sentences(-2), TeleprompterAutomation.Jump(new AutomationInvocation("teleprompter.jump", JsonNode.Parse("""{"sentences":-2}""")!.AsObject())));
        Assert.NotNull(TeleprompterAutomation.FilePath(new AutomationInvocation("teleprompter.load", new JsonObject { ["file"] = @"C:\Users\me\talk.md" })));
        Assert.NotNull(TeleprompterAutomation.FilePath(new AutomationInvocation("teleprompter.load", new JsonObject { ["file"] = @"\\server\share\talk.md" })));
        Assert.NotNull(TeleprompterAutomation.FilePath(new AutomationInvocation("teleprompter.load", new JsonObject { ["file"] = "/tmp/talk.md" })));
        Assert.Null(TeleprompterAutomation.FilePath(new AutomationInvocation("teleprompter.load", new JsonObject { ["file"] = "talk.md" })));
        Assert.True(TeleprompterAutomation.RunsInBackground(new AutomationInvocation("teleprompter.open", new JsonObject { ["name"] = "Intro" })));
        Assert.False(TeleprompterAutomation.RunsInBackground(new AutomationInvocation("teleprompter.load", new JsonObject { ["text"] = "Hi" })));

        var state = TeleprompterAutomation.StateFeature(true, false, TeleprompterMode.Pace, "Keynote");
        Assert.Equal(true, state["showing"]?.GetValue<bool>());
        Assert.Equal("pace", state["mode"]?.GetValue<string>());
        Assert.Equal("Keynote", state["script"]?.GetValue<string>());

        var scripts = new[]
        {
            new StoredScript("abc", "Team update", "hi", null, null, false, 0, false, DateTimeOffset.UtcNow),
            new StoredScript("def", "Team retrospective", "hi", null, null, false, 0, false, DateTimeOffset.UtcNow),
        };
        Assert.Equal("abc", TeleprompterAutomation.Match(scripts, "team update", null).Script?.Id);
        Assert.Equal("ambiguous", TeleprompterAutomation.Match(scripts, "team", null).Code);
        Assert.Equal("not-found", TeleprompterAutomation.Match(scripts, "missing", null).Code);

        Assert.Equal(2.5, TeleprompterPageText.MinutesFrom("2:30"));
        Assert.Equal("1,200 words", TeleprompterPageText.Words(1200));
        Assert.Contains("Removed", TeleprompterPageText.RemovedSummary(new[] { new RemovedItem("comments", "x") }));
    }
}
