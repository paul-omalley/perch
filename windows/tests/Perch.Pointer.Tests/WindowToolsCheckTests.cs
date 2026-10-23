using Perch.Core.Catalog;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The --window-tools-check report, and the button action Always On Top adds.</summary>
public class WindowToolsCheckTests
{
    [Fact]
    public void TheSelfCheckPassesOnItsBuiltInFixturesAndWritesAReport()
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-wt-check-" + Guid.NewGuid().ToString("N"));
        try
        {
            var code = WindowToolsCheck.Run(Path.Combine(dir, "run"), out var report, version: "test");
            Assert.Equal(0, code);
            Assert.Equal(Path.Combine(dir, "run-report.txt"), report);
            var text = File.ReadAllText(report);
            Assert.Contains("Result:", text);
            Assert.DoesNotContain("FAIL", text);
            Assert.Contains("PASS  the plan launches, moves and skips", text);
            Assert.DoesNotContain("This PC (read only)", text);          // no real displays were given
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [Fact]
    public void GivenThisPcsDisplaysTheReportSaysWhereTheSampleWouldGo()
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-wt-check-" + Guid.NewGuid().ToString("N"));
        try
        {
            var displays = new[] { new WorkDisplay(0, "Test display", new RectD(0, 0, 1000, 800), new RectD(0, 0, 1000, 840), true) };
            var windows = new[] { new OpenWindow(new WindowFacts(1, "Secret title", "X", @"C:\a.exe", 1), new RectD(0, 0, 500, 500)) };
            Assert.Equal(0, WindowToolsCheck.Run(Path.Combine(dir, "run"), out var report, displays, windows));
            var text = File.ReadAllText(report);
            Assert.Contains("Test display", text);
            Assert.Contains("capture would offer 1", text);
            Assert.DoesNotContain("Secret title", text);                 // counts only, never titles
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [Fact]
    public void AReportThatCannotBeWrittenIsExitCodeTwo()
    {
        var file = Path.GetTempFileName();                               // a file where the folder should be
        try { Assert.Equal(2, WindowToolsCheck.Run(Path.Combine(file, "sub", "run"), out _)); }
        finally { File.Delete(file); }
    }

    [Fact]
    public void ToggleAlwaysOnTopIsAFeatureActionOnWindowsToo()
    {
        Assert.Contains("toggleAlwaysOnTop", PointerKinds.RingActions);
        var entry = ActionCatalog.Entry("toggleAlwaysOnTop");
        Assert.NotNull(entry);
        Assert.Equal("toggleAlwaysOnTop", entry!.Spec!.SystemAction);
    }
}
