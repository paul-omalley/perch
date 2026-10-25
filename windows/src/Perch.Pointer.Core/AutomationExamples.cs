namespace Perch.Pointer.Core;

/// <summary>
/// The copy-ready lines on the Automation page, as the Mac's page lists them (its Apple Shortcuts lines are Power Automate Desktop's here): the perch tool with
/// its path quoted when it has spaces, and the perch:// links. Pure text, so every line is tested.
/// </summary>
public static class AutomationExamples
{
    /// <summary>The program path as one word for a command line: in double quotes when it has a space (or is a path at all with one).</summary>
    public static string Quote(string path) => path.Contains(' ') || path.Contains('&') ? "\"" + path + "\"" : path;

    /// <summary>One line that runs the perch tool: <c>"C:\Program Files\Perch\cli\perch.exe" keep-awake on --minutes 30</c>.</summary>
    public static string ToolLine(string toolPath, string arguments) => Quote(toolPath) + " " + arguments;

    /// <summary>The lines for a Power Automate Desktop "Run application" step (the program path goes in its own field; these are the arguments) and a "Run PowerShell script" step.</summary>
    public static readonly IReadOnlyList<string> ToolArguments = new[]
    {
        "keep-awake on --minutes 30",
        "keep-awake on --until 5pm",
        "keep-awake off",
        "focus-dim toggle",
        "break start --minutes 10",
        "set scroll.direction natural",
        "state",
    };

    /// <summary>Full command lines for a script, a shortcut or the Run box: the program, then the arguments.</summary>
    public static IReadOnlyList<string> ToolLines(string toolPath) =>
        ToolArguments.Where(a => a is "keep-awake on --minutes 30" or "keep-awake off" or "break start --minutes 10" or "state").Select(a => ToolLine(toolPath, a)).ToList();

    /// <summary>A line for a batch file that passes whatever words it is given on: <c>"perch.exe" %*</c>.</summary>
    public static string PassThroughLine(string toolPath) => ToolLine(toolPath, "%*");

    /// <summary>The PowerShell line that opens a link (a "Run PowerShell script" step in Power Automate Desktop does the same).</summary>
    public static string PowerShellLink(string link) => $"Start-Process \"{link}\"";

    /// <summary>The links on the page. They only run the safe commands unless "Let links run any command" is on.</summary>
    public static readonly IReadOnlyList<string> Links = new[]
    {
        "perch://keep-awake/on?minutes=30",
        "perch://focus-dim/toggle",
        "perch://mirror/toggle",
        "perch://always-on-top/toggle",
    };

    /// <summary>What a link looks like for a safe command with no arguments: <c>perch://focus-dim/toggle</c> (the command's id with the dot as a slash).</summary>
    public static string LinkFor(string commandId) => "perch://" + commandId.Replace('.', '/');
}
