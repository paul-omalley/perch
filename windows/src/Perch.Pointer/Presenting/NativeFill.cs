using System.Runtime.InteropServices;

namespace Perch.Pointer.Presenting;

/// <summary>
/// The plain Win32 windows Focus Dim is built from. Each is a popup with a solid class background brush (so Windows paints it, no WPF), layered (so its
/// strength is a window alpha that the compositor applies on the graphics card), click-through, never active, topmost and hidden until placed. Moving one
/// with SetWindowPos does no repainting at all; resizing one only fills the new area with a flat colour. Two kinds share one window procedure: the tint
/// (the colour of the dimming) and the frost (black, which is glass once the frame is extended over it, carrying the blur accent, see <see cref="BlurPiece"/>).
/// All of this runs on the UI thread, whose message loop the windows use.
/// </summary>
internal static class NativeFill
{
    private delegate IntPtr WndProc(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct WndClassEx
    {
        public int Size; public uint Style; public IntPtr Proc; public int ClassExtra, WindowExtra;
        public IntPtr Instance, Icon, Cursor, Background; public string? MenuName; public string ClassName; public IntPtr IconSmall;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] private static extern ushort RegisterClassExW(ref WndClassEx cls);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateWindowExW(uint exStyle, string className, string title, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern IntPtr DefWindowProcW(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", EntryPoint = "SetClassLongPtrW")] private static extern IntPtr SetClassLongPtr(IntPtr hwnd, int index, IntPtr value);
    [DllImport("user32.dll")] private static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint colour, byte alpha, uint flags);
    [DllImport("user32.dll")] private static extern bool InvalidateRect(IntPtr hwnd, IntPtr rect, bool erase);
    [DllImport("user32.dll")] private static extern bool UpdateWindow(IntPtr hwnd);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateSolidBrush(uint colourRef);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr obj);
    [DllImport("gdi32.dll")] private static extern IntPtr GetStockObject(int index);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr GetModuleHandleW(string? name);

    private const uint WS_POPUP = 0x80000000;
    private const uint WS_EX_TOPMOST = 0x8, WS_EX_TRANSPARENT = 0x20, WS_EX_TOOLWINDOW = 0x80, WS_EX_LAYERED = 0x80000, WS_EX_NOACTIVATE = 0x08000000;
    private const uint WM_MOUSEACTIVATE = 0x21, WM_NCHITTEST = 0x84;
    private const uint LWA_ALPHA = 2;
    private const int GCLP_HBRBACKGROUND = -10, BLACK_BRUSH = 4;

    private const string TintClass = "PerchFocusDimTint", FrostClass = "PerchFocusDimFrost";

    private static readonly WndProc proc = Proc;             // held so the delegate is never collected while the classes exist
    private static bool registered;
    private static IntPtr tintBrush;
    private static uint wantedColour, appliedColour;          // COLORREF: 0x00BBGGRR

    private static IntPtr Proc(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam)
    {
        if (message == WM_NCHITTEST) return new IntPtr(-1);                 // HTTRANSPARENT: the mouse goes to whatever is underneath
        if (message == WM_MOUSEACTIVATE) return new IntPtr(3);             // MA_NOACTIVATE
        return DefWindowProcW(hwnd, message, wParam, lParam);
    }

    private static void EnsureClasses()
    {
        if (registered) return;
        var instance = GetModuleHandleW(null);
        tintBrush = CreateSolidBrush(wantedColour); appliedColour = wantedColour;
        Register(TintClass, tintBrush, instance);
        Register(FrostClass, GetStockObject(BLACK_BRUSH), instance);
        registered = true;
    }

    private static void Register(string name, IntPtr brush, IntPtr instance)
    {
        var cls = new WndClassEx { Size = Marshal.SizeOf<WndClassEx>(), Proc = Marshal.GetFunctionPointerForDelegate(proc), Instance = instance, Background = brush, ClassName = name };
        if (RegisterClassExW(ref cls) == 0)
        {
            var error = Marshal.GetLastWin32Error();
            if (error != 1410) throw new InvalidOperationException("Could not register the Focus Dim window class " + name + " (error " + error + ")");   // 1410: it is already there
        }
    }

    private static IntPtr Make(string className, uint alpha)
    {
        EnsureClasses();
        var hwnd = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_NOACTIVATE, className, "", WS_POPUP, 0, 0, 1, 1, IntPtr.Zero, IntPtr.Zero, GetModuleHandleW(null), IntPtr.Zero);
        if (hwnd == IntPtr.Zero) throw new InvalidOperationException("Could not make a Focus Dim window (error " + Marshal.GetLastWin32Error() + ")");
        SetLayeredWindowAttributes(hwnd, 0, (byte)alpha, LWA_ALPHA);
        return hwnd;
    }

    /// <summary>A new, hidden tint window (flat colour, fully clear until its alpha is set).</summary>
    public static IntPtr MakeTint()
    {
        return Make(TintClass, 0);
    }

    /// <summary>A new, hidden frost window (black, fully clear until its alpha is set). The caller turns the glass and the blur accent on.</summary>
    public static IntPtr MakeFrost() => Make(FrostClass, 255);

    public static void Destroy(IntPtr hwnd) { try { DestroyWindow(hwnd); } catch { /* already gone */ } }

    public static void SetAlpha(IntPtr hwnd, byte alpha) => SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);

    /// <summary>
    /// The colour of every tint window. Done on the window class, so one call recolours them all; <paramref name="anyTint"/> is any tint window (a class has to be
    /// changed through a window; zero when there is none yet, and the colour is then used from the next time there is one). True when the colour of windows already up changed,
    /// so the caller can have them repainted.
    /// </summary>
    public static bool SetTintColour(IntPtr anyTint, byte r, byte g, byte b)
    {
        wantedColour = (uint)(r | (g << 8) | (b << 16));
        if (!registered || anyTint == IntPtr.Zero || wantedColour == appliedColour) return false;
        var brush = CreateSolidBrush(wantedColour);
        var old = SetClassLongPtr(anyTint, GCLP_HBRBACKGROUND, brush);
        tintBrush = brush; appliedColour = wantedColour;
        if (old != IntPtr.Zero) DeleteObject(old);
        return true;
    }

    /// <summary>Make the window repaint now, from its class colour (after a resize, so the new area is never seen unpainted).</summary>
    public static void PaintNow(IntPtr hwnd) { InvalidateRect(hwnd, IntPtr.Zero, true); UpdateWindow(hwnd); }

    /// <summary>Repaint only what Windows already marked as needing it.</summary>
    public static void Update(IntPtr hwnd) => UpdateWindow(hwnd);
}
