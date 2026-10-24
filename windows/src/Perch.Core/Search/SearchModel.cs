using System.Globalization;
using System.Text;

namespace Perch.Core.Search;

// Search (Ctrl+K): the model, the matching and the ranking. A port of the Mac's Search.swift: the same rules, the same weights, so the same
// words find the same things on both. The list of things that can be found is built by the app from SearchCatalog (Perch.Pointer.Core) and from
// what exists right now (workspaces, devices, the automation commands). Nothing here touches the system, so the matching is tested.

public enum SearchDestinationKind { Home, Hub, Page, Device, Command }

/// <summary>
/// Where choosing a result goes. Plain strings, so the destinations mean the same on every platform and the UI maps them to its own pages
/// (see <c>SearchCatalog.WindowsPageIds</c>).
/// </summary>
public sealed class SearchDestination : IEquatable<SearchDestination>
{
    public SearchDestinationKind Kind { get; }
    /// <summary>The hub (<c>presenting</c>, <c>shared</c> or <c>devices</c>), the page name, the device kind or the command id, by <see cref="Kind"/>.</summary>
    public string? Name { get; }
    /// <summary>For a device: one of its pages (a <c>DevicePage</c> name), or null.</summary>
    public string? DevicePage { get; }
    /// <summary>For a command: its arguments.</summary>
    public IReadOnlyDictionary<string, string> Args { get; }

    private SearchDestination(SearchDestinationKind kind, string? name, string? devicePage, IReadOnlyDictionary<string, string>? args)
    {
        Kind = kind; Name = name; DevicePage = devicePage; Args = args ?? new Dictionary<string, string>();
    }

    public static readonly SearchDestination Home = new(SearchDestinationKind.Home, null, null, null);
    /// <summary>One of the three hubs: <c>presenting</c>, <c>shared</c> or <c>devices</c>.</summary>
    public static SearchDestination Hub(string name) => new(SearchDestinationKind.Hub, name, null, null);
    /// <summary>
    /// A page of Perch's own, by name: <c>effects</c>, <c>pointer</c>, <c>wheel</c>, <c>macros</c>, <c>backup</c>, <c>keystrokes</c>, <c>automation</c>,
    /// <c>keyTester</c>, <c>typingTest</c>, <c>perchSettings</c>, or a Presenting page: <c>keepAwake</c>, <c>desktop</c>, <c>mirror</c>,
    /// <c>pointerTools</c>, <c>alwaysOnTop</c>, <c>workspaces</c>, <c>zoomDraw</c>.
    /// </summary>
    public static SearchDestination Page(string name) => new(SearchDestinationKind.Page, name, null, null);
    /// <summary>A device (its kind) and, optionally, one of its pages.</summary>
    public static SearchDestination Device(string kind, string? page = null) => new(SearchDestinationKind.Device, kind, page, null);
    /// <summary>Something to run now, through automation: a command id and its arguments.</summary>
    public static SearchDestination Command(string id, IReadOnlyDictionary<string, string>? args = null) => new(SearchDestinationKind.Command, id, null, args);

    public bool Equals(SearchDestination? o) =>
        o != null && Kind == o.Kind && Name == o.Name && DevicePage == o.DevicePage && Args.Count == o.Args.Count
        && Args.All(kv => o.Args.TryGetValue(kv.Key, out var v) && v == kv.Value);
    public override bool Equals(object? obj) => Equals(obj as SearchDestination);
    public override int GetHashCode() => HashCode.Combine(Kind, Name, DevicePage, Args.Count);
    public override string ToString() => $"{Kind}:{Name}{(DevicePage != null ? "/" + DevicePage : "")}";
}

public enum SearchEntryKind { Page, Setting, Command, Workspace, Device }

/// <summary>One thing that can be found.</summary>
public sealed record SearchEntry
{
    public SearchEntry(string id, string title, IReadOnlyList<string>? keywords = null, IReadOnlyList<string>? breadcrumb = null,
                       SearchDestination? destination = null, string? anchor = null, SearchEntryKind kind = SearchEntryKind.Setting,
                       string symbol = "gearshape", string? detail = null)
    {
        Id = id; Title = title; Keywords = keywords ?? Array.Empty<string>(); Breadcrumb = breadcrumb ?? Array.Empty<string>();
        Destination = destination ?? SearchDestination.Home; Anchor = anchor; Kind = kind; Symbol = symbol; Detail = detail;
    }

    public string Id { get; init; }
    public string Title { get; init; }
    /// <summary>Other words that should find it (synonyms, old names, what it does).</summary>
    public IReadOnlyList<string> Keywords { get; init; }
    /// <summary>Where it lives, outermost first: <c>["Presenting", "Pointer tools"]</c>. Shown in grey as "in Presenting, Pointer tools".</summary>
    public IReadOnlyList<string> Breadcrumb { get; init; }
    public SearchDestination Destination { get; init; }
    /// <summary>The row to scroll to and light up on the page, for a setting.</summary>
    public string? Anchor { get; init; }
    public SearchEntryKind Kind { get; init; }
    /// <summary>An icon name as the Mac spells it (an SF Symbol); <see cref="Perch.Core.Design.PerchSymbols.Fluent"/> gives the Windows one.</summary>
    public string Symbol { get; init; }
    /// <summary>A line to show in grey when there is no breadcrumb (what a command does).</summary>
    public string? Detail { get; init; }

    /// <summary>"Presenting > Pointer tools".</summary>
    public string BreadcrumbText => string.Join(" \u203A ", Breadcrumb);
}

/// <summary>A range of characters in a title (start included, end not).</summary>
public readonly record struct TextRange(int Start, int End)
{
    public int Length => End - Start;
}

/// <summary>A match, with how well it matched and where in the title, so the view can set the matched letters in bold.</summary>
public sealed record SearchResult(SearchEntry Entry, double Score, IReadOnlyList<TextRange> TitleHighlights)
{
    public string Id => Entry.Id;
}

// ---- Words

public static class SearchText
{
    /// <summary>
    /// Lower case, accents folded away, apostrophes dropped, anything else that is not a letter or digit a space, spaces collapsed.
    /// Wide letters become plain ones (so full-width Latin text matches).
    /// </summary>
    public static string Normalise(string text)
    {
        var folded = Fold(text);
        var output = new StringBuilder();
        var lastSpace = true;
        foreach (var ch in folded)
        {
            if (ch == '\'' || ch == '\u2019') continue;
            if (char.IsLetter(ch) || char.IsNumber(ch)) { output.Append(ch); lastSpace = false; }
            else if (!lastSpace) { output.Append(' '); lastSpace = true; }
        }
        if (output.Length > 0 && output[^1] == ' ') output.Length--;
        return output.ToString();
    }

    /// <summary>Lower case, with accents and width differences folded away (the same letters, plainly).</summary>
    internal static string Fold(string text)
    {
        var sb = new StringBuilder(text.Length);
        foreach (var piece in FoldEach(text)) sb.Append(piece.Folded);
        return sb.ToString();
    }

    /// <summary>Each character of <paramref name="text"/> folded, with where it came from, so a match in the folded text maps back to the original.</summary>
    internal static IEnumerable<(char Folded, int Index)> FoldEach(string text)
    {
        for (var i = 0; i < text.Length; i++)
        {
            var c = text[i];
            string decomposed;
            try { decomposed = c.ToString().Normalize(NormalizationForm.FormKD); }
            catch (Exception e) when (e is ArgumentException or PlatformNotSupportedException) { decomposed = c.ToString(); }
            foreach (var d in decomposed)
            {
                if (CharUnicodeInfo.GetUnicodeCategory(d) == UnicodeCategory.NonSpacingMark) continue;
                yield return (char.ToLowerInvariant(d), i);
            }
        }
    }

    public static List<string> Words(string text)
    {
        var n = Normalise(text);
        return n.Length == 0 ? new List<string>() : n.Split(' ', StringSplitOptions.RemoveEmptyEntries).ToList();
    }

    /// <summary>The fewest single-letter changes (add, drop, change, swap two neighbours) that turn <paramref name="a"/> into <paramref name="b"/>.</summary>
    public static int EditDistance(string a, string b)
    {
        if (a.Length == 0) return b.Length;
        if (b.Length == 0) return a.Length;
        var d = new int[a.Length + 1, b.Length + 1];
        for (var i = 0; i <= a.Length; i++) d[i, 0] = i;
        for (var j = 0; j <= b.Length; j++) d[0, j] = j;
        for (var i = 1; i <= a.Length; i++)
        {
            for (var j = 1; j <= b.Length; j++)
            {
                var cost = a[i - 1] == b[j - 1] ? 0 : 1;
                d[i, j] = Math.Min(Math.Min(d[i - 1, j] + 1, d[i, j - 1] + 1), d[i - 1, j - 1] + cost);
                if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) d[i, j] = Math.Min(d[i, j], d[i - 2, j - 2] + 1);
            }
        }
        return d[a.Length, b.Length];
    }

    /// <summary>Whether the letters of <paramref name="small"/> appear in <paramref name="big"/> in order ("ptrspd" in "pointer speed").</summary>
    internal static bool IsSubsequence(string small, string big)
    {
        var at = 0;
        foreach (var ch in small)
        {
            var found = false;
            while (at < big.Length) { if (big[at++] == ch) { found = true; break; } }
            if (!found) return false;
        }
        return true;
    }
}
