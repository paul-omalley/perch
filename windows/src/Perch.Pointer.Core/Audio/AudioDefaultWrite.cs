namespace Perch.Pointer.Core.Audio;

/// <summary>Which system properties switching a default writes, and which of those writes decides whether the switch worked.</summary>
public static class AudioDefaultWrite
{
    public enum Target { DefaultOutput, SystemOutput, DefaultInput }

    public static IReadOnlyList<Target> Plan(AudioScope scope, bool? canBeSystemDefault)
    {
        if (scope != AudioScope.Output) return new[] { Target.DefaultInput };
        return canBeSystemDefault == false
            ? new[] { Target.DefaultOutput }
            : new[] { Target.DefaultOutput, Target.SystemOutput };
    }

    public static bool Succeeded(IReadOnlyDictionary<Target, bool> results)
    {
        if (results.TryGetValue(Target.DefaultOutput, out var outOk)) return outOk;
        if (results.TryGetValue(Target.DefaultInput, out var inOk)) return inOk;
        return false;
    }
}
