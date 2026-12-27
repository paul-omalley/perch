namespace Perch.Core;

/// <summary>Reads what Windows will really do with the "open at login" entry, which is more than whether it exists.</summary>
public static class StartupEntry
{
    /// <summary>The program a Run value starts: the quoted part, or everything up to ".exe".</summary>
    public static string? ExePath(string? command)
    {
        var c = command?.Trim();
        if (string.IsNullOrEmpty(c)) return null;
        if (c[0] == '"')
        {
            var end = c.IndexOf('"', 1);
            return end > 1 ? c[1..end] : null;
        }
        var exe = c.IndexOf(".exe", StringComparison.OrdinalIgnoreCase);
        return exe < 0 ? c : c[..(exe + 4)];
    }

    /// <summary>Task Manager and Settings switch an entry off in StartupApproved without removing it: an odd first byte.</summary>
    public static bool IsDisabled(byte[]? approved) => approved is { Length: > 0 } && (approved[0] & 1) == 1;

    public static bool WillStart(string? command, byte[]? approved, Func<string, bool> exists) =>
        ExePath(command) is { } path && exists(path) && !IsDisabled(approved);
}
