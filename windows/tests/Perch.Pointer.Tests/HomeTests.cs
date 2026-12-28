using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Core.Design;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The Mac's HomeTests, case for case, plus the Windows parts (unknown keys kept, what this PC can do, the Windows state shape).</summary>
public class HomeTests
{
    private static string Time(DateTimeOffset d) => d.UtcDateTime.ToString("h:mm tt", CultureInfo.InvariantCulture).ToLowerInvariant();

    private static string Iso(DateTimeOffset d) => d.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    private static AutomationState State(Action<Features>? configure = null, bool paused = false, Dictionary<string, JsonNode?>? settings = null)
    {
        var f = new Features();
        configure?.Invoke(f);
        return new AutomationState
        {
            Version = "1", Platform = "windows", Paused = paused, Settings = settings ?? new Dictionary<string, JsonNode?>(),
            KeepAwake = f.KeepAwake, FocusDim = f.FocusDim, HideDesktop = f.HideDesktop, Mirror = f.Mirror, Keystrokes = f.Keystrokes, CursorRing = f.CursorRing,
            CursorWrap = f.CursorWrap, AutoHideCursor = f.AutoHideCursor, Spotlight = f.Spotlight, AlwaysOnTop = f.AlwaysOnTop,
        };
    }

    /// <summary>The features as a test sets them (the Mac's AutomationState.Features).</summary>
    private sealed class Features
    {
        public AutomationFeature KeepAwake = new(false), FocusDim = new(false), HideDesktop = new(false), Mirror = new(false), Keystrokes = new(false),
            CursorRing = new(false), CursorWrap = new(false), AutoHideCursor = new(false), Spotlight = new(false), AlwaysOnTop = new(false);
    }

    private static readonly Workspace[] Workspaces =
    {
        new() { Id = "w1", Name = "Demo day" }, new() { Id = "w2", Name = "Coding" },
    };

    private static HomeSettings Decode(string json) => JsonSerializer.Deserialize<HomeSettings>(json, ConfigJson.Options)!;

    private static HomeAction Find(string id) => HomeCatalog.Action(id, Workspaces)!;

    // ---- Settings

    [Fact]
    public void ADragToAFinalPlaceMovesTheOneRowThere()
    {
        var all = new[] { "a", "b", "c", "d", "e" };
        for (var from = 0; from < all.Length; from++)
        {
            for (var to = 0; to < all.Length; to++)
            {
                var home = new HomeSettings(all);
                home.Move(all, from, to);
                var expected = all.ToList();
                var row = expected[from]; expected.RemoveAt(from); expected.Insert(to, row);
                Assert.Equal(expected, home.QuickActions);
            }
        }
        // Ones that are not shown keep their place among the rest.
        var hidden = new HomeSettings(new[] { "a", "hidden", "b", "c" });
        hidden.Move(new[] { "a", "b", "c" }, 2, 0);
        Assert.Equal(new[] { "c", "hidden", "a", "b" }, hidden.QuickActions);
        var same = new HomeSettings(all);
        same.Move(all, 9, 0);
        Assert.Equal(all, same.QuickActions);
    }

    [Fact]
    public void DefaultsAreTheUsualEight()
    {
        Assert.Equal(new[] { "keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "cursor-ring", "cursor-wrap", "auto-hide-cursor" }, new HomeSettings().QuickActions);
        Assert.Equal(new HomeSettings(), PointerConfig.Home(new AppConfig()));
    }

    [Fact]
    public void JsonRoundTripAndShape()
    {
        var s = new HomeSettings(new[] { "zoom", "workspace:w1" });
        var json = JsonSerializer.Serialize(s, ConfigJson.Options);
        using var doc = JsonDocument.Parse(json);
        Assert.Equal(new[] { "zoom", "workspace:w1" }, doc.RootElement.GetProperty("quickActions").EnumerateArray().Select(e => e.GetString()).ToArray());
        Assert.Single(doc.RootElement.EnumerateObject());      // the same shape as the Mac: one key
        Assert.Equal(s, Decode(json));
    }

    [Fact]
    public void DecodingIsTolerant()
    {
        Assert.Equal(new HomeSettings(), Decode("{}"));
        Assert.Equal(new HomeSettings(), Decode("{\"quickActions\": 5}"));
        Assert.Equal(new HomeSettings(), Decode("\"nonsense\""));
        // An odd entry is dropped and the rest kept; repeats go; ids this build does not know are kept.
        Assert.Equal(new[] { "zoom", "future-thing", "draw" }, Decode("{\"quickActions\": [\"zoom\", 7, \"zoom\", \"future-thing\", null, \"draw\"]}").QuickActions);
        // An empty list is a choice: nothing on Home.
        Assert.Empty(Decode("{\"quickActions\": []}").QuickActions);
    }

    [Fact]
    public void KeysThisVersionDoesNotKnowSurviveASave()
    {
        // A newer Mac may add to the item; Windows writes it back with those keys intact.
        var s = Decode("{\"quickActions\": [\"zoom\"], \"layout\": {\"columns\": 3}, \"flag\": true}");
        s.Set("draw", true);
        var again = JsonSerializer.Serialize(s, ConfigJson.Options);
        using var doc = JsonDocument.Parse(again);
        Assert.Equal(3, doc.RootElement.GetProperty("layout").GetProperty("columns").GetInt32());
        Assert.True(doc.RootElement.GetProperty("flag").GetBoolean());
        Assert.Equal(new[] { "zoom", "draw" }, Decode(again).QuickActions);
        // And through the config: updating Home keeps the extras too.
        var config = new AppConfig();
        config.SetSection(PointerConfig.HomeSection, s);
        PointerConfig.UpdateHome(config, h => h.Set("break", true));
        Assert.Contains("\"layout\"", ConfigStore.Encode(config));
        Assert.Equal(new[] { "zoom", "draw", "break" }, PointerConfig.Home(config).QuickActions);
    }

    [Fact]
    public void UnknownIdsAreKeptButNotShown()
    {
        var s = new HomeSettings(new[] { "zoom", "future-thing", "workspace:gone", "workspace:w2", "mirror" });
        Assert.Equal(5, s.QuickActions.Count);
        Assert.Equal(new[] { "zoom", "workspace:w2", "mirror" }, s.Shown(Workspaces));
        Assert.Equal(new[] { "Zoom", "Coding", "Mirror" }, HomeCatalog.Tiles(s, Workspaces).Select(t => t.Title).ToArray());
    }

    [Fact]
    public void SettingOneOnAndOff()
    {
        var s = new HomeSettings(new[] { "zoom", "future-thing" });
        s.Set("draw", true); s.Set("draw", true);
        Assert.Equal(new[] { "zoom", "future-thing", "draw" }, s.QuickActions);
        s.Set("zoom", false);
        Assert.Equal(new[] { "future-thing", "draw" }, s.QuickActions);
        s.Reset();
        Assert.Equal(new HomeSettings(), s);
    }

    [Fact]
    public void MovingKeepsTheHiddenIdsInPlace()
    {
        var s = new HomeSettings(new[] { "a-unknown", "zoom", "draw", "b-unknown", "mirror" });
        var shown = new[] { "zoom", "draw", "mirror" };
        // Move "mirror" (index 2) to the front of the shown list.
        s.Move(shown, new[] { 2 }, 0);
        Assert.Equal(new[] { "a-unknown", "mirror", "zoom", "b-unknown", "draw" }, s.QuickActions);
    }

    [Fact]
    public void AConfigFileWithoutTheKeyStillLoads()
    {
        var withHome = ConfigStore.Decode("{\"version\": 2, \"home\": {\"quickActions\": [\"draw\"]}}");
        Assert.Equal(new[] { "draw" }, PointerConfig.Home(withHome).QuickActions);
        Assert.Equal(new HomeSettings(), PointerConfig.Home(ConfigStore.Decode("{\"version\": 2}")));
        Assert.Equal(new HomeSettings(), PointerConfig.Home(ConfigStore.Decode("{\"version\": 2, \"home\": \"nonsense\"}")));
        Assert.Equal(new HomeSettings(), PointerConfig.Home(ConfigStore.Decode("{\"version\": 2, \"home\": null}")));
        // Writing it back keeps the rest of the file as it was.
        var config = ConfigStore.Decode("{\"version\": 2, \"ring\": {\"alwaysOn\": true}}");
        PointerConfig.UpdateHome(config, h => h.QuickActions = new List<string> { "pause" });
        var text = ConfigStore.Encode(config);
        Assert.Contains("\"ring\"", text);
        Assert.Equal(new[] { "pause" }, PointerConfig.Home(ConfigStore.Decode(text)).QuickActions);
    }

    // ---- The catalogue

    [Fact]
    public void TheCatalogueHasUniqueIdsAndTheNamedCommands()
    {
        var ids = HomeCatalog.Actions.Select(a => a.Id).ToList();
        Assert.Equal(ids.Count, ids.Distinct().Count());
        foreach (var id in new[] { "keep-awake", "focus-dim", "hide-desktop", "mirror", "keystrokes", "key-caps", "key-sound", "cursor-ring", "cursor-wrap", "auto-hide-cursor",
                                   "spotlight", "always-on-top", "mouse-jump", "zoom", "draw", "break", "pause" })
            Assert.Contains(id, ids);
        // Every tile runs a command that exists, and the toggles are the automation toggle names.
        foreach (var a in HomeCatalog.Actions) Assert.True(Automation.Info(a.Command) != null, a.Command);
        foreach (var a in HomeCatalog.Actions.Where(a => a.Kind == HomeActionKind.Toggle && a.Id is not ("pause" or "talk-timer")))
            Assert.True(a.Command == $"{a.Id}.toggle" && Automation.Toggles.Contains(a.Id), a.Id);
        Assert.Equal("mouse-jump.show", HomeCatalog.Actions.First(a => a.Id == "mouse-jump").Command);
        Assert.Equal("break.start", HomeCatalog.Actions.First(a => a.Id == "break").Command);
        Assert.Equal("perch.toggle", HomeCatalog.Actions.First(a => a.Id == "pause").Command);
        Assert.Equal("talk-timer.toggle", HomeCatalog.Actions.First(a => a.Id == "talk-timer").Command);
        // Every default is a known action.
        foreach (var id in HomeSettings.DefaultQuickActions) Assert.NotNull(HomeCatalog.Action(id, Array.Empty<Workspace>()));
    }

    [Fact]
    public void EachWorkspaceGetsATile()
    {
        var c = HomeCatalog.Candidates(Workspaces);
        Assert.Equal(HomeCatalog.Actions.Count + 2, c.Count);
        var tile = HomeCatalog.Action("workspace:w1", Workspaces);
        Assert.NotNull(tile);
        Assert.True(tile!.Title == "Demo day" && tile.Command == "workspace.run" && tile.Kind == HomeActionKind.Act);
        Assert.Equal("w1", tile.Args["id"]!.GetValue<string>());
        Assert.Null(HomeCatalog.Action("workspace:nope", Workspaces));
        Assert.Equal("workspace:w2", HomeCatalog.WorkspaceId(Workspaces[1]));
    }

    [Fact]
    public void ATileHandsTheAutomationHostItsInvocation()
    {
        var run = HomeCatalog.Action("workspace:w2", Workspaces)!.ToInvocation();
        Assert.Equal("workspace.run", run.Command);
        Assert.Equal("w2", run.String("id"));
        Assert.Equal("zoom.show", Find("zoom").ToInvocation().Command);
        Assert.Empty(Find("zoom").ToInvocation().Args);
    }

    [Fact]
    public void EveryActionIsAvailableOnWindowsAndAnUnavailableOneIsNeverShown()
    {
        // The Mac and Windows catalogues are the same list: every id the Mac knows works on this PC.
        Assert.All(HomeCatalog.Actions, a => Assert.True(a.AvailableOnWindows, a.Id));
        // One this PC could not do stays in a shared list (the Mac may show it) but is neither a tile nor on the Edit list.
        var withOneAway = HomeCatalog.Actions.Select(a => a.Id == "zoom" ? a with { AvailableOnWindows = false } : a).ToList();
        Assert.Null(HomeCatalog.Action("zoom", Workspaces, withOneAway));
        Assert.NotNull(HomeCatalog.Action("draw", Workspaces, withOneAway));
    }

    [Fact]
    public void TheWordsSayPcAndFindMyPointer()
    {
        Assert.Equal("Stop the PC sleeping", Find("keep-awake").Summary);
        Assert.Equal("Find my pointer", Find("spotlight").Title);
        Assert.Equal("spotlight.toggle", Find("spotlight").Command);       // the id and the command keep their old name
        Assert.DoesNotContain(HomeCatalog.Actions, a => a.Summary.Contains("Mac", StringComparison.Ordinal));
        Assert.DoesNotContain(HomeCatalog.Actions, a => a.Title.Contains('\u2014') || a.Summary.Contains('\u2014'));
    }

    [Fact]
    public void EveryIconHasAWindowsName()
    {
        foreach (var a in HomeCatalog.Candidates(Workspaces)) Assert.True(PerchSymbols.Has(a.Symbol), $"{a.Id} uses {a.Symbol}");
        Assert.Equal("DrinkCoffee24", Find("keep-awake").FluentSymbol);
    }

    // ---- A tile's state

    private static (bool On, string Line) Line(string id, AutomationState? s) =>
        HomeCatalog.State(HomeCatalog.Action(id, Array.Empty<Workspace>())!, s, DateTimeOffset.UnixEpoch, Time);

    [Fact]
    public void ToggleTilesFollowTheState()
    {
        var s = State(f => { f.FocusDim = new(true); f.CursorWrap = new(true); f.AlwaysOnTop = new(true, "2 windows"); });
        Assert.Equal((true, "On"), Line("focus-dim", s));
        Assert.Equal((false, "Off"), Line("mirror", s));
        Assert.Equal((true, "On"), Line("cursor-wrap", s));
        Assert.Equal((true, "2 pinned"), Line("always-on-top", s));
        Assert.Equal((false, "Off"), Line("focus-dim", null));
    }

    [Fact]
    public void KeepAwakeSaysUntilWhen()
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
        var end = now.AddSeconds(3600);
        var timed = State(f => f.KeepAwake = new(true, "until", Iso(end)));
        var a = HomeCatalog.Actions[0];
        Assert.Equal((true, "Until " + Time(end)), HomeCatalog.State(a, timed, now, Time));
        Assert.Equal((true, "On"), HomeCatalog.State(a, State(f => f.KeepAwake = new(true)), now, Time));
        // An end in the past is just "On".
        Assert.Equal((true, "On"), HomeCatalog.State(a, timed, end.AddSeconds(5), Time));
        Assert.Equal((false, "Off"), HomeCatalog.State(a, State(), now, Time));
    }

    [Fact]
    public void KeepAwakeReadsTheTimeTheWindowsHostWrites()
    {
        // The Windows host writes the end with an offset ("yyyy-MM-dd'T'HH:mm:sszzz"), not a Z.
        var now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
        var end = now.ToOffset(TimeSpan.FromHours(11)).AddHours(2);
        var text = end.ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture);
        var s = State(f => f.KeepAwake = new(true, "until", text));
        Assert.Equal((true, "Until " + Time(end)), HomeCatalog.State(HomeCatalog.Actions[0], s, now, Time));
        // No zone is not a time (as on the Mac).
        var noZone = State(f => f.KeepAwake = new(true, null, "2030-01-01T10:00:00"));
        Assert.Equal((true, "On"), HomeCatalog.State(HomeCatalog.Actions[0], noZone, now, Time));
    }

    [Fact]
    public void ActionTilesAreNeverLit()
    {
        var s = State(f => f.KeepAwake = new(true));
        foreach (var id in new[] { "zoom", "draw", "break", "mouse-jump", "workspace:w1" })
        {
            var r = HomeCatalog.State(HomeCatalog.Action(id, Workspaces)!, s, DateTimeOffset.UnixEpoch, Time);
            Assert.False(r.On, id);
            Assert.NotEmpty(r.Line);
        }
        Assert.Equal("Run", HomeCatalog.State(HomeCatalog.Action("workspace:w1", Workspaces)!, s, DateTimeOffset.UnixEpoch, Time).Line);
    }

    [Fact]
    public void PauseAndKeyTiles()
    {
        Assert.Equal((true, "Paused"), Line("pause", State(paused: true)));
        Assert.Equal((false, "Running"), Line("pause", State()));
        var on = State(f => f.Keystrokes = new(true),
                       settings: new() { ["keystrokes.showKeys"] = JsonValue.Create(true), ["keystrokes.sound"] = JsonValue.Create(false) });
        Assert.True(Line("key-caps", on).On);
        Assert.False(Line("key-sound", on).On);
        // Key caps are only lit while Keystrokes itself is on.
        var masterOff = State(settings: new() { ["keystrokes.showKeys"] = JsonValue.Create(true) });
        Assert.False(Line("key-caps", masterOff).On);
    }

    [Fact]
    public void TheStateReadsWhatTheWindowsHostSends()
    {
        // Round trip through the control server's JSON, as the Home page's once-a-second poll sees it.
        var sent = State(f => { f.KeepAwake = new(true, "1 hour", "2030-01-01T10:00:00Z"); f.AlwaysOnTop = new(true, "3 windows"); f.Spotlight = new(true); },
                         paused: true, settings: new() { ["keystrokes.showKeys"] = JsonValue.Create(true) }).ToJson();
        var read = AutomationState.FromJson(sent);
        Assert.Equal((true, "3 pinned"), Line("always-on-top", read));
        Assert.Equal((true, "On"), Line("spotlight", read));
        Assert.Equal((true, "Paused"), Line("pause", read));
    }

    // ---- The status line

    [Fact]
    public void TheStatusLineLeavesOutEmptyParts()
    {
        var now = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
        var end = now.AddSeconds(7200);
        var s = State(f => f.KeepAwake = new(true, null, Iso(end)));
        var line = HomeStatus.BuildLine(3, s, now, Time);
        Assert.Equal(new[] { "3 devices connected", "Keep Awake until " + Time(end) }, line.Parts);
        Assert.Equal("3 devices connected  \u00B7  Keep Awake until " + Time(end), line.Text);
        Assert.False(line.Paused);
        Assert.Equal("1 device connected", HomeStatus.BuildLine(1, null, now, Time).Text);
        Assert.Empty(HomeStatus.BuildLine(0, State(), now, Time).Parts);
        var plain = State(f => { f.KeepAwake = new(true); f.Mirror = new(true); f.CursorRing = new(true); });
        Assert.Equal(new[] { "2 devices connected", "Keep Awake on", "2 other tools on" }, HomeStatus.BuildLine(2, plain, now, Time).Parts);
    }

    [Fact]
    public void PausedComesFirstAndIsFlagged()
    {
        var line = HomeStatus.BuildLine(2, State(paused: true), DateTimeOffset.UnixEpoch, Time);
        Assert.True(line.Paused);
        Assert.Equal(new[] { "Paused", "2 devices connected" }, line.Parts);
    }

    [Fact]
    public void OneOtherToolReadsInTheSingular()
    {
        var one = State(f => f.Spotlight = new(true));
        Assert.Equal(new[] { "1 other tool on" }, HomeStatus.BuildLine(0, one, DateTimeOffset.UnixEpoch, Time).Parts);
    }

    // ---- The hub rows

    [Fact]
    public void PresentingRow()
    {
        Assert.Equal("Everything off", HomeHubs.Presenting(State()).Status);
        Assert.Equal(HomeHubs.PresentingPages, HomeHubs.Presenting(State()).Chips.Select(c => c.Text).ToArray());
        var one = HomeHubs.Presenting(State(f => f.Mirror = new(true)));
        Assert.Equal("Mirror is on", one.Status);
        Assert.Equal(new[] { "Mirror" }, one.Chips.Select(c => c.Text).ToArray());
        Assert.Equal(HomeHubs.PresentingPages.Count, HomeHubs.Presenting(null).Chips.Count);
    }

    [Fact]
    public void EachRowCountsOnlyItsOwnTools()
    {
        var state = State(f => { f.KeepAwake = new(true); f.Mirror = new(true); f.CursorWrap = new(true); });
        Assert.Equal("Keep Awake is on", HomeHubs.Desktop(state).Status);
        Assert.Equal("Mirror is on", HomeHubs.Presenting(state).Status);
        Assert.Equal("Cursor Wrap is on  \u00B7  3 macros", HomeHubs.Input(state, 3).Status);
        Assert.Equal("1 macro", HomeHubs.Input(State(), 1).Status);
        Assert.Equal(HomeHubs.InputPages, HomeHubs.Input(state, 0).Chips.Select(c => c.Text).ToArray());
        Assert.Equal(HomeHubs.DesktopPages, HomeHubs.Desktop(State()).Chips.Select(c => c.Text).ToArray());
    }

    [Fact]
    public void SoundAndPerchRows()
    {
        Assert.Equal(new[] { "Audio", "Desk KVM" }, HomeHubs.Media().Chips.Select(c => c.Text).ToArray());
        Assert.Equal("Automation on", HomeHubs.Perch(true).Status);
        Assert.Equal("Automation off", HomeHubs.Perch(false).Status);
    }

    [Fact]
    public void DevicesRow()
    {
        var list = new[]
        {
            new HomeHubs.Device("a", "MX Master 3S", true, 80), new HomeHubs.Device("b", "IST Pro", true), new HomeHubs.Device("c", "HUGE", false),
            new HomeHubs.Device("d", "Trackpad", true, 15, true),
        };
        var r = HomeHubs.Devices(list);
        Assert.Equal("3 connected, 1 not connected", r.Status);
        Assert.Equal(new[] { "MX Master 3S", "IST Pro", "Trackpad" }, r.Chips.Select(c => c.Text).ToArray());
        Assert.Equal(new int?[] { 80, null, 15 }, r.Chips.Select(c => c.Battery).ToArray());
        Assert.True(r.Chips[2].Charging);
        Assert.True(r.Chips.All(c => c.Tone == HomeHubs.ChipTone.Connected) && r.More == null);
        Assert.Equal("80%", HomeHubs.BatteryText(r.Chips[0]));
        Assert.Null(HomeHubs.BatteryText(r.Chips[1]));
    }

    [Fact]
    public void DevicesRowCapsTheChipsAndCountsTheRest()
    {
        var many = Enumerable.Range(1, 12).Select(i => new HomeHubs.Device($"d{i}", $"Device {i}", true)).Append(new HomeHubs.Device("x", "Away", false)).ToList();
        var r = HomeHubs.Devices(many, 8);
        Assert.Equal(8, r.Chips.Count);
        Assert.Equal("and 4 more", r.More);
        Assert.Equal("12 connected, 1 not connected", r.Status);
        Assert.DoesNotContain(r.Chips, c => c.Text == "Away");
        Assert.Null(HomeHubs.Devices(many, 20).More);
    }

    [Fact]
    public void DevicesRowWhenNothingIsConnected()
    {
        Assert.Equal("No devices yet", HomeHubs.Devices(Array.Empty<HomeHubs.Device>()).Status);
        var away = new[] { new HomeHubs.Device("a", "A", false), new HomeHubs.Device("b", "B", false) };
        var r = HomeHubs.Devices(away);
        Assert.Equal("2 devices, none connected", r.Status);
        Assert.True(r.Chips.Count == 0 && r.More == null);
        Assert.Equal("1 device, not connected", HomeHubs.Devices(new[] { new HomeHubs.Device("a", "A", false) }).Status);
    }

    // ---- A whole drag against the list move (the Mac's last ReorderTests case)

    [Fact]
    public void AWholeDragMatchesTheListMoveTheQuickActionsUse()
    {
        // Dragging row 1 down past row 3's middle lands in slot 3, the same result as HomeSettings.Move for the same drag.
        var h = new double[] { 40, 40, 40, 40, 40 };
        var t = ReorderMath.TargetIndex(1, 2 * 48 + 5, h, 8);
        Assert.Equal(3, t);
        var home = new HomeSettings(new[] { "a", "b", "c", "d", "e" });
        home.Move(home.QuickActions.ToList(), new[] { 1 }, t + 1);
        Assert.Equal(ReorderMath.Moved(new[] { "a", "b", "c", "d", "e" }, 1, t), home.QuickActions);
    }

    // ---- Parity with the Mac's Home.swift (skipped quietly when the tests are not inside the repository)

    [Fact]
    public void TheCatalogueIsTheMacsCatalogueIdForId()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        string? swift = null;
        while (dir != null && swift == null)
        {
            var path = Path.Combine(dir.FullName, "Sources", "RemapperCore", "Home.swift");
            if (File.Exists(path)) swift = File.ReadAllText(path);
            dir = dir.Parent;
        }
        if (swift == null) return;
        var mac = System.Text.RegularExpressions.Regex
            .Matches(swift, "HomeAction\\(id: \"([^\"]+)\", title: \"([^\"]+)\", symbol: \"([^\"]+)\", kind: \\.(\\w+), command: \"([^\"]+)\"")
            .Select(m => (Id: m.Groups[1].Value, Title: m.Groups[2].Value, Symbol: m.Groups[3].Value, Kind: m.Groups[4].Value, Command: m.Groups[5].Value)).ToList();
        Assert.True(mac.Count >= 17);
        Assert.Equal(mac.Select(m => m.Id), HomeCatalog.Actions.Select(a => a.Id));
        foreach (var m in mac)
        {
            var ours = HomeCatalog.Actions.Single(a => a.Id == m.Id);
            Assert.Equal(m.Title, ours.Title);
            Assert.Equal(m.Symbol, ours.Symbol);
            Assert.Equal(m.Command, ours.Command);
            Assert.Equal(m.Kind, ours.Kind == HomeActionKind.Toggle ? "toggle" : "act");
        }
        var macDefaults = System.Text.RegularExpressions.Regex.Matches(swift.Split("defaultQuickActions = [")[1].Split(']')[0], "\"([^\"]+)\"").Select(m => m.Groups[1].Value);
        Assert.Equal(macDefaults, HomeSettings.DefaultQuickActions);
    }
}
