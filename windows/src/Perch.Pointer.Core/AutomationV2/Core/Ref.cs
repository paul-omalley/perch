using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>How a reference was resolved (<c>meta.matched</c>).</summary>
public enum Matched { Id, Name, Prefix, Contains }

public readonly record struct RefMatch<T>(T Item, Matched How)
{
    public string HowName => How switch { Matched.Id => "id", Matched.Name => "name", Matched.Prefix => "prefix", _ => "contains" };
}

/// <summary>
/// The one lookup rule (contract section 5.2): exact id, then exact name, then a unique name prefix, and with <c>fuzzy</c> a unique "contains".
/// All comparisons ignore case (Unicode simple case folding through the ordinal comparer, no accent folding) and trim the text. One match ends the search;
/// more than one is <c>ambiguous</c> with up to 10 candidates; none is <c>not-found</c>. <c>exact</c> stops after the exact name step.
/// </summary>
public static class Ref
{
    public const int MaxCandidates = 10;

    public static RefMatch<T> Resolve<T>(IEnumerable<T> items, string? text, string kind, Func<T, string> id, Func<T, string?> name, bool fuzzy = false, bool exact = false)
    {
        var wanted = (text ?? "").Trim();
        if (wanted.Length == 0) throw Failure.Invalid($"The {kind} name or id is empty.", "empty-ref", member: kind).Throw();
        var all = items.ToList();

        var byId = all.Where(i => string.Equals(id(i), wanted, StringComparison.OrdinalIgnoreCase)).ToList();
        if (byId.Count == 1) return new(byId[0], Matched.Id);
        if (byId.Count > 1) throw Ambiguous(all, byId, wanted, kind, id, name).Throw();

        var byName = all.Where(i => name(i) is { } n && string.Equals(n.Trim(), wanted, StringComparison.OrdinalIgnoreCase)).ToList();
        if (byName.Count == 1) return new(byName[0], Matched.Name);
        if (byName.Count > 1) throw Ambiguous(all, byName, wanted, kind, id, name).Throw();
        if (exact) throw Failure.NotFound(kind, wanted).Throw();

        var byPrefix = all.Where(i => name(i) is { } n && n.Trim().StartsWith(wanted, StringComparison.OrdinalIgnoreCase)).ToList();
        if (byPrefix.Count == 1) return new(byPrefix[0], Matched.Prefix);
        if (byPrefix.Count > 1) throw Ambiguous(all, byPrefix, wanted, kind, id, name).Throw();

        if (fuzzy)
        {
            var contains = all.Where(i => name(i) is { } n && n.IndexOf(wanted, StringComparison.OrdinalIgnoreCase) >= 0).ToList();
            if (contains.Count == 1) return new(contains[0], Matched.Contains);
            if (contains.Count > 1) throw Ambiguous(all, contains, wanted, kind, id, name).Throw();
        }
        throw Failure.NotFound(kind, wanted, hint: fuzzy ? null : "Use the id, or the start of the name (--fuzzy matches any part of it).").Throw();
    }

    private static Failure Ambiguous<T>(List<T> all, List<T> matches, string wanted, string kind, Func<T, string> id, Func<T, string?> name)
    {
        // the contract's list order: by name (case-insensitive ordinal), then id
        var ordered = matches.OrderBy(m => name(m) ?? "", StringComparer.OrdinalIgnoreCase).ThenBy(m => id(m), StringComparer.OrdinalIgnoreCase).ToList();
        var candidates = new JsonArray(ordered.Take(MaxCandidates).Select(m => (JsonNode?)new JsonObject { ["id"] = id(m), ["name"] = name(m) }).ToArray());
        return new Failure(ErrorCode.Ambiguous, $"More than one {kind} matches \"{wanted}\".",
            new JsonObject { ["kind"] = kind, ["ref"] = wanted, ["candidates"] = candidates }, "Use the id, or more of the name.");
    }
}
