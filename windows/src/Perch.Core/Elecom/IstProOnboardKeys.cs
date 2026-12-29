namespace Perch.Core.Elecom;

/// <summary>
/// The IST Pro's buttons 6 to 8 send nothing Windows understands by default. Stored on the mouse itself (Mouse Assistant,
/// Hardware Mode, over the USB cable), each sends a key no ordinary typing uses, and Perch treats that key as the button.
/// This replaces configuring ELECOM's filter driver, which blue screened (bug check 0x10D in ElcMouFilter.sys) when it
/// passed a button press to Perch.
/// </summary>
public static class IstProOnboardKeys
{
    public const ushort VkMultiply = 0x6A;   // numpad *   : button 6
    public const ushort VkPause = 0x13;      // Pause      : button 7
    public const ushort VkScroll = 0x91;     // ScrollLock : button 8

    /// <summary>The 0-based button a virtual key stands for, or null if it is an ordinary key.</summary>
    public static int? ButtonFor(ushort vk) => vk switch
    {
        VkMultiply => 5,
        VkPause => 6,
        VkScroll => 7,
        _ => null,
    };
}
