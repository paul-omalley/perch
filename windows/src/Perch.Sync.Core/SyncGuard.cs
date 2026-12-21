namespace Perch.Sync.Core;

/// <summary>
/// Decides whether this run may read or write sync settings, secrets or the sync server.
/// A test, demo or scratch run (any <c>PERCH_*</c> variable, <c>--config</c>/<c>--config-file</c>, or any non-plain flag)
/// never syncs unless it brings its own <c>PERCH_REGISTRY_DIR</c>. Mirrors the Mac's <c>SyncGuard</c>.
/// </summary>
public static class SyncGuard
{
    /// <summary>Flags that are part of an ordinary launch and still allow sync.</summary>
    public static readonly HashSet<string> PlainFlags = new(StringComparer.Ordinal)
    {
        "--show", "--link", "--stdout", "--probe", "--settings",
    };

    public static bool IsAllowed()
    {
        var env = new Dictionary<string, string?>(StringComparer.OrdinalIgnoreCase);
        foreach (System.Collections.DictionaryEntry entry in Environment.GetEnvironmentVariables())
        {
            if (entry.Key is string key) env[key] = entry.Value as string;
        }
        return IsAllowed(env, Environment.GetCommandLineArgs());
    }

    public static bool IsAllowed(IDictionary<string, string?> environment, IReadOnlyList<string> arguments)
    {
        foreach (var (key, value) in environment)
        {
            if (string.Equals(key, "PERCH_REGISTRY_DIR", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrEmpty(value))
                return true;
        }
        foreach (var key in environment.Keys)
        {
            if (key.StartsWith("PERCH_", StringComparison.OrdinalIgnoreCase))
                return false;
        }
        for (var i = 1; i < arguments.Count; i++)
        {
            var arg = arguments[i];
            if (arg == "--config" || arg.StartsWith("--config=", StringComparison.Ordinal) ||
                arg == "--config-file" || arg.StartsWith("--config-file=", StringComparison.Ordinal))
                return false;
            if (arg.StartsWith("--", StringComparison.Ordinal) && !PlainFlags.Contains(arg))
                return false;
        }
        return true;
    }
}
