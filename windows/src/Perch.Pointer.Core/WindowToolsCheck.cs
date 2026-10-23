using System.Text;
using System.Text.Json;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>
/// The self check behind <c>Perch.exe --window-tools-check &lt;prefix&gt;</c>: runs the pure parts of Always On Top and Workspaces (settings and workspace JSON,
/// the layout maths, the launch plan, the capture rules, naming, the summary, the shortcut and the automation commands) on built-in fixtures and writes
/// <c>&lt;prefix&gt;-report.txt</c>. It never touches a real window: it does not move, pin, open or close anything. When the app passes this PC's displays and
/// open windows (read only), the report also shows where the sample workspace would go here and how many windows capture would offer (a count, never titles).
/// Exit code 0 when every check passed, 1 when one failed, 2 when the report could not be written.
/// </summary>
public static class WindowToolsCheck
{
    private sealed class Report
    {
        private readonly StringBuilder text = new();
        public int Passed, Failed;
        public void Line(string s = "") => text.AppendLine(s);
        public void Check(string name, Func<string?> test)
        {
            try
            {
                var problem = test();
                if (problem == null) { Passed++; Line($"  PASS  {name}"); }
                else { Failed++; Line($"  FAIL  {name}: {problem}"); }
            }
            catch (Exception e) { Failed++; Line($"  FAIL  {name}: {e.GetType().Name}: {e.Message}"); }
        }
        public override string ToString() => text.ToString();
    }

    private static string? Expect<T>(T expected, T actual) => EqualityComparer<T>.Default.Equals(expected, actual) ? null : $"expected {expected}, got {actual}";

    private const string MacWorkspaces = """[{"id":"7B0F9F8E-0000-4000-8000-000000000001","name":"Morning setup","items":[{"appName":"Safari","mac":{"bundleID":"com.apple.Safari"},"windows":{"exe":"C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe"},"titleContains":null,"display":{"index":0,"name":"Built-in Retina Display"},"frame":{"x":0.0,"y":0.0,"w":0.5,"h":1.0},"launchIfClosed":true,"launchTimeoutSeconds":15,"minimised":false},{"appName":"Xcode","mac":{"bundleID":"com.apple.dt.Xcode"},"display":{"index":0,"name":"Built-in Retina Display"},"frame":{"x":0.5,"y":0.0,"w":0.5,"h":1.0}}],"createdAt":"2026-10-24T09:00:00Z"}]""";

    public static int Run(string prefix, out string reportPath, IReadOnlyList<WorkDisplay>? realDisplays = null, IReadOnlyList<OpenWindow>? realWindows = null, string version = "")
    {
        reportPath = prefix + "-report.txt";
        var r = new Report();
        r.Line($"Perch window tools self check {version}   {DateTime.Now:yyyy-MM-dd HH:mm:ss}");
        r.Line("Pure checks only: no real window is moved, pinned, opened or closed.");
        r.Line();

        r.Line("== Always On Top settings");
        r.Check("defaults", () => Expect(true, new WindowToolsSettings() is { PinBorder: true, PinOpacity: 1, PinClickThrough: false, AlwaysOnTopKeyCode: null }));
        r.Check("the Mac's JSON round trips", () =>
        {
            const string json = """{"alwaysOnTopKeyCode":17,"alwaysOnTopModifiers":["control","option"],"pinBorder":false,"pinOpacity":0.6}""";
            var s = JsonSerializer.Deserialize<WindowToolsSettings>(json, ConfigJson.Options)!;
            var again = JsonSerializer.Deserialize<WindowToolsSettings>(JsonSerializer.Serialize(s, ConfigJson.Options), ConfigJson.Options)!;
            return Expect(true, s.Equals(again) && s.AlwaysOnTopKeyCode == 17 && !s.PinBorder && s.PinOpacity == 0.6);
        });
        r.Check("odd keys fall back to defaults", () => Expect(true, JsonSerializer.Deserialize<WindowToolsSettings>("""{"pinBorder":"x","pinOpacity":[]}""", ConfigJson.Options) is { PinBorder: true, PinOpacity: 1 }));
        r.Check("shortcut becomes a Windows hotkey", () => Expect<ushort?>(0x4A, HotKeySpec.From(38, new[] { "control" })?.Vk));

        r.Line();
        r.Line("== Which windows may be pinned");
        WindowFacts Win(string cls = "Notepad", bool own = false, bool top = false, bool min = false) => new(1, "Notes", cls, @"C:\Windows\notepad.exe", 10, IsMinimised: min, IsTopmost: top, IsOwnProcess: own);
        r.Check("an ordinary window", () => Expect(true, PinRules.Check(Win()).Ok));
        r.Check("Perch's own window is refused", () => Expect(false, PinRules.Check(Win(own: true)).Ok));
        r.Check("the taskbar and desktop are refused", () => Expect(false, PinRules.Check(Win("Shell_TrayWnd")).Ok || PinRules.Check(Win("Progman")).Ok));
        r.Check("a window already on top by itself is refused", () => Expect(false, PinRules.Check(Win(top: true)).Ok));
        r.Check("pin then unpin", () =>
        {
            var t = new PinTracker();
            var first = t.PlanToggle(Win()); t.Add(1, "Notes");
            return Expect(true, first.Kind == PinStepKind.Pin && t.PlanToggle(Win()).Kind == PinStepKind.Unpin && t.Detail == "1 window");
        });

        r.Line();
        r.Line("== Workspaces: the model");
        r.Check("the Mac's workspace JSON is read", () =>
        {
            var w = WorkspaceStore.Parse(MacWorkspaces);
            return Expect(true, w.Count == 1 && w[0].Items.Count == 2 && w[0].Items[0].Mac?.BundleID == "com.apple.Safari" && w[0].Items[0].Frame.W == 0.5);
        });
        r.Check("written back with the Mac's keys kept", () =>
        {
            var json = WorkspaceStore.ToJson(WorkspaceStore.Parse(MacWorkspaces));
            using var doc = JsonDocument.Parse(json);
            var item = doc.RootElement[0].GetProperty("items")[0];
            return Expect(true, item.GetProperty("mac").GetProperty("bundleID").GetString() == "com.apple.Safari" && doc.RootElement[0].GetProperty("createdAt").GetString() == "2026-10-24T09:00:00Z");
        });
        r.Check("unique names", () => Expect("Workspace 3", WorkspaceEdit.UniqueName("Workspace", new[] { "Workspace", "workspace 2" })));

        r.Line();
        r.Line("== Workspaces: layout, plan and capture on a sample pair of displays");
        var main = new WorkDisplay(0, "Built-in Retina Display", new RectD(0, 0, 1920, 1040), new RectD(0, 0, 1920, 1080), true);
        var side = new WorkDisplay(1, "LG HDR 4K", new RectD(1920, 0, 3840, 2080), new RectD(1920, 0, 3840, 2160), false, 1.5);
        var displays = new[] { main, side };
        var sample = WorkspaceStore.Parse(MacWorkspaces)[0];
        r.Check("the left half of the main display", () => Expect(new RectD(0, 0, 960, 1040), WorkspaceLayout.Resolve(sample.Items[0], displays)!.Frame));
        r.Check("a missing display falls back to the main one", () => Expect(true, WorkspaceLayout.ChooseDisplay(new DisplayRef(5, "Gone"), displays) == main));
        r.Check("a frame is held inside the display", () => Expect(true, WorkspaceLayout.ToPixels(new FrameFraction(0.9, 0.9, 0.5, 0.5), main.Work).MaxX <= main.Work.MaxX));
        r.Check("the plan launches, moves and skips", () =>
        {
            var edge = new WindowFacts(7, "Docs", "Chrome_WidgetWin_1", @"C:\Program Files\Microsoft\Edge\Application\msedge.exe", 3);
            var steps = WorkspacePlan.Build(sample, new[] { edge }, displays);
            return Expect("Move,Skip", string.Join(",", steps.Select(s => s.Kind)));          // Edge is open; the Xcode item has no Windows app
        });
        r.Check("the summary", () =>
        {
            var res = new WorkspaceResult();
            res.Add(new StepResult("A", StepOutcome.Launched)); res.Add(new StepResult("B", StepOutcome.Moved)); res.Add(new StepResult("Foo", StepOutcome.Skipped, "Foo has no Windows app"));
            return Expect("Launched 1, moved 1, skipped 1: Foo has no Windows app", res.Summary());
        });
        r.Check("capture offers only ordinary windows", () =>
        {
            var windows = new[]
            {
                new OpenWindow(new WindowFacts(1, "Inbox", "Chrome_WidgetWin_1", @"C:\chrome.exe", 1), new RectD(0, 0, 960, 1040)),
                new OpenWindow(new WindowFacts(2, "Perch", "Window", @"C:\Perch.exe", 2, IsOwnProcess: true), new RectD(0, 0, 900, 700)),
                new OpenWindow(new WindowFacts(3, "", "Shell_TrayWnd", @"C:\explorer.exe", 3), new RectD(0, 1040, 1920, 40)),
                new OpenWindow(new WindowFacts(4, "Hidden", "X", @"C:\x.exe", 4, IsMinimised: true), new RectD(0, 0, 900, 700)),
            };
            return Expect("1", string.Join(",", WorkspaceCapture.Candidates(windows, displays).Select(c => c.Window.Facts.Handle)));
        });

        r.Line();
        r.Line("== Automation");
        r.Check("always-on-top is a safe toggle", () => Expect(true, Automation.SafetyOf("always-on-top.toggle") == AutomationSafety.Safe && Automation.SafetyOf("always-on-top.off") == AutomationSafety.Safe));
        r.Check("workspace.run is guarded", () => Expect(true, Automation.SafetyOf("workspace.run") == AutomationSafety.Guarded));
        r.Check("workspace.run needs a name or id", () => Expect(true, Automation.Problem(new AutomationInvocation("workspace.run")) != null));

        if (realDisplays != null)
        {
            r.Line();
            r.Line("== This PC (read only)");
            r.Line($"  Displays: {realDisplays.Count}");
            foreach (var d in realDisplays)
                r.Line($"    {d.Index + 1}. {d.Title}{(d.IsMain ? " (main)" : "")}  usable {d.Work.Width:0}x{d.Work.Height:0} at {d.Work.X:0},{d.Work.Y:0}  scale {d.Scale:P0}");
            foreach (var item in sample.Items.Where(i => i.Windows != null))
                if (WorkspaceLayout.Resolve(item, realDisplays) is { } p)
                    r.Line($"  The sample item {item.DisplayName} would go to {p.Display.Title} at {p.Frame.X:0},{p.Frame.Y:0} size {p.Frame.Width:0}x{p.Frame.Height:0}");
        }
        if (realWindows != null)
        {
            var offered = realDisplays == null ? 0 : WorkspaceCapture.Candidates(realWindows, realDisplays).Count;
            r.Line($"  Open top-level windows: {realWindows.Count}; capture would offer {offered}");
        }

        r.Line();
        r.Line($"Result: {r.Passed} passed, {r.Failed} failed");
        try
        {
            var dir = Path.GetDirectoryName(Path.GetFullPath(reportPath));
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.WriteAllText(reportPath, r.ToString());
        }
        catch (Exception) { return 2; }
        return r.Failed == 0 ? 0 : 1;
    }
}
