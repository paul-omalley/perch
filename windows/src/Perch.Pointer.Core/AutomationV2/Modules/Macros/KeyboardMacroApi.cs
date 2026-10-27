using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// Keyboard macros (VIA and Vial boards): what the keyboard holds, shown read-only (contract section 9). They are bytes in the keyboard's own memory and the firmware plays them, so there is no run
/// command, and in this release no write: the routes for writing exist only to say so. Mirrors KeyboardMacroApi.swift.
/// </summary>
public static class KeyboardMacroApi
{
    public const string WriteReason = "Keyboard macros are read-only through the API in this release. Edit them in the Perch app, under Keyboards, Macros.";

    public static JsonObject ActionJson(KeyboardMacroAction a)
    {
        switch (a.Type)
        {
            case "text": return new JsonObject { ["type"] = "text", ["text"] = a.Text ?? "" };
            case "delay": return new JsonObject { ["type"] = "delay", ["ms"] = a.Ms ?? 0 };
            case "raw": return new JsonObject { ["type"] = "raw", ["bytes"] = new JsonArray((a.Bytes ?? Array.Empty<int>()).Select(b => (JsonNode?)JsonValue.Create(b)).ToArray()) };
            default:
                var o = new JsonObject { ["type"] = a.Type, ["keycode"] = a.Keycode ?? 0 };
                if (a.Key != null) o["key"] = a.Key;
                return o;
        }
    }

    public static bool IsSensitive(KeyboardMacroAction a) => a.Type == "text" && !string.IsNullOrEmpty(a.Text);

    /// <summary>An action as an export item has it: typed text is set to null and named in <c>_redacted</c> unless <paramref name="includeSensitive"/>.</summary>
    internal static JsonObject ExportAction(KeyboardMacroAction a, bool includeSensitive) =>
        !includeSensitive && IsSensitive(a) ? new JsonObject { ["type"] = "text", ["text"] = null, ["_redacted"] = new JsonArray("text") } : ActionJson(a);

    private static JsonNode? NumOrNull(int? n) => n == null ? null : JsonValue.Create(n.Value);

    public static JsonObject BoardEntry(KeyboardBoardInfo b) => new()
    {
        ["id"] = b.Id, ["name"] = b.Name, ["vendorId"] = b.VendorId, ["productId"] = b.ProductId, ["connected"] = true,
        ["macrosRead"] = b.MacrosRead, ["macroCount"] = NumOrNull(b.MacroCount), ["macroBufferSize"] = NumOrNull(b.MacroBufferSize), ["macrosWritable"] = false,
    };

    private static JsonObject BoardRef(KeyboardBoardInfo b) => new() { ["id"] = b.Id, ["name"] = b.Name };

    /// <summary><c>GET /v2/keyboards/{board}/macros</c>.</summary>
    public static JsonObject SlotList(KeyboardBoardInfo b)
    {
        var items = b.Slots.Select((actions, i) => (JsonNode?)new JsonObject
        {
            ["slot"] = i, ["empty"] = actions.Count == 0, ["actionCount"] = actions.Count, ["containsSensitive"] = actions.Any(IsSensitive),
        }).ToArray();
        return new JsonObject
        {
            ["board"] = BoardRef(b), ["macrosRead"] = b.MacrosRead, ["macroCount"] = NumOrNull(b.MacroCount), ["macroBufferSize"] = NumOrNull(b.MacroBufferSize),
            ["writable"] = false, ["items"] = new JsonArray(items),
        };
    }

    /// <summary><c>GET /v2/keyboards/{board}/macros/{slot}</c>.</summary>
    public static JsonObject SlotShow(KeyboardBoardInfo b, int slot)
    {
        var actions = b.Slots[slot];
        return new JsonObject
        {
            ["board"] = BoardRef(b), ["slot"] = slot, ["empty"] = actions.Count == 0, ["containsSensitive"] = actions.Any(IsSensitive),
            ["actions"] = new JsonArray(actions.Select(a => (JsonNode?)ActionJson(a)).ToArray()),
        };
    }

    /// <summary>The export file for the given slots (all non-empty slots when none are given).</summary>
    public static JsonObject ExportFile(KeyboardBoardInfo b, IReadOnlyList<int>? slots, bool includeSensitive, string version, string platform, string exportedAt)
    {
        var wanted = slots ?? Enumerable.Range(0, b.Slots.Count).Where(i => b.Slots[i].Count > 0).ToList();
        var items = wanted.Select(slot => (JsonNode?)new JsonObject
        {
            ["board"] = new JsonObject { ["id"] = b.Id, ["name"] = b.Name, ["vendorId"] = b.VendorId, ["productId"] = b.ProductId }, ["slot"] = slot,
            ["actions"] = new JsonArray(b.Slots[slot].Select(a => (JsonNode?)ExportAction(a, includeSensitive)).ToArray()),
        }).ToArray();
        var sensitive = includeSensitive && wanted.Any(s => b.Slots[s].Any(IsSensitive));
        return new JsonObject
        {
            ["format"] = "perch.export", ["version"] = 1, ["kind"] = "keyboard-macros", ["exportedAt"] = exportedAt,
            ["source"] = new JsonObject { ["app"] = "Perch", ["version"] = version, ["platform"] = platform, ["apiVersion"] = V2Options.ApiVersion },
            ["redacted"] = !includeSensitive, ["containsSensitive"] = sensitive, ["items"] = new JsonArray(items),
        };
    }
}
