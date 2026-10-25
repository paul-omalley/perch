using System.Text.RegularExpressions;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>
/// The value box beside a slider (<c>EditableNumber</c>) once showed nothing on a real PC: it was built, then its <c>Display</c> was handed to it in an
/// object initialiser, and nothing told the box to read it, so it stayed blank until a slider moved. WPF cannot be created in this test project, so
/// this reads the source. The real check is <c>Perch.exe --selftest-ui</c>, which now fails any page with a value box that shows nothing.
/// </summary>
public class EditableNumberSourceTests
{
    [Fact]
    public void SettingDisplayShowsTheValueAtOnce()
    {
        var root = PageRebuildSourceTests.SourceRoot();
        if (root == null) return;
        var text = File.ReadAllText(Path.Combine(root, "Perch.Platform", "Ui", "EditableNumber.cs"));
        var setter = Regex.Match(text, @"public Func<string> Display\s*\{[^}]*set\s*\{(?<body>[^}]*)\}", RegexOptions.Singleline);
        Assert.True(setter.Success, "EditableNumber.Display should be a property with a setter body");
        Assert.Contains("Refresh()", setter.Groups["body"].Value);
        Assert.Matches(@"public void Refresh\(\)\s*=>\s*label\.Text\s*=\s*display\(\)", text);
    }

    [Fact]
    public void EveryEditableNumberIsGivenItsDisplay()
    {
        var root = PageRebuildSourceTests.SourceRoot();
        if (root == null) return;
        var problems = new List<string>();
        var made = 0;
        foreach (var file in PageRebuildSourceTests.Sources(root))
        {
            if (Path.GetFileName(file) == "EditableNumber.cs") continue;
            var text = File.ReadAllText(file);
            foreach (var problem in MissingDisplay(text)) problems.Add($"{Path.GetFileName(file)}: {problem}");
            made += Regex.Matches(text, @"new EditableNumber\(").Count;
        }
        Assert.True(made >= 3, "the walk should find the slider fields");
        Assert.True(problems.Count == 0, "A value box that is never given its Display shows nothing:\n" + string.Join("\n", problems));
    }

    /// <summary>Each <c>new EditableNumber(...)</c> must have <c>Display =</c> in its initialiser, or be assigned <c>name.Display =</c> afterwards.</summary>
    internal static IEnumerable<string> MissingDisplay(string text)
    {
        foreach (Match m in Regex.Matches(text, @"(?:(?:var|EditableNumber)\s+(?<name>\w+)\s*=\s*)?new EditableNumber\([^)]*\)\s*(?<init>\{)?"))
        {
            var hasInit = m.Groups["init"].Success;
            if (hasInit)
            {
                var depth = 0; var end = -1;
                for (var i = m.Groups["init"].Index; i < text.Length; i++)
                {
                    if (text[i] == '{') depth++;
                    else if (text[i] == '}' && --depth == 0) { end = i; break; }
                }
                if (end > 0 && Regex.IsMatch(text.Substring(m.Groups["init"].Index, end - m.Groups["init"].Index), @"\bDisplay\s*=")) continue;
            }
            var name = m.Groups["name"].Success ? m.Groups["name"].Value : null;
            if (name != null && Regex.IsMatch(text, $@"\b{Regex.Escape(name)}\.Display\s*=")) continue;
            yield return $"new EditableNumber at offset {m.Index} never gets a Display";
        }
    }

    [Fact]
    public void TheCheckSeesAnEditableNumberWithNoDisplay()
    {
        Assert.Single(MissingDisplay("var e = new EditableNumber(96) { EditText = () => \"1\" };"));
        Assert.Single(MissingDisplay("var e = new EditableNumber(96);"));
        Assert.Empty(MissingDisplay("var e = new EditableNumber(96) { Display = () => \"1\", EditText = () => \"1\" };"));
        Assert.Empty(MissingDisplay("var e = new EditableNumber(96);\n e.Display = () => \"1\";"));
    }
}
