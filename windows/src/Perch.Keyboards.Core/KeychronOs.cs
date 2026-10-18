namespace Perch.Keyboards.Core;

/// <summary>
/// Keychron boards with a physical Mac/Windows switch keep two sets of layers in the keyboard: layers 0 and 1 (base, Fn) for the Mac position, 2 and 3 for the Windows
/// position. The switch only chooses which base layer is active (their firmware calls <c>default_layer_set(1 &lt;&lt; (active ? 2 : 0))</c> at start-up and whenever the switch
/// moves), so nothing can move it from software; what Perch can do is read which one is live and keep the two sets alike. Worked out from Keychron's open firmware; not
/// yet confirmed on a board. A port of KeychronOS.swift.
/// </summary>
public static class KeychronOs
{
    /// <summary>The base layer that is active: 0 (the Mac position) or 2 (the Windows position), from <c>KC_GET_DEFAULT_LAYER</c> (0xA3).</summary>
    public static byte[] RequestDefaultLayer() => Via.Pad(0xA3);

    public static int? ParseDefaultLayer(byte[] reply) => reply.Length >= 2 && reply[0] == 0xA3 ? reply[1] : null;

    public static int? Partner(int layer, int layerCount)
    {
        if (layerCount < 4) return null;
        return layer switch { 0 => 2, 1 => 3, 2 => 0, 3 => 1, _ => null };
    }

    public static bool IsWindows(int layer) => layer == 2 || layer == 3;

    /// <summary>"Mac", "Mac Fn", "Windows" or "Windows Fn"; null for a layer outside the pairs.</summary>
    public static string? Name(int layer, int layerCount)
    {
        if (layerCount < 4) return null;
        return layer switch { 0 => "Mac", 1 => "Mac Fn", 2 => "Windows", 3 => "Windows Fn", _ => null };
    }

    /// <summary>
    /// Keychron's layouts put Option and Command on their own custom keycodes (KC_LOPTN, KC_RCMMD and so on), which have no meaning on the Windows layers. Matched on the
    /// names in the board's definition: the index of each such custom key, and the standard key it stands for.
    /// </summary>
    public static Dictionary<int, ushort> MacModifierIndexes(IReadOnlyList<ViaCustomKeycode> custom)
    {
        var found = new Dictionary<int, ushort>();
        for (var i = 0; i < custom.Count; i++)
        {
            var t = string.Join(" ", new[] { custom[i].Name, custom[i].ShortName, custom[i].Title }.Where(x => x != null)).ToLowerInvariant();
            var left = t.Contains("left") || t.Contains("lopt") || t.Contains("lcm");
            var right = t.Contains("right") || t.Contains("ropt") || t.Contains("rcm");
            var option = t.Contains("opt");
            var command = t.Contains("command") || t.Contains("cmd") || t.Contains("cmm");
            if (left == right || option == command) continue;
            found[i] = option ? (left ? (ushort)0x00E2 : (ushort)0x00E6) : (left ? (ushort)0x00E3 : (ushort)0x00E7);
        }
        return found;
    }

    /// <summary>
    /// What to put on the other system's layer so it does for its system what <paramref name="code"/> does on <paramref name="source"/>: layer keys that point at the source
    /// system's layers are pointed at the other system's, Keychron's custom Option and Command keys become the standard Alt and GUI keys, other custom keys (Mission Control,
    /// Task View and the like) are left alone (null), and everything else is copied as it is.
    /// </summary>
    public static ushort? Mirrored(ushort code, int source, int layerCount, IReadOnlyDictionary<int, ushort> macModifiers)
    {
        int Other(int n) => IsWindows(n) == IsWindows(source) ? (Partner(n, layerCount) ?? n) : n;
        if (code >= 0x7E00 && code <= 0x7E3F) return macModifiers.TryGetValue(code - 0x7E00, out var standard) ? standard : null;
        if (code >= 0x4000 && code <= 0x4FFF) return (ushort)((code & 0xF0FF) | ((Other((code >> 8) & 0xF) & 0xF) << 8));
        if (code >= 0x5000 && code <= 0x51FF) return (ushort)((code & ~0x01E0) | ((Other((code >> 5) & 0xF) & 0xF) << 5));
        if ((code >= 0x5200 && code <= 0x529F) || (code >= 0x52C0 && code <= 0x52DF)) return (ushort)((code & ~0x1F) | (Other(code & 0x1F) & 0x1F));
        return code;
    }

    public sealed record Change(int Layer, int Row, int Col, ushort Code);

    /// <summary>The keys of the other system's layer that differ from what mirroring <paramref name="source"/> would put there.</summary>
    public static List<Change> Plan(ViaKeymap map, int source, IReadOnlyDictionary<int, ushort> macModifiers)
    {
        var changes = new List<Change>();
        if (Partner(source, map.Layers) is not int target) return changes;
        for (var row = 0; row < map.Rows; row++)
            for (var col = 0; col < map.Cols; col++)
            {
                if (map.Code(source, row, col) is not ushort code || map.Code(target, row, col) is not ushort now) continue;
                if (Mirrored(code, source, map.Layers, macModifiers) is ushort want && want != now) changes.Add(new Change(target, row, col, want));
            }
        return changes;
    }
}
