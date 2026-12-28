using Perch.Core.Search;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>
/// The Mac's SearchTests, case for case, against the Windows catalogue (the same ids; the Mac-only settings left out). The two Mac cases that read the
/// Swift sources for anchors and pages become checks of the catalogue itself; the page-side check is the UI's to add when the anchors are attached.
/// </summary>
public class SearchTests
{
    private static readonly Workspace[] Workspaces =
    {
        new() { Id = "w1", Name = "Coding" }, new() { Id = "w2", Name = "Video call" },
    };

    private static IReadOnlyList<SearchEntry> Index { get; } =
        SearchCatalog.All.Concat(SearchCatalog.CommandEntries()).Concat(SearchCatalog.WorkspaceEntries(Workspaces)).ToList();

    private static List<string> Titles(string query, int limit = 8, IReadOnlyList<string>? recents = null) =>
        SearchEngine.Search(query, Index, recents, limit).Select(r => r.Entry.Title).ToList();

    // ---- Words

    [Fact]
    public void NormalisingFoldsCaseAccentsAndPunctuation()
    {
        Assert.Equal("wheel scrolling", SearchText.Normalise("Wheel & Scrolling"));
        Assert.Equal("cafe au lait", SearchText.Normalise("  Caf\u00E9   Au  Lait "));
        Assert.Equal("its perchs", SearchText.Normalise("It\u2019s Perch's"));
        Assert.Equal("perch links", SearchText.Normalise("perch://links"));
        Assert.Equal("keep awake", SearchText.Normalise("\uFF2B\uFF45\uFF45\uFF50 awake"));      // wide letters are plain ones
    }

    [Fact]
    public void EditDistanceCountsASwapAsOne()
    {
        Assert.Equal(0, SearchText.EditDistance("pointer", "pointer"));
        Assert.Equal(2, SearchText.EditDistance("pointer", "piontre"));
        Assert.Equal(1, SearchText.EditDistance("awake", "awkae"));
        Assert.Equal(3, SearchText.EditDistance("", "abc"));
    }

    // ---- The catalogue itself

    [Fact]
    public void IdsAreUniqueAndEverySettingHasAnAnchor()
    {
        var ids = Index.Select(e => e.Id).ToList();
        Assert.Equal(ids.Count, ids.Distinct().Count());
        foreach (var s in SearchCatalog.Settings) Assert.True(s.Anchor != null, $"{s.Id} has no anchor");
        // A row that only shows while its switch is on sends you to the switch.
        Assert.Equal("find.toggle", SearchCatalog.Settings.First(s => s.Id == "setting:find.size").Anchor);
        Assert.Equal("ring.size", SearchCatalog.Settings.First(s => s.Id == "setting:ring.size").Anchor);
        Assert.True(SearchCatalog.Settings.Count >= 60);
        Assert.True(SearchCatalog.Pages.Count >= 20);
    }

    [Fact]
    public void NoEmDashesAndNoEmptyWords()
    {
        foreach (var e in Index)
        {
            foreach (var text in new[] { e.Title }.Concat(e.Keywords).Concat(e.Breadcrumb)) Assert.False(text.Contains('\u2014'), $"{e.Id} has an em dash");
            Assert.False(string.IsNullOrWhiteSpace(e.Title));
        }
    }

    [Fact]
    public void SpotlightIsCalledFindMyPointerInTheUi()
    {
        foreach (var e in SearchCatalog.CommandEntries().Where(e => e.Id.StartsWith("command:spotlight", StringComparison.Ordinal)))
            Assert.Contains("Find my pointer", e.Title);
        Assert.Equal("Find my pointer", SearchCatalog.Settings.First(s => s.Anchor == "find.toggle").Title);
        Assert.Contains(Titles("spotlight"), t => t.Contains("Find my pointer"));      // the old name still finds it
    }

    [Fact]
    public void CommandsAreTheHarmlessOnesWithoutTheScriptingPair()
    {
        var ids = SearchCatalog.CommandEntries().Select(e => e.Id).ToList();
        Assert.Contains("command:keep-awake.toggle", ids);
        Assert.DoesNotContain("command:setting.set", ids);
        Assert.DoesNotContain("command:action.run", ids);
        Assert.DoesNotContain("command:workspace.run", ids);
        foreach (var e in SearchCatalog.CommandEntries()) Assert.Equal(SearchDestinationKind.Command, e.Destination.Kind);
    }

    [Fact]
    public void WorkspacesGetRunAndOpenEntries()
    {
        var entries = SearchCatalog.WorkspaceEntries(Workspaces);
        Assert.Equal(4, entries.Count);
        Assert.Equal("Run Coding", entries[0].Title);
        Assert.Equal(SearchDestinationKind.Command, entries[0].Destination.Kind);
        Assert.Equal("workspace.run", entries[0].Destination.Name);
        Assert.Equal("w1", entries[0].Destination.Args["id"]);
        Assert.Empty(SearchCatalog.WorkspaceEntries(Array.Empty<Workspace>()));
    }

    [Fact]
    public void AutomationKeysFindTheirSettings()
    {
        Assert.Equal("dim.strength", SearchEngine.Search("focus-dim.strength", Index).First().Entry.Anchor);
        Assert.Equal("wheel.direction", SearchEngine.Search("scroll.direction", Index).First().Entry.Anchor);
    }

    // ---- The catalogue carries what the pages need

    [Fact]
    public void EveryAnchorIsASettingOfTheCatalogue()
    {
        // The Windows UI attaches each of these ids to a row (SearchCatalog.Anchors lists them); none may point nowhere.
        var own = SearchCatalog.Settings.Select(s => s.Id["setting:".Length..]).ToHashSet();
        foreach (var s in SearchCatalog.Settings) Assert.True(own.Contains(s.Anchor!), $"{s.Id} points at {s.Anchor}, which is not a setting");
        Assert.True(SearchCatalog.Anchors.Count >= 50);
        foreach (var place in SearchCatalog.AutomationSettingPlaces.Values) Assert.True(own.Contains(place.Anchor!), place.Anchor);
    }

    [Fact]
    public void EveryPageNamedInTheCatalogueCanBeOpened()
    {
        foreach (var e in SearchCatalog.All)
        {
            if (e.Destination.Kind == SearchDestinationKind.Page) Assert.True(SearchCatalog.WindowsPageIds.ContainsKey(e.Destination.Name!), $"no Windows page for {e.Destination.Name}");
            if (e.Destination.Kind == SearchDestinationKind.Hub) Assert.Contains(e.Destination.Name, new[] { "presenting", "input", "desktop", "media", "perch", "devices" });
        }
        // And every Windows page id is one a page really has (the ids in the Windows projects).
        Assert.Equal("pointer.shared.keepawake", SearchCatalog.WindowsPageIds["keepAwake"]);
        Assert.Equal(SearchCatalog.WindowsPageIds.Count, SearchCatalog.WindowsPageIds.Values.Distinct().Count());
        foreach (var e in Workspaces.SelectMany(w => SearchCatalog.WorkspaceEntries(new[] { w })).Where(e => e.Destination.Kind == SearchDestinationKind.Page))
            Assert.True(SearchCatalog.WindowsPageIds.ContainsKey(e.Destination.Name!));
    }

    [Fact]
    public void EveryIconHasAWindowsName()
    {
        foreach (var e in Index) Assert.True(Perch.Core.Design.PerchSymbols.Has(e.Symbol), $"{e.Id} uses {e.Symbol}");
        foreach (var symbol in SearchCatalog.DevicePageSymbols.Values) Assert.True(Perch.Core.Design.PerchSymbols.Has(symbol), symbol);
    }

    // ---- Parity with the Mac's catalogue

    private static string? MacSource(string file)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir != null)
        {
            var path = Path.Combine(dir.FullName, "Sources", "RemapperCore", file);
            if (File.Exists(path)) return File.ReadAllText(path);
            dir = dir.Parent;
        }
        return null;      // the tests were copied out of the repository: nothing to compare with
    }

    [Fact]
    public void TheIdsAreTheMacsAndOnlyTheDocumentedMacOnlyOnesAreMissing()
    {
        var swift = MacSource("SearchCatalog.swift");
        if (swift == null) return;
        var macSettings = System.Text.RegularExpressions.Regex.Matches(swift, "(?m)^\\s+setting\\(\"([^\"]+)\"").Select(m => m.Groups[1].Value).ToList();
        var macPages = System.Text.RegularExpressions.Regex.Matches(swift, "(?m)^\\s+page\\(\"([^\"]+)\"").Select(m => m.Groups[1].Value).ToList();
        Assert.True(macSettings.Count >= 60 && macPages.Count >= 20);
        var ours = SearchCatalog.Settings.Select(s => s.Id["setting:".Length..]).ToList();
        // The ids of ours the Mac does not have are exactly the documented Windows-only ones, and each of those is really in the catalogue.
        Assert.Equal(ours.Except(macSettings).OrderBy(x => x), SearchCatalog.WindowsOnlySettings.Keys.OrderBy(x => x));
        Assert.All(SearchCatalog.WindowsOnlySettings, kv => Assert.False(string.IsNullOrWhiteSpace(kv.Value), kv.Key + " has no reason"));
        Assert.Equal(macSettings.Except(ours).OrderBy(x => x), SearchCatalog.MacOnlySettings.Keys.OrderBy(x => x));
        // The Mac's pages are ours plus exactly the documented Mac-only ones.
        Assert.Equal(macPages.OrderBy(x => x), SearchCatalog.Pages.Select(p => p.Id["page:".Length..]).Concat(SearchCatalog.MacOnlyPages.Keys).OrderBy(x => x));
        Assert.All(SearchCatalog.MacOnlyPages, kv => Assert.False(string.IsNullOrWhiteSpace(kv.Value), kv.Key + " has no reason"));
        Assert.All(SearchCatalog.MacOnlySettings, kv => Assert.False(string.IsNullOrWhiteSpace(kv.Value), kv.Key + " has no reason"));
        // Titles are the Mac's too, except where the Mac's says Mac.
        foreach (var page in SearchCatalog.Pages)
            Assert.Contains($"\"{page.Title}\"", swift);
    }

    [Fact]
    public void TheSynonymTableIsTheMacsTable()
    {
        var swift = MacSource("Search.swift");
        if (swift == null) return;
        var start = swift.IndexOf("public static let table: [String: [String]] = [", StringComparison.Ordinal);
        var block = swift[start..swift.IndexOf("\n    ]", start, StringComparison.Ordinal)];
        var mac = new Dictionary<string, string[]>();
        foreach (System.Text.RegularExpressions.Match m in System.Text.RegularExpressions.Regex.Matches(block, "\"([^\"]+)\": \\[([^\\]]*)\\]"))
            mac[m.Groups[1].Value] = System.Text.RegularExpressions.Regex.Matches(m.Groups[2].Value, "\"([^\"]*)\"").Select(x => x.Groups[1].Value).ToArray();
        Assert.True(mac.Count > 60);
        Assert.Equal(mac.Keys.OrderBy(k => k), SearchSynonyms.Table.Keys.OrderBy(k => k));
        foreach (var (key, words) in mac) Assert.Equal(words, SearchSynonyms.Table[key]);
    }

    // ---- Matching

    [Fact]
    public void DpiFindsPointerSpeedAndCpi()
    {
        var found = Titles("dpi", 6);
        Assert.Contains("Pointer Speed", found);
        Assert.Contains("Pointer resolution (DPI or CPI)", found);
        Assert.Contains("Slow pointer speed", found);
    }

    [Fact]
    public void ZoomFindsZoomAndDrawAndTheMagnifier()
    {
        var found = Titles("zoom", 10);
        Assert.Contains("Zoom and Draw", found);
        Assert.True(found.Contains("Magnifier effect") || found.Contains("Magnifier zoom level"));
        Assert.Contains("Cursor ring magnifier", found);
    }

    [Fact]
    public void WrapFindsCursorWrapFirst() => Assert.Equal("Cursor Wrap", Titles("wrap").First());

    [Fact]
    public void EveryWordMustMatch()
    {
        var both = Titles("keep awake schedules");
        Assert.Equal("Keep Awake schedules", both.First());
        Assert.Empty(Titles("zzzz qqqq"));
        Assert.Empty(Titles("keep banana"));
    }

    [Fact]
    public void ExactTitleBeatsAKeyword()
    {
        Assert.Equal("Mirror", Titles("mirror").First());
        Assert.Equal("Macros", Titles("macros").First());
        Assert.Equal("Typing Test", Titles("typing test").First());
    }

    [Fact]
    public void TyposAndStartsOfWordsStillFind()
    {
        Assert.Equal("Keep Awake", Titles("keep awak").First());
        Assert.Contains("Pointer Speed", Titles("pointr speed"));
        Assert.Contains("Wheel & Scrolling", Titles("scrol"));
        Assert.Contains("Mirror", Titles("mirorr"));
    }

    [Fact]
    public void LetterShortcutsFindWhenTheWordsAreShort() => Assert.Contains("Pointer Speed", Titles("ptr spd"));

    [Fact]
    public void AccentsAndCaseDoNotMatter()
    {
        Assert.Equal(Titles("mirror"), Titles("MIRROR"));
        Assert.Equal(Titles("keep awake"), Titles("  Keep   Awake "));
    }

    [Fact]
    public void SynonymsReachWhatPeopleMeanToFind()
    {
        Assert.Contains("Mirror", Titles("webcam"));
        Assert.Contains("Keep Awake", Titles("sleep"));
        Assert.Contains("Appearance: light or dark", Titles("dark mode"));
        Assert.Contains("Find my pointer", Titles("lost cursor"));
        Assert.Contains("Automation", Titles("stream deck"));
        Assert.Contains("Open Perch at login", Titles("startup"));
        Assert.Contains("Open Perch at login", Titles("sign in"));
    }

    [Fact]
    public void ThereIsNoHapticSettingOnWindows()
    {
        // The Mac's "vibration" finds Haptic feedback; this PC has no trackpad to tap, so nothing says it does.
        Assert.DoesNotContain("Haptic feedback", Titles("vibration", 20));
        Assert.DoesNotContain(Index, e => e.Id == "setting:settings.haptic");
    }

    [Fact]
    public void ASynonymCountsLessThanTheWordItself()
    {
        // "mirror" typed exactly outranks "selfie", which only reaches the Mirror through a synonym or keyword.
        var direct = SearchEngine.Search("mirror", Index).First(r => r.Entry.Title == "Mirror").Score;
        var viaSynonym = SearchEngine.Search("selfie", Index).First(r => r.Entry.Title == "Mirror").Score;
        Assert.True(direct > viaSynonym);
    }

    [Fact]
    public void APageRanksAboveItsSettingsForItsOwnName()
    {
        var r = SearchEngine.Search("keystrokes", Index, null, 5);
        Assert.Equal("Keystrokes", r.First().Entry.Title);
        Assert.Equal(SearchEntryKind.Page, r.First().Entry.Kind);
    }

    [Fact]
    public void BreadcrumbWordsFindTheThingsInsideAPlace()
    {
        var found = Titles("presenting mirror", 12);
        Assert.Contains("Show the Mirror", found);
        Assert.DoesNotContain("Wheel direction", found);
    }

    [Fact]
    public void LimitIsRespected()
    {
        Assert.True(SearchEngine.Search("a", Index, null, 5).Count <= 5);
        Assert.Equal(3, SearchEngine.Search("pointer", Index, null, 3).Count);
        Assert.Empty(SearchEngine.Search("pointer", Index, null, 0));
    }

    [Fact]
    public void ASingleLetterIsHeldBackFromSubstringNoise()
    {
        // One letter only matches the start of a word, so it does not match half the list.
        var found = SearchEngine.Search("w", Index, null, 100);
        Assert.True(found.Count < Index.Count / 2);
    }

    // ---- Settings added with the parity work

    [Fact]
    public void FocusDimStyleAndBlurAreFound()
    {
        var found = Titles("blur", 4);
        Assert.Equal("Focus Dim: blur amount", found.First());
        Assert.Contains("Focus Dim: what it does to the rest", found);
        Assert.Contains("Focus Dim: what it does to the rest", Titles("dim and blur"));
        // The blur row only shows while the style is not plain dimming, so it sends you to the style row.
        Assert.Equal("dim.style", SearchCatalog.Settings.First(s => s.Id == "setting:dim.blur").Anchor);
    }

    [Fact]
    public void LensSizeFindsBothLenses()
    {
        var found = Titles("lens size", 3);
        Assert.Contains("Cursor ring magnifier lens size", found);
        Assert.Contains("Magnifier lens size", found);
        Assert.Equal("Show the pointer inside the lens", Titles("inside the lens").First());
        Assert.Equal("magnifier.live", SearchCatalog.Settings.First(s => s.Id == "setting:magnifier.cursor").Anchor);
        Assert.Equal("ring.magnifier", SearchCatalog.Settings.First(s => s.Id == "setting:ring.lens-size").Anchor);
    }

    [Fact]
    public void RingPresetsAreFoundByTheirNames()
    {
        Assert.Contains("Cursor ring glow", Titles("cyberpunk"));
        Assert.Contains("Cursor ring border weight", Titles("heavy"));
        Assert.Contains("Cursor ring size", Titles("extra large"));
    }

    [Fact]
    public void WorkspaceItemOptionsAreFound()
    {
        Assert.Equal("Workspace app: minimise it after placing", Titles("minimise").First());
        Assert.Contains("Workspace app: minimise it after placing", Titles("minimize"));
        Assert.Contains("Workspace app: only a window with a title", Titles("any window of the app"));
        Assert.Equal("Workspace app: only a window with a title", Titles("only a window with a title").First());
    }

    [Fact]
    public void TheTrayIconPictureIsFoundByBothNames()
    {
        Assert.Equal("Tray icon picture", Titles("tray icon").First());
        Assert.Equal("Tray icon picture", Titles("menu bar icon").First());
    }

    [Fact]
    public void ResetEverythingAndTheWelcomeWindowAreTheirOwnSettings()
    {
        Assert.Equal("Reset everything to defaults", Titles("reset everything").First());
        Assert.Contains("Reset everything to defaults", Titles("factory reset"));
        Assert.Equal("Configuration file", Titles("configuration file").First());
        Assert.Equal("Show the welcome window", Titles("welcome").First());
        // Only Windows has a row for the welcome window, and the catalogue says so.
        Assert.Contains("settings.welcome", SearchCatalog.WindowsOnlySettings.Keys);
    }

    [Fact]
    public void KeyboardPagesAndOptionsAreFound()
    {
        Assert.Equal("Keyboard firmware", Titles("firmware").First());
        Assert.Equal("Key use heat map", Titles("heat map").First());
        Assert.Equal("Keys never pressed", Titles("never pressed").First());
        Assert.Equal("Keyboard card picture", Titles("card picture").First());
        Assert.Equal("Native key action: bytes in hex", Titles("bytes in hex").First());
        Assert.Equal("Typing Test: show the on-screen keyboard", Titles("on-screen keyboard").First());
        Assert.Equal("Include keyboard macros in Perch backups", Titles("keyboard macros in backups").First());
    }

    [Fact]
    public void AutomationOptionsAreFound()
    {
        Assert.Equal("Let links run any command", Titles("any command").First());
        Assert.Equal("Make a new automation token", Titles("new token").First());
        Assert.Equal("Add perch to my PATH", Titles("path").First());
        Assert.Equal("Power Automate for desktop", Titles("power automate").First());
        Assert.Equal("Per-app buttons (app profiles)", Titles("remove profile").First());
    }

    [Fact]
    public void SettingsThatOnlyLiveOnADevicePageOpenTheDevicesHub()
    {
        foreach (var id in new[] { "device.app-profiles", "device.firmware", "device.heatmap", "device.never-pressed", "device.card-picture", "device.native-bytes" })
        {
            var e = SearchCatalog.Settings.First(s => s.Id == "setting:" + id);
            Assert.Equal(SearchDestinationKind.Hub, e.Destination.Kind);
            Assert.Equal("devices", e.Destination.Name);
            Assert.Equal(id, e.Anchor);
        }
    }

    // ---- Empty query and recents

    [Fact]
    public void AnEmptyQueryShowsRecentsThenPages()
    {
        var r = SearchEngine.Search("", Index, new[] { "setting:ring.size", "page:mirror" }, 6);
        Assert.Equal(new[] { "setting:ring.size", "page:mirror" }, r.Select(x => x.Entry.Id).Take(2).ToArray());
        Assert.All(r.Skip(2), x => Assert.Equal(SearchEntryKind.Page, x.Entry.Kind));
        var none = SearchEngine.Search("   ", Index, Array.Empty<string>(), 4);
        Assert.True(none.Count == 4 && none.All(x => x.Entry.Kind == SearchEntryKind.Page));
    }

    [Fact]
    public void ARecentChoiceRisesButOnlyAmongMatches()
    {
        var plain = Titles("size", 20);
        var boosted = Titles("size", 20, new[] { "setting:keys.size" });
        Assert.True(boosted.IndexOf("Key cap size") <= plain.IndexOf("Key cap size"));
        Assert.DoesNotContain("Key cap size", Titles("mirror", 8, new[] { "setting:keys.size" }));
    }

    [Fact]
    public void RecentsKeepNewestFirstWithoutRepeatsAndStaySmall()
    {
        var r = new SearchRecents();
        for (var i = 0; i < 12; i++) r.Record($"a{i}");
        Assert.Equal(SearchRecents.Limit, r.Ids.Count);
        Assert.Equal("a11", r.Ids[0]);
        r.Record("a5");
        Assert.True(r.Ids[0] == "a5" && r.Ids.Count(x => x == "a5") == 1);
        r.Remove("a5");
        Assert.DoesNotContain("a5", r.Ids);
    }

    [Fact]
    public void RecentsRoundTripThroughTextAndDropGhosts()
    {
        var r = new SearchRecents(new[] { "page:mirror", "workspace:gone", "page:mirror", "setting:ring.size" });
        Assert.Equal(new[] { "page:mirror", "workspace:gone", "setting:ring.size" }, r.Ids);
        Assert.Equal(r, SearchRecents.FromEncoded(r.Encoded));
        Assert.Empty(SearchRecents.FromEncoded(null).Ids);
        Assert.Equal(new[] { "page:mirror", "setting:ring.size" }, r.Existing(Index));
    }

    // ---- Highlights

    [Fact]
    public void HighlightsMarkWhereTheWordsAre()
    {
        Assert.Equal(new[] { new TextRange(0, 4) }, SearchEngine.Highlights("keep", "Keep Awake schedules"));
        Assert.Equal(new[] { new TextRange(0, 4), new TextRange(5, 10) }, SearchEngine.Highlights("awake keep", "Keep Awake"));
        Assert.Equal(new[] { new TextRange(0, 3) }, SearchEngine.Highlights("kee", "Keep Awake"));
        Assert.Equal(new[] { new TextRange(0, 4) }, SearchEngine.Highlights("caf\u00E9", "Cafe time"));
        Assert.Empty(SearchEngine.Highlights("zzz", "Keep Awake"));
        // And through an accent in the title itself.
        Assert.Equal(new[] { new TextRange(0, 4) }, SearchEngine.Highlights("cafe", "Caf\u00E9 time"));
    }
}
