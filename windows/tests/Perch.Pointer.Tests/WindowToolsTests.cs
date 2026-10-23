using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Always On Top: the settings (the Mac's global/windowTools), the rules for what may be pinned, and the pin list.</summary>
public class WindowToolsTests
{
    private static WindowToolsSettings Parse(string json) => JsonSerializer.Deserialize<WindowToolsSettings>(json, ConfigJson.Options)!;
    private static string Write(WindowToolsSettings s) => JsonSerializer.Serialize(s, ConfigJson.Options);

    [Fact]
    public void DefaultsMatchTheContract()
    {
        var s = new WindowToolsSettings();
        Assert.Null(s.AlwaysOnTopKeyCode);
        Assert.Empty(s.AlwaysOnTopModifiers);
        Assert.True(s.PinBorder);
        Assert.Equal(1, s.PinOpacity);
        Assert.False(s.PinClickThrough);
        Assert.True(s.PinHideWhenFront);
        Assert.False(s.PinSendClicks);
        Assert.False(s.ChangesWindowLook);
    }

    [Fact]
    public void AnEmptyObjectIsTheDefaults() => Assert.Equal(new WindowToolsSettings(), Parse("{}"));

    [Fact]
    public void AnythingButAnObjectIsTheDefaults()
    {
        Assert.Equal(new WindowToolsSettings(), Parse("[1,2]"));
        Assert.Equal(new WindowToolsSettings(), Parse("\"x\""));
    }

    [Fact]
    public void ARealMacFileIsReadAndRoundTrips()
    {
        const string json = """{"alwaysOnTopKeyCode":17,"alwaysOnTopModifiers":["control","option"],"pinBorder":false,"pinBorderColor":{"r":1,"g":0.5,"b":0,"a":0.8},"pinOpacity":0.6,"pinClickThrough":true,"pinHideWhenFront":false,"pinSendClicks":true}""";
        var s = Parse(json);
        Assert.Equal(17, s.AlwaysOnTopKeyCode);
        Assert.Equal(new[] { "control", "option" }, s.AlwaysOnTopModifiers);
        Assert.False(s.PinBorder);
        Assert.Equal(0.5, s.PinBorderColor.G);
        Assert.Equal(0.8, s.PinBorderColor.A);
        Assert.Equal(0.6, s.PinOpacity);
        Assert.True(s.PinClickThrough);
        Assert.False(s.PinHideWhenFront);
        Assert.True(s.PinSendClicks);
        Assert.Equal(s, Parse(Write(s)));
    }

    [Fact]
    public void MissingAndOddKeysTakeTheirDefaultsOneAtATime()
    {
        var s = Parse("""{"alwaysOnTopKeyCode":"j","alwaysOnTopModifiers":[1,2],"pinBorder":"yes","pinOpacity":"half","pinClickThrough":true,"pinBorderColor":"red"}""");
        Assert.Null(s.AlwaysOnTopKeyCode);
        Assert.Empty(s.AlwaysOnTopModifiers);
        Assert.True(s.PinBorder);
        Assert.Equal(1, s.PinOpacity);
        Assert.True(s.PinClickThrough);                       // the one good key is kept
        Assert.Equal(WindowToolsSettings.DefaultBorderColor().B, s.PinBorderColor.B);
    }

    [Fact]
    public void AFractionalKeyCodeIsNoKeyCode() => Assert.Null(Parse("""{"alwaysOnTopKeyCode":17.5}""").AlwaysOnTopKeyCode);

    [Fact]
    public void NoKeyCodeIsWrittenAsNoKey()
    {
        var node = System.Text.Json.Nodes.JsonNode.Parse(Write(new WindowToolsSettings()))!.AsObject();
        Assert.False(node.ContainsKey("alwaysOnTopKeyCode"));
        Assert.True(node.ContainsKey("alwaysOnTopModifiers"));
        Assert.True(node["pinBorder"]!.GetValue<bool>());
        Assert.NotNull(node["pinBorderColor"]!["r"]);
    }

    [Fact]
    public void KeysThisVersionDoesNotKnowSurviveASave()
    {
        var s = Parse("""{"pinBorder":false,"futureThing":{"a":[1,2]},"pinBorderColor":{"r":0,"g":0,"b":1,"a":1,"space":"p3"}}""");
        var back = JsonDocument.Parse(Write(s)).RootElement;
        Assert.Equal(2, back.GetProperty("futureThing").GetProperty("a")[1].GetInt32());
        Assert.Equal("p3", back.GetProperty("pinBorderColor").GetProperty("space").GetString());
    }

    [Fact]
    public void OpacityIsHeldToItsLimitsWhenUsedButKeptAsWrittenOtherwise()
    {
        var low = Parse("""{"pinOpacity":0.05}""");
        Assert.Equal(0.05, low.PinOpacity);
        Assert.Equal(0.3, low.Clamped().PinOpacity);
        Assert.Equal(1, Parse("""{"pinOpacity":4}""").Clamped().PinOpacity);
        Assert.True(Parse("""{"pinOpacity":0.9}""").ChangesWindowLook);
        Assert.True(Parse("""{"pinClickThrough":true}""").ChangesWindowLook);
    }

    [Fact]
    public void TheSectionIsReadAndWrittenThroughTheConfig()
    {
        var config = new AppConfig();
        Assert.Equal(new WindowToolsSettings(), PointerConfig.WindowTools(config));
        PointerConfig.UpdateWindowTools(config, w => { w.AlwaysOnTopKeyCode = 38; w.AlwaysOnTopModifiers.Add("control"); w.PinOpacity = 0.7; });
        var copy = PointerConfig.Copy(config);
        var s = PointerConfig.WindowTools(copy);
        Assert.Equal(38, s.AlwaysOnTopKeyCode);
        Assert.Equal(0.7, s.PinOpacity);
        Assert.True(copy.Extra!.ContainsKey("windowTools"));
    }

    [Fact]
    public void TheShortcutBecomesAWindowsHotkey()
    {
        var spec = HotKeySpec.From(38, new[] { "control", "option" });          // Mac key code 38 is J
        Assert.NotNull(spec);
        Assert.Equal(0x4A, spec!.Value.Vk);
        Assert.True((spec.Value.Modifiers & MacKeyMap.ModControl) != 0 && (spec.Value.Modifiers & MacKeyMap.ModAlt) != 0);
        Assert.Null(HotKeySpec.From(null, new[] { "control" }));
    }

    // ---- what may be pinned

    private static WindowFacts Win(string title = "Notes", string cls = "Notepad", long handle = 1, string exe = @"C:\Windows\notepad.exe", bool own = false,
        bool visible = true, bool min = false, bool cloaked = false, bool topmost = false, int w = 800, int h = 600) =>
        new(handle, title, cls, exe, 10, IsVisible: visible, IsMinimised: min, IsCloaked: cloaked, IsTopmost: topmost, Width: w, Height: h, IsOwnProcess: own);

    [Fact]
    public void AnOrdinaryWindowMayBePinned() => Assert.True(PinRules.Check(Win()).Ok);

    [Fact]
    public void PerchsOwnWindowsAreNeverPinned()
    {
        var d = PinRules.Check(Win(own: true));
        Assert.False(d.Ok);
        Assert.Contains("Perch", d.Reason);
        Assert.False(PinRules.Check(Win(own: true), alreadyPinned: true).Ok);
    }

    [Theory]
    [InlineData("Progman")]
    [InlineData("WorkerW")]
    [InlineData("Shell_TrayWnd")]
    [InlineData("Shell_SecondaryTrayWnd")]
    [InlineData("shell_traywnd")]
    public void TheDesktopAndTheTaskbarAreNeverPinned(string cls)
    {
        var d = PinRules.Check(Win(cls: cls));
        Assert.False(d.Ok);
        Assert.Contains("taskbar", d.Reason);
    }

    [Fact]
    public void AWindowThatAlreadyStaysOnTopByItselfIsReportedNotPinned()
    {
        var d = PinRules.Check(Win(title: "Task Manager", topmost: true));
        Assert.False(d.Ok);
        Assert.Contains("already stays on top", d.Reason);
        Assert.Contains("Task Manager", d.Reason);
    }

    [Fact]
    public void APinnedWindowIsTopmostBecauseOfPerchSoItStaysAllowed() => Assert.True(PinRules.Check(Win(topmost: true), alreadyPinned: true).Ok);

    [Fact]
    public void MinimisedHiddenAndCloakedWindowsAreRefused()
    {
        Assert.False(PinRules.Check(Win(min: true)).Ok);
        Assert.False(PinRules.Check(Win(visible: false)).Ok);
        Assert.False(PinRules.Check(Win(cloaked: true)).Ok);
        Assert.False(PinRules.Check(Win(w: 0, h: 0)).Ok);
    }

    [Fact]
    public void ALabelUsesTheTitleThenTheProgram()
    {
        Assert.Equal("Notes", PinRules.Label(Win()));
        Assert.Equal("notepad", PinRules.Label(Win(title: "  ")));
        Assert.Equal("That window", PinRules.Label(new WindowFacts(5, "", "X", null, 1)));
        Assert.Equal(40, PinRules.Label(Win(title: new string('a', 80))).Length);
    }

    [Fact]
    public void TheFrontWindowIsTheForegroundOneUnlessThatIsPerchOrTheShell()
    {
        var fore = Win(handle: 1); var last = Win(handle: 2);
        Assert.Equal(1, PinRules.ChooseFront(fore, last)!.Handle);
        Assert.Equal(2, PinRules.ChooseFront(Win(handle: 3, own: true), last)!.Handle);
        Assert.Equal(2, PinRules.ChooseFront(Win(handle: 3, cls: "Shell_TrayWnd"), last)!.Handle);
        Assert.Equal(2, PinRules.ChooseFront(null, last)!.Handle);
        Assert.Null(PinRules.ChooseFront(Win(handle: 3, own: true), null));
    }

    // ---- the pin list

    [Fact]
    public void PressingTheShortcutPinsThenUnpinsTheFrontWindow()
    {
        var t = new PinTracker();
        var w = Win(handle: 7);
        var first = t.PlanToggle(w);
        Assert.Equal(PinStepKind.Pin, first.Kind);
        t.Add(7, "Notes");
        Assert.True(t.IsPinned(7));
        Assert.Equal(PinStepKind.Unpin, t.PlanToggle(w).Kind);
        t.Remove(7);
        Assert.Equal(PinStepKind.Pin, t.PlanToggle(w).Kind);
    }

    [Fact]
    public void ANoWindowAndARefusedWindowSayWhy()
    {
        var t = new PinTracker();
        Assert.Equal(PinStepKind.NoWindow, t.PlanToggle(null).Kind);
        var refused = t.PlanToggle(Win(own: true));
        Assert.Equal(PinStepKind.Refused, refused.Kind);
        Assert.NotNull(refused.Reason);
    }

    [Fact]
    public void TurningItOnForAPinnedWindowDoesNothingNew()
    {
        var t = new PinTracker();
        t.Add(7, "Notes");
        var step = t.PlanOn(Win(handle: 7, topmost: true));
        Assert.Equal(PinStepKind.Refused, step.Kind);
        Assert.Contains("already pinned", step.Reason);
        Assert.Equal(PinStepKind.Pin, t.PlanOn(Win(handle: 8)).Kind);
    }

    [Fact]
    public void ClosedWindowsAreForgotten()
    {
        var t = new PinTracker();
        t.Add(1, "A"); t.Add(2, "B"); t.Add(3, "C");
        var gone = t.Forget(h => h != 2);
        Assert.Equal(new long[] { 2 }, gone);
        Assert.Equal(2, t.Count);
        Assert.Equal("2 windows", t.Detail);
    }

    [Fact]
    public void TheDetailCountsWindows()
    {
        var t = new PinTracker();
        Assert.Null(t.Detail);
        Assert.False(t.Any);
        t.Add(1, "A");
        Assert.Equal("1 window", t.Detail);
        t.Add(1, "A again");                  // pinning the same window twice is still one
        Assert.Equal(1, t.Count);
        t.Add(2, "B");
        Assert.Equal("2 windows", t.Detail);
        Assert.Equal(new long[] { 1, 2 }, t.Clear());
        Assert.Equal(0, t.Count);
    }

    [Fact]
    public void TheBorderSitsJustOutsideTheWindow()
    {
        var r = PinBorderGeometry.Overlay(new RectD(100, 50, 800, 600), 3);
        Assert.Equal(new RectD(97, 47, 806, 606), r);
        Assert.Equal(3, PinBorderGeometry.ThicknessPx(1));
        Assert.Equal(5, PinBorderGeometry.ThicknessPx(1.5));
        Assert.Equal(6, PinBorderGeometry.ThicknessPx(2));
        Assert.True(PinBorderGeometry.ThicknessPx(0.1) >= 2);
    }
}
