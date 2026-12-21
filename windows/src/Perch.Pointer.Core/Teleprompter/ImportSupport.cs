using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

// Pure helpers behind the teleprompter's file import (a port of ImportSupport.swift). The readers themselves (zip, PDF, RTF) live in the app.

public enum ImportError { Empty, NoPdfText, ProtectedOrDamaged, TooLarge, TooLong, Pages, Missing }

public sealed class ImportException : Exception
{
    public ImportError Kind { get; }
    public ImportException(ImportError kind) : base(MessageFor(kind)) => Kind = kind;

    /// <summary>The messages shown as they are.</summary>
    public static string MessageFor(ImportError e) => e switch
    {
        ImportError.Empty => "That file is empty",
        ImportError.NoPdfText => "This PDF has no text I can read (scanned pages are not supported)",
        ImportError.ProtectedOrDamaged => "That file is protected or damaged",
        ImportError.TooLarge => "That file is too large",
        ImportError.TooLong => ScriptLimits.TooLongMessage,
        ImportError.Pages => "Pages files are not supported: export to Word or PDF",
        _ => "There is no file at that path",
    };
}

/// <summary>The file kinds the importer knows, chosen by the extension. Anything unknown is tried as text.</summary>
public enum ImportFormat { Text, Docx, Rtf, Rtfd, Odt, Pdf, Pptx, Html, Pages }

public static class ImportFormats
{
    public static ImportFormat Detect(string extension) => extension.Trim().TrimStart('.').ToLowerInvariant() switch
    {
        "docx" => ImportFormat.Docx, "rtf" => ImportFormat.Rtf, "rtfd" => ImportFormat.Rtfd, "odt" => ImportFormat.Odt, "pdf" => ImportFormat.Pdf,
        "pptx" => ImportFormat.Pptx, "html" or "htm" => ImportFormat.Html, "pages" => ImportFormat.Pages, _ => ImportFormat.Text,
    };

    /// <summary>The Open dialog's filter.</summary>
    public const string DialogFilter = "Scripts|*.txt;*.md;*.markdown;*.docx;*.rtf;*.odt;*.pdf;*.pptx;*.html;*.htm|All files|*.*";
}

public static class ImportText
{
    private static readonly char[] LineBreaks = { '\n', '\r', '\u2028', '\u2029' };

    /// <summary>Paragraphs joined with a blank line, each trimmed, empty ones dropped.</summary>
    public static string Join(IEnumerable<string> paragraphs) => string.Join("\n\n", paragraphs.Select(p => p.Trim()).Where(p => p.Length > 0));

    /// <summary>One paragraph per line (any newline kind); object-replacement characters and blank lines dropped.</summary>
    public static List<string> ParagraphsFromLines(string text) =>
        text.Replace("\uFFFC", "").Split(LineBreaks).Select(l => l.Trim()).Where(l => l.Length > 0).ToList();

    /// <summary>
    /// Paragraphs from the text of each PDF page: wrapped lines joined with a space; a paragraph ends at a blank line, or after a line that ends like
    /// a sentence and is clearly shorter than the page's longest line. A line that is only a bracketed direction is its own paragraph. Each page starts a new one.
    /// </summary>
    public static List<string> PdfParagraphs(IEnumerable<string> pages)
    {
        var result = new List<string>();
        const string enders = ".!?:\u201D\")]";
        foreach (var page in pages)
        {
            var lines = page.Split(LineBreaks).Select(l => l.Trim(' ', '\t')).ToList();
            var longest = lines.Count == 0 ? 0 : lines.Max(l => new StringInfoLength(l).Length);
            var current = new List<string>();
            void Flush() { var t = string.Join(" ", current).Trim(); if (t.Length > 0) result.Add(t); current.Clear(); }
            foreach (var line in lines)
            {
                if (line.Length == 0) { Flush(); continue; }
                if (line.StartsWith('[') && line.EndsWith(']')) { Flush(); current.Add(line); Flush(); continue; }
                current.Add(line);
                if (enders.Contains(line[^1]) && new StringInfoLength(line).Length < 0.7 * longest) Flush();
            }
            Flush();
        }
        return result;
    }

    private readonly record struct StringInfoLength(string S)
    {
        public int Length => new System.Globalization.StringInfo(S).LengthInTextElements;
    }

    /// <summary>The most HTML text the tag-stripping path will take.</summary>
    public const int MaximumHtmlTextBytes = 5 * 1024 * 1024;

    /// <summary>Visible text of an HTML page that is not a deck. Entities decoded last; each line whitespace-collapsed; lines joined with a blank line.</summary>
    public static string StripTags(string html)
    {
        if (html.Length == 0) return "";
        var text = TextExtraction.DecodeEntities(HtmlText.Strip(html));
        return Join(text.Split('\n', '\r').Select(l => string.Join(" ", ScriptStats.Words(l))));
    }

    /// <summary>A script title from a file name: the extension (up to six letters or digits) is dropped.</summary>
    public static string TitleFromFilename(string name)
    {
        var trimmed = name.Trim(); var b = trimmed;
        var dot = trimmed.LastIndexOf('.');
        if (dot >= 0)
        {
            var ext = trimmed[(dot + 1)..];
            if (ext.Length is >= 1 and <= 6 && ext.All(char.IsLetterOrDigit)) b = trimmed[..dot];
        }
        b = b.Trim();
        return b.Length == 0 ? "Untitled script" : b;
    }

    /// <summary>A title for pasted text: its first line with any leading # marks removed, cut to 60 characters.</summary>
    public static string TitleFromText(string text)
    {
        foreach (var line in text.Split('\n', '\r'))
        {
            var t = line.Trim(' ', '\t').TrimStart('#').Trim(' ', '\t');
            if (t.Length == 0) continue;
            var info = new System.Globalization.StringInfo(t);
            if (info.LengthInTextElements > 60) return info.SubstringByTextElements(0, 60).Trim(' ', '\t') + "\u2026";
            return t;
        }
        return "Pasted script";
    }

    /// <summary>True when the first 8 KB holds a NUL byte (UTF-16 with a byte order mark is the exception).</summary>
    public static bool LooksBinary(byte[] data)
    {
        var n = Math.Min(data.Length, 8192);
        if (n >= 2 && ((data[0] == 0xFF && data[1] == 0xFE) || (data[0] == 0xFE && data[1] == 0xFF))) return false;
        for (var i = 0; i < n; i++) if (data[i] == 0) return true;
        return false;
    }
}

/// <summary>Rules for zip entry names: relative, no leading dash, no "..", no backslash, no control characters.</summary>
public static class ZipPathGuard
{
    public static bool IsSafe(string path)
    {
        if (path.Length == 0 || Encoding.UTF8.GetByteCount(path) > 1024 || path.StartsWith('/') || path.StartsWith('-') || path.Contains("..")) return false;
        return !path.Any(c => c < 0x20 || c == 0x7F || c == '\\');
    }
}

/// <summary>XML from a file Paul did not write is never parsed if it declares a document type or an entity. Real Office parts never have either.</summary>
public static class XmlGuard
{
    public static bool IsSafe(byte[] data)
    {
        if (data.Length == 0) return true;
        var bytes = data.Contains((byte)0) ? data.Where(b => b != 0).ToArray() : data;
        return !Contains("<!doctype", bytes) && !Contains("<!entity", bytes);
    }

    private static bool Contains(string marker, byte[] hay)
    {
        var n = marker.Length;
        for (var i = 0; i + n <= hay.Length; i++)
        {
            if (hay[i] != (byte)'<') continue;
            var k = 1;
            while (k < n) { var b = hay[i + k]; if (b >= 65 && b <= 90) b += 32; if (b != (byte)marker[k]) break; k++; }
            if (k == n) return true;
        }
        return false;
    }
}

/// <summary>The one cap on a script's text, for every way in.</summary>
public static class ScriptLimits
{
    /// <summary>The most text a script may have, in bytes of UTF-8 (about 170,000 words).</summary>
    public const int MaximumTextBytes = 1_000_000;
    public const string TooLongMessage = "That script is too long to load (the limit is 1 MB of text)";

    public static string? Problem(string text) => Encoding.UTF8.GetByteCount(text) > MaximumTextBytes ? TooLongMessage : null;
}
