using System.Runtime.InteropServices;
using Perch.Core.Actions;
using Perch.Platform;
using Perch.Platform.Native;

namespace Perch.Input;

/// <summary>Sends keystrokes, clicks, wheel notches and typed text with SendInput. Everything is marked as Perch's own.</summary>
public static class InputSender
{
    private static readonly int Size = Marshal.SizeOf<INPUT>();

    private static INPUT Key(ushort vk, bool up)
    {
        var flags = (up ? Win32.KEYEVENTF_KEYUP : 0u) | (VirtualKeys.IsExtended(vk) ? Win32.KEYEVENTF_EXTENDEDKEY : 0u);
        return new INPUT { Type = Win32.INPUT_KEYBOARD, Keyboard = new KEYBDINPUT { Vk = vk, Flags = flags, ExtraInfo = Win32.PerchMagic } };
    }

    private static INPUT Mouse(uint flags, uint data = 0) =>
        new() { Type = Win32.INPUT_MOUSE, Mouse = new MOUSEINPUT { Flags = flags, MouseData = data, ExtraInfo = Win32.PerchMagic } };

    private static void Send(params INPUT[] inputs)
    {
        if (inputs.Length == 0) return;
        var sent = Win32.SendInput((uint)inputs.Length, inputs, Size);
        if (sent != inputs.Length) Log.Warn($"SendInput sent {sent} of {inputs.Length} (error {Marshal.GetLastWin32Error()}; an elevated window can block it)");
    }

    /// <summary>Press the keys in order and leave them down.</summary>
    public static void ChordDown(IReadOnlyList<ushort> keys) => Send(keys.Select(k => Key(k, false)).ToArray());

    /// <summary>Release the keys in reverse order.</summary>
    public static void ChordUp(IReadOnlyList<ushort> keys) => Send(keys.Reverse().Select(k => Key(k, true)).ToArray());

    public static void Tap(IReadOnlyList<ushort> keys)
    {
        ChordDown(keys);
        ChordUp(keys);
    }

    public static void Click(int button, int count)
    {
        for (var i = 0; i < count; i++)
        {
            switch (button)
            {
                case 0: Send(Mouse(Win32.MOUSEEVENTF_LEFTDOWN), Mouse(Win32.MOUSEEVENTF_LEFTUP)); break;
                case 1: Send(Mouse(Win32.MOUSEEVENTF_RIGHTDOWN), Mouse(Win32.MOUSEEVENTF_RIGHTUP)); break;
                case 2: Send(Mouse(Win32.MOUSEEVENTF_MIDDLEDOWN), Mouse(Win32.MOUSEEVENTF_MIDDLEUP)); break;
                case 3: Send(Mouse(Win32.MOUSEEVENTF_XDOWN, 1), Mouse(Win32.MOUSEEVENTF_XUP, 1)); break;
                case 4: Send(Mouse(Win32.MOUSEEVENTF_XDOWN, 2), Mouse(Win32.MOUSEEVENTF_XUP, 2)); break;
            }
        }
    }

    /// <summary>One notch of vertical (dy) and horizontal (dx) wheel, positive up and right.</summary>
    public static void Wheel(int dx, int dy)
    {
        if (dy != 0) Send(Mouse(Win32.MOUSEEVENTF_WHEEL, unchecked((uint)(dy * 120))));
        if (dx != 0) Send(Mouse(Win32.MOUSEEVENTF_HWHEEL, unchecked((uint)(dx * 120))));
    }

    /// <summary>
    /// Wheel movement in raw Windows units (120 is one notch; smaller values are the high resolution steps modern apps accept),
    /// positive up and right. Used by scroll mode and smooth scrolling. Marked as Perch's own, so the hooks ignore it.
    /// </summary>
    public static void WheelUnits(int horizontal, int vertical)
    {
        if (horizontal != 0 && vertical != 0)
            Send(Mouse(Win32.MOUSEEVENTF_WHEEL, unchecked((uint)vertical)), Mouse(Win32.MOUSEEVENTF_HWHEEL, unchecked((uint)horizontal)));
        else if (vertical != 0) Send(Mouse(Win32.MOUSEEVENTF_WHEEL, unchecked((uint)vertical)));
        else if (horizontal != 0) Send(Mouse(Win32.MOUSEEVENTF_HWHEEL, unchecked((uint)horizontal)));
    }

    /// <summary>Type text as Unicode characters, so it works whatever the keyboard layout. The text is never logged.</summary>
    public static void TypeText(string text)
    {
        var list = new List<INPUT>();
        foreach (var ch in text)
        {
            var down = new INPUT { Type = Win32.INPUT_KEYBOARD, Keyboard = new KEYBDINPUT { Scan = ch, Flags = Win32.KEYEVENTF_UNICODE, ExtraInfo = Win32.PerchMagic } };
            var up = new INPUT { Type = Win32.INPUT_KEYBOARD, Keyboard = new KEYBDINPUT { Scan = ch, Flags = Win32.KEYEVENTF_UNICODE | Win32.KEYEVENTF_KEYUP, ExtraInfo = Win32.PerchMagic } };
            list.Add(down); list.Add(up);
        }
        Send(list.ToArray());
    }
}
