using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows.Interop;

namespace Perch.Platform.Native;

/// <summary>
/// One system-wide hotkey, registered with RegisterHotKey on a message-only window of its own. Make it, register it, and handle <see cref="Pressed"/>.
/// It must be created and used on the UI thread (the thread that runs the message loop). Dispose it to give the key back.
/// Nothing here sees any other key: Windows tells the window only when this exact combination is pressed, and the combination is never logged.
/// </summary>
public sealed class GlobalHotKey : IDisposable
{
    private const int WM_HOTKEY = 0x0312;
    private static readonly IntPtr HWND_MESSAGE = new(-3);
    private static int nextId = 0x5000;

    [DllImport("user32.dll", SetLastError = true)] private static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint vk);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool UnregisterHotKey(IntPtr hwnd, int id);

    private readonly int id = Interlocked.Increment(ref nextId);
    private HwndSource? source;
    private bool disposed;

    /// <summary>Raised on the UI thread when the combination is pressed.</summary>
    public event Action? Pressed;

    public bool IsRegistered { get; private set; }

    /// <summary>The Windows error number when the last <see cref="Register"/> failed (1409 means another program already has that combination), else 0.</summary>
    public int LastError { get; private set; }

    /// <summary>Take the combination. Any earlier one is given back first. False when Windows refuses (another program has it); see <see cref="LastError"/>.</summary>
    public bool Register(uint modifiers, uint vk)
    {
        Unregister();
        if (disposed || vk == 0) return false;
        try
        {
            if (source == null)
            {
                source = new HwndSource(new HwndSourceParameters("PerchGlobalHotKey") { ParentWindow = HWND_MESSAGE, Width = 0, Height = 0, WindowStyle = 0 });
                source.AddHook(WndProc);
            }
            if (RegisterHotKey(source.Handle, id, modifiers, vk)) { IsRegistered = true; LastError = 0; return true; }
            LastError = Marshal.GetLastWin32Error();
            Log.Warn("Could not register a global hotkey: " + new Win32Exception(LastError).Message);
        }
        catch (Exception e)
        {
            LastError = -1;
            Log.Warn("Could not register a global hotkey: " + e.Message);
        }
        return false;
    }

    public void Unregister()
    {
        if (!IsRegistered || source == null) { IsRegistered = false; return; }
        try { UnregisterHotKey(source.Handle, id); }
        catch (Exception e) { Log.Warn("Could not give back a global hotkey: " + e.Message); }
        IsRegistered = false;
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_HOTKEY && wParam.ToInt32() == id)
        {
            handled = true;
            try { Pressed?.Invoke(); }
            catch (Exception e) { Log.Error("A hotkey handler failed", e); }
        }
        return IntPtr.Zero;
    }

    public void Dispose()
    {
        if (disposed) return;
        Unregister();
        disposed = true;
        try { source?.RemoveHook(WndProc); source?.Dispose(); }
        catch (Exception e) { Log.Warn("Could not close a hotkey window: " + e.Message); }
        source = null;
        Pressed = null;
    }
}
