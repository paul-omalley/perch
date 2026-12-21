using Perch.Core.Config;

namespace Perch.Logitech.Core;

public sealed record HapticNamedLevel(string Name, int Value);

/// <summary>Named haptic strength presets for MX Master 4 and specific-levels devices.</summary>
public static class HapticLevels
{
    public static readonly IReadOnlyList<HapticNamedLevel> MxMaster4 = new[]
    {
        new HapticNamedLevel("Subtle", 25),
        new HapticNamedLevel("Low", 45),
        new HapticNamedLevel("Medium", 60),
        new HapticNamedLevel("High", 100),
    };

    public static readonly IReadOnlyList<HapticNamedLevel> Specific = new[]
    {
        new HapticNamedLevel("25", 25),
        new HapticNamedLevel("50", 50),
        new HapticNamedLevel("75", 75),
        new HapticNamedLevel("100", 100),
    };

    public static IReadOnlyList<HapticNamedLevel>? Named(string? kind, HapticLevelsFormat? format)
    {
        if (kind == DeviceKinds.MxMaster4) return MxMaster4;
        if (format == HapticLevelsFormat.SpecificLevels) return Specific;
        return null;
    }

    public static string Title(int value, IReadOnlyList<HapticNamedLevel> levels)
    {
        var word = Word(value, levels);
        return word == null ? $"{value}%" : $"{word} ({value}%)";
    }

    public static string Spoken(int value, IReadOnlyList<HapticNamedLevel> levels)
    {
        var word = Word(value, levels);
        return word == null ? $"{value}%" : $"{word}, {value}%";
    }

    private static string? Word(int value, IReadOnlyList<HapticNamedLevel> levels)
    {
        var level = levels.FirstOrDefault(l => l.Value == value);
        if (level == null || level.Name == value.ToString()) return null;
        return level.Name;
    }

    public static int Snap(int value, IReadOnlyList<HapticNamedLevel> levels)
    {
        int? best = null;
        foreach (var level in levels)
        {
            if (best is not { } current) { best = level.Value; continue; }
            var d = Math.Abs(level.Value - value);
            var dBest = Math.Abs(current - value);
            if (d < dBest || (d == dBest && level.Value > current)) best = level.Value;
        }
        return best ?? value;
    }
}
