using System.Text.RegularExpressions;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>
/// The shell keeps one object for each page and calls <c>Build</c> on it every time the page is opened. A page that makes a panel (or any other element) once, in a
/// field, and puts it in the page it returns will build the first time and then fail with "Specified element is already the logical child of another element",
/// because the old page still holds that element. (That is how the Hide Desktop and Focus Dim page failed on a real PC although the build-everything-once
/// self-test said it was fine.) WPF cannot be created in this test project, so this reads the source: in every page class, an element-typed field that is made
/// where it is declared must be made again somewhere else in the class (in Build), or it is shared by every build. The real check is
/// <c>Perch.exe --selftest-ui</c>, which now builds every page twice.
/// </summary>
public class PageRebuildSourceTests
{
    internal static string? SourceRoot()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir != null; dir = dir.Parent)
        {
            var candidate = Path.Combine(dir.FullName, "src");
            if (Directory.Exists(Path.Combine(candidate, "Perch.Windows")) && Directory.Exists(Path.Combine(candidate, "Perch.Pointer"))) return candidate;
        }
        return null;
    }

    internal static IEnumerable<string> Sources(string root) =>
        Directory.EnumerateFiles(root, "*.cs", SearchOption.AllDirectories)
            .Where(f => !f.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}") && !f.Contains($"{Path.DirectorySeparatorChar}bin{Path.DirectorySeparatorChar}"));

    /// <summary>The element types a page might keep in a field. Anything made with <c>new</c> of one of these (or a type whose name ends like a control) is an element.</summary>
    private const string ElementType = @"(?:System\.Windows\.(?:Controls|Shapes)\.)?(?:UIElement|FrameworkElement|StackPanel|Grid|Border|TextBlock|TextBox|Button|Canvas|WrapPanel|DockPanel|ScrollViewer|Image|ContentControl|ComboBox|Slider|ToggleSwitch|Panel|Control|Path|Rectangle|Ellipse|\w+(?:Preview|PreviewDockHost|Panel|View|Card|Host))";

    internal sealed record ClassBlock(string Name, string? Base, string Body);

    /// <summary>Every class in the text with its base class and its body (found by matching braces).</summary>
    internal static List<ClassBlock> Classes(string text)
    {
        var found = new List<ClassBlock>();
        foreach (Match m in Regex.Matches(text, @"\bclass\s+(\w+)(?:<[^>]*>)?\s*(?::\s*([\w\.]+))?[^{;]*\{"))
        {
            var depth = 0; var start = m.Index + m.Length - 1; var end = -1;
            for (var i = start; i < text.Length; i++)
            {
                if (text[i] == '{') depth++;
                else if (text[i] == '}' && --depth == 0) { end = i; break; }
            }
            if (end > start) found.Add(new ClassBlock(m.Groups[1].Value, m.Groups[2].Success ? m.Groups[2].Value.Split('.').Last() : null, text.Substring(start, end - start + 1)));
        }
        return found;
    }

    /// <summary>The fields (declared at the class's own indent) made where they are declared and never made again, and every static element field.</summary>
    internal static IEnumerable<string> SharedElementFields(ClassBlock c)
    {
        var field = new Regex($@"^ {{4}}(?:private|protected|internal|public)\s+(?<static>static\s+)?(?:readonly\s+)?(?<type>{ElementType})\??\s+(?<name>\w+)\s*(?:=\s*(?<init>[^;]*))?;", RegexOptions.Multiline);
        foreach (Match f in field.Matches(c.Body))
        {
            var name = f.Groups["name"].Value;
            var init = f.Groups["init"];
            if (f.Groups["static"].Success)
            {
                if (init.Success && init.Value.Trim().StartsWith("new", StringComparison.Ordinal)) yield return $"{c.Name}.{name} is a static element, so every page shares it";
                continue;
            }
            if (!init.Success || !init.Value.Trim().StartsWith("new", StringComparison.Ordinal)) continue;       // made elsewhere (in Build), or null until then
            // Made again anywhere other than this declaration (a plain assignment, not a comparison or a compound one)?
            var others = Regex.Matches(c.Body, $@"(?<![\w\.]){Regex.Escape(name)}\s*=(?!=)").Count - 1;
            if (others <= 0) yield return $"{c.Name}.{name} is made once, where it is declared, and never again, so a second build of the page reuses it";
        }
    }

    [Fact]
    public void NoPageKeepsAnElementItMadeOnceForEveryBuild()
    {
        var root = SourceRoot();
        if (root == null) return;                      // the tests were copied away from the source: nothing to check
        var all = Sources(root).SelectMany(f => Classes(File.ReadAllText(f))).ToList();
        var pages = new HashSet<string> { "PerchPage" };
        for (var grew = true; grew;)
        {
            grew = false;
            foreach (var c in all)
                if (c.Base != null && pages.Contains(c.Base) && pages.Add(c.Name)) grew = true;
        }
        Assert.Contains("PresentingPageBase", pages);   // the walk really reaches the pointer pages
        Assert.Contains("DesktopPage", pages);
        var problems = all.Where(c => pages.Contains(c.Name)).SelectMany(SharedElementFields).Distinct().ToList();
        Assert.True(problems.Count == 0, "Pages that would fail when built a second time:\n" + string.Join("\n", problems));
    }

    [Fact]
    public void TheCheckSeesTheFieldThatBrokeHideDesktopAndFocusDim()
    {
        // The shape of the old PresentingPageBase: one panel, made with the page, returned from every Build.
        var broken = "internal abstract class PresentingPageBase : PointerPageBase\n{\n    private readonly StackPanel container = new();\n    protected override IEnumerable<UIElement> Body() { yield return container; }\n}\n";
        var problems = Classes(broken).SelectMany(SharedElementFields).ToList();
        Assert.Single(problems);
        Assert.Contains("container", problems[0]);

        // Made again in Build: fine. Made in Build only: fine. A static element: not fine.
        var fixedPage = "class P : PerchPage\n{\n    private StackPanel container = new();\n    private TextBlock? note;\n    Build() { container = new StackPanel(); note = new TextBlock(); }\n}\n";
        Assert.Empty(Classes(fixedPage).SelectMany(SharedElementFields));
        var staticOne = "class Q : PerchPage\n{\n    private static readonly Border Shared = new();\n}\n";
        Assert.Single(Classes(staticOne).SelectMany(SharedElementFields));
    }
}
