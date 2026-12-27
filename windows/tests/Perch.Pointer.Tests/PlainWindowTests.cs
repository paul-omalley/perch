using System.Runtime.CompilerServices;
using System.Text.RegularExpressions;
using Xunit;

namespace Perch.Pointer.Tests;

public class PlainWindowTests
{
    // The theme's implicit style for Window sets AllowsTransparency as the window is shown, which WPF refuses with an exception.
    // A plain "new Window" must therefore set AllowsTransparency itself or turn the style off.
    [Fact]
    public void EveryPlainWindowGuardsAgainstTheThemeStyle() => Check();

    private static void Check([CallerFilePath] string here = "")
    {
        var src = Path.GetFullPath(Path.Combine(Path.GetDirectoryName(here)!, "..", "..", "src"));
        var bad = new List<string>();
        foreach (var file in Directory.EnumerateFiles(src, "*.cs", SearchOption.AllDirectories))
        {
            if (file.Contains($"{Path.DirectorySeparatorChar}obj{Path.DirectorySeparatorChar}")) continue;
            var text = File.ReadAllText(file);
            foreach (Match m in Regex.Matches(text, @"new Window\b(?!\(\))"))
            {
                var block = text.Substring(m.Index, Math.Min(600, text.Length - m.Index));
                var end = block.IndexOf("};", StringComparison.Ordinal);
                if (end >= 0) block = block[..end];
                if (!block.Contains("AllowsTransparency = ") && !block.Contains("Style = null")) bad.Add(Path.GetFileName(file));
            }
        }
        Assert.Empty(bad);
    }
}
