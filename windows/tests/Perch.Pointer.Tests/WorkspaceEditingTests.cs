using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Editing a workspace that exists: add apps, redesign from the open windows, add an app that is not open, change one item's place, duplicate.</summary>
public class WorkspaceEditingTests
{
    private const string Chrome = @"C:\Program Files\Google\Chrome\Application\chrome.exe";
    private const string Code = @"C:\Users\p\AppData\Local\Programs\Microsoft VS Code\Code.exe";
    private const string Notepad = @"C:\Windows\notepad.exe";
    private const string Slack = @"C:\Slack\slack.exe";

    private static readonly WorkDisplay Main = new(0, "DELL U2415", new RectD(0, 0, 1920, 1040), new RectD(0, 0, 1920, 1080), IsMain: true);
    private static readonly WorkDisplay Side = new(1, "LG HDR 4K", new RectD(1920, 0, 3840, 2080), new RectD(1920, 0, 3840, 2160));
    private static readonly IReadOnlyList<WorkDisplay> Two = new[] { Main, Side };

    private static CaptureCandidate Win(long handle, string title, string exe, RectD frame)
    {
        var w = new OpenWindow(new WindowFacts(handle, title, "Chrome_WidgetWin_1", exe, (int)handle), frame);
        return WorkspaceCapture.Candidates(new[] { w }, Two).Single();
    }

    private static List<CaptureCandidate> Open() => new()
    {
        Win(1, "Inbox - Chrome", Chrome, new RectD(0, 0, 960, 1040)),                      // left half of the main display
        Win(2, "Visual Studio Code", Code, new RectD(1920, 0, 1920, 2080)),                // a third of the side display
        Win(3, "Slack", Slack, new RectD(960, 0, 960, 1040)),
    };

    private static WorkspaceItem Item(string name, string? exe, string? title = null, double x = 0, double y = 0, double w = 1, double h = 1, bool launch = true, bool min = false) => new()
    {
        Id = "ID-" + name, AppName = name, Windows = exe == null ? null : new WindowsTarget { Exe = exe }, TitleContains = title,
        Display = new DisplayRef(0, "DELL U2415"), Frame = new FrameFraction(x, y, w, h), LaunchIfClosed = launch, LaunchTimeoutSeconds = 30, Minimised = min,
    };

    private static Workspace Morning() => new()
    {
        Id = "WS-1", Name = "Morning",
        Items = new List<WorkspaceItem>
        {
            Item("Chrome", Chrome, null, 0, 0, 0.4, 1, launch: false),
            Item("Notepad", Notepad, "todo", 0.5, 0, 0.5, 0.5, min: true),                  // not open
            Item("Code", Code, null, 0, 0, 1, 1),
        },
    };

    // ---- presets

    [Fact]
    public void EveryPresetStaysInsideTheDisplay()
    {
        foreach (var p in WorkspacePresets.All)
        {
            var f = WorkspacePresets.Fraction(p);
            if (p == LayoutPreset.JustOpen) { Assert.Null(f); continue; }
            Assert.NotNull(f);
            Assert.InRange(f!.X, 0, 1); Assert.InRange(f.Y, 0, 1);
            Assert.InRange(f.X + f.W, 0.0001, 1.0001);
            Assert.InRange(f.Y + f.H, 0.0001, 1.0001);
            Assert.True(f.W > 0 && f.H > 0);
        }
    }

    [Fact]
    public void PresetsAreTheFractionsPeopleExpect()
    {
        Assert.Equal(new FrameFraction(0, 0, 1, 1), WorkspacePresets.Fraction(LayoutPreset.WholeDisplay));
        Assert.Equal(new FrameFraction(0, 0, 0.5, 1), WorkspacePresets.Fraction(LayoutPreset.LeftHalf));
        Assert.Equal(new FrameFraction(0.5, 0, 0.5, 1), WorkspacePresets.Fraction(LayoutPreset.RightHalf));
        Assert.Equal(new FrameFraction(1.0 / 3, 0, 1.0 / 3, 1), WorkspacePresets.Fraction(LayoutPreset.MiddleThird));
        Assert.Equal(new FrameFraction(2.0 / 3, 0, 1.0 / 3, 1), WorkspacePresets.Fraction(LayoutPreset.LastThird));
        Assert.Equal(new FrameFraction(0, 0, 2.0 / 3, 1), WorkspacePresets.Fraction(LayoutPreset.FirstTwoThirds));
        Assert.Equal(new FrameFraction(1.0 / 3, 0, 2.0 / 3, 1), WorkspacePresets.Fraction(LayoutPreset.LastTwoThirds));
        Assert.Equal(new FrameFraction(0.5, 0.5, 0.5, 0.5), WorkspacePresets.Fraction(LayoutPreset.BottomRightQuarter));
        Assert.Equal(new FrameFraction(0.25, 0.25, 0.5, 0.5), WorkspacePresets.Fraction(LayoutPreset.CentreHalf));
    }

    [Fact]
    public void ThePresetsFillTheDisplayWithNoGapsOrOverlap()
    {
        // Four quarters make the display; three thirds make it; two halves make it. (Pixels are rounded edge by edge, so this holds at any size.)
        var work = new RectD(100, 50, 1919, 1081);
        RectD Px(LayoutPreset p) => WorkspaceLayout.ToPixels(WorkspacePresets.Fraction(p)!, work);
        var thirds = new[] { Px(LayoutPreset.FirstThird), Px(LayoutPreset.MiddleThird), Px(LayoutPreset.LastThird) };
        Assert.Equal(thirds[0].MaxX, thirds[1].MinX); Assert.Equal(thirds[1].MaxX, thirds[2].MinX); Assert.Equal(work.MaxX, thirds[2].MaxX);
        var tl = Px(LayoutPreset.TopLeftQuarter); var br = Px(LayoutPreset.BottomRightQuarter);
        Assert.Equal(tl.MaxX, br.MinX); Assert.Equal(tl.MaxY, br.MinY); Assert.Equal(work.MaxX, br.MaxX); Assert.Equal(work.MaxY, br.MaxY);
    }

    [Fact]
    public void AFrameIsRecognisedAsItsPreset()
    {
        Assert.Equal(LayoutPreset.LeftHalf, WorkspacePresets.PresetOf(new FrameFraction(0, 0, 0.5, 1)));
        Assert.Equal(LayoutPreset.LeftHalf, WorkspacePresets.PresetOf(new FrameFraction(0.01, 0, 0.49, 1)));
        Assert.Equal(LayoutPreset.JustOpen, WorkspacePresets.PresetOf(null));
        Assert.Null(WorkspacePresets.PresetOf(new FrameFraction(0.1, 0.1, 0.3, 0.3)));
    }

    [Fact]
    public void AnExactFrameInPercentIsHeldInsideTheDisplay()
    {
        var f = WorkspacePresets.FromPercent(10, 20, 50, 40);
        Assert.Equal(new FrameFraction(0.1, 0.2, 0.5, 0.4), f);
        var big = WorkspacePresets.FromPercent(90, 90, 50, 50);                          // hangs over: moved in, not squashed
        Assert.Equal(0.5, big.X, 6); Assert.Equal(0.5, big.W, 6);
        Assert.Equal(WorkspaceLayout.MinFraction, WorkspacePresets.FromPercent(0, 0, 0, 0).W);
    }

    // ---- an item from a program

    [Fact]
    public void AnItemFromAProgramLaunchesIfClosedAndTakesThePreset()
    {
        var item = WorkspacePresets.ItemFromExe(Slack, null, new DisplayRef(1, "LG HDR 4K"), LayoutPreset.RightHalf);
        Assert.Equal(Slack, item.Windows!.Exe);
        Assert.Equal("Slack", item.AppName);
        Assert.True(item.LaunchIfClosed);
        Assert.False(item.Minimised);
        Assert.Null(item.TitleContains);
        Assert.Equal(1, item.Display!.Index); Assert.Equal("LG HDR 4K", item.Display.Name);
        Assert.Equal(new FrameFraction(0.5, 0, 0.5, 1), item.Frame);
        Assert.False(string.IsNullOrEmpty(item.Id));
        Assert.Equal("Team chat", WorkspacePresets.ItemFromExe(Slack, " Team chat ", null, LayoutPreset.WholeDisplay).AppName);
    }

    [Fact]
    public void JustOpenItHasNoFrameAndIsOnlyStarted()
    {
        var item = WorkspacePresets.ItemFromExe(Slack, "Slack", new DisplayRef(0, "x"), LayoutPreset.JustOpen);
        Assert.Null(item.Frame);
        Assert.True(item.LaunchIfClosed);
        Assert.Equal("Slack: opened, not placed", WorkspaceLayout.ItemLine(item));
    }

    [Fact]
    public void AddingAProgramAppendsAndTouchesNothingElse()
    {
        var w = Morning();
        var before = w.Items.Select(i => i.Clone()).ToList();
        WorkspaceMerge.AddExe(w, Slack, null, new DisplayRef(0, "DELL U2415"), LayoutPreset.CentreHalf);
        Assert.Equal(4, w.Items.Count);
        Assert.Equal("Slack", w.Items[3].AppName);
        for (var i = 0; i < 3; i++) Assert.Equal(before[i].ToJsonText(), w.Items[i].ToJsonText());
    }

    // ---- change one item's place

    [Fact]
    public void ChangingAnItemsPlaceKeepsEverythingElseOfIt()
    {
        var item = Morning().Items[1];
        item.Extra = new() { ["note"] = JsonDocument.Parse("\"keep\"").RootElement.Clone() };
        item.Display!.Extra = new() { ["macOnly"] = JsonDocument.Parse("7").RootElement.Clone() };
        item.Frame!.Extra = new() { ["macFrame"] = JsonDocument.Parse("true").RootElement.Clone() };
        WorkspacePresets.Place(item, new DisplayRef(1, "LG HDR 4K"), LayoutPreset.LastThird);
        Assert.Equal(1, item.Display!.Index); Assert.Equal("LG HDR 4K", item.Display.Name);
        Assert.Equal(2.0 / 3, item.Frame!.X, 9); Assert.Equal(1.0 / 3, item.Frame.W, 9);
        Assert.Equal("todo", item.TitleContains);
        Assert.True(item.Minimised); Assert.Equal(30, item.LaunchTimeoutSeconds);
        Assert.NotNull(item.Extra); Assert.NotNull(item.Display.Extra); Assert.NotNull(item.Frame.Extra);
    }

    [Fact]
    public void ChoosingJustOpenItRemovesTheFrameButKeepsTheDisplay()
    {
        var item = Morning().Items[0];
        WorkspacePresets.Place(item, null, LayoutPreset.JustOpen);
        Assert.Null(item.Frame);
        Assert.Equal("DELL U2415", item.Display!.Name);
    }

    [Fact]
    public void ChangingOnlyTheMonitorKeepsTheFrame()
    {
        var item = Morning().Items[0];
        WorkspacePresets.SetDisplay(item, new DisplayRef(1, "LG HDR 4K"));
        Assert.Equal(0.4, item.Frame!.W);
        Assert.Equal("LG HDR 4K", item.Display!.Name);
    }

    // ---- add apps

    [Fact]
    public void AddListsOnlyTheWindowsThatAreNotAlreadyInTheWorkspace()
    {
        var w = Morning();
        var offered = WorkspaceMerge.NotInWorkspace(w, Open());
        Assert.Equal(new long[] { 3 }, offered.Select(c => c.Window.Facts.Handle));        // Chrome and Code are in; Slack is not
    }

    [Fact]
    public void ASecondWindowOfAnAppInTheWorkspaceIsOffered()
    {
        var w = Morning();
        var open = Open();
        open.Add(Win(4, "Second window - Chrome", Chrome, new RectD(960, 0, 960, 1040)));
        Assert.Equal(new long[] { 3, 4 }, WorkspaceMerge.NotInWorkspace(w, open).Select(c => c.Window.Facts.Handle));
    }

    [Fact]
    public void ATitleRuleDecidesWhichWindowIsAlreadyIn()
    {
        var w = new Workspace { Id = "x", Name = "x", Items = { Item("Chrome mail", Chrome, "Inbox") } };
        var open = new List<CaptureCandidate> { Win(1, "Docs - Chrome", Chrome, new RectD(0, 0, 900, 700)), Win(2, "Inbox - Chrome", Chrome, new RectD(0, 0, 900, 700)) };
        Assert.Equal(new long[] { 1 }, WorkspaceMerge.NotInWorkspace(w, open).Select(c => c.Window.Facts.Handle));
    }

    [Fact]
    public void AddingAppendsNewItemsWithTheirPlaceAndLeavesTheOldOnesAlone()
    {
        var w = Morning();
        var before = w.Items.Select(i => i.ToJsonText()).ToList();
        var added = WorkspaceMerge.AddWindows(w, WorkspaceMerge.NotInWorkspace(w, Open()));
        Assert.Equal(1, added);
        Assert.Equal(4, w.Items.Count);
        Assert.Equal(before, w.Items.Take(3).Select(i => i.ToJsonText()));
        var slack = w.Items[3];
        Assert.Equal(Slack, slack.Windows!.Exe);
        Assert.Equal("DELL U2415", slack.Display!.Name);
        Assert.Equal(0.5, slack.Frame!.X, 3); Assert.Equal(0.5, slack.Frame.W, 3);
    }

    // ---- redesign

    [Fact]
    public void RedesignListsItemsInOrderThenTheNewWindows()
    {
        var w = Morning();
        var rows = WorkspaceMerge.RedesignRows(w, Open());
        Assert.Equal(new[] { RedesignKind.InWorkspace, RedesignKind.NotOpen, RedesignKind.InWorkspace, RedesignKind.New }, rows.Select(r => r.Kind));
        Assert.Equal(new int?[] { 0, 1, 2, null }, rows.Select(r => r.ItemIndex));
        Assert.Equal(new[] { true, true, true, false }, rows.Select(r => r.TickedAtStart));
        Assert.Equal(1, rows[0].Candidate!.Window.Facts.Handle);
        Assert.Null(rows[1].Candidate);
    }

    [Fact]
    public void RedesignDoesNotListTheMacsItems()
    {
        var w = Morning();
        w.Items.Add(new WorkspaceItem { AppName = "Safari", Mac = new MacTarget { BundleID = "com.apple.Safari" } });
        var rows = WorkspaceMerge.RedesignRows(w, Open());
        Assert.DoesNotContain(rows, r => r.Item?.AppName == "Safari");
    }

    [Fact]
    public void RedesignKeepsTickedItemsAndTakesTheirWindowsPlaceNow()
    {
        var w = Morning();
        var rows = WorkspaceMerge.RedesignRows(w, Open());
        var chromeBefore = w.Items[0];
        chromeBefore.TitleContains = "Inbox";
        var outcome = WorkspaceMerge.ApplyRedesign(w, rows.Select(r => (r, r.TickedAtStart)), 3)!;
        Assert.Equal(new RedesignOutcome(3, 2, 0, 0), outcome);
        Assert.Equal(3, w.Items.Count);
        var chrome = w.Items[0];
        Assert.Equal(0.5, chrome.Frame!.W, 3);                                            // it was 0.4: now the window's half
        Assert.Equal("Inbox", chrome.TitleContains);                                      // the rest of the item is kept
        Assert.False(chrome.LaunchIfClosed); Assert.Equal(30, chrome.LaunchTimeoutSeconds); Assert.Equal("ID-Chrome", chrome.Id);
        var code = w.Items[2];
        Assert.Equal("LG HDR 4K", code.Display!.Name); Assert.Equal(1, code.Display.Index);
        Assert.Equal(0.5, code.Frame!.W, 3);
    }

    [Fact]
    public void AnItemThatIsNotOpenIsKeptUnchangedWhenTicked()
    {
        var w = Morning();
        var before = w.Items[1].ToJsonText();
        var rows = WorkspaceMerge.RedesignRows(w, Open());
        WorkspaceMerge.ApplyRedesign(w, rows.Select(r => (r, r.TickedAtStart)), 3);
        Assert.Equal(before, w.Items[1].ToJsonText());
    }

    [Fact]
    public void UntickingRemovesTheItemAndKeepsTheOrderOfTheRest()
    {
        var w = Morning();
        var rows = WorkspaceMerge.RedesignRows(w, Open());
        var choices = rows.Select(r => (r, Ticked: r.TickedAtStart && r.ItemIndex != 1)).ToList();           // untick Notepad
        Assert.Equal(1, WorkspaceMerge.RemovalsOf(choices));
        var outcome = WorkspaceMerge.ApplyRedesign(w, choices, 3)!;
        Assert.Equal(1, outcome.Removed);
        Assert.Equal(new[] { "Chrome", "Code" }, w.Items.Select(i => i.AppName));
    }

    [Fact]
    public void NewWindowsAreAddedOnlyWhenTickedAndAtTheEnd()
    {
        var w = Morning();
        var rows = WorkspaceMerge.RedesignRows(w, Open());
        var none = rows.Select(r => (r, r.TickedAtStart)).ToList();
        WorkspaceMerge.ApplyRedesign(w.Clone(), none, 3);
        Assert.Equal(3, w.Items.Count);
        var withSlack = rows.Select(r => (r, Ticked: true)).ToList();
        var outcome = WorkspaceMerge.ApplyRedesign(w, withSlack, 3)!;
        Assert.Equal(1, outcome.Added);
        Assert.Equal("Slack", w.Items[3].AppName);
        Assert.Equal(0, WorkspaceMerge.RemovalsOf(withSlack));
    }

    [Fact]
    public void ARedesignOfAWorkspaceThatChangedUnderneathIsRefused()
    {
        var w = Morning();
        var rows = WorkspaceMerge.RedesignRows(w, Open());
        w.Items.RemoveAt(0);
        Assert.Null(WorkspaceMerge.ApplyRedesign(w, rows.Select(r => (r, r.TickedAtStart)), 3));
        Assert.Equal(2, w.Items.Count);
    }

    [Fact]
    public void TheMacsItemsAndForeignKeysSurviveARedesign()
    {
        var mac = new WorkspaceItem { Id = "M", AppName = "Safari", Mac = new MacTarget { BundleID = "com.apple.Safari", Extra = new() { ["z"] = JsonDocument.Parse("1").RootElement.Clone() } } };
        var w = Morning();
        w.Items.Insert(1, mac);
        w.Extra = new() { ["color"] = JsonDocument.Parse("\"blue\"").RootElement.Clone() };
        var rows = WorkspaceMerge.RedesignRows(w, Open());
        WorkspaceMerge.ApplyRedesign(w, rows.Select(r => (r, Ticked: r.TickedAtStart && r.Item?.AppName != "Chrome")), 4);          // untick Chrome
        Assert.Equal(new[] { "Safari", "Notepad", "Code" }, w.Items.Select(i => i.AppName));
        Assert.Equal("com.apple.Safari", w.Items[0].Mac!.BundleID);
        Assert.Contains("\"z\":1", w.ToJson());
        Assert.Contains("\"color\":\"blue\"", w.ToJson());
    }

    // ---- through the config, as the app saves it

    [Fact]
    public void AnEditThroughTheStoreKeepsTheMacsEntryAndUnreadableWorkspaces()
    {
        var json = "{\"version\":2,\"bindings\":[],\"workspaces\":[{\"id\":\"A\",\"name\":\"Morning\",\"future\":5,\"items\":[" +
                   "{\"appName\":\"Chrome\",\"mac\":{\"bundleID\":\"com.google.Chrome\"},\"windows\":{\"exe\":\"" + Chrome.Replace("\\", "\\\\") + "\"},\"titleContains\":null," +
                   "\"display\":{\"index\":0,\"name\":\"DELL U2415\",\"mac\":1},\"frame\":{\"x\":0,\"y\":0,\"w\":0.5,\"h\":1},\"launchIfClosed\":true,\"launchTimeoutSeconds\":15,\"minimised\":false}]," +
                   "\"createdAt\":\"2026-10-24T09:00:00Z\"},\"not a workspace\"]}";
        var config = ConfigStore.Decode(json);
        var edited = WorkspaceStore.Edit(config, list =>
        {
            var w = list[0];
            WorkspaceMerge.AddExe(w, Slack, null, new DisplayRef(0, "DELL U2415"), LayoutPreset.RightHalf);
            WorkspacePresets.Place(w.Items[0], null, LayoutPreset.LastThird);
        });
        var text = ConfigStore.Encode(edited);
        Assert.Contains("com.google.Chrome", text);
        Assert.Contains("\"future\": 5", text.Replace("\":5", "\": 5"));
        Assert.Contains("not a workspace", text);
        Assert.Contains("2026-10-24T09:00:00Z", text);
        var back = WorkspaceStore.Read(ConfigStore.Decode(text));
        Assert.Equal(2, back[0].Items.Count);
        Assert.Equal("com.google.Chrome", back[0].Items[0].Mac!.BundleID);
        Assert.Contains("\"mac\":1", back[0].Items[0].Display!.Extra == null ? "" : "\"mac\":" + back[0].Items[0].Display!.Extra!["mac"].GetRawText());
    }

    // ---- duplicate

    [Fact]
    public void ADuplicateGetsANewIdNewItemIdsAndAFreeName()
    {
        var w = Morning();
        var copy = WorkspaceEdit.Duplicate(w, new[] { "Morning" });
        Assert.Equal("Morning copy", copy.Name);
        Assert.NotEqual(w.Id, copy.Id);
        Assert.Equal(3, copy.Items.Count);
        Assert.All(copy.Items.Zip(w.Items), p => Assert.NotEqual(p.First.Id, p.Second.Id));
        Assert.Equal(w.Items.Select(i => i.AppName), copy.Items.Select(i => i.AppName));
        copy.Items[0].Frame!.W = 0.9;
        Assert.Equal(0.4, w.Items[0].Frame!.W);                                           // a copy, not a shared item
    }

    [Fact]
    public void DuplicateNamesCountUp()
    {
        var w = Morning();
        Assert.Equal("Morning copy 2", WorkspaceEdit.Duplicate(w, new[] { "Morning", "Morning copy" }).Name);
        Assert.Equal("Morning copy 3", WorkspaceEdit.Duplicate(w, new[] { "morning", "MORNING COPY", "Morning copy 2" }).Name);
        Assert.Equal("Workspace copy", WorkspaceEdit.Duplicate(new Workspace { Name = "Workspace" }, Array.Empty<string>()).Name);
    }

    [Fact]
    public void MovingAnItemUpOrDownStopsAtTheEnds()
    {
        var w = Morning();
        Assert.False(WorkspaceEdit.MoveItem(w, 0, -1));
        Assert.False(WorkspaceEdit.MoveItem(w, 2, 1));
        Assert.True(WorkspaceEdit.MoveItem(w, 2, -1));
        Assert.Equal(new[] { "Chrome", "Code", "Notepad" }, w.Items.Select(i => i.AppName));
    }
}

internal static class ItemJson
{
    /// <summary>An item as JSON text, for comparing whole items.</summary>
    public static string ToJsonText(this WorkspaceItem item)
    {
        using var stream = new MemoryStream();
        using (var w = new Utf8JsonWriter(stream)) item.WriteTo(w);
        return System.Text.Encoding.UTF8.GetString(stream.ToArray());
    }
}
