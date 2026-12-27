using System.Text;
using Perch.Pointer.Core.Teleprompter;
using Xunit;

namespace Perch.Pointer.Tests;

public class HiddenSlideTests
{
    private static byte[] B(string s) => Encoding.UTF8.GetBytes(s);

    [Fact]
    public void HiddenSlidesAreNotCounted()
    {
        const string ns = "xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\"";
        var presentation = B($"<p:presentation {ns}><p:sldIdLst><p:sldId id=\"256\" r:id=\"r1\"/><p:sldId id=\"257\" r:id=\"r2\"/><p:sldId id=\"258\" r:id=\"r3\"/></p:sldIdLst></p:presentation>");
        static string Rels(string body) => $"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">{body}</Relationships>";
        var rels = B(Rels(string.Concat(Enumerable.Range(1, 3).Select(i => $"<Relationship Id=\"r{i}\" Type=\"x/slide\" Target=\"slides/slide{i}.xml\"/>"))));
        var notes = new Dictionary<string, byte[]>();
        var slideRels = new Dictionary<string, byte[]>();
        var slides = new Dictionary<string, byte[]>();
        for (var i = 1; i <= 3; i++)
        {
            slides[$"ppt/slides/slide{i}.xml"] = B($"<p:sld {ns}{(i == 2 ? " show=\"0\"" : "")}/>");
            slideRels[$"ppt/slides/_rels/slide{i}.xml.rels"] = B(Rels($"<Relationship Id=\"n\" Type=\"x/notesSlide\" Target=\"../notesSlides/notesSlide{i}.xml\"/>"));
            notes[$"ppt/notesSlides/notesSlide{i}.xml"] = B($"<p:notes {ns}><p:cSld><p:spTree><p:sp><p:nvSpPr><p:nvPr><p:ph type=\"body\"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Note {i}</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:notes>");
        }

        var result = TextExtraction.PptxNotes(presentation, rels, notes, slideRels, slides);

        Assert.Equal(new[] { (1, "Note 1"), (0, "Note 3") }.Length + 1, result.Count);
        Assert.Equal(new[] { 1, 0, 2 }, result.Select(r => r.Slide));
        Assert.StartsWith("# Slide 1", ImportAssembler.RawFromSlides(result));
        Assert.Contains("# Hidden slide\n\nNote 2", ImportAssembler.RawFromSlides(result));
    }
}
