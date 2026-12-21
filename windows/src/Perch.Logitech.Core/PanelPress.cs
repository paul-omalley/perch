namespace Perch.Logitech.Core;

public enum PanelPressLevel { Light, Medium, Hard, Firm }

public static class PanelPress
{
    public static readonly IReadOnlyList<PanelPressLevel> All = new[]
    {
        PanelPressLevel.Light, PanelPressLevel.Medium, PanelPressLevel.Hard, PanelPressLevel.Firm,
    };

    public static string Title(PanelPressLevel level) => level switch
    {
        PanelPressLevel.Light => "Light",
        PanelPressLevel.Medium => "Medium",
        PanelPressLevel.Hard => "Hard",
        _ => "Firm",
    };

    public static string Id(PanelPressLevel level) => level switch
    {
        PanelPressLevel.Light => "light",
        PanelPressLevel.Medium => "medium",
        PanelPressLevel.Hard => "hard",
        _ => "firm",
    };

    public static PanelPressLevel? Parse(string? text) => text?.Trim().ToLowerInvariant() switch
    {
        "light" => PanelPressLevel.Light,
        "medium" => PanelPressLevel.Medium,
        "hard" => PanelPressLevel.Hard,
        "firm" => PanelPressLevel.Firm,
        _ => null,
    };

    public static int Force(PanelPressLevel level, HidppForceButtonCapabilities caps) => level switch
    {
        PanelPressLevel.Light => caps.MinForce,
        PanelPressLevel.Medium => caps.DefaultForce,
        PanelPressLevel.Hard => Math.Min((int)Math.Round(caps.DefaultForce * 1.2, MidpointRounding.AwayFromZero), caps.MaxForce),
        _ => caps.MaxForce,
    };

    public static PanelPressLevel? FromForce(int force, HidppForceButtonCapabilities caps)
    {
        foreach (var level in All)
            if (Force(level, caps) == force)
                return level;
        return null;
    }

    public static byte[] WriteParams(int button, int force)
    {
        var l2 = (int)(force * 2.5);
        return new[]
        {
            (byte)Math.Clamp(button, 0, 255),
            (byte)Math.Clamp(force >> 8, 0, 255),
            (byte)Math.Clamp(force & 0xFF, 0, 255),
            (byte)Math.Clamp(l2 >> 8, 0, 255),
            (byte)Math.Clamp(l2 & 0xFF, 0, 255),
        };
    }

    public static bool MayWrite(HidppForceButtonCapabilities? caps) => caps?.CanChangeForce == true;
}
