using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Perch.Pointer.Core;

// What the diagnostics area reads from Perch's own log file (docs/cli-api-v2.md section 9.1, "Diagnostics"): the last lines, and the lines that say a device could not be opened.
// Pure apart from reading the one file, so it is tested with a file in a scratch folder.

/// <summary>Reads the tail of a log file that is still open for append by the logger: shared read, whole lines only, never more than asked.</summary>
public static class LogTail
{
    /// <summary>The last <paramref name="max"/> lines of the file, oldest first. Null when there is no file or it cannot be read. Reads at most about 4 MB from the end.</summary>
    public static IReadOnlyList<string>? ReadLines(string? path, int max, long maxBytes = 4L * 1024 * 1024)
    {
        if (string.IsNullOrEmpty(path) || max < 1) return null;
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var length = stream.Length;
            var start = Math.Max(0, length - maxBytes);
            stream.Seek(start, SeekOrigin.Begin);
            var bytes = new byte[length - start];
            var read = 0;
            while (read < bytes.Length)
            {
                var n = stream.Read(bytes, read, bytes.Length - read);
                if (n <= 0) break;
                read += n;
            }
            var text = Encoding.UTF8.GetString(bytes, 0, read);
            var lines = text.Split('\n').Select(l => l.TrimEnd('\r')).ToList();
            if (start > 0 && lines.Count > 0) lines.RemoveAt(0);                    // the first line is probably cut in half
            while (lines.Count > 0 && lines[^1].Length == 0) lines.RemoveAt(lines.Count - 1);
            return lines.Skip(Math.Max(lines.Count - max, 0)).ToList();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException) { return null; }
    }

    /// <summary>The size of a file in bytes, or null when it is not there.</summary>
    public static long? SizeOf(string? path)
    {
        try { return !string.IsNullOrEmpty(path) && File.Exists(path) ? new FileInfo(path).Length : null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }
}

/// <summary>A device the log says Windows would not let Perch open.</summary>
public sealed record DeviceAccessLine(string Name, string Cause);

/// <summary>
/// Finds the log lines of a refused device open. The Windows code logs a handful of shapes (the IST Pro channel, a keyboard's VIA channel, a Logitech HID++ channel); each is matched here
/// so the doctor can name the device. A line from before <c>since</c> is from an earlier run and is ignored.
/// </summary>
public static class DeviceAccessLog
{
    private static readonly Regex Stamp = new(@"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}) ", RegexOptions.Compiled | RegexOptions.CultureInvariant);
    private static readonly (Regex Pattern, string Cause)[] Shapes =
    {
        (new Regex(@"IST Pro channel \S+ (?<name>.+?): Windows would not open it \(error (?<code>\d+)\)", RegexOptions.Compiled), "Windows error ${code}"),
        (new Regex(@"Keyboard (?<name>.+?): could not open the VIA channel, error (?<code>\d+)", RegexOptions.Compiled), "Windows error ${code}"),
        (new Regex(@"logitech: could not open the HID\+\+ channel of (?<name>.+?) \([^)]*\): (?<code>.+)$", RegexOptions.Compiled), "${code}"),
    };

    /// <summary>Distinct devices, in the order first met. <paramref name="since"/> is when this run of Perch started (local time); null keeps every line.</summary>
    public static List<DeviceAccessLine> Find(IEnumerable<string> lines, DateTime? since = null)
    {
        var found = new List<DeviceAccessLine>();
        foreach (var line in lines)
        {
            if (since != null && Stamp.Match(line) is { Success: true } st
                && DateTime.TryParseExact(st.Groups[1].Value, "yyyy-MM-dd HH:mm:ss.fff", CultureInfo.InvariantCulture, DateTimeStyles.None, out var when) && when < since) continue;
            foreach (var (pattern, cause) in Shapes)
            {
                var m = pattern.Match(line);
                if (!m.Success) continue;
                var name = m.Groups["name"].Value.Trim();
                if (found.Any(f => string.Equals(f.Name, name, StringComparison.OrdinalIgnoreCase))) break;
                found.Add(new DeviceAccessLine(name, m.Result(cause)));
                break;
            }
        }
        return found;
    }
}
