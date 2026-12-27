using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows;
using Perch.Pointer.Core.Teleprompter;
using UglyToad.PdfPig;

namespace Perch.Pointer.Teleprompter;

/// <summary>
/// Imports teleprompter scripts from files (.txt, .md, .docx, .pptx, .odt, .rtf, .html, .pdf) or the clipboard.
/// All file reading runs off the UI thread except clipboard reads.
/// </summary>
internal static class ScriptImporter
{
    public const long MaximumFileBytes = 100L * 1024L * 1024L;
    private const int MaximumPdfBytes = 2 * ScriptLimits.MaximumTextBytes;

    public static (string Title, string Raw) ImportFile(string path)
    {
        if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
            throw new FileNotFoundException("There is no file at that path", path);

        var ext = Path.GetExtension(path);
        var format = ImportFormatDetector.Detect(ext);
        if (format == ImportFormat.Pages) throw new ImportException(ImportErrorKind.Pages);
        if (format == ImportFormat.Rtfd) throw new ImportException(ImportErrorKind.ProtectedOrDamaged);

        FileInfo info;
        try { info = new FileInfo(path); }
        catch { throw new ImportException(ImportErrorKind.ProtectedOrDamaged); }
        if (!info.Exists) throw new FileNotFoundException("There is no file at that path", path);
        if (info.Length == 0) throw new ImportException(ImportErrorKind.Empty);
        if (info.Length > MaximumFileBytes) throw new ImportException(ImportErrorKind.TooLarge);

        var raw = format switch
        {
            ImportFormat.Text => ReadText(path),
            ImportFormat.Docx => ReadDocx(path),
            ImportFormat.Pptx => ReadPptx(path),
            ImportFormat.Odt => ReadOdt(path),
            ImportFormat.Rtf => ReadRtf(path),
            ImportFormat.Pdf => ReadPdf(path),
            ImportFormat.Html => ReadHtml(path),
            _ => ReadText(path),
        };

        if (string.IsNullOrWhiteSpace(raw)) throw new ImportException(ImportErrorKind.Empty);
        if (ScriptLimits.Problem(raw) != null) throw new ImportException(ImportErrorKind.TooLong);
        return (ImportText.TitleFromFilename(Path.GetFileName(path)), raw);
    }

    public static string? ClipboardText()
    {
        string? text;
        try { text = Clipboard.ContainsText() ? Clipboard.GetText() : null; }
        catch { return null; }
        if (string.IsNullOrWhiteSpace(text)) return null;
        if (ScriptLimits.Problem(text) != null) throw new ImportException(ImportErrorKind.TooLong);
        return text;
    }

    private static byte[] ReadBytes(string path)
    {
        try { return File.ReadAllBytes(path); }
        catch { throw new ImportException(ImportErrorKind.ProtectedOrDamaged); }
    }

    private static string ReadText(string path)
    {
        var data = ReadBytes(path);
        if (ImportText.LooksBinary(data)) throw new ImportException(ImportErrorKind.ProtectedOrDamaged);
        return TextExtraction.DecodeText(data) ?? throw new ImportException(ImportErrorKind.Empty);
    }

    private static string ReadDocx(string path)
    {
        try
        {
            using var archive = ZipFile.OpenRead(path);
            var xml = ReadZipEntry(archive, "word/document.xml");
            if (xml == null) throw new ImportException(ImportErrorKind.ProtectedOrDamaged);
            return ImportText.Join(TextExtraction.DocxParagraphs(xml));
        }
        catch (ImportException) { throw; }
        catch { throw new ImportException(ImportErrorKind.ProtectedOrDamaged); }
    }

    private static string ReadOdt(string path)
    {
        try
        {
            using var archive = ZipFile.OpenRead(path);
            var xml = ReadZipEntry(archive, "content.xml");
            if (xml == null) throw new ImportException(ImportErrorKind.ProtectedOrDamaged);
            return ImportText.Join(TextExtraction.OdtParagraphs(xml));
        }
        catch (ImportException) { throw; }
        catch { throw new ImportException(ImportErrorKind.ProtectedOrDamaged); }
    }

    private static string ReadPptx(string path)
    {
        try
        {
            using var archive = ZipFile.OpenRead(path);
            var presentation = ReadZipEntry(archive, "ppt/presentation.xml");
            var rels = ReadZipEntry(archive, "ppt/_rels/presentation.xml.rels");
            if (presentation == null || rels == null) throw new ImportException(ImportErrorKind.ProtectedOrDamaged);

            var notes = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            var slideRels = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            var slideXml = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            foreach (var entry in archive.Entries)
            {
                var name = entry.FullName.Replace('\\', '/');
                if (!ZipPathGuard.IsSafe(name)) continue;
                if (name.StartsWith("ppt/notesSlides/", StringComparison.OrdinalIgnoreCase) && name.EndsWith(".xml", StringComparison.OrdinalIgnoreCase))
                    notes[name] = ReadAll(entry);
                else if (name.StartsWith("ppt/slides/_rels/", StringComparison.OrdinalIgnoreCase) && name.EndsWith(".rels", StringComparison.OrdinalIgnoreCase))
                    slideRels[name] = ReadAll(entry);
                else if (name.StartsWith("ppt/slides/", StringComparison.OrdinalIgnoreCase) && name.EndsWith(".xml", StringComparison.OrdinalIgnoreCase))
                    slideXml[name] = ReadAll(entry);
            }
            var slides = TextExtraction.PptxNotes(presentation, rels, notes, slideRels, slideXml);
            return ImportAssembler.RawFromSlides(slides);
        }
        catch (ImportException) { throw; }
        catch { throw new ImportException(ImportErrorKind.ProtectedOrDamaged); }
    }

    private static string ReadPdf(string path)
    {
        try
        {
            using var doc = PdfDocument.Open(path);
            var pages = new List<string>();
            var bytes = 0;
            foreach (var page in doc.GetPages())
            {
                var text = page.Text ?? "";
                bytes += Encoding.UTF8.GetByteCount(text);
                if (bytes > MaximumPdfBytes) throw new ImportException(ImportErrorKind.TooLong);
                pages.Add(text);
            }
            var paragraphs = ImportText.PdfParagraphs(pages);
            if (paragraphs.Count == 0) throw new ImportException(ImportErrorKind.NoPdfText);
            return ImportText.Join(paragraphs);
        }
        catch (ImportException) { throw; }
        catch { throw new ImportException(ImportErrorKind.ProtectedOrDamaged); }
    }

    private static string ReadHtml(string path)
    {
        var data = ReadBytes(path);
        if (ImportText.LooksBinary(data)) throw new ImportException(ImportErrorKind.ProtectedOrDamaged);
        var page = TextExtraction.DecodeText(data) ?? throw new ImportException(ImportErrorKind.Empty);
        var slides = TextExtraction.DeckNotesList(page);
        if (slides.Count > 0) return ImportAssembler.RawFromSlides(slides);
        if (Encoding.UTF8.GetByteCount(page) > ImportText.MaximumHtmlTextBytes) throw new ImportException(ImportErrorKind.TooLarge);
        return ImportText.StripTags(page);
    }

    private static string ReadRtf(string path)
    {
        // Lightweight thread-safe RTF plain-text extraction so imports never stall or require an STA thread.
        var data = ReadBytes(path);
        var raw = Encoding.Latin1.GetString(data);
        if (!raw.TrimStart().StartsWith(@"{\rtf", StringComparison.OrdinalIgnoreCase))
            throw new ImportException(ImportErrorKind.ProtectedOrDamaged);
        var text = StripRtf(raw);
        return ImportText.Join(ImportText.ParagraphsFromLines(text));
    }

    private static string StripRtf(string rtf)
    {
        var sb = new StringBuilder(rtf.Length / 2);
        var skipDepth = 0;
        var depth = 0;
        var skipGroups = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "fonttbl", "colortbl", "stylesheet", "info", "pict", "object", "header", "footer" };

        for (var i = 0; i < rtf.Length; i++)
        {
            var c = rtf[i];
            if (c == '{')
            {
                depth++;
                if (skipDepth == 0 && i + 2 < rtf.Length && rtf[i + 1] == '\\')
                {
                    var m = Regex.Match(rtf.Substring(i + 1, Math.Min(24, rtf.Length - i - 1)), @"^\\\*?\\?([a-zA-Z]+)");
                    if (m.Success && skipGroups.Contains(m.Groups[1].Value))
                        skipDepth = depth;
                }
                continue;
            }
            if (c == '}')
            {
                if (skipDepth == depth) skipDepth = 0;
                depth = Math.Max(0, depth - 1);
                continue;
            }
            if (skipDepth > 0) continue;
            if (c == '\\')
            {
                if (i + 1 >= rtf.Length) break;
                var next = rtf[i + 1];
                if (next is '\\' or '{' or '}') { sb.Append(next); i++; continue; }
                if (next == '\'')
                {
                    if (i + 3 < rtf.Length && byte.TryParse(rtf.AsSpan(i + 2, 2), System.Globalization.NumberStyles.HexNumber, null, out var b))
                    { sb.Append((char)b); i += 3; }
                    continue;
                }
                var j = i + 1;
                while (j < rtf.Length && char.IsAsciiLetter(rtf[j])) j++;
                var word = rtf.Substring(i + 1, j - i - 1);
                while (j < rtf.Length && (char.IsAsciiDigit(rtf[j]) || rtf[j] == '-')) j++;
                if (j < rtf.Length && rtf[j] == ' ') j++;
                i = j - 1;
                if (word is "par" or "line") sb.Append('\n');
                else if (word == "tab") sb.Append(' ');
                continue;
            }
            if (c is not ('\r' or '\n')) sb.Append(c);
        }
        return sb.ToString();
    }

    private static byte[]? ReadZipEntry(ZipArchive archive, string entryPath)
    {
        if (!ZipPathGuard.IsSafe(entryPath)) return null;
        var entry = archive.Entries.FirstOrDefault(e => string.Equals(e.FullName.Replace('\\', '/'), entryPath, StringComparison.OrdinalIgnoreCase));
        return entry == null ? null : ReadAll(entry);
    }

    private static byte[] ReadAll(ZipArchiveEntry entry)
    {
        using var stream = entry.Open();
        using var ms = new MemoryStream();
        stream.CopyTo(ms);
        return ms.ToArray();
    }
}
