using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// Visible text of an HTML page in one pass over its bytes (a port of HTMLText.swift), so no page, however broken, takes more than linear time.
/// A construct that never closes is plain text. Scripts, styles, the title, comments and declarations are removed; block tags and br end a paragraph.
/// </summary>
internal static class HtmlText
{
    private static readonly HashSet<string> RawText = new() { "script", "style", "title" };
    private static readonly HashSet<string> Blocks = new()
    {
        "p", "div", "br", "hr", "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul", "ol", "tr", "table", "section", "article", "header",
        "footer", "aside", "nav", "blockquote", "pre", "figure", "figcaption", "dd", "dt", "dl", "main",
    };

    /// <summary>Text with a newline where a paragraph ends and entities not yet decoded.</summary>
    public static string Strip(string html) => Strip(Encoding.UTF8.GetBytes(html));

    public static string Strip(byte[] b)
    {
        var failedFrom = new Dictionary<string, int>();
        var output = new List<byte>(b.Length);
        var n = b.Length; var i = 0;
        while (i < n)
        {
            var c = b[i];
            if (c != (byte)'<') { output.Add(c); i++; continue; }
            if (TextExtraction.Matches("<!--", b, i))
            {
                if (Find("-->", i + 4) is { } end) i = end + 3; else { output.Add(c); i++; }
                continue;
            }
            if (i + 1 < n && (b[i + 1] == (byte)'!' || b[i + 1] == (byte)'?'))
            {
                if (Find(">", i + 2) is { } end) i = end + 1; else { output.Add(c); i++; }
                continue;
            }
            var j = i + 1;
            var closing = j < n && b[j] == (byte)'/';
            if (closing) j++;
            var nameStart = j;
            while (j < n && IsNameByte(b[j])) j++;
            if (j <= nameStart || !IsLetter(b[nameStart])) { output.Add(c); i++; continue; }
            var name = Encoding.ASCII.GetString(b, nameStart, j - nameStart).ToLowerInvariant();
            if (Find(">", j) is not { } gt) { output.Add(c); i++; continue; }
            var next = gt + 1;
            if (!closing && RawText.Contains(name) && Find("</" + name, next) is { } close)
                next = Find(">", close + 2 + name.Length) is { } g ? g + 1 : n;
            else if (Blocks.Contains(name)) output.Add((byte)'\n');
            i = next;
        }
        return Encoding.UTF8.GetString(output.ToArray());

        int? Find(string literal, int from)
        {
            if (failedFrom.TryGetValue(literal, out var failed) && from >= failed) return null;
            var found = TextExtraction.Find(literal, b, from);
            if (found == null) failedFrom[literal] = Math.Min(failedFrom.GetValueOrDefault(literal, from), from);
            return found;
        }
    }

    internal static bool IsLetter(byte x) => (x >= 65 && x <= 90) || (x >= 97 && x <= 122);
    internal static bool IsNameByte(byte x) => IsLetter(x) || (x >= 48 && x <= 57) || x == (byte)':' || x == (byte)'-';
}
