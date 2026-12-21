using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

public enum ImportErrorKind
{
    Empty,
    NoPdfText,
    ProtectedOrDamaged,
    TooLarge,
    TooLong,
    Pages,
}

public sealed class ImportException : Exception
{
    public ImportErrorKind Kind { get; }

    public ImportException(ImportErrorKind kind) : base(MessageFor(kind))
    {
        Kind = kind;
    }

    public static string MessageFor(ImportErrorKind kind) => kind switch
    {
        ImportErrorKind.Empty => "That file is empty",
        ImportErrorKind.NoPdfText => "This PDF has no text I can read (scanned pages are not supported)",
        ImportErrorKind.ProtectedOrDamaged => "That file is protected or damaged",
        ImportErrorKind.TooLarge => "That file is too large",
        ImportErrorKind.TooLong => ScriptLimits.TooLongMessage,
        ImportErrorKind.Pages => "Pages files are not supported: export to Word or PDF",
        _ => "That file could not be imported",
    };
}

public enum ImportFormat
{
    Text,
    Docx,
    Rtf,
    Rtfd,
    Odt,
    Pdf,
    Pptx,
    Html,
    Pages,
}

public static class ImportFormatDetector
{
    public static ImportFormat Detect(string? pathExtension)
    {
        var ext = (pathExtension ?? "").Trim().TrimStart('.').ToLowerInvariant();
        return ext switch
        {
            "docx" => ImportFormat.Docx,
            "rtf" => ImportFormat.Rtf,
            "rtfd" => ImportFormat.Rtfd,
            "odt" => ImportFormat.Odt,
            "pdf" => ImportFormat.Pdf,
            "pptx" => ImportFormat.Pptx,
            "html" or "htm" => ImportFormat.Html,
            "pages" => ImportFormat.Pages,
            _ => ImportFormat.Text,
        };
    }
}

public static class ImportText
{
    public const int MaximumHtmlTextBytes = 5 * 1024 * 1024;
    private static readonly char[] LineBreaks = { '\n', '\r', '\u2028', '\u2029' };
    private static readonly char[] PdfEnders = { '.', '!', '?', ':', '\u201D', '"', ')' , ']' };

    public static string Join(IEnumerable<string> paragraphs) =>
        string.Join("\n\n", paragraphs.Select(p => p.Trim()).Where(p => p.Length > 0));

    public static List<string> ParagraphsFromLines(string text) =>
        text.Replace("\uFFFC", "", StringComparison.Ordinal)
            .Split(LineBreaks)
            .Select(line => line.Trim())
            .Where(line => line.Length > 0)
            .ToList();

    public static List<string> PdfParagraphs(IEnumerable<string> pages)
    {
        var result = new List<string>();
        foreach (var page in pages)
        {
            var lines = page.Split(LineBreaks).Select(l => l.Trim()).ToList();
            var longest = lines.Count == 0 ? 0 : lines.Max(l => l.Length);
            var current = new List<string>();
            void Flush()
            {
                var text = string.Join(" ", current).Trim();
                if (text.Length > 0) result.Add(text);
                current.Clear();
            }
            foreach (var line in lines)
            {
                if (line.Length == 0) { Flush(); continue; }
                if (line.StartsWith('[') && line.EndsWith(']'))
                {
                    Flush();
                    current.Add(line);
                    Flush();
                    continue;
                }
                current.Add(line);
                if (PdfEnders.Contains(line[^1]) && line.Length < 0.7 * longest) Flush();
            }
            Flush();
        }
        return result;
    }

    public static string StripTags(string html)
    {
        if (string.IsNullOrEmpty(html)) return "";
        var text = TextExtraction.DecodeEntities(HTMLText.Strip(html));
        var lines = text.Split(new[] { '\n', '\r' })
            .Select(line => string.Join(" ", ScriptStats.SplitWords(line)));
        return Join(lines);
    }

    public static string TitleFromFilename(string name)
    {
        var trimmed = (name ?? "").Trim();
        var baseName = trimmed;
        var dot = trimmed.LastIndexOf('.');
        if (dot >= 0 && dot < trimmed.Length - 1)
        {
            var ext = trimmed[(dot + 1)..];
            if (ext.Length is >= 1 and <= 6 && ext.All(char.IsLetterOrDigit))
                baseName = trimmed[..dot];
        }
        baseName = baseName.Trim();
        return baseName.Length == 0 ? "Untitled script" : baseName;
    }

    public static string TitleFromText(string text)
    {
        foreach (var line in text.Split(new[] { '\n', '\r' }))
        {
            var t = line.Trim().TrimStart('#').Trim();
            if (t.Length == 0) continue;
            if (t.Length > 60) return t[..60].Trim() + "\u2026";
            return t;
        }
        return "Pasted script";
    }

    public static bool LooksBinary(ReadOnlySpan<byte> data)
    {
        var head = data.Length > 8192 ? data[..8192] : data;
        if (head.Length >= 2)
        {
            if ((head[0] == 0xFF && head[1] == 0xFE) || (head[0] == 0xFE && head[1] == 0xFF))
                return false;
        }
        return head.IndexOf((byte)0) >= 0;
    }
}

public static class ZipPathGuard
{
    public static bool IsSafe(string path)
    {
        if (string.IsNullOrEmpty(path) || Encoding.UTF8.GetByteCount(path) > 1024) return false;
        if (path.StartsWith('/') || path.StartsWith('-') || path.Contains("..", StringComparison.Ordinal)) return false;
        foreach (var ch in path)
            if (ch < 0x20 || ch == 0x7F || ch == '\\') return false;
        return true;
    }
}

public static class XmlGuard
{
    public static bool IsSafe(ReadOnlySpan<byte> data)
    {
        if (data.IsEmpty) return true;
        byte[] bytes;
        if (data.IndexOf((byte)0) >= 0)
        {
            var list = new List<byte>(data.Length);
            foreach (var b in data) if (b != 0) list.Add(b);
            bytes = list.ToArray();
        }
        else
        {
            bytes = data.ToArray();
        }
        return !ContainsAsciiIgnoreCase(bytes, "<!doctype") && !ContainsAsciiIgnoreCase(bytes, "<!entity");
    }

    private static bool ContainsAsciiIgnoreCase(byte[] hay, string marker)
    {
        var needle = Encoding.ASCII.GetBytes(marker);
        if (hay.Length < needle.Length) return false;
        var last = hay.Length - needle.Length;
        for (var i = 0; i <= last; i++)
        {
            if (hay[i] != (byte)'<') continue;
            var k = 1;
            while (k < needle.Length)
            {
                var b = hay[i + k];
                if (b is >= 65 and <= 90) b = (byte)(b + 32);
                if (b != needle[k]) break;
                k++;
            }
            if (k == needle.Length) return true;
        }
        return false;
    }
}
