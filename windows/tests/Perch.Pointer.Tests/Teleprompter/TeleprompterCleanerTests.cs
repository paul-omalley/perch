using System.Diagnostics;
using Perch.Pointer.Core.Teleprompter;
using Xunit;
using static Perch.Pointer.Tests.Teleprompter.T;

namespace Perch.Pointer.Tests.Teleprompter;

// A port of the Mac's TeleprompterCleanerTests.swift: the same inputs, the same expected blocks.
public class TeleprompterCleanerTests
{
    [Fact]
    public void FrontMatterRemovedAndTitleKept()
    {
        var r = Clean("---\ntitle: Demo\ntags: [a, b]\n---\n\nHello there.");
        Assert.Equal("Demo", r.Title);
        Assert.Equal(new[] { S("Hello there.") }, r.Blocks);
        Assert.DoesNotContain("---", AllText(r));
        Assert.Equal("Quoted title", Clean("---\ntitle: \"Quoted title\"\n---\nHi").Title);
        Assert.Null(Clean("---\ntags: [a]\n---\nHi").Title);
    }

    [Fact]
    public void WikiLinksBecomeAlias()
    {
        var r = Clean("See [[Note|Alias]] and [[Plain Note]] and [[Folder/Deep Note#Part]] now.![[x]] End.");
        Assert.Equal(new[] { S("See Alias and Plain Note and Deep Note now. End.") }, r.Blocks);
        Assert.DoesNotContain("[[", AllText(r));
        Assert.DoesNotContain("x]]", AllText(r));
    }

    [Fact]
    public void CommentsAndCalloutsRemoved()
    {
        var raw = "Before. %% hidden aside %% After.\n\n%%\na long\nmulti-line comment\n%%\n\n<!-- html comment --> Kept.\n\n> [!note] Housekeeping\n> Book the room.\n> Test the adaptor.\n\n> [!Script]\n> Say this aloud.\n> And this too.\n\n> [!say] Opening\n> Welcome everyone.\n\nLast line.";
        var r = Clean(raw);
        var text = SpokenText(r);
        Assert.True(!text.Contains("hidden aside") && !text.Contains("multi-line") && !text.Contains("html comment"));
        Assert.True(!text.Contains("Book the room") && !text.Contains("Housekeeping") && !text.Contains("[!"));
        Assert.True(text.Contains("Before.") && text.Contains("After.") && text.Contains("Kept."));
        Assert.Contains(S("Say this aloud. And this too."), r.Blocks);
        Assert.Contains(S("Welcome everyone."), r.Blocks);
        Assert.DoesNotContain("Opening", text);
        Assert.Contains("Last line.", text);
    }

    [Fact]
    public void DirectionsBecomeBlocks()
    {
        var r = Clean("Hello there. [pause] Next idea [show slide 3] done.\n\n[click]");
        Assert.Equal(new[] { S("Hello there."), D("pause"), S("Next idea"), D("show slide 3"), S("done."), D("click") }, r.Blocks);
        Assert.DoesNotContain("[pause]", ScriptStats.SpokenWords(r.Blocks));
        Assert.DoesNotContain("pause", ScriptStats.SpokenWords(r.Blocks));
        Assert.Equal(5, ScriptStats.WordCount(r.Blocks));
    }

    [Fact]
    public void HeadingsKept()
    {
        var r = Clean("## Intro\n\nSome words.\n\n#### Deep ##\n\n# Top");
        Assert.Equal(new[] { H(2, "Intro"), S("Some words."), H(4, "Deep"), H(1, "Top") }, r.Blocks);
        Assert.Equal(new[] { S("####### seven hashes") }, Clean("####### seven hashes").Blocks);
    }

    [Fact]
    public void MarkdownStrippedToPlainText()
    {
        var raw = "This is **bold**, *italic*, __strong__, _emphasis_, ~~struck~~ and ==marked== with `code`.\nA [link text](https://example.com/a_(b)) and a ![picture](pic.png) here.\n\n- first item\n* second item\n1. numbered item\n2) another numbered\n\n> quoted words\n\n| Tier | Price |\n| :--- | ---: |\n| Free | Nothing |\n\nsnake_case_name and 5 * 3 * 2 stay put. Line<br>break and <b>tag</b>.";
        Assert.Equal(new[]
        {
            S("This is bold, italic, strong, emphasis, struck and marked with code. A link text and a here."),
            S("first item"), S("second item"), S("numbered item"), S("another numbered"), S("quoted words"),
            S("Tier, Price"), S("Free, Nothing"), S("snake_case_name and 5 * 3 * 2 stay put. Line break and tag."),
        }, Clean(raw).Blocks);
    }

    [Fact]
    public void TagsTasksRelatedRemoved()
    {
        var raw = "Talk about #workshop and #apac/team here. Item #1 and issue #42 stay.\n\n- [ ] Book the room\n- [x] Send invite\n* [/] Half done\n\nFootnote here.[^1] And again[^note].\n\n[^1]: The first note.\n\n## Related\n\n- [[Other]]\nMore related prose.\n\n### Sub heading in related\n\nAlso dropped.\n\n## Links\n\n- https://example.com\n\n## Wrap up\n\nThe end.";
        Assert.Equal(new[] { S("Talk about and here. Item #1 and issue #42 stay."), S("Footnote here. And again."), H(2, "Wrap up"), S("The end.") }, Clean(raw).Blocks);
    }

    [Fact]
    public void RemovalsAreReported()
    {
        var raw = "---\ntitle: T\n---\nText %% c1 %% more #tag.\n<!-- c2 -->\n> [!note] N\n> body\n```dataview\nLIST\n```\n![[embed.png]] ![pic](a.png)\n- [ ] a task\nSee[^9] this.\n## Related\ngone";
        var r = Clean(raw);
        List<string> Items(string rule) => r.Removed.Where(x => x.Rule == rule).Select(x => x.Text).ToList();
        Assert.True(Items("frontMatter").Count == 1 && Items("frontMatter")[0].Contains("title: T"));
        Assert.True(Items("comments").Any(x => x.Contains("c1")) && Items("comments").Any(x => x.Contains("c2")));
        Assert.True(Items("callouts").Count == 1 && Items("callouts")[0].Contains("body"));
        Assert.True(Items("codeAndQueries").Count == 1 && Items("codeAndQueries")[0].Contains("LIST"));
        Assert.Equal(new[] { "![[embed.png]]" }, Items("wikiLinks"));
        Assert.Equal(new[] { "![pic](a.png)" }, Items("markdown"));
        Assert.True(Items("tagsAndTasks").Contains("#tag") && Items("tagsAndTasks").Any(x => x.Contains("a task")) && Items("tagsAndTasks").Contains("[^9]"));
        Assert.True(Items("relatedSections").Count == 1 && Items("relatedSections")[0].Contains("gone"));
        Assert.All(r.Removed, x => Assert.True(x.Text.Length > 0 && x.Text.Length <= 500));
    }

    [Fact]
    public void RulesCanBeSwitchedOff()
    {
        var fm = Clean("---\ntitle: Demo\n---\n\nBody.", Opt(o => o.FrontMatter = false));
        Assert.Null(fm.Title);
        Assert.True(AllText(fm).Contains("---") && AllText(fm).Contains("title: Demo") && AllText(fm).Contains("Body."));
        Assert.Equal("A %% keep %% B", SpokenText(Clean("A %% keep %% B", Opt(o => o.Comments = false))));
        Assert.Contains("this", SpokenText(Clean("> [!note] Keep\n> this", Opt(o => o.Callouts = false))));
        Assert.Contains("code here", SpokenText(Clean("```\ncode here\n```", Opt(o => o.CodeAndQueries = false))));
        Assert.Equal("[[Note|Alias]]", SpokenText(Clean("[[Note|Alias]]", Opt(o => o.WikiLinks = false))));
        Assert.Equal("**bold** text", SpokenText(Clean("**bold** text", Opt(o => o.Markdown = false))));
        Assert.Equal(new[] { S("Hi [pause] there") }, Clean("Hi [pause] there", Opt(o => o.Directions = false)).Blocks);
        Assert.Equal("Tag #tag and - [ ] x", SpokenText(Clean("Tag #tag and - [ ] x", Opt(o => o.TagsAndTasks = false))));
        Assert.Equal(new[] { H(2, "Related"), S("Still here.") }, Clean("## Related\n\nStill here.", Opt(o => o.RelatedSections = false)).Blocks);
        Assert.Equal(new[] { H(2, "Related"), S("Kept.") }, Clean("## See also\n\nGone.\n\n## Related\n\nKept.", Opt(o => o.RelatedHeadings = new() { "See also" })).Blocks);
        Assert.Equal(new[] { S("Spoken.") }, Clean("> [!Talk]\n> Spoken.\n\n> [!Script]\n> Dropped.", Opt(o => o.ScriptCalloutTitles = new() { "Talk" })).Blocks);
    }

    [Fact]
    public void RealNoteKeepsAllProse()
    {
        var r = Clean(Fixture("obsidian-note.md"));
        Assert.Equal("Opening the Datadog workshop", r.Title);
        var text = SpokenText(r);
        var prose = new[]
        {
            "Good morning everyone, and welcome to the session.", "Today we are going to build your first monitor together.",
            "Most teams find out about an outage from a customer, not from a dashboard.", "That is the problem we are here to fix.",
            "We will use three ideas today: signals, thresholds and alerts.", "See the Datadog docs for the full list.",
            "First, we create a metric monitor.", "Second, we set a warning and a critical threshold.", "Tier, Price", "Free, Nothing", "Pro, Something",
            "Pick a service you know well", "and follow along.", "Let me open the monitor page.", "Notice that the query preview updates as I type.",
            "Choose a metric.", "Add the alert message.", "This is the line to remember: alerts should wake someone up only when it matters.",
            "Thanks for coming along today.", "Next week we will look at dashboards.",
        };
        foreach (var sentence in prose) Assert.True(text.Contains(sentence), "missing: " + sentence);
        var gone = new[] { "TODO", "Remember to book the room", "Housekeeping", "dataview", "TABLE file.mtime", "Book the room", "monitor-screenshot",
            "#workshop", "[[", "]]", "%%", "[^1]", "Preview refreshes", "Alerting basics", "Workshop checklist", "[!", "---", "https://" };
        foreach (var fragment in gone) Assert.False(AllText(r).Contains(fragment), "still present: " + fragment);
        Assert.True(r.Blocks.Contains(D("pause")) && r.Blocks.Contains(D("click")) && r.Blocks.Contains(D("show slide 3")));
        Assert.Contains(H(1, "Opening the workshop"), r.Blocks);
        Assert.Contains(H(2, "Why this matters"), r.Blocks);
        Assert.Contains(H(3, "A short demo"), r.Blocks);
        Assert.Contains(H(2, "Wrap up"), r.Blocks);
        Assert.DoesNotContain(H(2, "Related"), r.Blocks);
    }

    [Fact]
    public void OnlyFrontMatterGivesNoBlocks()
    {
        var r = Clean("---\ntitle: Only this\n---\n");
        Assert.True(r.Blocks.Count == 0 && r.Title == "Only this");
        Assert.Empty(Clean("---\ntitle: Only this\n---").Blocks);
        Assert.True(Clean("").Blocks.Count == 0 && Clean("").Title == null && Clean("").Removed.Count == 0);
        Assert.Empty(Clean("   \n\n  \n").Blocks);
        Assert.Empty(Clean("%% all of it %%").Blocks);
        Assert.Empty(Clean("## Related\n\nonly related stuff").Blocks);
        Assert.Empty(Clean("```\nonly code\n```").Blocks);
    }

    [Fact]
    public void SecondsUsesWpm()
    {
        var words = string.Join(" ", Enumerable.Repeat("word", 150));
        var blocks = new[] { H(1, "Many heading words here"), S(words), D("long pause for effect") };
        Assert.Equal(150, ScriptStats.WordCount(blocks));
        Assert.Equal(60, ScriptStats.Seconds(blocks, 150));
        Assert.Equal(30, ScriptStats.Seconds(blocks, 300));
        Assert.Equal(0, ScriptStats.Seconds(Array.Empty<ScriptBlock>(), 150));
        Assert.Equal(0, ScriptStats.Seconds(new[] { D("pause") }, 150));
        Assert.Equal(0, ScriptStats.Seconds(blocks, 0));
        Assert.Equal(0, ScriptStats.Seconds(blocks, -5));
        Assert.Equal(new[] { "a", "b", "c", "d" }, ScriptStats.SpokenWords(new[] { S("a  b\nc"), H(1, "x"), S("d") }));
    }

    [Fact]
    public void MalformedInputNeverDeletesProse()
    {
        Assert.Contains("This is real prose with no closing fence.", SpokenText(Clean("---\ntitle: Oops\nThis is real prose with no closing fence.")));
        var rule = Clean("---\nOpening words that are not YAML.\n---\nMore words.");
        Assert.True(SpokenText(rule).Contains("Opening words that are not YAML.") && SpokenText(rule).Contains("More words."));
        Assert.Equal("Open [[Note and carry on.", SpokenText(Clean("Open [[Note and carry on.")));
        Assert.Equal("Close Note]] and carry on.", SpokenText(Clean("Close Note]] and carry on.")));
        Assert.Contains("never closed and the prose goes on.", SpokenText(Clean("Start %% never closed and the prose goes on.\n\nSecond paragraph.")));
        Assert.Contains("never closed and the prose goes on.", SpokenText(Clean("Start <!-- never closed and the prose goes on.")));
        Assert.Equal("A lone [ bracket and a lone ] bracket.", SpokenText(Clean("A lone [ bracket and a lone ] bracket.")));
        Assert.Equal(new[] { S("Wait [ pause") }, Clean("Wait [ pause").Blocks);
        Assert.Contains("After the fence with no closer.", SpokenText(Clean("Before.\n\n```swift\nAfter the fence with no closer.")));
        Assert.Equal("If x<y and y>z then [] holds.", SpokenText(Clean("If x<y and y>z then [] holds.")));
        Assert.Empty(Clean("> [!note]").Blocks);
        Assert.Equal("Caf\u00E9 \U0001F389 \u4F60\u597D", SpokenText(Clean("Caf\u00E9 \U0001F389 \u4F60\u597D")));
    }

    [Fact]
    public void CrlfAndOldMacLineEndingsAreHandled()
    {
        var r = Clean("---\r\ntitle: Win\r\n---\r\n\r\n# Head\r\n\r\nFirst line\r\nsecond line.\r\n\r\n> [!Script]\r\n> Spoken here.\r\n\r\n```\r\ncode\r\n```\r\n\r\nEnd. [pause]\r\n");
        Assert.Equal("Win", r.Title);
        Assert.Equal(new[] { H(1, "Head"), S("First line second line."), S("Spoken here."), S("End."), D("pause") }, r.Blocks);
        Assert.Equal(new[] { S("One. Two."), S("Three.") }, Clean("One.\rTwo.\r\rThree.").Blocks);
    }

    [Fact]
    public void ParagraphsJoinAndListItemsStaySeparate()
    {
        var r = Clean("Line one of the paragraph\ncontinues here\n   and here.\n\nNext paragraph.\n- item a\n  continued\n- item b");
        Assert.Equal(new[] { S("Line one of the paragraph continues here and here."), S("Next paragraph."), S("item a continued"), S("item b") }, r.Blocks);
    }

    [Fact]
    public void CalloutsKeepAllowListContentCaseInsensitively() =>
        Assert.Equal(new[] { S("Kept body."), S("A plain quote stays.") }, Clean("> [!SCRIPT]- Folded\n> Kept body.\n\n> [!warning]\n> Dropped body.\n\n> A plain quote stays.").Blocks);

    [Fact]
    public void TenThousandWordsCleanQuickly()
    {
        var paragraphs = new List<string> { "---", "title: Long", "tags: [a, b]", "---", "" };
        int words = 0, n = 0;
        while (words < 10_500)
        {
            n++;
            var p = $"Paragraph {n} has **bold** and *italic* words, a [[Note {n}|link {n}]], a [site](https://example.com/{n}) and a #tag{n}. "
                + $"It carries on with plenty of ordinary prose so that the line is long enough to look like a real script. %% aside {n} %% [pause] Then it ends.";
            paragraphs.Add(p); paragraphs.Add("");
            if (n % 10 == 0) paragraphs.AddRange(new[] { $"## Section {n}", "", "- item one", "- item two", "", "> [!note] Skip", "> note body", "" });
            words += p.Split(' ').Length;
        }
        var raw = string.Join("\n", paragraphs);
        var watch = Stopwatch.StartNew();
        var result = ScriptCleaner.Clean(raw, new CleanerOptions());
        Assert.True(watch.Elapsed < TimeSpan.FromSeconds(1), "took " + watch.Elapsed);
        Assert.Equal("Long", result.Title);
        Assert.True(ScriptStats.WordCount(result.Blocks) > 9_000);
        Assert.True(!AllText(result).Contains("%%") && !AllText(result).Contains("[["));
    }

    [Fact]
    public void PathologicalInputStaysFastAndKeepsProse()
    {
        var raw = string.Join("\n", Enumerable.Range(0, 4_000).Select(i => $"Line {i} of prose [[ open ```x lone [ <!-- never closed #"));
        var watch = Stopwatch.StartNew();
        var result = ScriptCleaner.Clean(raw, new CleanerOptions());
        Assert.True(watch.Elapsed < TimeSpan.FromSeconds(1), "took " + watch.Elapsed);
        Assert.Contains("Line 3999 of prose", SpokenText(result));
        Assert.True(ScriptStats.WordCount(result.Blocks) >= 4_000 * 4);
    }

    [Fact]
    public void SpeakerLabelsAreStrippedWhenTheNameRepeats()
    {
        var r = Clean("Paul: Hello there.\nAlex: Hi Paul.\nPaul: Great.\nAlex: Yes.");
        Assert.Equal(new[] { "Hello there.", "Hi Paul.", "Great.", "Yes." }, SpokenBlocks(r));
        Assert.True(!AllText(r).Contains("Paul:") && !AllText(r).Contains("Alex:"));
        Assert.Equal(new[] { "Hello there.", "Hi Paul.", "Great.", "Yes." }, SpokenBlocks(Clean("Paul: Hello there.\n\nAlex: Hi Paul.\n\nPaul: Great.\n\nAlex: Yes.")));
    }

    [Fact]
    public void FullNamesAndApostrophesAreSpeakerLabels()
    {
        Assert.Equal(new[] { "One.", "Two.", "Three.", "Four.", "Five." }, SpokenBlocks(Clean("Paul O'Malley: One.\n\nAlex Kim: Two.\n\nPaul O\u2019Malley: Three.\n\nAlex Kim: Four.\n\nPaul O'Malley: Five.")));
        Assert.Equal(new[] { "Yes.", "No.", "Maybe.", "Ok.", "Hi.", "Bye." }, SpokenBlocks(Clean("Dr. Smith: Yes.\n\nMary-Jane Lee: No.\n\nDr. Smith: Maybe.\n\nMary-Jane Lee: Ok.\n\nALICE: Hi.\n\nALICE: Bye.")));
    }

    [Fact]
    public void TimestampsAndBoldWrapAroundALabelAreStripped()
    {
        Assert.Equal(new[] { "a", "b", "c", "d" }, SpokenBlocks(Clean("[00:01] Paul: a\n\n[00:02] Alex: b\n\n[00:03] Paul: c\n\n[00:04] Alex: d")));
        Assert.Equal(new[] { "a", "b" }, SpokenBlocks(Clean("(00:01) Paul: a\n\n(00:02) Paul: b")));
        Assert.Equal(new[] { "a", "b" }, SpokenBlocks(Clean("Paul (00:12): a\n\nPaul (00:20): b")));
        Assert.Equal(new[] { "a", "b" }, SpokenBlocks(Clean("Paul [01:02:33]: a\n\nPaul [01:02:40]: b")));
        Assert.Equal(new[] { "a", "b" }, SpokenBlocks(Clean("**Paul:** a\n\n**Paul:** b")));
        Assert.Equal(new[] { "a", "b" }, SpokenBlocks(Clean("**Paul**: a\n\n**Paul**: b")));
        Assert.Equal(new[] { "a", "b" }, SpokenBlocks(Clean("__Paul:__ a\n\n__Paul:__ b")));
        Assert.DoesNotContain("00:0", AllText(Clean("[00:01] Paul: a\n\n[00:02] Paul: b")));
    }

    [Fact]
    public void SpeakerLabelsAreStrippedAfterAListMarker() => Assert.Equal(new[] { "a", "b" }, SpokenBlocks(Clean("- Paul: a\n- Paul: b")));

    [Fact]
    public void ALabelThatOccursOnceIsProse()
    {
        Assert.Equal("Paul: only once", SpokenText(Clean("Paul: only once")));
        Assert.Equal("Paul: only once Alex: me too", SpokenText(Clean("Paul: only once\nAlex: me too")));
    }

    [Fact]
    public void CommonNonNameLabelsAreKeptEvenWhenTheyRepeat()
    {
        Assert.Equal("Note: remember this.\nThen go on.", SpokenText(Clean("Note: remember this.\n\nThen go on.")));
        Assert.Equal(new[] { "Note: a", "Note: b" }, SpokenBlocks(Clean("Note: a\n\nNote: b")));
        Assert.Equal(4, SpokenBlocks(Clean("WARNING: a\n\nwarning: b\n\nSummary: c\n\nSummary: d")).Count);
        Assert.Empty(Clean("Note: a\n\nNote: b").Removed);
    }

    [Fact]
    public void AColonInsideASentenceIsNotALabel()
    {
        Assert.Equal("Steps are: one, two.", SpokenText(Clean("Steps are: one, two.")));
        Assert.Equal(new[] { "The plan: do it.", "The plan: again." }, SpokenBlocks(Clean("The plan: do it.\n\nThe plan: again.")));
        Assert.Equal(new[] { "paul: a", "paul: b" }, SpokenBlocks(Clean("paul: a\n\npaul: b")));
        Assert.Equal(new[] { "Room 5: a", "Room 5: b" }, SpokenBlocks(Clean("Room 5: a\n\nRoom 5: b")));
        Assert.Equal(2, SpokenBlocks(Clean("One Two Three Four Five: a\n\nOne Two Three Four Five: b")).Count);
        Assert.StartsWith("One Two", SpokenBlocks(Clean("One Two Three Four Five: a\n\nOne Two Three Four Five: b"))[0]);
        Assert.Equal(new[] { "Meet at 10:30 today.", "Meet at 10:30 tomorrow." }, SpokenBlocks(Clean("Meet at 10:30 today.\n\nMeet at 10:30 tomorrow.")));
        Assert.Equal(new[] { "Paul:hello", "Paul:again" }, SpokenBlocks(Clean("Paul:hello\n\nPaul:again")));
    }

    [Fact]
    public void SingleLetterLabelsAreNotSpeakers()
    {
        var r = Clean("Q: x\nQ: y\nA: z\nA: w");
        Assert.Equal("Q: x Q: y A: z A: w", SpokenText(r));
        Assert.Empty(r.Removed);
    }

    [Fact]
    public void ALabelOnItsOwnLineEndsTheParagraphAndIsRemoved()
    {
        Assert.Equal(new[] { "Hello there.", "Hi.", "Bye." }, SpokenBlocks(Clean("Paul:\nHello there.\nAlex:\nHi.\nPaul:\nBye.")));
        Assert.Equal(new[] { "One.", "Two.", "Three." }, SpokenBlocks(Clean("**Paul:**\nOne.\n**Alex:**\nTwo.\n**Paul:**\nThree.")));
    }

    [Fact]
    public void ALabelAloneOnItsLineIsOnlyASpeakerInATranscriptThatDoesThat()
    {
        Assert.Equal(new[] { "Paul:", "Alex:" }, Clean("Paul:\nHello there.\nAlex:\nHi.\nPaul:\nBye.").Removed.Select(x => x.Text));
        var recipe = "Ingredients:\n- flour\n- eggs\n\nMethod:\nMix well.\n\nPaul: one-off remark";
        var text = SpokenText(Clean(recipe));
        Assert.True(text.Contains("Ingredients:") && text.Contains("Method:") && text.Contains("Paul: one-off remark"));
        Assert.Empty(Clean(recipe).Removed);
        Assert.Contains("Alex: Hi", SpokenBlocks(Clean("Paul:\nOne.\nPaul:\nTwo.\n\nAlex: Hi")));
    }

    [Fact]
    public void EachSpeakerIsReportedOnceNotOncePerTurn()
    {
        var raw = string.Join("\n", Enumerable.Range(0, 50).Select(i => i % 2 == 0 ? $"Paul: line {i}" : $"Alex Kim: line {i}"));
        var r = Clean(raw);
        var reported = r.Removed.Where(x => x.Rule == "speakerLabels").ToList();
        Assert.Equal(new[] { "Paul:", "Alex Kim:" }, reported.Select(x => x.Text));
        Assert.Equal(2, r.Removed.Count);
        Assert.Equal(new[] { "line 0", "line 1", "line 2" }, SpokenBlocks(r).Take(3));
    }

    [Fact]
    public void SpeakerLabelsCanBeSwitchedOff()
    {
        var r = Clean("Paul: Hello there.\nAlex: Hi Paul.\nPaul: Great.\nAlex: Yes.", Opt(o => o.SpeakerLabels = false));
        Assert.Equal("Paul: Hello there. Alex: Hi Paul. Paul: Great. Alex: Yes.", SpokenText(r));
        Assert.Empty(r.Removed);
    }

    [Fact]
    public void ALabelThatNeedsTwoLinesIsCountedAfterOtherRulesHaveRun() => Assert.Equal("Paul: only here", SpokenText(Clean("Paul: only here\n\n```\nPaul: in code\n```")));

    [Fact]
    public void ALargeTranscriptCleansQuickly()
    {
        var raw = string.Join("\n", Enumerable.Range(0, 20_000).Select(i => $"[00:{i % 60:00}] {new[] { "Paul O'Malley", "Alex Kim", "Sam" }[i % 3]}: This is turn number {i}, said at some length with a comma, and a stop."));
        var r = Clean(raw);
        Assert.Equal(3, r.Removed.Count(x => x.Rule == "speakerLabels"));
        Assert.StartsWith("This is turn number 0", SpokenText(r));
        Assert.DoesNotContain("Alex Kim:", SpokenText(r));
    }

    [Fact]
    public void TheSpeakerStopListHoldsCommonStructureLabels()
    {
        foreach (var w in new[] { "time", "topic", "pros", "next steps", "talking points" }) Assert.Contains(w, Cleaner.SpeakerStopList);
    }
}
