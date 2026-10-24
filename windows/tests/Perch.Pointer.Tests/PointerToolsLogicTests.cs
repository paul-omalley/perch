using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The pieces of the pointer tools that decide things: the safety of hiding the pointer, Mouse Jump's behaviour, the key map, and the automation commands.</summary>
public class PointerToolsLogicTests
{
    // ---- hiding the pointer must always be undone

    private sealed class FakeBackend : ICursorBackend
    {
        public readonly List<string> Log;
        public bool FailHide, FailRestore;
        public FakeBackend(List<string> log) { Log = log; }
        public void HideAll() { Log.Add("hide"); if (FailHide) throw new InvalidOperationException("no"); }
        public void RestoreAll() { Log.Add("restore"); if (FailRestore) throw new InvalidOperationException("no"); }
    }

    private sealed class FakeMarker : ICursorMarker
    {
        public readonly List<string> Log;
        public bool Exists { get; set; }
        public FakeMarker(List<string> log) { Log = log; }
        public void Write() { Log.Add("write marker"); Exists = true; }
        public void Clear() { Log.Add("clear marker"); Exists = false; }
    }

    [Fact]
    public void TheMarkerIsWrittenBeforeHidingAndClearedOnlyAfterRestoring()
    {
        var log = new List<string>();
        var marker = new FakeMarker(log);
        var hider = new CursorHider(new FakeBackend(log), marker);
        Assert.True(hider.Hide());
        Assert.True(hider.IsHidden);
        Assert.True(marker.Exists);
        hider.Show();
        Assert.False(hider.IsHidden);
        Assert.False(marker.Exists);
        Assert.Equal(new[] { "write marker", "hide", "restore", "clear marker" }, log);
    }

    [Fact]
    public void HidingTwiceAndShowingTwiceIsHarmless()
    {
        var log = new List<string>();
        var hider = new CursorHider(new FakeBackend(log), new FakeMarker(log));
        hider.Hide(); hider.Hide();
        Assert.Equal(2, log.Count);                                 // one marker, one hide
        hider.Show(); hider.Show();
        Assert.Equal(new[] { "write marker", "hide", "restore", "clear marker", "restore", "clear marker" }, log);
    }

    [Fact]
    public void AFailedHideUndoesWhatItDid()
    {
        var log = new List<string>();
        var marker = new FakeMarker(log);
        var hider = new CursorHider(new FakeBackend(log) { FailHide = true }, marker);
        Assert.False(hider.Hide());
        Assert.False(hider.IsHidden);
        Assert.False(marker.Exists);
        Assert.Equal(new[] { "write marker", "hide", "restore", "clear marker" }, log);
    }

    [Fact]
    public void IfPuttingThePointerBackFailsTheMarkerStaysSoTheNextStartTriesAgain()
    {
        var log = new List<string>();
        var marker = new FakeMarker(log);
        var backend = new FakeBackend(log);
        var hider = new CursorHider(backend, marker);
        hider.Hide();
        backend.FailRestore = true;
        Assert.Throws<InvalidOperationException>(() => hider.Show());
        Assert.True(marker.Exists);
        Assert.True(hider.IsHidden);
        backend.FailRestore = false;
        hider.Show();
        Assert.False(marker.Exists);
    }

    [Fact]
    public void ANoteLeftByAKilledPerchBringsThePointerBackAtTheNextStart()
    {
        var log = new List<string>();
        var marker = new FakeMarker(log) { Exists = true };
        var hider = new CursorHider(new FakeBackend(log), marker);
        Assert.True(hider.RecoverFromLastRun());
        Assert.Equal(new[] { "restore", "clear marker" }, log);
        Assert.False(hider.RecoverFromLastRun());                   // nothing left to do the second time
    }

    // ---- Mouse Jump

    private sealed class FakeView : IJumpView
    {
        public JumpPlan? Plan;
        public int Closed;
        public void Show(JumpPlan plan) => Plan = plan;
        public void Close() => Closed++;
    }

    private sealed class FakeMover : IPointerMover
    {
        public readonly List<PointD> Moves = new();
        public void MoveTo(PointD position) => Moves.Add(position);
    }

    private static readonly JumpDisplay First = new(new RectD(0, 0, 1920, 1080), "Left", 1.0);
    private static readonly JumpDisplay Second = new(new RectD(1920, 0, 3840, 2160), "Right 4K", 2.0);

    private static (MouseJumpController Jump, FakeView View, FakeMover Mover) Make(PointD pointer, params JumpDisplay[] displays)
    {
        var view = new FakeView(); var mover = new FakeMover();
        return (new MouseJumpController(view, mover, () => displays, () => pointer), view, mover);
    }

    [Fact]
    public void TheMapOpensOnTheDisplayThePointerIsOnAndMarksThePointer()
    {
        var (jump, view, _) = Make(new PointD(3000, 1000), First, Second);
        Assert.True(jump.Show(new PointerToolsSettings { JumpMapWidth = 0.5 }));
        Assert.True(jump.IsShowing);
        Assert.Equal(1, view.Plan!.AnchorIndex);
        Assert.Equal(2, view.Plan.Map.Entries.Count);
        // The right display is 3840 pixels at 200%, so 1920 units across: half of that.
        Assert.Equal(960, view.Plan.Map.Size.Width);
        Assert.NotNull(view.Plan.PointerOnMap);
        Assert.Equal(1, view.Plan.Map.IndexAt(view.Plan.PointerOnMap!.Value));
        Assert.True(view.Plan.WantPreviews);
    }

    [Fact]
    public void TheMapIsNeverNarrowerThan320AndHonoursThePreviewSetting()
    {
        var (jump, view, _) = Make(new PointD(10, 10), new JumpDisplay(new RectD(0, 0, 800, 600), "Small", 1.0));
        jump.Show(new PointerToolsSettings { JumpMapWidth = 0.3, JumpPreviews = false });
        Assert.Equal(320, view.Plan!.Map.Size.Width);
        Assert.False(view.Plan.WantPreviews);
    }

    [Fact]
    public void ClickingTheMapMovesThePointerThereAndCloses()
    {
        var (jump, view, mover) = Make(new PointD(10, 10), First, Second);
        jump.Show(new PointerToolsSettings());
        var target = view.Plan!.Map.MapPoint(new PointD(2500, 300))!.Value;
        Assert.True(jump.Pick(target));
        var moved = Assert.Single(mover.Moves);
        Assert.True(Math.Abs(moved.X - 2500) < 0.01 && Math.Abs(moved.Y - 300) < 0.01);
        Assert.False(jump.IsShowing);
        Assert.Equal(1, view.Closed);
    }

    [Fact]
    public void ClickingBetweenDisplaysDoesNothingAndStaysOpen()
    {
        var (jump, _, mover) = Make(new PointD(10, 10), First, Second);
        jump.Show(new PointerToolsSettings());
        Assert.False(jump.Pick(new PointD(1, 1)));
        Assert.Empty(mover.Moves);
        Assert.True(jump.IsShowing);
    }

    [Fact]
    public void NumbersJumpToTheMiddleOfThatDisplay()
    {
        var (jump, _, mover) = Make(new PointD(10, 10), First, Second);
        jump.Show(new PointerToolsSettings());
        Assert.False(jump.PressDigit(3));               // there is no third display
        Assert.False(jump.PressDigit(0));
        Assert.True(jump.IsShowing);
        Assert.True(jump.PressDigit(2));
        Assert.Equal(new PointD(3840, 1080), Assert.Single(mover.Moves));
        Assert.False(jump.IsShowing);
    }

    [Fact]
    public void EscapeAndLosingTheFocusClose()
    {
        var (jump, view, mover) = Make(new PointD(10, 10), First, Second);
        jump.Show(new PointerToolsSettings());
        jump.PressEscape();
        Assert.False(jump.IsShowing);
        jump.Show(new PointerToolsSettings());
        jump.Deactivated();
        Assert.False(jump.IsShowing);
        Assert.Empty(mover.Moves);
        Assert.Equal(2, view.Closed);
    }

    [Fact]
    public void ToggleOpensThenCloses()
    {
        var (jump, _, _) = Make(new PointD(10, 10), First);
        jump.Toggle(new PointerToolsSettings());
        Assert.True(jump.IsShowing);
        jump.Toggle(new PointerToolsSettings());
        Assert.False(jump.IsShowing);
    }

    [Fact]
    public void NothingHappensWithoutDisplaysOrWhenClosed()
    {
        var (jump, view, mover) = Make(new PointD(0, 0));
        Assert.False(jump.Show(new PointerToolsSettings()));
        Assert.False(jump.IsShowing);
        Assert.Null(view.Plan);
        Assert.False(jump.PressDigit(1));
        Assert.False(jump.Pick(new PointD(5, 5)));
        Assert.Empty(mover.Moves);
        jump.PressEscape();
        Assert.Equal(0, view.Closed);
    }

    // ---- the Mac's key codes and modifiers, as Windows hotkeys

    [Fact]
    public void KeysPeopleUseMapToWindowsKeys()
    {
        Assert.Equal((ushort)0x4A, MacKeyMap.WindowsVk(38));       // J
        Assert.Equal((ushort)0x41, MacKeyMap.WindowsVk(0));        // A
        Assert.Equal((ushort)0x5A, MacKeyMap.WindowsVk(6));        // Z
        Assert.Equal((ushort)0x31, MacKeyMap.WindowsVk(18));       // 1
        Assert.Equal((ushort)0x30, MacKeyMap.WindowsVk(29));       // 0
        Assert.Equal((ushort)0x39, MacKeyMap.WindowsVk(25));       // 9
        Assert.Equal((ushort)0x70, MacKeyMap.WindowsVk(122));      // F1
        Assert.Equal((ushort)0x7B, MacKeyMap.WindowsVk(111));      // F12
        Assert.Equal((ushort)0x7C, MacKeyMap.WindowsVk(105));      // F13
        Assert.Equal((ushort)0x83, MacKeyMap.WindowsVk(90));       // F20
        Assert.Equal((ushort)0x25, MacKeyMap.WindowsVk(123));      // left arrow
        Assert.Equal((ushort)0x27, MacKeyMap.WindowsVk(124));      // right arrow
        Assert.Equal((ushort)0x28, MacKeyMap.WindowsVk(125));      // down arrow
        Assert.Equal((ushort)0x26, MacKeyMap.WindowsVk(126));      // up arrow
        Assert.Equal((ushort)0x20, MacKeyMap.WindowsVk(49));       // space
        Assert.Equal((ushort)0x0D, MacKeyMap.WindowsVk(36));       // return
        Assert.Equal((ushort)0x09, MacKeyMap.WindowsVk(48));       // tab
        Assert.Equal((ushort)0xBD, MacKeyMap.WindowsVk(27));       // -
        Assert.Equal((ushort)0xBB, MacKeyMap.WindowsVk(24));       // =
        Assert.Equal((ushort)0xDB, MacKeyMap.WindowsVk(33));       // [
        Assert.Equal((ushort)0xDD, MacKeyMap.WindowsVk(30));       // ]
        Assert.Equal((ushort)0xBA, MacKeyMap.WindowsVk(41));       // ;
        Assert.Equal((ushort)0xDE, MacKeyMap.WindowsVk(39));       // '
        Assert.Equal((ushort)0xBC, MacKeyMap.WindowsVk(43));       // ,
        Assert.Equal((ushort)0xBE, MacKeyMap.WindowsVk(47));       // .
        Assert.Equal((ushort)0xBF, MacKeyMap.WindowsVk(44));       // /
        Assert.Equal((ushort)0xDC, MacKeyMap.WindowsVk(42));       // \
        Assert.Equal((ushort)0xC0, MacKeyMap.WindowsVk(50));       // `
        Assert.Null(MacKeyMap.WindowsVk(9999));
    }

    [Fact]
    public void TheLettersAndDigitsAreAllThere()
    {
        // Every letter and digit is a different Mac key and a different Windows key, and each one goes there and back.
        var macLetters = new Dictionary<char, int>
        {
            ['A'] = 0, ['S'] = 1, ['D'] = 2, ['F'] = 3, ['H'] = 4, ['G'] = 5, ['Z'] = 6, ['X'] = 7, ['C'] = 8, ['V'] = 9, ['B'] = 11, ['Q'] = 12, ['W'] = 13,
            ['E'] = 14, ['R'] = 15, ['Y'] = 16, ['T'] = 17, ['O'] = 31, ['U'] = 32, ['I'] = 34, ['P'] = 35, ['L'] = 37, ['J'] = 38, ['K'] = 40, ['N'] = 45, ['M'] = 46,
        };
        Assert.Equal(26, macLetters.Count);
        foreach (var (letter, mac) in macLetters)
        {
            Assert.Equal((ushort)letter, MacKeyMap.WindowsVk(mac));
            Assert.Equal(mac, MacKeyMap.MacCode((ushort)letter));
            Assert.Equal(letter.ToString(), MacKeyMap.Name(mac));
        }
        var macDigits = new[] { 29, 18, 19, 20, 21, 23, 22, 26, 28, 25 };            // 0 to 9
        for (var d = 0; d < 10; d++) Assert.Equal((ushort)('0' + d), MacKeyMap.WindowsVk(macDigits[d]));
    }

    [Fact]
    public void EveryKnownKeyGoesThereAndBack()
    {
        foreach (var mac in MacKeyMap.KnownMacCodes)
        {
            var vk = MacKeyMap.WindowsVk(mac);
            Assert.NotNull(vk);
            Assert.Equal(mac, MacKeyMap.MacCode(vk!.Value));
            Assert.False(string.IsNullOrEmpty(MacKeyMap.Name(mac)));
        }
        Assert.Null(MacKeyMap.MacCode(0xFF));
    }

    [Fact]
    public void ModifierNamesBecomeHotkeyFlags()
    {
        Assert.Equal(MacKeyMap.ModControl, MacKeyMap.ModifierFlags(new[] { "control" }));
        Assert.Equal(MacKeyMap.ModAlt, MacKeyMap.ModifierFlags(new[] { "option" }));          // option is Alt
        Assert.Equal(MacKeyMap.ModWin, MacKeyMap.ModifierFlags(new[] { "command" }));         // command is the Windows key
        Assert.Equal(MacKeyMap.ModShift, MacKeyMap.ModifierFlags(new[] { "shift" }));
        Assert.Equal(MacKeyMap.ModControl | MacKeyMap.ModAlt, MacKeyMap.ModifierFlags(new[] { "control", "option" }));
        Assert.Equal(MacKeyMap.ModControl, MacKeyMap.ModifierFlags(new[] { "Control", "banana" }));
        Assert.Equal(0u, MacKeyMap.ModifierFlags(null));
        Assert.Equal(new[] { "control", "option", "shift", "command" }, MacKeyMap.ModifierNames(MacKeyMap.ModControl | MacKeyMap.ModAlt | MacKeyMap.ModShift | MacKeyMap.ModWin));
    }

    [Fact]
    public void TheSettingsBecomeAHotkey()
    {
        var spec = HotKeySpec.From(38, new[] { "control", "option" })!.Value;
        Assert.Equal((ushort)0x4A, spec.Vk);
        Assert.Equal(MacKeyMap.ModControl | MacKeyMap.ModAlt | MacKeyMap.ModNoRepeat, spec.Modifiers);
        Assert.Null(HotKeySpec.From(null, new[] { "control" }));
        Assert.Null(HotKeySpec.From(9999, new[] { "control" }));
        Assert.Equal("Ctrl + Alt + J", MacKeyMap.Describe(38, new[] { "control", "option" }));
        Assert.Equal("Shift + Win + F5", MacKeyMap.Describe(96, new[] { "command", "shift" }));
        Assert.Null(MacKeyMap.Describe(null, new[] { "control" }));
    }

    // ---- automation

    [Fact]
    public void AutomationKnowsTheNewCommands()
    {
        foreach (var id in new[] { "cursor-wrap.on", "cursor-wrap.toggle", "auto-hide-cursor.off", "spotlight.toggle", "spotlight.show", "mouse-jump.show" })
            Assert.Equal(AutomationSafety.Safe, Automation.Info(id)?.Safety);
        Assert.Equal("mouse-jump.show", Automation.FromUrl("perch://mouse-jump/show")?.Command);
        Assert.Equal("spotlight.show", Automation.FromUrl("perch://spotlight/show")?.Command);
        Assert.Equal("cursor-wrap.toggle", Automation.FromArguments(new[] { "cursor-wrap", "toggle" })?.Command);
        Assert.Equal("mouse-jump.show", Automation.FromArguments(new[] { "mouse-jump", "show" })?.Command);
        Assert.True(Automation.LinkMayRun(new AutomationInvocation("spotlight.show"), allowAny: false));
        Assert.Null(Automation.Problem(new AutomationInvocation("mouse-jump.show")));
        Assert.Equal("Cursor Wrap on", Automation.Info("cursor-wrap.on")!.Title);
        Assert.Equal("Auto Hide Cursor on or off", Automation.Info("auto-hide-cursor.toggle")!.Title);
        // The double-tap spotlight is called Find my pointer on screen (the Mac's words); the command ids keep "spotlight".
        Assert.Equal("Find my pointer now", Automation.Info("spotlight.show")!.Title);
        Assert.Equal("Find my pointer on", Automation.Info("spotlight.on")!.Title);
        Assert.Equal("Find my pointer on or off", Automation.Info("spotlight.toggle")!.Title);
    }

    [Fact]
    public void TheNewTogglesHaveAllThreeCommandsAndTheStateReportsThem()
    {
        foreach (var f in new[] { "cursor-wrap", "auto-hide-cursor", "spotlight" })
        {
            Assert.Contains(f, Automation.Toggles);
            foreach (var v in new[] { "on", "off", "toggle" }) Assert.NotNull(Automation.Info($"{f}.{v}"));
        }
        var state = new AutomationState { Version = "1", CursorWrap = new AutomationFeature(true), AutoHideCursor = new AutomationFeature(false), Spotlight = new AutomationFeature(true) };
        var json = state.ToJson();
        Assert.True(json["features"]!["cursorWrap"]!["on"]!.GetValue<bool>());
        Assert.False(json["features"]!["autoHideCursor"]!["on"]!.GetValue<bool>());
        Assert.True(json["features"]!["spotlight"]!["on"]!.GetValue<bool>());
        var back = AutomationState.FromJson(JsonNode.Parse(json.ToJsonString())!);
        Assert.True(back.CursorWrap.On); Assert.False(back.AutoHideCursor.On); Assert.True(back.Spotlight.On);
        // A state from an older Perch has none of the three, and they read as off.
        var old = AutomationState.FromJson(JsonNode.Parse("""{"app":"Perch","features":{"keepAwake":{"on":true}}}""")!);
        Assert.False(old.CursorWrap.On); Assert.False(old.AutoHideCursor.On); Assert.False(old.Spotlight.On);
    }
}
