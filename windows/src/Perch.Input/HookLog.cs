using Perch.Platform;

namespace Perch.Input;

/// <summary>
/// Logging for code that runs inside a hook callback, which can fail thousands of times a second if it fails at all. Each call site
/// (a name you choose) may write at most one error a second, so a fault cannot flood the log or slow the hook until Windows drops it.
/// </summary>
public static class HookLog
{
    private static readonly System.Collections.Concurrent.ConcurrentDictionary<string, long> last = new();

    /// <summary>One informational line at most every <paramref name="seconds"/> per <paramref name="site"/>. Used to show why a press did nothing.</summary>
    public static void Note(string site, string message, int seconds = 5)
    {
        var now = Environment.TickCount64;
        var prev = last.GetOrAdd("note:" + site, now - seconds * 1000L - 1);
        if (now - prev < seconds * 1000L) return;
        last["note:" + site] = now;
        Log.Info(message);
    }

    public static void Error(string site, Exception e)
    {
        var now = Environment.TickCount64;
        var prev = last.GetOrAdd(site, now - 5000);
        if (now - prev < 1000) return;
        last[site] = now;
        Log.Error(site, e);
    }
}
