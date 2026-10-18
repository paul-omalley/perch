using System.Text;

namespace Perch.Platform;

/// <summary>A small rotating file logger (2 MB, three files). Never logs typed text.</summary>
public static class Log
{
    private static readonly object gate = new();
    private const long MaxBytes = 2 * 1024 * 1024;
    private static string? path;

    public static string? CurrentPath => path;
    public static event Action<string>? LineLogged;

    public static void Init(string file)
    {
        path = file;
        try { Directory.CreateDirectory(System.IO.Path.GetDirectoryName(file)!); } catch { }
    }

    public static void Info(string text) => Write("INFO ", text);
    public static void Warn(string text) => Write("WARN ", text);
    public static void Error(string text, Exception? e = null) => Write("ERROR", e == null ? text : $"{text}: {e}");

    private static void Write(string level, string text)
    {
        var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} {level} {text}";
        lock (gate)
        {
            try
            {
                if (path != null)
                {
                    Rotate();
                    File.AppendAllText(path, line + Environment.NewLine, Encoding.UTF8);
                }
            }
            catch { /* logging must never take the app down */ }
        }
        try { LineLogged?.Invoke(line); } catch { }
    }

    private static void Rotate()
    {
        var p = path!;
        if (!File.Exists(p) || new FileInfo(p).Length < MaxBytes) return;
        try
        {
            if (File.Exists(p + ".2")) File.Delete(p + ".2");
            if (File.Exists(p + ".1")) File.Move(p + ".1", p + ".2");
            File.Move(p, p + ".1");
        }
        catch { }
    }
}
