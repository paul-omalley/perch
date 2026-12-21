namespace Perch.Pointer.Core.Momentum;

/// <summary>Finger contact, button reconciliation, off-list matching, and watchdog rules (ported from CoastDriverRules.swift).</summary>
public sealed class CoastContact
{
    public enum Change { None, TouchDown, Lift }
    public const double StaleAfter = 0.25;

    public int Fingers { get; private set; }
    public double? LastFrame { get; private set; }
    public bool FingersDown => Fingers > 0;

    public Change Frame(int count, double time)
    {
        var was = Fingers > 0;
        Fingers = Math.Max(count, 0);
        if (double.IsFinite(time)) LastFrame = time;
        var down = Fingers > 0;
        if (down && !was) return Change.TouchDown;
        if (was && !down) return Change.Lift;
        return Change.None;
    }

    public bool IsLive(double now)
    {
        if (LastFrame is not { } last || !double.IsFinite(now)) return false;
        var age = now - last;
        return age >= 0 && age < StaleAfter;
    }

    public void Reset() { Fingers = 0; LastFrame = null; }
}

public static class CoastButtons
{
    public static (uint Tracked, bool Held) Reconcile(uint tracked, bool systemSaysAnyDown) =>
        systemSaysAnyDown ? (tracked, true) : (0u, false);
}

public static class MomentumAppList
{
    public static bool Contains(string? appId, IEnumerable<string> list)
    {
        var id = appId?.Trim();
        if (string.IsNullOrEmpty(id)) return false;
        return list.Any(item => string.Equals(item.Trim(), id, StringComparison.OrdinalIgnoreCase));
    }

    public static List<string> Adding(string appId, IEnumerable<string> list)
    {
        var id = appId.Trim();
        var current = list.ToList();
        if (id.Length == 0 || Contains(id, current)) return current;
        current.Add(id);
        return current;
    }

    public static List<string> Removing(string appId, IEnumerable<string> list)
    {
        var id = appId.Trim();
        if (id.Length == 0) return list.ToList();
        return list.Where(x => !Contains(x, new[] { id })).ToList();
    }

    public static List<RunningAppChoice> Choices(IEnumerable<RunningAppChoice> running, IEnumerable<string> excluding)
    {
        var excl = excluding.ToList();
        var seen = new List<string>();
        var result = new List<RunningAppChoice>();
        foreach (var app in running)
        {
            var id = app.Id.Trim();
            if (id.Length == 0 || Contains(id, excl) || Contains(id, seen)) continue;
            seen.Add(id);
            var name = app.Name.Trim();
            result.Add(new RunningAppChoice(id, name.Length == 0 ? id : name));
        }
        return result.OrderBy(a => a.Name, StringComparer.OrdinalIgnoreCase).ToList();
    }
}

public readonly record struct RunningAppChoice(string Id, string Name);

public static class CoastWatchdog
{
    public const double SilentAfter = 1.0;
    public const double PointerInUse = 2.0;
    public const double MouseExplains = 2.0;
    public const double MinimumGap = 30.0;

    public static bool ShouldRebuild(double now, double? lastFrame, double? lastPointerMove, double? lastMouseActivity, double? lastRebuild)
    {
        if (!double.IsFinite(now) || lastPointerMove is not { } move || now - move >= PointerInUse) return false;
        if (lastFrame is { } frame && now - frame <= SilentAfter) return false;
        if (lastMouseActivity is { } mouse && now - mouse < MouseExplains) return false;
        if (lastRebuild is { } rebuild && now - rebuild < MinimumGap) return false;
        return true;
    }
}
