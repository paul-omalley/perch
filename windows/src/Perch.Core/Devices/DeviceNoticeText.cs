namespace Perch.Core.Devices;

/// <summary>The words on Home's "new device" cards, kept apart from the screen so they are tested.</summary>
public static class DeviceNoticeText
{
    public const string NewMouseHeading = "New mouse found";
    public const string NewKeyboardHeading = "New keyboard found";

    /// <summary>"ELECOM · 5 buttons · scroll wheel": what Perch knows about a mouse it has just added.</summary>
    public static string MouseBody(string? maker, int buttonCount, bool hasScrollWheel)
    {
        var who = string.IsNullOrWhiteSpace(maker) ? "Unknown maker" : maker.Trim();
        var buttons = buttonCount == 1 ? "1 button" : $"{buttonCount} buttons";
        return $"{who} · {buttons}{(hasScrollWheel ? " · scroll wheel" : "")}. Perch has added it. Set it up, or ignore it if it is not a mouse to manage.";
    }

    public const string KeyboardBody = "Perch needs this keyboard's VIA definition to show and change its keys.";

    /// <summary>"1 ignored device: offer again" / "3 ignored devices: offer again".</summary>
    public static string IgnoredLink(int count) => $"{count} ignored device{(count == 1 ? "" : "s")}: offer again";
}
