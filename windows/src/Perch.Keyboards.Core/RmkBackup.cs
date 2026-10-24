namespace Perch.Keyboards.Core;

/// <summary>What restoring a backup would do about RMK native key actions: which plain keys to write (including a plain key over a native one, even when the code is the same), and which native actions to set.</summary>
public sealed record NativeRestorePlan(
    List<(int Layer, int Row, int Col, ushort Code)> KeyChanges,
    List<(int Layer, int Row, int Col, byte[] Payload)> NativeSets,
    int NativeCleared)
{
    public int NativeChanges => NativeSets.Count + NativeCleared;
}

/// <summary>The native key actions in a keyboard backup (the <c>nativeActions</c> list) and the plan for putting them back. Pure: nothing here talks to a keyboard.</summary>
public static class RmkBackup
{
    public static string KeyName(int layer, int row, int col) => $"{layer},{row},{col}";

    /// <summary>The entries of a backup file, in position order, the bytes as lower-case hex (as the Mac writes them).</summary>
    public static List<NativeActionEntry> ToEntries(IReadOnlyDictionary<(int Layer, int Row, int Col), byte[]> actions) =>
        actions.OrderBy(a => a.Key.Layer).ThenBy(a => a.Key.Row).ThenBy(a => a.Key.Col)
               .Select(a => new NativeActionEntry { Layer = a.Key.Layer, Row = a.Key.Row, Col = a.Key.Col, Hex = Convert.ToHexString(a.Value).ToLowerInvariant() }).ToList();

    /// <summary>
    /// Read the entries. One whose position is not on the grid, whose bytes are not hex, that would not fit a frame, or whose position came twice is counted, not used.
    /// </summary>
    public static (Dictionary<(int Layer, int Row, int Col), byte[]> Actions, int Unreadable) FromEntries(IReadOnlyList<NativeActionEntry>? entries, int layers, int rows, int cols)
    {
        var result = new Dictionary<(int, int, int), byte[]>();
        var bad = 0;
        if (entries == null) return (result, 0);
        foreach (var e in entries)
        {
            if (e == null || e.Layer < 0 || e.Layer >= layers || e.Row < 0 || e.Row >= rows || e.Col < 0 || e.Col >= cols || result.ContainsKey((e.Layer, e.Row, e.Col))) { bad++; continue; }
            byte[] bytes;
            try { bytes = Convert.FromHexString((e.Hex ?? "").Trim()); }
            catch (FormatException) { bad++; continue; }
            if (bytes.Length == 0 || bytes.Length > VialErgohaven.MaxPayload) { bad++; continue; }
            result[(e.Layer, e.Row, e.Col)] = bytes;
        }
        return (result, bad);
    }

    /// <summary>
    /// How to bring a keyboard to a backup. A position the backup holds a native action for gets that action (when the keyboard does not already hold exactly it) and its plain
    /// code is left alone; a position the keyboard holds a native action for but the backup does not gets the backup's plain code written, even if it equals the one the keyboard
    /// reports, because the write is what replaces the native action. Every other position changes only if its plain code differs.
    /// </summary>
    public static NativeRestorePlan Plan(ViaKeymap target, ViaKeymap current,
        IReadOnlyDictionary<(int Layer, int Row, int Col), byte[]> backupNative, IReadOnlyDictionary<(int Layer, int Row, int Col), byte[]> currentNative)
    {
        var keys = new List<(int, int, int, ushort)>();
        var sets = new List<(int, int, int, byte[])>();
        var cleared = 0;
        for (var l = 0; l < target.Layers; l++)
            for (var r = 0; r < target.Rows; r++)
                for (var c = 0; c < target.Cols; c++)
                {
                    var wantNative = backupNative.GetValueOrDefault((l, r, c));
                    var haveNative = currentNative.GetValueOrDefault((l, r, c));
                    if (wantNative != null)
                    {
                        if (haveNative == null || !haveNative.AsSpan().SequenceEqual(wantNative)) sets.Add((l, r, c, wantNative));
                        continue;
                    }
                    var want = target.Code(l, r, c) ?? 0;
                    var have = current.Code(l, r, c) ?? 0;
                    if (haveNative != null) { keys.Add((l, r, c, want)); cleared++; }
                    else if (want != have) keys.Add((l, r, c, want));
                }
        return new NativeRestorePlan(keys, sets, cleared);
    }
}
