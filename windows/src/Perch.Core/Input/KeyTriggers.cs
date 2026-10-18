namespace Perch.Core.Input;

/// <summary>
/// A <c>key</c> trigger stores a macOS virtual key code in the shared config. The keys that matter for mice are the
/// ones a button is macro'd to send: F13 to F20. This maps those to Windows virtual keys (F13 is 0x7C).
/// </summary>
public static class KeyTriggers
{
    private static readonly (int Mac, ushort Vk)[] Pairs =
    {
        (105, 0x7C), (107, 0x7D), (113, 0x7E), (106, 0x7F), (64, 0x80), (79, 0x81), (80, 0x82), (90, 0x83),
    };

    public static int? MacCodeFor(ushort windowsVk)
    {
        foreach (var (mac, vk) in Pairs) if (vk == windowsVk) return mac;
        return null;
    }

    public static ushort? WindowsVkFor(int macCode)
    {
        foreach (var (mac, vk) in Pairs) if (mac == macCode) return vk;
        return null;
    }

    public static bool IsWatchedVk(ushort vk) => vk >= 0x7C && vk <= 0x83;
}
