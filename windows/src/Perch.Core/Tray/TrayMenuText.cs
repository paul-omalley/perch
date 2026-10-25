using System.Globalization;

namespace Perch.Core.Tray;

/// <summary>
/// The words and numbers of the tray menu that are decided by rules, kept free of any menu code so they can be tested. They follow the Mac's menu bar
/// menu (AppDelegate.menuNeedsUpdate): a line per connected device with its battery, "No devices connected", the Mouse Assistant warning,
/// "New mouse found", "Stop all macros" only when there are macros, and the five break lengths.
/// </summary>
public static class TrayMenuText
{
    /// <summary>The lengths "Start a break for" offers, in minutes (the Mac's list).</summary>
    public static readonly IReadOnlyList<int> BreakLengths = new[] { 5, 10, 15, 20, 30 };

    public static string BreakLengthTitle(int minutes) => minutes == 1 ? "1 minute" : minutes.ToString(CultureInfo.InvariantCulture) + " minutes";

    public const string NoDevices = "No devices connected";

    /// <summary>"MX Master 3S  80%", or "MX Master 3S  80% (charging)". A device that does not report its battery is just its name.</summary>
    public static string DeviceLine(string name, int? batteryPercent, bool charging)
    {
        if (batteryPercent is not { } pct || pct is < 0 or > 100) return name;
        return $"{name}  {pct.ToString(CultureInfo.InvariantCulture)}%{(charging ? " (charging)" : "")}";
    }

    /// <summary>The line for a mouse that is plugged in but not set up: "New mouse found: Razer Viper. Set up...". Windows names the heading already, so it is used as it comes.</summary>
    public static string NewMouseLine(string heading) => heading.TrimEnd('.', ' ') + ". Set up...";

    /// <summary>The Mac shows "Stop all macros" only when there is at least one macro; it is greyed out unless one is playing.</summary>
    public static bool OffersStopAllMacros(int macroCount) => macroCount > 0;

    /// <summary>What the Quit Mouse Assistant item says: it also takes the ELECOM mouse's buttons while it runs, so both would act on a press.</summary>
    public const string QuitMouseAssistant = "ELECOM Mouse Assistant is running: quit it";

    /// <summary>The note shown after it was asked to quit.</summary>
    public const string AskedMouseAssistantToQuit = "Asked ELECOM Mouse Assistant to quit";

    /// <summary>True for a process name that is ELECOM's Mouse Assistant (its engine or its window): the same prefix rule the ELECOM engine uses.</summary>
    public static bool IsMouseAssistantProcess(string processName) => processName.StartsWith("MouseAssistant", StringComparison.OrdinalIgnoreCase);

    /// <summary>"Logitech Options+ is running" style warning from the Mac menu, for the Logitech software that fights with Perch over the same buttons.</summary>
    public const string OptionsPlusWarning = "Warning: Logi Options+ is running";
}
