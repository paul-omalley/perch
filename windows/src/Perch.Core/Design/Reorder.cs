namespace Perch.Core.Design;

// Drag to reorder: the arithmetic behind a list whose rows can be picked up and put somewhere else. The dragged row follows the pointer with
// the offset it was grabbed at, the rows it passes slide out of its way (a gap opens where it would land), and on release it settles into
// that gap. All of it is plain numbers, so it is the same on the Mac and Windows and is tested. A port of the Mac's Reorder.swift; the
// settle uses PerchMotionTokens.Momentum.

public static class ReorderMath
{
    /// <summary>The top edge of each row when they are stacked with <paramref name="spacing"/> between them.</summary>
    public static double[] Origins(IReadOnlyList<double> heights, double spacing)
    {
        var y = 0.0;
        var output = new double[heights.Count];
        for (var i = 0; i < heights.Count; i++) { output[i] = y; y += heights[i] + spacing; }
        return output;
    }

    /// <summary>Total height of the stack.</summary>
    public static double TotalHeight(IReadOnlyList<double> heights, double spacing) =>
        heights.Sum() + spacing * Math.Max(heights.Count - 1, 0);

    /// <summary>
    /// Where the dragged row would land if it were let go now: the number of other rows whose middles are above the dragged row's middle.
    /// <paramref name="translation"/> is how far the pointer has moved since the grab. Rows are measured in their resting places, so the answer
    /// does not flicker as the others slide.
    /// </summary>
    public static int TargetIndex(int from, double translation, IReadOnlyList<double> heights, double spacing)
    {
        if (from < 0 || from >= heights.Count) return from;
        var top = Origins(heights, spacing);
        var middle = top[from] + heights[from] / 2 + translation;
        var above = 0;
        for (var i = 0; i < heights.Count; i++)
        {
            if (i == from) continue;
            if (top[i] + heights[i] / 2 < middle) above++;
        }
        return Math.Min(Math.Max(above, 0), heights.Count - 1);
    }

    /// <summary>How far a row that is not being dragged has moved out of the way while row <paramref name="from"/> is hovering over slot <paramref name="target"/>.</summary>
    public static double Shift(int index, int from, int target, IReadOnlyList<double> heights, double spacing)
    {
        if (from < 0 || from >= heights.Count || index < 0 || index >= heights.Count || index == from) return 0;
        var room = heights[from] + spacing;
        if (from < target && index > from && index <= target) return -room;
        if (target < from && index >= target && index < from) return room;
        return 0;
    }

    /// <summary>How far the dragged row has to travel from its resting place to sit in slot <paramref name="target"/>.</summary>
    public static double SettleOffset(int from, int target, IReadOnlyList<double> heights, double spacing)
    {
        if (from < 0 || from >= heights.Count || target < 0 || target >= heights.Count || from == target) return 0;
        if (target > from)
        {
            var passed = 0.0;
            for (var i = from + 1; i <= target; i++) passed += heights[i];
            return passed + spacing * (target - from);
        }
        var before = 0.0;
        for (var i = target; i < from; i++) before += heights[i];
        return -(before + spacing * (from - target));
    }

    /// <summary>Keeps the dragged row inside the list, so it cannot be carried off the top or the bottom.</summary>
    public static double Clamped(double translation, int from, IReadOnlyList<double> heights, double spacing)
    {
        if (from < 0 || from >= heights.Count) return 0;
        var top = Origins(heights, spacing)[from];
        var room = TotalHeight(heights, spacing) - heights[from];
        return Math.Min(Math.Max(translation, -top), room - top);
    }

    /// <summary>The list after row <paramref name="from"/> has been put in slot <paramref name="to"/>.</summary>
    public static List<T> Moved<T>(IReadOnlyList<T> items, int from, int to)
    {
        var output = new List<T>(items);
        if (from < 0 || from >= items.Count || to < 0 || to >= items.Count || from == to) return output;
        var row = output[from];
        output.RemoveAt(from);
        output.Insert(to, row);
        return output;
    }

    /// <summary>The slot for a "move up" or "move down" from the keyboard or a screen reader, or null at the end of the list.</summary>
    public static int? Step(int index, int by, int count)
    {
        var to = index + by;
        if (index < 0 || index >= count || to < 0 || to >= count || by == 0) return null;
        return to;
    }

    /// <summary>What a screen reader says after a move: "Moved Coding to position 2 of 5".</summary>
    public static string Announcement(string name, int to, int count) => $"Moved {name} to position {to + 1} of {count}";

    /// <summary>
    /// The offset a row should be drawn at straight after the list has been rearranged for a drop, so that nothing seems to jump: the row
    /// is where the hand left it, and it eases to rest from there.
    /// </summary>
    public static double CarryOver(double translation, double settle) => translation - settle;
}
