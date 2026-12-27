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

    private static readonly (string Name, ushort Vk)[] ModifierKeys =
    {
        ("control", 0xA2), ("control", 0xA3), ("option", 0xA4), ("option", 0xA5), ("shift", 0xA0), ("shift", 0xA1), ("command", 0x5B), ("command", 0x5C),
    };

    private static bool IsDown(ushort vk) => (GetAsyncKeyState(vk) & 0x8000) != 0;

    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int vk);

    // While Perch has the keys lifted the system reads them as up, so what the person is physically holding is remembered here.
    private static volatile HashSet<ushort>? lifted;

    /// <summary>The keyboard hook saw a real key come up: a lifted modifier let go of must not be pressed again.</summary>
    public static void NotePhysicalKeyUp(ushort vk)
    {
        var l = lifted;
        if (l != null) lock (l) l.Remove(vk);
    }

    private static bool IsHeld(ushort vk)
    {
        var l = lifted;
        if (l != null) lock (l) if (l.Contains(vk)) return true;
        return IsDown(vk);
    }

    /// <summary>The modifiers held right now, by the names <c>modifierBindings</c> uses.</summary>
    public static IReadOnlyList<string> HeldModifierNames() => ModifierKeys.Where(m => IsHeld(m.Vk)).Select(m => m.Name).Distinct().ToList();

    /// <summary>
    /// Release the held modifiers until disposed, so an action is not sent with them. An unassigned key tapped before the release
    /// and again after the press stops Alt or the Windows key from opening a menu or Start. Null if one is already in force.
    /// </summary>
    public static IDisposable? LiftModifiers()
    {
        if (lifted != null) return null;
        var held = ModifierKeys.Where(m => IsDown(m.Vk)).Select(m => m.Vk).ToList();
        lifted = new HashSet<ushort>(held);
        Tap(new ushort[] { 0xE8 });
        ChordUp(held);
        return new Restore();
    }

    private sealed class Restore : IDisposable
    {
        public void Dispose()
        {
            var l = lifted;
            if (l == null) return;
            lock (l)
            {
                ChordDown(l.ToList());
                Tap(new ushort[] { 0xE8 });
                lifted = null;
            }
        }
    }

    /// <summary>Send presses and releases in one go, in the order given.</summary>
    public static void Strokes(IReadOnlyList<Perch.Core.KeyStroke> strokes) => Send(strokes.Select(k => Key(k.Vk, !k.Down)).ToArray());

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

    /// <summary>Move the cursor relatively by (dx, dy) pixels, stamped as Perch's own so hooks and Raw Input ignore it.</summary>
    public static void MouseMoveRelative(int dx, int dy)
    {
        if (dx == 0 && dy == 0) return;
        Send(new INPUT { Type = Win32.INPUT_MOUSE, Mouse = new MOUSEINPUT { Dx = dx, Dy = dy, Flags = 0x0001u /* MOUSEEVENTF_MOVE */, ExtraInfo = Win32.PerchMagic } });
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

    private const ushort UnassignedMaskVk = 0xE8;
    private static readonly ushort[] HyperModifiers = { VirtualKeys.LControl, VirtualKeys.LMenu, VirtualKeys.LWin, VirtualKeys.LShift };

    /// <summary>Hold Left Ctrl, Alt, Win and Shift together, stamped as Perch's own.</summary>
    public static void SendHyperDown() => ChordDown(HyperModifiers);

    /// <summary>Release the four Hyper modifiers; when no keyboard chord was used, tap VK 0xE8 first so Start/Alt menus stay shut.</summary>
    public static void SendHyperUp(bool keyboardChordUsed)
    {
        var list = new List<INPUT>(HyperModifiers.Length + 2);
        if (!keyboardChordUsed)
        {
            list.Add(Key(UnassignedMaskVk, false));
            list.Add(Key(UnassignedMaskVk, true));
        }
        for (var i = HyperModifiers.Length - 1; i >= 0; i--)
            list.Add(Key(HyperModifiers[i], true));
        Send(list.ToArray());
    }

    /// <summary>Toggle Caps Lock via Perch-tagged synthetic input so hooks ignore it.</summary>
    public static void SendCapsLockToggle() => Tap(new[] { VirtualKeys.CapsLock });

    /// <summary>Tap Escape via Perch-tagged synthetic input.</summary>
    public static void SendEscapeTap() => Tap(new[] { VirtualKeys.Escape });
}
