using System.Runtime.InteropServices;
using Perch.Macros.Core;
using Perch.Platform;
using Perch.Platform.Native;

namespace Perch.Macros;

/// <summary>
/// SendInput for macros: keys by scan code (so a recorded key is the same key whatever the layout), mouse buttons, wheel and typed text.
/// Everything carries Perch's own mark (<see cref="Win32.PerchMagic"/>), so Perch's hooks ignore it. Nothing here logs what it sends.
/// It also remembers what is held, so a forced release at exit can let go of anything a stopped run did not.
/// </summary>
internal static class MacroInput
{
    private const uint KEYEVENTF_SCANCODE = 0x0008;
    private const uint XBUTTON1 = 1, XBUTTON2 = 2;
    /// <summary>Windows asks for 120 units per wheel notch and a notch is three lines by default, so a line is 40 units.</summary>
    public const int WheelUnitsPerLine = 40;
    /// <summary>Typed text goes out in small batches so a Stop is noticed between them.</summary>
    public const int TextChunk = 24;

    private static readonly int Size = Marshal.SizeOf<INPUT>();
    private static readonly object gate = new();
    private static readonly HashSet<int> heldKeys = new();
    private static readonly HashSet<MacroMouseButton> heldButtons = new();

    [DllImport("user32.dll")] private static extern uint MapVirtualKey(uint code, uint mapType);

    /// <summary>The scan code (with 0xE000 for an extended key) Windows gives a virtual key; 0 if it has none.</summary>
    public static uint ScanOfVirtualKey(int vk) => MapVirtualKey((uint)vk, 4);   // MAPVK_VK_TO_VSC_EX

    public static void Key(int usage, bool up)
    {
        if (UsageKeys.Resolve(usage) is not { } k) return;
        var flags = up ? Win32.KEYEVENTF_KEYUP : 0u;
        var input = new INPUT { Type = Win32.INPUT_KEYBOARD };
        if (k.UsesVirtualKey)
        {
            input.Keyboard = new KEYBDINPUT { Vk = (ushort)k.VirtualKey, Flags = flags, ExtraInfo = Win32.PerchMagic };
        }
        else
        {
            flags |= KEYEVENTF_SCANCODE | (k.Extended ? Win32.KEYEVENTF_EXTENDEDKEY : 0u);
            input.Keyboard = new KEYBDINPUT { Scan = (ushort)k.Scan, Flags = flags, ExtraInfo = Win32.PerchMagic };
        }
        Send(input);
        lock (gate) { if (up) heldKeys.Remove(usage); else heldKeys.Add(usage); }
    }

    public static void Mouse(MacroMouseButton button, bool up)
    {
        var (flags, data) = button switch
        {
            MacroMouseButton.Left => (up ? Win32.MOUSEEVENTF_LEFTUP : Win32.MOUSEEVENTF_LEFTDOWN, 0u),
            MacroMouseButton.Right => (up ? Win32.MOUSEEVENTF_RIGHTUP : Win32.MOUSEEVENTF_RIGHTDOWN, 0u),
            MacroMouseButton.Middle => (up ? Win32.MOUSEEVENTF_MIDDLEUP : Win32.MOUSEEVENTF_MIDDLEDOWN, 0u),
            MacroMouseButton.Back => (up ? Win32.MOUSEEVENTF_XUP : Win32.MOUSEEVENTF_XDOWN, XBUTTON1),
            _ => (up ? Win32.MOUSEEVENTF_XUP : Win32.MOUSEEVENTF_XDOWN, XBUTTON2),
        };
        Send(MouseInput(flags, data));
        lock (gate) { if (up) heldButtons.Remove(button); else heldButtons.Add(button); }
    }

    /// <summary>A burst of scrolling in lines: positive x is right, positive y is up.</summary>
    public static void Wheel(double xLines, double yLines)
    {
        var inputs = new List<INPUT>();
        var y = (int)Math.Round(yLines * WheelUnitsPerLine);
        var x = (int)Math.Round(xLines * WheelUnitsPerLine);
        if (y != 0) inputs.Add(MouseInput(Win32.MOUSEEVENTF_WHEEL, unchecked((uint)y)));
        if (x != 0) inputs.Add(MouseInput(Win32.MOUSEEVENTF_HWHEEL, unchecked((uint)x)));
        Send(inputs.ToArray());
    }

    /// <summary>Type some text as Unicode characters (so it works on any keyboard layout), a few at a time. <paramref name="shouldStop"/> is asked between batches.</summary>
    public static void TypeText(string text, Func<bool> shouldStop)
    {
        for (var i = 0; i < text.Length; i += TextChunk)
        {
            if (i > 0 && shouldStop()) return;
            var end = Math.Min(text.Length, i + TextChunk);
            var inputs = new List<INPUT>((end - i) * 2);
            for (var j = i; j < end; j++)
            {
                inputs.Add(Unicode(text[j], false));
                inputs.Add(Unicode(text[j], true));
            }
            Send(inputs.ToArray());
        }
    }

    /// <summary>Let go of every key and button a macro still holds. For exit, when a run did not finish in time.</summary>
    public static void ReleaseAllHeld()
    {
        int[] keys; MacroMouseButton[] buttons;
        lock (gate) { keys = heldKeys.ToArray(); buttons = heldButtons.ToArray(); }
        foreach (var b in buttons) { try { Mouse(b, true); } catch (Exception) { } }
        foreach (var k in keys) { try { Key(k, true); } catch (Exception) { } }
    }

    private static INPUT Unicode(char c, bool up) => new()
    {
        Type = Win32.INPUT_KEYBOARD,
        Keyboard = new KEYBDINPUT { Scan = c, Flags = Win32.KEYEVENTF_UNICODE | (up ? Win32.KEYEVENTF_KEYUP : 0u), ExtraInfo = Win32.PerchMagic },
    };

    private static INPUT MouseInput(uint flags, uint data = 0) =>
        new() { Type = Win32.INPUT_MOUSE, Mouse = new MOUSEINPUT { Flags = flags, MouseData = data, ExtraInfo = Win32.PerchMagic } };

    private static void Send(params INPUT[] inputs)
    {
        if (inputs.Length == 0) return;
        var sent = Win32.SendInput((uint)inputs.Length, inputs, Size);
        if (sent != inputs.Length) Log.Warn($"Macro input: SendInput sent {sent} of {inputs.Length} (an elevated window can block it)");
    }
}
