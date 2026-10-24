using System.Text.RegularExpressions;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>
/// The Mac's test that every anchor named in the catalogue is attached to a row in the app's source, for Windows: Search scrolls to and lights a row by the id the
/// catalogue gives it, so an id with no row would open the page and light nothing. The rows are tagged in code with <c>.Anchor("id")</c>.
/// </summary>
public class SearchAnchorSourceTests
{
    private static string? SourceRoot()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir != null; dir = dir.Parent)
        {
            var candidate = Path.Combine(dir.FullName, "src");
            if (Directory.Exists(Path.Combine(candidate, "Perch.Windows")) && Directory.Exists(Path.Combine(candidate, "Perch.Pointer"))) return candidate;
        }
        return null;
    }

    private static IEnumerable<string> Sources(string root) =>
        Directory.EnumerateFiles(root, "*.cs", SearchOption.AllDirectories).Where(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}") && !f.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}"));

    [Fact]
    public void EveryAnchorTheCatalogueNamesIsAttachedToARowInTheSource()
    {
        var root = SourceRoot();
        if (root == null) return;                      // the tests were copied away from the source: nothing to check
        var text = string.Join("\n", Sources(root).Select(File.ReadAllText));
        var attached = Regex.Matches(text, "\\.Anchor\\(\"([^\"]+)\"\\)").Select(m => m.Groups[1].Value)
            .Concat(Regex.Matches(text, "Anchors\\.SetId\\([^,]+,\\s*\"([^\"]+)\"").Select(m => m.Groups[1].Value)).ToHashSet();
        var missing = SearchCatalog.Anchors.Where(a => !attached.Contains(a)).ToList();
        Assert.True(missing.Count == 0, "No row carries these anchors: " + string.Join(", ", missing));
    }

    [Fact]
    public void WorkspaceRowsCarryTheirOwnAnchors()
    {
        var root = SourceRoot();
        if (root == null) return;
        var text = File.ReadAllText(Path.Combine(root, "Perch.Pointer", "Pages", "WorkspacesPage.cs"));
        Assert.Contains("\"workspace:\" + w.Id", text);
    }

    [Fact]
    public void NoVisibleTextSaysSpotlightWhereItMeansFindMyPointer()
    {
        var root = SourceRoot();
        if (root == null) return;
        // The words people read on the Find my pointer page, in the hub, on Home and in the automation replies and toasts.
        var pointerTools = File.ReadAllText(Path.Combine(root, "Perch.Pointer", "Pages", "PointerToolsPage.cs"));
        Assert.DoesNotContain("\"Spotlight\"", pointerTools);
        Assert.DoesNotContain("spotlight the pointer", pointerTools);
        var host = File.ReadAllText(Path.Combine(root, "Perch.Windows", "Control", "WindowsAutomationHost.cs"));
        Assert.DoesNotContain("Done(\"Spotlight", host);
        Assert.DoesNotContain("Toggle(\"Spotlight\"", host);
        var runtime = File.ReadAllText(Path.Combine(root, "Perch.Pointer", "PointerRuntime.cs"));
        Assert.DoesNotContain("ToggleTool(p => p.SpotlightEnabled, (p, v) => p.SpotlightEnabled = v, \"Spotlight\")", runtime);
        Assert.Contains("\"Find my pointer\"", runtime);
    }
}
