using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>Visible text of an HTML page in one linear pass over UTF-8 bytes.</summary>
internal static class HTMLText
{
    private static readonly HashSet<string> RawText = new(StringComparer.Ordinal) { "script", "style", "title" };
    private static readonly HashSet<string> Blocks = new(StringComparer.Ordinal)
    {
        "p", "div", "br", "hr", "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul", "ol", "tr", "table", "section", "article", "header",
        "footer", "aside", "nav", "blockquote", "pre", "figure", "figcaption", "dd", "dt", "dl", "main",
    };

    public static string Strip(string html)
    {
        var scanner = new Scanner(Encoding.UTF8.GetBytes(html));
        return scanner.Run();
    }

    private struct Scanner
    {
        private readonly byte[] b;
        private readonly List<byte> outBytes;
        private readonly Dictionary<string, int> failedFrom;

        public Scanner(byte[] bytes)
        {
            b = bytes;
            outBytes = new List<byte>(bytes.Length);
            failedFrom = new Dictionary<string, int>(StringComparer.Ordinal);
        }

        public string Run()
        {
            var n = b.Length;
            var i = 0;
            while (i < n)
            {
                var c = b[i];
                if (c != (byte)'<') { outBytes.Add(c); i++; continue; }

                if (Matches("<!--", i))
                {
                    if (Find("-->", i + 4) is { } end) i = end + 3;
                    else { outBytes.Add(c); i++; }
                    continue;
                }
                if (i + 1 < n && (b[i + 1] == (byte)'!' || b[i + 1] == (byte)'?'))
                {
                    if (Find(">", i + 2) is { } end) i = end + 1;
                    else { outBytes.Add(c); i++; }
                    continue;
                }

                var j = i + 1;
                var closing = j < n && b[j] == (byte)'/';
                if (closing) j++;
                var nameStart = j;
                while (j < n && IsNameByte(b[j])) j++;
                if (j <= nameStart || !IsLetter(b[nameStart])) { outBytes.Add(c); i++; continue; }

                var nameBytes = new byte[j - nameStart];
                for (var k = 0; k < nameBytes.Length; k++) nameBytes[k] = Lower(b[nameStart + k]);
                var name = Encoding.UTF8.GetString(nameBytes);

                if (Find(">", j) is not { } gt) { outBytes.Add(c); i++; continue; }
                var next = gt + 1;
                if (!closing && RawText.Contains(name) && Find("</" + name, next) is { } close)
                {
                    next = Find(">", close + 2 + name.Length) is { } closeGt ? closeGt + 1 : n;
                }
                else if (Blocks.Contains(name))
                {
                    outBytes.Add((byte)'\n');
                }
                i = next;
            }
            return Encoding.UTF8.GetString(outBytes.ToArray());
        }

        private static byte Lower(byte x) => x is >= 65 and <= 90 ? (byte)(x + 32) : x;
        private static bool IsLetter(byte x) => x is (>= 65 and <= 90) or (>= 97 and <= 122);
        private static bool IsNameByte(byte x) => IsLetter(x) || x is >= 48 and <= 57 || x == (byte)':' || x == (byte)'-';

        private bool Matches(string literal, int i)
        {
            var lit = Encoding.UTF8.GetBytes(literal);
            if (i + lit.Length > b.Length) return false;
            for (var k = 0; k < lit.Length; k++)
                if (Lower(b[i + k]) != Lower(lit[k])) return false;
            return true;
        }

        private int? Find(string literal, int from)
        {
            if (failedFrom.TryGetValue(literal, out var failed) && from >= failed) return null;
            var lit = Encoding.UTF8.GetBytes(literal);
            var first = Lower(lit[0]);
            var i = from;
            while (i + lit.Length <= b.Length)
            {
                if (Lower(b[i]) == first)
                {
                    var k = 1;
                    while (k < lit.Length && Lower(b[i + k]) == Lower(lit[k])) k++;
                    if (k == lit.Length) return i;
                }
                i++;
            }
            failedFrom[literal] = Math.Min(failedFrom.TryGetValue(literal, out var prev) ? prev : from, from);
            return null;
        }
    }
}
