using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Workspace export and import (contract section 10). The file is perch.export kind workspaces; items are the stored workspace JSON. Export leaves window title rules out unless asked.
// Import reads each item tolerantly, says what it repaired, and applies a conflict policy (skip, replace, rename) by workspace id. A dry run is the same plan without the apply.
// Mirrors WorkspaceImportExport.swift.

public static class WorkspaceImportExport
{
    public static JsonObject ExportFile(IEnumerable<Workspace> list, bool includeSensitive, string appVersion, string platform, string exportedAt)
    {
        var items = new JsonArray();
        var sensitive = false;
        foreach (var w in list)
        {
            var (json, s) = WorkspaceApi.ExportItem(w, includeSensitive);
            items.Add(json);
            sensitive = sensitive || s;
        }
        return new JsonObject
        {
            ["format"] = "perch.export", ["version"] = 1, ["kind"] = "workspaces", ["exportedAt"] = exportedAt,
            ["source"] = new JsonObject { ["app"] = "Perch", ["version"] = appVersion, ["platform"] = platform, ["apiVersion"] = V2Options.ApiVersion },
            ["redacted"] = !includeSensitive, ["containsSensitive"] = includeSensitive && sensitive, ["items"] = items,
        };
    }

    public sealed class Entry
    {
        public string Id { get; init; } = "";
        public string Name { get; init; } = "";
        /// <summary>create, skip, replace or rename.</summary>
        public string Action { get; set; } = "create";
        public string? NewName { get; set; }
        public List<string> Repaired { get; init; } = new();
        public List<string> Problems { get; init; } = new();
        public bool NoTargetHere { get; init; }
        public bool Invalid { get; init; }

        public JsonObject ToJson()
        {
            var o = new JsonObject
            {
                ["item"] = new JsonObject { ["id"] = Id, ["name"] = Name }, ["action"] = Action, ["repaired"] = J.Strings(Repaired), ["problems"] = J.Strings(Problems), ["noTargetHere"] = NoTargetHere,
            };
            if (NewName != null) o["newName"] = NewName;
            return o;
        }
    }

    public sealed class ImportPlan
    {
        public required List<Entry> Entries { get; init; }
        /// <summary>The whole list after the import (what apply would store), in order.</summary>
        public required List<Workspace> Result { get; init; }
        /// <summary>The names of the existing workspaces a replace overwrites.</summary>
        public required List<string> Replaced { get; init; }
        public bool Changes { get; init; }

        public JsonObject Summary()
        {
            int N(Func<Entry, bool> f) => Entries.Count(f);
            return new JsonObject
            {
                ["create"] = N(e => !e.Invalid && e.Action == "create"), ["skip"] = N(e => !e.Invalid && e.Action == "skip"), ["replace"] = N(e => e.Action == "replace"),
                ["rename"] = N(e => e.Action == "rename"), ["invalid"] = N(e => e.Invalid),
            };
        }

        public JsonObject ToJson() => new() { ["plan"] = new JsonArray(Entries.Select(e => (JsonNode?)e.ToJson()).ToArray()), ["summary"] = Summary() };
    }

    /// <summary>
    /// Read and plan an import. A file that is not a workspaces export, or holds redacted items without allowRedacted, is validation-failed; an item that is not an object is reported and
    /// the others still import. Throws the failure.
    /// </summary>
    public static ImportPlan Plan(JsonNode? file, IReadOnlyList<Workspace> existing, string onConflict, bool allowRedacted, Func<string> makeId, string now)
    {
        var problems = new List<JsonObject>();
        if (file is not JsonObject f)
            throw Failure.Validation("The file is not a Perch export.", Failure.Problem("file", "not-an-export", "The file must be an object with format perch.export.")).Throw();
        if (J.Str(J.Get(f, "format")) != "perch.export") problems.Add(Failure.Problem("file.format", "wrong-format", "format must be perch.export."));
        if (J.Int(J.Get(f, "version")) != 1) problems.Add(Failure.Problem("file.version", "wrong-version", "This Perch reads version 1 export files."));
        if (J.Str(J.Get(f, "kind")) != "workspaces") problems.Add(Failure.Problem("file.kind", "wrong-kind", $"This is not a workspaces export (kind is {J.Str(J.Get(f, "kind")) ?? "missing"})."));
        if (J.Arr(J.Get(f, "items")) is not { } rawItems)
        {
            problems.Add(Failure.Problem("file.items", "missing", "The file has no items list."));
            throw Failure.Validation("The file is not a workspaces export.", problems.ToArray()).Throw();
        }
        if (problems.Count > 0) throw Failure.Validation("The file is not a workspaces export.", problems.ToArray()).Throw();
        if (!allowRedacted)
        {
            for (var i = 0; i < rawItems.Count; i++)
                if (WorkspaceApi.RedactedItems(rawItems[i]).Count > 0)
                    problems.Add(Failure.Problem($"file.items[{i + 1}]", "redacted", $"Workspace {i + 1} has fields that were left out when it was exported."));
            if (problems.Count > 0)
                throw (Failure.Validation("The file has fields that were left out when it was exported.", problems.ToArray())
                    with { Hint = "Import with allowRedacted (--allow-redacted) to bring those in empty, or export again with --include-sensitive." }).Throw();
        }

        var working = WorkspaceApi.Copy(existing);
        var entries = new List<Entry>();
        var replaced = new List<string>();
        var changes = false;
        for (var i = 0; i < rawItems.Count; i++)
        {
            var n = i + 1;
            JsonNode? source = rawItems[i];
            var redactedIn = new Dictionary<string, HashSet<string>>();             // item id to the fields that were left out
            if (source is JsonObject so)
            {
                so = (JsonObject)so.DeepClone();
                if (J.Arr(J.Get(so, "items")) is { } items)
                    foreach (var e in items)
                    {
                        if (e is not JsonObject io) continue;
                        if (J.Arr(J.Get(io, "_redacted")) is { Count: > 0 } r && J.Str(J.Get(io, "id")) is { } id)
                            redactedIn[id.ToLowerInvariant()] = r.Select(x => J.Str(x)).Where(x => x != null).Select(x => x!).ToHashSet();
                        io.Remove("_redacted");
                    }
                source = so;
            }
            var norm = WorkspaceNormaliser.Normalise(source, makeId);
            var w = norm == null ? null : WorkspaceNormaliser.Decode(norm.Json);
            if (norm == null || w == null)
            {
                entries.Add(new Entry { Id = "", Name = "", Action = "skip", Problems = { $"workspace {n} is not an object" }, Invalid = true });
                continue;
            }
            var clash = working.FindIndex(x => string.Equals(x.Id, w.Id, StringComparison.OrdinalIgnoreCase));
            var entry = new Entry
            {
                Id = w.Id, Name = w.Name, Action = "create", Repaired = norm.Repaired, Problems = norm.Problems,
                NoTargetHere = w.Items.Count > 0 && !WorkspaceApi.RunnableHere(w),
            };
            if (clash >= 0)
            {
                switch (onConflict)
                {
                    case "replace":
                    {
                        // A field that was left out never overwrites what is there.
                        var current = working[clash];
                        foreach (var item in w.Items)
                            if (redactedIn.TryGetValue((item.Id ?? "").ToLowerInvariant(), out var fields) && fields.Contains("titleContains")
                                && current.Items.FirstOrDefault(x => string.Equals(x.Id, item.Id, StringComparison.OrdinalIgnoreCase)) is { } was)
                                item.TitleContains = was.TitleContains;
                        entry.Action = "replace";
                        replaced.Add(current.Name);
                        working[clash] = w;
                        changes = true;
                        break;
                    }
                    case "rename":
                    {
                        var fresh = WorkspaceEdit.UniqueName(w.Name, working.Select(x => x.Name));
                        entry.Action = "rename"; entry.NewName = fresh;
                        w.Id = makeId(); w.Name = fresh;
                        foreach (var item in w.Items) item.Id = makeId();
                        working.Add(w);
                        changes = true;
                        break;
                    }
                    default: entry.Action = "skip"; break;
                }
            }
            else { working.Add(w); changes = true; }
            entries.Add(entry);
        }
        return new ImportPlan { Entries = entries, Result = working, Replaced = replaced, Changes = changes };
    }
}
