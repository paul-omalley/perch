using System.Diagnostics;
using Perch.Pointer.Core;

namespace Perch.Cli;

/// <summary>The perch tool. All of the work is in <see cref="AutomationCli"/> (tested); this finds Perch's data folder and can start Perch for --launch.</summary>
internal static class Program
{
    private static async Task<int> Main(string[] args)
    {
        // PERCH_AUTOMATION_DIR lets a test or a portable setup point at another folder.
        var dir = Environment.GetEnvironmentVariable("PERCH_AUTOMATION_DIR");
        if (string.IsNullOrWhiteSpace(dir)) dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Perch");
        var options = new AutomationCliOptions(dir, Launch: LaunchPerch);
        // MCP messages are UTF-8 with no byte order mark, whatever the console's code page is.
        var mcp = args.Contains("mcp");        // global flags may come first
        if (mcp)
        {
            var utf8 = new System.Text.UTF8Encoding(false);
            Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), utf8) { AutoFlush = true });
            options = options with { Input = new StreamReader(Console.OpenStandardInput(), utf8) };
        }
        // Ctrl-C ends a long command (perch events) cleanly, with exit 0.
        using var cts = new CancellationTokenSource();
        // Not for mcp: its wait for input cannot be cancelled, so Ctrl-C has to end the process.
        if (!mcp) Console.CancelKeyPress += (_, e) => { e.Cancel = true; cts.Cancel(); };
        return await AutomationCli.RunAsync(args, Console.Out, Console.Error, options, null, cts.Token);
    }

    /// <summary>Start Perch.exe: one folder up from this tool (it is in the cli folder), or the program perch:// links run. It opens in the tray with no window.</summary>
    private static bool LaunchPerch()
    {
        try
        {
            var toolFolder = AppContext.BaseDirectory.TrimEnd('\\', '/');
            string? protocolCommand = null;
            if (OperatingSystem.IsWindows())
            {
                using var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Classes\perch\shell\open\command");
                protocolCommand = key?.GetValue("") as string;
            }
            var exe = AutomationCli.FindPerchExe(toolFolder, protocolCommand, File.Exists);
            if (exe == null) return false;
            Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true, WorkingDirectory = Path.GetDirectoryName(exe) })?.Dispose();
            return true;
        }
        catch (Exception) { return false; }
    }
}
