namespace Perch.Pointer.Core;

/// <summary>Mouse gesture speed choices (threshold inverted: Slow = 200 counts, Fast = 60 counts, Standard = 120).</summary>
public static class GestureSpeed
{
    public const int Slowest = 200;
    public const int Fastest = 60;
    public const int Standard = 120;
    public const int Step = 10;

    public static readonly IReadOnlyList<int> Thresholds = BuildThresholds();

    private static int[] BuildThresholds()
    {
        var list = new List<int>();
        for (var v = Slowest; v >= Fastest; v -= Step) list.Add(v);
        return list.ToArray();
    }

    public static string Title(int threshold) => threshold switch
    {
        >= 190 => "Slow",
        >= 150 => "Slower",
        >= 100 => "Medium",
        >= 70 => "Faster",
        _ => "Fast",
    };

    public static string Label(int threshold) => $"{Title(threshold)} ({threshold} counts)";
}
