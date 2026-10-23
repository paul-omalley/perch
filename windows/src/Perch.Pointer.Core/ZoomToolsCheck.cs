using System.Text;
using System.Text.Json;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>A display as the check's report lists it (read only).</summary>
public sealed record DisplayFact(int Index, int X, int Y, int Width, int Height, double Scale, bool Primary);

/// <summary>The result of a read-only screen copy the app tried for the report (nothing is shown or kept).</summary>
public sealed record SnapshotFact(int DisplayIndex, bool Ok, int Width, int Height, string? Note);

/// <summary>
/// The self check behind <c>Perch.exe --zoom-check &lt;prefix&gt;</c>: runs the pure parts of Zoom, Draw and the break timer (settings JSON, zoom maths, shapes and the
/// drawing, the keys, the break state machine, the hot key mapping and the automation commands) on built-in fixtures and writes <c>&lt;prefix&gt;-report.txt</c>.
/// It shows no overlay and registers no hot key. When the app passes this PC's displays (and the outcome of a screen copy it tried and threw away), the report
/// lists them. Exit code 0 when every check passed, 1 when one failed, 2 when the report could not be written.
/// </summary>
public static class ZoomToolsCheck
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
    private static string? Near(double expected, double actual, double tolerance = 1e-6) => Math.Abs(expected - actual) <= tolerance ? null : $"expected {expected}, got {actual}";

    private const string MacJson = """{"zoomKeyCode":6,"zoomModifiers":["control","option"],"drawKeyCode":2,"drawModifiers":["control"],"zoomStartLevel":3,"zoomAnimates":false,"penColor":{"r":0,"g":0.5,"b":1,"a":1},"penWidth":8,"highlighterOpacity":0.5,"textSize":48,"breakMinutes":15,"breakBackground":{"r":0.1,"g":0.1,"b":0.2,"a":1},"breakShowElapsed":false,"breakSound":true,"breakSoundName":"Submarine","someFutureKey":[1,2]}""";

    public static int Run(string prefix, out string reportPath, IReadOnlyList<DisplayFact>? displays = null, IReadOnlyList<SnapshotFact>? snapshots = null, string version = "")
    {
        reportPath = prefix + "-report.txt";
        var r = new Report();
        r.Line($"Perch Zoom and Draw self check {version}   {DateTime.Now:yyyy-MM-dd HH:mm:ss}");
        r.Line("Pure checks only: no overlay is shown and no hot key is registered.");
        r.Line();

        r.Line("== Settings (global/zoomTools)");
        r.Check("defaults", () => Expect(true, new ZoomToolsSettings() is { ZoomKeyCode: null, DrawKeyCode: null, BreakKeyCode: null, ZoomStartLevel: 2, ZoomAnimates: true, PenWidth: 4, HighlighterOpacity: 0.35, TextSize: 36, BreakMinutes: 10, BreakShowElapsed: true, BreakSound: true }));
        r.Check("the Mac's JSON is read", () =>
        {
            var s = JsonSerializer.Deserialize<ZoomToolsSettings>(MacJson, ConfigJson.Options)!;
            return Expect(true, s.ZoomKeyCode == 6 && s.ZoomModifiers.SequenceEqual(new[] { "control", "option" }) && s.DrawKeyCode == 2 && s.ZoomStartLevel == 3 && !s.ZoomAnimates
                && s.PenColor.B == 1 && s.PenWidth == 8 && s.BreakMinutes == 15 && !s.BreakShowElapsed && s.BreakSoundName == "Submarine");
        });
        r.Check("round trip keeps unknown keys", () =>
        {
            var s = JsonSerializer.Deserialize<ZoomToolsSettings>(MacJson, ConfigJson.Options)!;
            var json = JsonSerializer.Serialize(s, ConfigJson.Options);
            var again = JsonSerializer.Deserialize<ZoomToolsSettings>(json, ConfigJson.Options)!;
            using var doc = JsonDocument.Parse(json);
            return Expect(true, s.Equals(again) && doc.RootElement.TryGetProperty("someFutureKey", out _));
        });
        r.Check("odd or missing keys fall back to defaults", () => Expect(true, JsonSerializer.Deserialize<ZoomToolsSettings>("""{"penWidth":"x","zoomModifiers":[1],"breakMinutes":[],"penColor":3}""", ConfigJson.Options) is { PenWidth: 4, BreakMinutes: 10 } z && z.ZoomModifiers.Count == 0 && z.PenColor.R == 1));
        r.Check("values are clamped", () =>
        {
            var c = new ZoomToolsSettings { ZoomStartLevel = 40, PenWidth = 0, HighlighterOpacity = 5, TextSize = 1, BreakMinutes = 900 }.Clamped();
            return Expect(true, c.ZoomStartLevel == 8 && c.PenWidth == 1 && c.HighlighterOpacity == 0.8 && c.TextSize == 12 && c.BreakMinutes == 180);
        });
        r.Check("shortcuts become Windows hot keys", () => Expect<ushort?>(0x5A, JsonSerializer.Deserialize<ZoomToolsSettings>(MacJson, ConfigJson.Options)!.ZoomHotKey?.Vk));
        r.Check("a Mac sound name maps to a Windows alias", () => Expect("SystemNotification", ZoomToolsSettings.WindowsSoundAlias("Submarine")));

        r.Line();
        r.Line("== Zoom maths");
        r.Check("the point under the pointer stays under it", () =>
        {
            var p = new PointD(1500, 300);
            var a = ZoomView.ForPointer(1920, 1080, 2, p);
            var b = a.Stepped(4, p);
            var under = a.ToPicture(p); var after = b.ToPicture(p);
            return Near(under.X, after.X) ?? Near(under.Y, after.Y) ?? Expect(true, b.Level == 3);
        });
        r.Check("the picture always covers the display", () =>
        {
            var edge = ZoomView.ForPointer(1920, 1080, 8, new PointD(5000, 5000));
            var low = ZoomView.ForPointer(1920, 1080, 8, new PointD(-50, -50));
            return Expect(true, edge.OriginX + edge.ViewWidth <= 1920 + 1e-9 && edge.OriginY + edge.ViewHeight <= 1080 + 1e-9 && low.OriginX == 0 && low.OriginY == 0);
        });
        r.Check("levels step by a quarter between 1x and 8x", () => Expect(true, ZoomView.StepLevel(2, 1) == 2.25 && ZoomView.StepLevel(1, -3) == 1 && ZoomView.StepLevel(7.9, 5) == 8));
        r.Check("the ease reaches its target", () => Near(3, ZoomAnimation.Begin(1, 3, 0, true).Value(10)));

        r.Line();
        r.Line("== Drawing");
        var pen = new PenState(new ZoomToolsSettings());
        r.Check("freehand stroke, undo and erase", () =>
        {
            var m = new DrawingModel();
            m.Begin(new PointD(1, 1), pen, StrokeKind.Freehand); m.Move(new PointD(5, 5)); m.End();
            m.Begin(new PointD(9, 9), pen, StrokeKind.Line); m.Move(new PointD(20, 9)); m.End();
            var two = m.Count;
            m.EraseAll(); var none = m.Count; m.Undo();
            return Expect("2 0 2", $"{two} {none} {m.Count}");
        });
        r.Check("a rectangle, an ellipse and an arrow come from the drag", () =>
            Expect("5 73 2", $"{ShapeBuilder.Lines(StrokeKind.Rectangle, new PointD(0, 0), new PointD(10, 5), 4)[0].Count} {ShapeBuilder.Lines(StrokeKind.Ellipse, new PointD(0, 0), new PointD(10, 5), 4)[0].Count} {ShapeBuilder.Lines(StrokeKind.Arrow, new PointD(0, 0), new PointD(100, 0), 4).Count}"));
        r.Check("modifier keys choose the shape", () => Expect("Line Rectangle Arrow Ellipse Freehand", $"{ShapeBuilder.KindFor(true, false, false)} {ShapeBuilder.KindFor(false, true, false)} {ShapeBuilder.KindFor(true, true, false)} {ShapeBuilder.KindFor(false, false, true)} {ShapeBuilder.KindFor(false, false, false)}"));
        r.Check("whiteboard and blackboard toggle", () =>
        {
            var m = new DrawingModel();
            var w = m.ToggleWhiteboard(); var k = m.ToggleBlackboard(); var back = m.ToggleBlackboard();
            return Expect("White Black Picture", $"{w} {k} {back}");
        });
        r.Check("the highlighter is translucent", () =>
        {
            var p = new PenState(new ZoomToolsSettings { HighlighterOpacity = 0.4 }) { Highlighter = true };
            return Near(0.4, p.Alpha);
        });
        r.Check("keys: Shift with a colour is a highlighter, Ctrl+Z undoes", () =>
        {
            var c = DrawKeyMap.Command("G", false, true, false);
            return Expect(true, c.Kind == DrawCommandKind.Colour && c.Highlighter && DrawKeyMap.Command("Z", true, false, false).Kind == DrawCommandKind.Undo && DrawKeyMap.Command("R", false, false, false, typingText: true).Kind == DrawCommandKind.None);
        });

        r.Line();
        r.Line("== Break timer");
        r.Check("counts down, expires once, counts up", () =>
        {
            var t = new BreakTimer(); t.Start(2, 100);
            var running = t.Headline(100);
            var first = t.Tick(219); var second = t.Tick(221); var third = t.Tick(230);
            return Expect("2:00 Nothing JustExpired Nothing +0:10 Break over", $"{running} {first} {second} {third} {t.Subline(230, true)} {t.Headline(230)}");
        });
        r.Check("adjusting never runs a break out by accident", () =>
        {
            var t = new BreakTimer(); t.Start(5, 0);
            t.Adjust(-1, 0); var four = t.Remaining(0);
            t.Adjust(-9, 0); var floor = t.Remaining(0);
            t.Adjust(-1, 0);
            return Expect("240 60 60", $"{four:0} {floor:0} {t.Remaining(0):0}");
        });
        r.Check("starting again while it runs ends it", () =>
        {
            var t = new BreakTimer(); var first = t.StartOrEnd(5, 0); var second = t.StartOrEnd(5, 1);
            return Expect("True False Idle", $"{first} {second} {t.Phase}");
        });
        r.Check("the clock text", () => Expect("9:58 1:05:00", $"{BreakTimer.Clock(597.5)} {BreakTimer.Clock(3900)}"));

        r.Line();
        r.Line("== Automation");
        r.Check("the four commands are safe", () => Expect(true, new[] { "zoom.show", "draw.show", "break.start", "break.stop" }.All(c => Automation.SafetyOf(c) == AutomationSafety.Safe)));
        r.Check("the command line forms", () =>
        {
            var z = Automation.FromArguments(new[] { "zoom", "show" });
            var d = Automation.FromArguments(new[] { "draw", "show" });
            var b = Automation.FromArguments(new[] { "break", "start", "--minutes", "5" });
            return Expect("zoom.show draw.show break.start 5", $"{z?.Command} {d?.Command} {b?.Command} {b?.Number("minutes")}");
        });
        r.Check("break minutes must be 1 to 180", () => Expect(true, Automation.Problem(new AutomationInvocation("break.start", new Dictionary<string, System.Text.Json.Nodes.JsonNode?> { ["minutes"] = 500 })) != null
            && Automation.Problem(new AutomationInvocation("break.start")) == null));

        if (displays != null)
        {
            r.Line();
            r.Line("== This PC (read only)");
            r.Line($"  Displays: {displays.Count}");
            foreach (var d in displays) r.Line($"    {d.Index + 1}. {d.Width}x{d.Height} at {d.X},{d.Y}  scale {d.Scale:P0}{(d.Primary ? "  (main)" : "")}");
            foreach (var s in snapshots ?? Array.Empty<SnapshotFact>())
                r.Line($"  Screen copy of display {s.DisplayIndex + 1}: {(s.Ok ? $"worked, {s.Width}x{s.Height}" : "failed")}{(s.Note != null ? "  " + s.Note : "")}   (discarded; nothing was shown or saved)");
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
