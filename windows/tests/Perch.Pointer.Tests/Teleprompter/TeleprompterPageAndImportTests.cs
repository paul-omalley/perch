using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Teleprompter;
using Xunit;
using static Perch.Pointer.Tests.Teleprompter.T;

namespace Perch.Pointer.Tests.Teleprompter;

// Ports of the Mac's TeleprompterPageModelTests, TeleprompterImportSupportTests, the pure parts of TeleprompterAutomationTests,
// TeleprompterCaptureProbeTests (top-left coordinates) and TeleprompterSettingsTests.
public class TeleprompterPageAndImportTests
{
    [Fact]
    public void MinutesAreReadAsWholeDecimalOrMinutesAndSeconds()
    {
        foreach (var (text, m) in new[] { ("5", 5.0), (" 10 ", 10), ("4.5", 4.5), ("4,5", 4.5), ("4:30", 4.5), ("0:45", 0.75), ("12 min", 12), ("600", 600) }) Assert.Equal(m, TeleprompterPageText.Minutes(text));
        foreach (var text in new[] { "", "  ", "abc", "0", "0:00", "-3", "4:75", "4:3:2", "1e3", "601", "nan", "inf", "4:", ":30", "5..5" }) Assert.Null(TeleprompterPageText.Minutes(text));
    }

    [Fact]
    public void FinishingInATimeAndTheWordsForPaceAndTime()
    {
        Assert.Equal((150, "That is 150 words a minute."), TeleprompterPageText.Finish(10, 1500));
        Assert.Equal((300, "The fastest pace is 300 words a minute, so the script takes about 5 minutes."), TeleprompterPageText.Finish(2, 1500));
        Assert.Equal((60, "The slowest pace is 60 words a minute, so the script takes about 2 minutes."), TeleprompterPageText.Finish(10, 100));
        Assert.Null(TeleprompterPageText.Finish(5, 0));
        Assert.Equal(TeleprompterRun.WpmForFinishingIn(7, 1000), TeleprompterPageText.Finish(7, 1000)!.Value.Wpm);
        Assert.Equal("150 words a minute", TeleprompterPageText.Wpm(150));
        Assert.Equal("1 word", TeleprompterPageText.Words(1)); Assert.Equal("0 words", TeleprompterPageText.Words(0));
        Assert.Equal("1,240 words", TeleprompterPageText.Words(1240)); Assert.Equal("1,234,567 words", TeleprompterPageText.Words(1_234_567));
        foreach (var (s, text) in new[] { (0.0, "no time"), (30, "under a minute"), (70, "about 1 minute"), (150, "about 3 minutes"), (3600, "about 1 hour"), (3900, "about 1 hour 5 minutes"), (7260, "about 2 hours 1 minute"), (double.NaN, "no time"), (-5, "no time") })
            Assert.Equal(text, TeleprompterPageText.Duration(s));
        Assert.Equal("1,240 words, about 8 minutes at 150 words a minute", TeleprompterPageText.Summary(1240, 150));
        Assert.Equal("Nothing to read", TeleprompterPageText.Summary(0, 150));
    }

    private static RemovedItem R(string rule, string text) => new(rule, text);

    [Fact]
    public void TheRemovedSummaryCountsEachRuleInTheCleanersOrder()
    {
        Assert.Equal("Nothing was removed.", TeleprompterPageText.RemovedSummary(Array.Empty<RemovedItem>()));
        Assert.Equal("Removed the front matter, 3 comments, 1 callout and 2 tags, tasks or footnotes.", TeleprompterPageText.RemovedSummary(new[]
        { R("tagsAndTasks", "#a"), R("comments", "x"), R("frontMatter", "title: A"), R("comments", "y"), R("callouts", "[!note]"), R("tagsAndTasks", "- [ ] b"), R("comments", "z") }));
        Assert.Equal("Removed 1 embed.", TeleprompterPageText.RemovedSummary(new[] { R("wikiLinks", "![[a]]") }));
        Assert.Equal("Removed 2 code or query blocks.", TeleprompterPageText.RemovedSummary(new[] { R("codeAndQueries", "x"), R("codeAndQueries", "y") }));
        Assert.Equal("Removed 1 image or link reference, 1 related or links section and 1 other item.", TeleprompterPageText.RemovedSummary(new[] { R("markdown", "![a](b)"), R("relatedSections", "## Links"), R("someday", "?") }));
        Assert.Equal("Removed 2 speaker names.", TeleprompterPageText.RemovedSummary(new[] { R("speakerLabels", "Paul:"), R("speakerLabels", "Alex:") }));
        Assert.Equal("Removed 1 related or links section and 1 speaker name.", TeleprompterPageText.RemovedSummary(new[] { R("relatedSections", "## Links"), R("speakerLabels", "Paul:") }));
        Assert.Equal("Front matter", TeleprompterPageText.RuleTitle("frontMatter")); Assert.Equal("Embed", TeleprompterPageText.RuleTitle("wikiLinks"));
        Assert.Equal("Other", TeleprompterPageText.RuleTitle("someday")); Assert.Equal("Speaker label", TeleprompterPageText.RuleTitle("speakerLabels"));
        Assert.Equal("Script or Say", TeleprompterPageText.OrList(new[] { "Script", "Say" }));
        Assert.Equal("Related, Links or References", TeleprompterPageText.OrList(new[] { "Related", "Links", "References" }));
        Assert.Equal("Notes", TeleprompterPageText.OrList(new[] { "Notes" }));
        Assert.Equal("(none set)", TeleprompterPageText.OrList(Array.Empty<string>()));
    }

    private static ScriptSummary Sum(string title, string? source = null, bool pinned = false) =>
        ScriptSummary.Of(new StoredScript { Title = title, Raw = "words", SourcePath = source, Pinned = pinned, LastOpened = DateTimeOffset.FromUnixTimeSeconds(1_000) }, true);

    [Fact]
    public void TheLibraryListGroupsAndMenus()
    {
        var full = new StoredScript { Title = "Talk", Raw = string.Concat(Enumerable.Repeat("word ", 1000)), SourcePath = "/x/t.md", UseRaw = true, Pinned = true, LastOpened = DateTimeOffset.FromUnixTimeSeconds(5) };
        var s = ScriptSummary.Of(full, false);
        Assert.True(s.Id == full.Id && s.Title == "Talk" && s.SourcePath == "/x/t.md" && s.Pinned && s.UseRaw && !s.SourceExists && s.RawWordCount == 1000);
        ScriptSummary a = Sum("A pasted"), b = Sum("B file", "/x/b.md"), c = Sum("C pinned file", "/x/c.md", true), d = Sum("D pinned paste", pinned: true), e = Sum("E file", "/x/e.md");
        var groups = TeleprompterLibraryGroups.Make(new[] { a, b, c, d, e });
        Assert.Equal(new[] { "pinned", "files", "recent" }, groups.Select(g => g.Id));
        Assert.Equal(new[] { "Pinned", "From files", "Pasted (recent)" }, groups.Select(g => g.Title));
        Assert.Equal(new[] { "C pinned file", "D pinned paste" }, groups[0].Scripts.Select(x => x.Title));
        Assert.Equal(new[] { "B file", "E file" }, groups[1].Scripts.Select(x => x.Title));
        Assert.Equal(new[] { "A pasted" }, groups[2].Scripts.Select(x => x.Title));
        Assert.Equal(new[] { "files" }, TeleprompterLibraryGroups.Make(new[] { b }).Select(g => g.Id));
        Assert.Empty(TeleprompterLibraryGroups.Make(Array.Empty<ScriptSummary>()));
        Assert.Equal(new[] { "rename", "pin", "delete" }, TeleprompterScriptMenu.Entries(Sum("A")).Where(x => x.Id != null).Select(x => x.Id));
        var file = TeleprompterScriptMenu.Entries(Sum("B", "/x/b.md", true));
        Assert.Equal(new[] { "rename", "pin", "reload", "reveal", "delete" }, file.Where(x => x.Id != null).Select(x => x.Id));
        Assert.Contains(new TeleprompterScriptMenu.Entry("pin", "Unpin"), file);
        Assert.True(file.Last().Destructive);
    }

    [Fact]
    public void SourceLinesAndRecentNotes()
    {
        var home = OperatingSystem.IsWindows() ? @"C:\Users\p" : "/Users/p";
        var sep = Path.DirectorySeparatorChar;
        Assert.Equal("Pasted text", TeleprompterPageText.Source(null, home, true));
        Assert.Equal($"~{sep}Notes{sep}Talk.md", TeleprompterPageText.Source($"{home}{sep}Notes{sep}Talk.md", home, true));
        Assert.Equal($"{home}a{sep}Talk.md", TeleprompterPageText.Source($"{home}a{sep}Talk.md", home, true));
        Assert.Equal("/Volumes/X/Talk.md (the file is missing, so the stored copy is used)", TeleprompterPageText.Source("/Volumes/X/Talk.md", home, false));
        var opened = DateTimeOffset.FromUnixTimeSeconds(1_000_000); var day = TimeSpan.FromDays(1);
        Assert.Equal("Removed in 30 days unless you pin it", TeleprompterPageText.RecentNote(opened, opened));
        Assert.Equal("Removed in 12 days unless you pin it", TeleprompterPageText.RecentNote(opened, opened + 18 * day));
        Assert.Equal("Removed in 1 day unless you pin it", TeleprompterPageText.RecentNote(opened, opened + 29.2 * day));
        Assert.Equal("Removed when Perch next starts unless you pin it", TeleprompterPageText.RecentNote(opened, opened + 31 * day));
        Assert.Equal("Removed in 30 days unless you pin it", TeleprompterPageText.RecentNote(opened + day, opened));
    }

    [Fact]
    public void TheVoiceStatusAndModelRows()
    {
        var needs = new TeleprompterVoiceStatusText.Status(TeleprompterVoiceStatusText.StatusKind.Failed, VoiceFollowCore.NeedsModelMessage);
        Assert.Equal((TeleprompterVoiceStatusText.Ready, false), TeleprompterVoiceStatusText.Line(needs, new HashSet<string> { "small.en" }, "small.en"));
        Assert.Equal((TeleprompterVoiceStatusText.NoModel, false), TeleprompterVoiceStatusText.Line(needs, new HashSet<string>(), "small.en"));
        Assert.Equal((TeleprompterVoiceStatusText.ChosenMissing, false), TeleprompterVoiceStatusText.Line(needs, new HashSet<string> { "base.en" }, "small.en"));
        Assert.Equal(("The microphone is not allowed", true), TeleprompterVoiceStatusText.Line(new(TeleprompterVoiceStatusText.StatusKind.Failed, "The microphone is not allowed"), new HashSet<string> { "small.en" }, "small.en"));
        Assert.Equal("Listening", TeleprompterVoiceStatusText.Line(new(TeleprompterVoiceStatusText.StatusKind.Listening), new HashSet<string> { "small.en" }, "small.en").Text);
        Assert.Equal("Loading the model", TeleprompterVoiceStatusText.Line(new(TeleprompterVoiceStatusText.StatusKind.Preparing, "Loading the model"), new HashSet<string>(), "small.en").Text);
        Assert.True(TeleprompterVoiceStatusText.IsNeedsModel(needs) && !TeleprompterVoiceStatusText.IsNeedsModel(new(TeleprompterVoiceStatusText.StatusKind.Idle)));
        var small = WhisperModelCatalog.Model("small.en")!;
        Assert.Equal("Download about 488 MB", TeleprompterModelText.Supporting(small, false, null, null));
        Assert.Equal("Downloading, 42%", TeleprompterModelText.Supporting(small, false, null, 0.424));
        Assert.Equal("Installed, about 512 MB on disk", TeleprompterModelText.Supporting(small, true, "about 512 MB", null));
        Assert.Equal("Installed", TeleprompterModelText.Supporting(small, true, null, null));
        Assert.Equal("small.en", TeleprompterModelText.Chosen("")); Assert.Equal("small.en", TeleprompterModelText.Chosen("nonsense")); Assert.Equal("base.en", TeleprompterModelText.Chosen("base.en"));
        Assert.True(TeleprompterModelText.IsRecommended("small.en") && !TeleprompterModelText.IsRecommended("tiny.en"));
    }

    [Fact]
    public void ChangingACleaningRuleKeepsThePlaceOnTheSameWords()
    {
        const string raw = "![chart](a.png) **Intro** here we go now. [Docs](https://x.y) Then the second part of the talk begins with this sentence about pricing and value for the customer.";
        var before = ScriptStats.SpokenWords(TeleprompterBlocks.Blocks(raw, false, new CleanerOptions()).Blocks);
        var after = ScriptStats.SpokenWords(TeleprompterBlocks.Blocks(raw, false, Opt(o => o.Markdown = false)).Blocks);
        Assert.NotEqual(before.Count, after.Count);
        var carried = PositionCarry.AfterReloading(before, after, 12);
        Assert.Equal(before[12], after[(int)carried]);
        Assert.Equal(before.Skip(12).Take(5), after.Skip((int)carried).Take(5));
    }

    // ---- import helpers

    [Fact]
    public void FormatsByExtensionAndExactMessages()
    {
        foreach (var (ext, f) in new[] { ("txt", ImportFormat.Text), ("MD", ImportFormat.Text), ("markdown", ImportFormat.Text), ("docx", ImportFormat.Docx), ("DOCX", ImportFormat.Docx),
            ("rtf", ImportFormat.Rtf), ("rtfd", ImportFormat.Rtfd), ("odt", ImportFormat.Odt), ("pdf", ImportFormat.Pdf), ("pptx", ImportFormat.Pptx), ("html", ImportFormat.Html),
            ("htm", ImportFormat.Html), ("pages", ImportFormat.Pages), (" Pages ", ImportFormat.Pages), (".docx", ImportFormat.Docx), ("", ImportFormat.Text), ("script", ImportFormat.Text), ("doc", ImportFormat.Text) })
            Assert.Equal(f, ImportFormats.Detect(ext));
        Assert.Equal("That file is empty", new ImportException(ImportError.Empty).Message);
        Assert.Equal("This PDF has no text I can read (scanned pages are not supported)", ImportException.MessageFor(ImportError.NoPdfText));
        Assert.Equal("That file is protected or damaged", ImportException.MessageFor(ImportError.ProtectedOrDamaged));
        Assert.Equal("That file is too large", ImportException.MessageFor(ImportError.TooLarge));
        Assert.Equal("Pages files are not supported: export to Word or PDF", ImportException.MessageFor(ImportError.Pages));
        foreach (var e in Enum.GetValues<ImportError>()) Assert.DoesNotContain("\u2014", ImportException.MessageFor(e));
    }

    [Fact]
    public void ParagraphsJoinAndSplit()
    {
        Assert.Equal("One.\n\nTwo.\n\nThree.", ImportText.Join(new[] { "One.", "Two.", "Three." }));
        Assert.Equal("One.\n\nTwo.", ImportText.Join(new[] { "  One. ", "", "   ", "\n", "Two." }));
        Assert.Equal("", ImportText.Join(Array.Empty<string>()));
        Assert.Equal(new[] { "One.", "Two.", "Three.", "Four.", "Five.", "Six." }, ImportText.ParagraphsFromLines("One.\nTwo.\r\nThree.\rFour.\u2028Five.\u2029Six."));
        Assert.Equal(new[] { "One.", "Two." }, ImportText.ParagraphsFromLines("One.\n\n  \n\uFFFC\nTwo.\uFFFC"));
        Assert.Empty(ImportText.ParagraphsFromLines(""));
    }

    [Fact]
    public void PdfParagraphs()
    {
        Assert.Equal(new[] { "The first line of the opening paragraph wraps here.", "Second paragraph." }, ImportText.PdfParagraphs(new[] { "The first line of the opening\nparagraph wraps here.\n\nSecond paragraph." }));
        var page = "This is a long line of text that fills the whole measure of the page nicely\nand carries on over a second line of the same length as the first one here\nShort end.\nA new paragraph begins on the very next line and also runs the full width\nof the page before it finishes.";
        var result = ImportText.PdfParagraphs(new[] { page });
        Assert.Equal(2, result.Count); Assert.EndsWith("Short end.", result[0]); Assert.StartsWith("A new paragraph", result[1]);
        Assert.Equal(new[] { "A full line of the script that runs the whole width of the page here and more", "[pause]", "The next full line of the script that also runs the whole width of the page" },
            ImportText.PdfParagraphs(new[] { "A full line of the script that runs the whole width of the page here and more\n[pause]\nThe next full line of the script that also runs the whole width of the page" }));
        Assert.Equal(new[] { "Page one.", "Page two." }, ImportText.PdfParagraphs(new[] { "Page one.", "", "   ", "Page two." }));
        Assert.Empty(ImportText.PdfParagraphs(Array.Empty<string>()));
        Assert.Empty(ImportText.PdfParagraphs(new[] { "", " \n " }));
    }

    [Fact]
    public void StripTags()
    {
        var text = ImportText.StripTags("<html><head><title>T</title><style>p{color:red}</style></head><body><h1>Heading</h1><p>First <b>bold</b> para.</p><p>Second&nbsp;para &amp; more.</p><script>var x = '<p>no</p>';</script><!-- hidden --><ul><li>One</li><li>Two</li></ul></body></html>");
        var paragraphs = text.Split("\n\n");
        foreach (var p in new[] { "Heading", "First bold para.", "Second para & more.", "One", "Two" }) Assert.Contains(p, paragraphs);
        foreach (var gone in new[] { "var x", "color:red", "hidden", "<" }) Assert.DoesNotContain(gone, text);
        Assert.Equal("Line one\n\nLine two\n\nLine three", ImportText.StripTags("<p>Line one<br>Line two<br/>Line three</p>"));
        Assert.Equal("", ImportText.StripTags("")); Assert.Equal("Just words.", ImportText.StripTags("Just words.")); Assert.Equal("1 < 2 and 3 > 2", ImportText.StripTags("1 < 2 and 3 > 2"));
        Assert.Equal("Before\n\n<!-- never closed text", ImportText.StripTags("<p>Before</p><!-- never closed <b>text</b>"));
        Assert.Equal("One\n\n<a href=\"x\" and then words", ImportText.StripTags("<p>One</p><a href=\"x\" and then words"));
        Assert.Equal("One\n\nvar a = 1;", ImportText.StripTags("<p>One</p><script>var a = 1;"));
        Assert.Equal("Hi", ImportText.StripTags("<!DOCTYPE html><html><head><TITLE>Name</TITLE><Style>x{}</Style></head><body><P>Hi</P><SCRIPT type=\"x\">1</SCRIPT></body></html>"));
        Assert.True(ImportText.MaximumHtmlTextBytes is >= 1_000_000 and <= 10_000_000);
    }

    [Fact]
    public void StripTagsStaysLinearOnAdversarialPages()
    {
        foreach (var piece in new[] { "<!-- ", "<script ", "<a ", "<title", "<style ", "</", "<!", "<p ", "&", "<scr", "<!-", "<![CDATA[", "<script>", "<title>" })
        {
            var html = string.Concat(Enumerable.Repeat(piece, 1_000_000 / piece.Length));
            var watch = Stopwatch.StartNew();
            var text = ImportText.StripTags(html);
            Assert.True(watch.Elapsed.TotalSeconds < 2, piece + " took " + watch.Elapsed);
            Assert.True(text.Length > 0 || piece.StartsWith("<script>") || piece.StartsWith("<title>"));
        }
        var mixed = string.Concat(Enumerable.Repeat("<p>word <b>bold</b> &amp; <i>it</i></p>\n<!-- c --><script>x</script>", 20_000));
        var w = Stopwatch.StartNew();
        Assert.StartsWith("word bold & it", ImportText.StripTags(mixed));
        Assert.True(w.Elapsed.TotalSeconds < 2);
    }

    [Fact]
    public void TitlesBinaryAndGuards()
    {
        Assert.Equal("Keynote script", ImportText.TitleFromFilename("Keynote script.docx"));
        Assert.Equal("notes.v2", ImportText.TitleFromFilename("notes.v2.md"));
        foreach (var n in new[] { ".txt", "", "   .md" }) Assert.Equal("Untitled script", ImportText.TitleFromFilename(n));
        Assert.Equal("Opening remarks", ImportText.TitleFromText("\n\n# Opening remarks\n\nHello"));
        Assert.Equal("Good morning everyone. Welcome.", ImportText.TitleFromText("Good morning everyone. Welcome."));
        Assert.Equal("Pasted script", ImportText.TitleFromText("   \n  "));
        var title = ImportText.TitleFromText(string.Concat(Enumerable.Repeat("word ", 40)));
        Assert.True(title.Length <= 61); Assert.EndsWith("\u2026", title);
        Assert.True(ImportText.LooksBinary(new byte[] { 0x50, 0x4B, 0x03, 0x04, 0x00, 0x00, 0x01 }));
        Assert.False(ImportText.LooksBinary(Encoding.UTF8.GetBytes("plain text\nwith lines")));
        Assert.False(ImportText.LooksBinary(Array.Empty<byte>()));
        Assert.False(ImportText.LooksBinary(new byte[] { 0xFF, 0xFE }.Concat(Encoding.Unicode.GetBytes("Hi there")).ToArray()));
        Assert.False(ImportText.LooksBinary(new byte[] { 0xFE, 0xFF }.Concat(Encoding.BigEndianUnicode.GetBytes("Hi there")).ToArray()));
        foreach (var ok in new[] { "word/document.xml", "ppt/slides/_rels/slide1.xml.rels", "ppt/notesSlides/notesSlide12.xml", "ppt/-dash.xml" }) Assert.True(ZipPathGuard.IsSafe(ok));
        foreach (var bad in new[] { "", "/etc/passwd", "../outside.xml", "a/../b.xml", "a/b/..", "a..b/c.xml", "a\\b.xml", "a/b\nc.xml", "a/b\0c.xml", "-d", "-p", "--help" }) Assert.False(ZipPathGuard.IsSafe(bad));
        foreach (var bad in new[] { "<?xml version=\"1.0\"?><!DOCTYPE lolz [<!ENTITY a \"x\">]><r>&a;</r>", "<?xml version=\"1.0\"?><!doctype r><r/>", "<r><!ENTITY a \"x\"></r>", "<!EnTiTy a \"x\">" })
            Assert.False(XmlGuard.IsSafe(Encoding.UTF8.GetBytes(bad)));
        Assert.True(XmlGuard.IsSafe(Encoding.UTF8.GetBytes("<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:document xmlns:w=\"x\"><w:p><w:t>DOCTYPE is a word</w:t></w:p></w:document>")));
        Assert.True(XmlGuard.IsSafe(Array.Empty<byte>()));
        const string xml = "<?xml version=\"1.0\"?><!DOCTYPE r><r/>";
        Assert.False(XmlGuard.IsSafe(new byte[] { 0xFF, 0xFE }.Concat(Encoding.Unicode.GetBytes(xml)).ToArray()));
        Assert.False(XmlGuard.IsSafe(new byte[] { 0xFE, 0xFF }.Concat(Encoding.BigEndianUnicode.GetBytes(xml)).ToArray()));
    }

    // ---- automation (the pure parts; the command registry is checked with the Windows commands)

    private static AutomationInvocation Inv(string command, params (string Key, JsonNode? Value)[] args) =>
        new(command, args.ToDictionary(a => a.Key, a => a.Value));

    [Fact]
    public void SpeedJumpOpenAndLoadArguments()
    {
        int? Wpm(JsonNode v) => TeleprompterAutomation.Wpm(Inv("teleprompter.speed", ("wpm", v)));
        Assert.Equal(180, Wpm(180)); Assert.Equal(300, Wpm(500)); Assert.Equal(60, Wpm(10)); Assert.Equal(151, Wpm(151)); Assert.Equal(200, Wpm("200")); Assert.Null(Wpm("fast"));
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.speed", ("wpm", 500))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.speed")));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.speed", ("wpm", "fast"))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.speed", ("wpm", JsonValue.Create(double.PositiveInfinity)))));
        TeleprompterAutomation.Jump? J(params (string, JsonNode?)[] a) => TeleprompterAutomation.JumpOf(Inv("teleprompter.jump", a));
        Assert.Equal(new TeleprompterAutomation.Jump(false, -2), J(("sentences", -2)));
        Assert.Equal(new TeleprompterAutomation.Jump(true, 1), J(("sections", 1)));
        Assert.Equal(new TeleprompterAutomation.Jump(false, 1000), J(("sentences", 1_000_000)));
        Assert.Equal(new TeleprompterAutomation.Jump(true, -1000), J(("sections", -1_000_000)));
        Assert.Null(J(("sentences", 1), ("sections", 1))); Assert.Null(J());
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.jump", ("sentences", -1))));
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.jump", ("sections", "2"))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.jump")));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.jump", ("sentences", 1), ("sections", 1))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.jump", ("sentences", 1.5))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.jump", ("sentences", "back"))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.open")));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.open", ("name", "  "))));
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.open", ("name", "Keynote talk"))));
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.open", ("id", "3F2A"))));
        var full = OperatingSystem.IsWindows() ? @"C:\Users\me\talk.md" : "/Users/me/talk.md";
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.load")));
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("file", full))));
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("file", "~/talk.md"))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("file", "talk.md"))));
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", "Good morning, everyone."))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", "  \n"))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", "Hello"), ("file", full))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", "Hello"), ("title", new string('t', 201)))));
        Assert.Equal(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "talk.md"), TeleprompterAutomation.FilePath(Inv("teleprompter.load", ("file", "~/talk.md"))));
        var limit = TeleprompterAutomation.TextLimitBytes;
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", new string('a', limit)))));
        Assert.Equal("That script is too long to load (the limit is 1 MB of text).", TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", new string('a', limit + 1)))));
        Assert.Null(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", new string('\u00E9', limit / 2)))));
        Assert.NotNull(TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", new string('\u00E9', limit / 2) + "a"))));
        const string secret = "Our numbers for the quarter are";
        foreach (var p in new[] { TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", secret), ("file", full))), TeleprompterAutomation.Problem(Inv("teleprompter.load", ("text", secret), ("title", new string('t', 300)))) })
            Assert.True(p != null && !p.Contains(secret));
        Assert.True(TeleprompterAutomation.RunsInBackground(Inv("teleprompter.open", ("name", "a"))));
        Assert.True(TeleprompterAutomation.RunsInBackground(Inv("teleprompter.load", ("file", full))));
        Assert.False(TeleprompterAutomation.RunsInBackground(Inv("teleprompter.load", ("text", "a"))));
        Assert.False(TeleprompterAutomation.RunsInBackground(Inv("teleprompter.play")));
    }

    [Fact]
    public void AScriptIsFoundByIdOrByNameAndTheStateHasItsShape()
    {
        var a = new StoredScript { Title = "Keynote talk", Raw = "x" }; var b = new StoredScript { Title = "Keynote talk (long)", Raw = "y" }; var c = new StoredScript { Title = "Team update", Raw = "z" };
        var list = new[] { a, b, c };
        Assert.Equal(c.Id, TeleprompterAutomation.Match(list, null, c.Id).Script!.Id);
        Assert.Equal(a.Id, TeleprompterAutomation.Match(list, "keynote TALK", null).Script!.Id);
        Assert.Equal(c.Id, TeleprompterAutomation.Match(list, "team", null).Script!.Id);
        var amb = TeleprompterAutomation.Match(list, "Keynote", null).Problem!;
        Assert.True(amb.Code == "ambiguous" && !amb.Message.Contains("Keynote talk"));
        var none = TeleprompterAutomation.Match(list, "Budget", null).Problem!;
        Assert.True(none.Code == "not-found" && !none.Message.Contains("Team update") && !none.Message.Contains("Keynote"));
        Assert.Equal("not-found", TeleprompterAutomation.Match(list, null, "nope").Problem!.Code);
        Assert.Equal("""{"showing":true,"running":true,"mode":"pace","script":"Keynote talk"}""", TeleprompterAutomation.StateFeature(true, true, TeleprompterMode.Pace, "Keynote talk").ToJsonString());
        Assert.Equal("""{"showing":false,"running":false,"mode":"manual"}""", TeleprompterAutomation.StateFeature(false, false, TeleprompterMode.Manual, null).ToJsonString());
        var blocks = new[] { H(1, "Intro"), S("One two. Three."), D("pause"), S("Four five six.") };
        Assert.Equal(new[] { 0, 3 }, ScriptNavigation.ParagraphStarts(blocks));
        Assert.Equal(new[] { 0, 2, 3 }, ScriptNavigation.SentenceStarts(blocks));
    }

    // ---- the capture check (top-left coordinates)

    [Fact]
    public void CaptureProbe()
    {
        Assert.True(Core.Teleprompter.CaptureProbe.IsMagenta(255, 0, 255)); Assert.True(Core.Teleprompter.CaptureProbe.IsMagenta(240, 30, 235));
        foreach (var (r, g, b) in new (byte, byte, byte)[] { (0, 0, 0), (255, 255, 255), (255, 0, 0), (0, 0, 255), (128, 0, 128), (255, 200, 255) }) Assert.False(Core.Teleprompter.CaptureProbe.IsMagenta(r, g, b));
        var P = Core.Teleprompter.CaptureProbe.Presence.Present; var Pa = Core.Teleprompter.CaptureProbe.Presence.Partial; var A = Core.Teleprompter.CaptureProbe.Presence.Absent;
        Assert.Equal(P, Core.Teleprompter.CaptureProbe.PresenceOf(100, 100)); Assert.Equal(P, Core.Teleprompter.CaptureProbe.PresenceOf(60, 100));
        Assert.Equal(A, Core.Teleprompter.CaptureProbe.PresenceOf(0, 100)); Assert.Equal(A, Core.Teleprompter.CaptureProbe.PresenceOf(4, 100));
        Assert.Equal(Pa, Core.Teleprompter.CaptureProbe.PresenceOf(30, 100)); Assert.Equal(A, Core.Teleprompter.CaptureProbe.PresenceOf(0, 0)); Assert.Equal(A, Core.Teleprompter.CaptureProbe.PresenceOf(5, 0));
        Core.Teleprompter.CaptureProbe.Step N(bool ex, Core.Teleprompter.CaptureProbe.Presence? control, params Core.Teleprompter.CaptureProbe.Presence[] tests) => Core.Teleprompter.CaptureProbe.NextStep(ex, control, tests);
        var test = new Core.Teleprompter.CaptureProbe.Step(Core.Teleprompter.CaptureProbe.StepKind.CaptureTest);
        var control = new Core.Teleprompter.CaptureProbe.Step(Core.Teleprompter.CaptureProbe.StepKind.CaptureControl);
        Core.Teleprompter.CaptureProbe.Step Done(Core.Teleprompter.CaptureProbe.OutcomeKind k, bool ex = false) => new(Core.Teleprompter.CaptureProbe.StepKind.Done, new Core.Teleprompter.CaptureProbe.Outcome(k, ex));
        Assert.Equal(test, N(false, null));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Visible), N(false, null, P));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Visible), N(false, null, Pa));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Inconclusive), N(false, null, A));
        Assert.Equal(control, N(true, null));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Inconclusive), N(true, A));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Inconclusive), N(true, Pa));
        Assert.Equal(test, N(true, P));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Visible, true), N(true, P, P));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Visible, true), N(true, P, Pa));
        Assert.Equal(test, N(true, P, A));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Hidden), N(true, P, A, A));
        Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Visible, true), N(true, P, A, P));
        foreach (var c in new[] { A, Pa }) foreach (var tests in new[] { Array.Empty<Core.Teleprompter.CaptureProbe.Presence>(), new[] { A }, new[] { A, A } })
            Assert.Equal(Done(Core.Teleprompter.CaptureProbe.OutcomeKind.Inconclusive), Core.Teleprompter.CaptureProbe.NextStep(true, c, tests));
        Assert.Equal((100, 120, 200, 80), Core.Teleprompter.CaptureProbe.PixelRect(new Frame(50, 60, 100, 40), new Frame(0, 0, 1000, 500), 2000, 1000));
        Assert.Equal((20, 500, 200, 50), Core.Teleprompter.CaptureProbe.PixelRect(new Frame(-1900, 300, 200, 50), new Frame(-1920, -200, 1920, 1080), 1920, 1080));
        Assert.Equal((950, 0, 50, 50), Core.Teleprompter.CaptureProbe.PixelRect(new Frame(950, 0, 200, 50), new Frame(0, 0, 1000, 500), 1000, 500));
        Assert.Null(Core.Teleprompter.CaptureProbe.PixelRect(new Frame(2000, 2000, 10, 10), new Frame(0, 0, 1000, 500), 1000, 500));
        foreach (var panel in new[] { new Frame(100, 200, 600, 400), new Frame(0, 0, 50, 30) })
        {
            var strip = Core.Teleprompter.CaptureProbe.StripFrame(panel);
            Assert.True(strip.X >= panel.X && strip.Y >= panel.Y && strip.Right <= panel.Right && strip.Bottom <= panel.Bottom && strip.Width > 0 && strip.Height > 0);
            Assert.Equal(panel.MidX, strip.MidX);
        }
    }

    // ---- settings

    private static TeleprompterSettings Read(string json) => JsonSerializer.Deserialize<TeleprompterSettings>(json)!;

    [Fact]
    public void DefaultsAreOffWithNoHotKeys()
    {
        var d = new TeleprompterSettings();
        Assert.True(d.Keys.Count == 0 && d.Mode == TeleprompterMode.Manual && d.Wpm == 150 && d.Opacity == 0.9);
        Assert.True(d.FontSize == 56 && d.LineSpacing == 1.4 && d.SideMargin == 40);
        Assert.True(d.TextColor.R == 1 && d.BackgroundColor.R == 0);
        Assert.True(!d.Mirror && d.GuideBand && !d.ClickThrough && d.ExcludeFromCapture && d.Countdown && !d.SnapToTop && d.ClickerStepsBySentence);
        Assert.True(d.VoiceModel.Length == 0 && d.MicrophoneId.Length == 0);
        Assert.Equal(new CleanerOptions(), d.Cleaner);
        Assert.All(CleanerOptions.RuleNames, r => Assert.True(d.Cleaner.Get(r)));
        Assert.Equal(new[] { "Related", "Links", "References" }, d.Cleaner.RelatedHeadings);
        Assert.Equal(new[] { "Script", "Say" }, d.Cleaner.ScriptCalloutTitles);
    }

    [Fact]
    public void OldAndOddCleanersAndSettingsReadForgivingly()
    {
        var old = Read("""{"cleaner":{"frontMatter":false,"relatedSections":false}}""");
        Assert.True(old.Cleaner.SpeakerLabels && !old.Cleaner.FrontMatter && !old.Cleaner.RelatedSections);
        var off = Read("""{"cleaner":{"speakerLabels":false}}""");
        Assert.True(!off.Cleaner.SpeakerLabels && off.Cleaner.Markdown);
        Assert.True(Read("""{"cleaner":{"speakerLabels":"no"}}""").Cleaner.SpeakerLabels);
        Assert.Equal(new TeleprompterSettings(), Read("{}"));
        var odd = Read("""{"wpm":"fast","fontSize":9999}""");
        Assert.Equal(150, odd.Wpm); Assert.Equal(160, odd.Clamped().FontSize);
        var more = Read("""{"mode":"telepathy","mirror":"yes","keys":5,"textColor":3,"somethingNew":1,"cleaner":{"comments":false,"relatedHeadings":7}}""");
        Assert.True(more.Mode == TeleprompterMode.Manual && !more.Mirror && more.Keys.Count == 0 && more.TextColor.R == 1);
        Assert.True(!more.Cleaner.Comments && more.Cleaner.RelatedHeadings.SequenceEqual(new[] { "Related", "Links", "References" }) && more.Cleaner.FrontMatter);
        Assert.Contains("somethingNew", JsonSerializer.Serialize(more));
        var decimals = Read("""{"wpm":200.0,"keys":{"show":{"keyCode":17.0,"modifiers":["control"]},"bad":{"keyCode":"x"}}}""");
        Assert.Equal(200, decimals.Wpm);
        Assert.Equal(new TeleprompterKey(17, new[] { "control" }), decimals.Keys["show"]);
        Assert.Equal(new TeleprompterKey(null, Array.Empty<string>()), decimals.Keys["bad"]);
    }

    [Fact]
    public void SettingsRoundTripAndClamp()
    {
        var s = new TeleprompterSettings
        {
            Mode = TeleprompterMode.Voice, Wpm = 180, Opacity = 0.6, FontSize = 72, LineSpacing = 1.8, SideMargin = 90, TextColor = new RGBA(0.9, 0.9, 0.2, 1), BackgroundColor = new RGBA(0.1, 0.1, 0.3, 1),
            Mirror = true, GuideBand = false, ClickThrough = true, ExcludeFromCapture = false, Countdown = false, SnapToTop = true, ClickerStepsBySentence = false, VoiceModel = "small", MicrophoneId = "mic-1",
        };
        s.Keys["show"] = new TeleprompterKey(17, new[] { "control", "option" });
        s.Keys["playPause"] = new TeleprompterKey(49, Array.Empty<string>());
        s.Cleaner.Comments = false; s.Cleaner.RelatedHeadings = new() { "See also" }; s.Cleaner.ScriptCalloutTitles = new() { "Talk" };
        Assert.Equal(s, Read(JsonSerializer.Serialize(s)));
        var c = new TeleprompterSettings { Wpm = 10, Opacity = 0, FontSize = 1, LineSpacing = 0, SideMargin = -5 }.Clamped();
        Assert.True(c.Wpm == 60 && c.Opacity == 0.2 && c.FontSize == 24 && c.LineSpacing == 1.0 && c.SideMargin == 0);
        var h = new TeleprompterSettings { Wpm = 999, Opacity = 5, FontSize = 9999, LineSpacing = 9, SideMargin = 900 }.Clamped();
        Assert.True(h.Wpm == 300 && h.Opacity == 1 && h.FontSize == 160 && h.LineSpacing == 2.5 && h.SideMargin == 200);
        var n = new TeleprompterSettings { Opacity = double.NaN, FontSize = double.PositiveInfinity }.Clamped();
        Assert.True(n.Opacity == 0.9 && n.FontSize == 56);
        var k = new TeleprompterSettings { TextColor = new RGBA(4, -1, 0.5, 0.2), BackgroundColor = new RGBA(double.NaN, 0, 0, 1) };
        k.Keys["show"] = new TeleprompterKey(17, new[] { "Shift", "banana", "control", "control" });
        k.Keys["bogus"] = new TeleprompterKey(1, Array.Empty<string>());
        var kc = k.Clamped();
        Assert.Equal(new[] { "control", "shift" }, kc.Keys["show"].Modifiers);
        Assert.False(kc.Keys.ContainsKey("bogus"));
        Assert.True(kc.TextColor.R == 1 && kc.TextColor.G == 0 && kc.TextColor.B == 0.5 && kc.TextColor.A == 1);
        Assert.True(kc.BackgroundColor.R == 0 && kc.BackgroundColor.A == 1);
    }
}
