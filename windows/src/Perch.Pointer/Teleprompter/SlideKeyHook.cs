using System.Runtime.InteropServices;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Native;

namespace Perch.Pointer.Teleprompter;

/// <summary>
/// Watches Page Up, Page Down and the arrow keys while the teleprompter follows a slideshow. It never blocks a key and keeps nothing.
/// Keys typed into Perch's own windows, or with Ctrl, Alt or Windows held, do not count.
/// </summary>
internal sealed class SlideKeyHook : IDisposable
{
    private readonly Dispatcher ui;
    private readonly Action<int> step;
    private readonly HookProc proc;
    private IntPtr hook;
    private Dispatcher? own;

    public SlideKeyHook(Dispatcher ui, Action<int> step)
    {
        this.ui = ui;
        this.step = step;
        proc = Callback;
        // Its own thread: a low-level hook on a busy UI thread delays typing everywhere, and Windows drops one that is too slow.
        var thread = new Thread(() =>
        {
            own = Dispatcher.CurrentDispatcher;
            hook = Win32.SetWindowsHookEx(Win32.WH_KEYBOARD_LL, proc, Win32.GetModuleHandle(null), 0);
            if (hook == IntPtr.Zero) Log.Warn("teleprompter: could not watch for slide keys (error " + Marshal.GetLastWin32Error() + ")");
            ready.Set();
            Dispatcher.Run();
            if (hook != IntPtr.Zero) Win32.UnhookWindowsHookEx(hook);
        }) { IsBackground = true, Name = "Perch slide keys", Priority = ThreadPriority.Highest };
        thread.Start();
        ready.Wait(TimeSpan.FromSeconds(2));
    }

    private readonly ManualResetEventSlim ready = new();

    private IntPtr Callback(int code, IntPtr wParam, IntPtr lParam)
    {
        try
        {
            if (code >= 0 && (int)wParam == Win32.WM_KEYDOWN)
            {
                var delta = Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(lParam).VkCode switch { 0x22 or 0x27 or 0x28 => 1, 0x21 or 0x25 or 0x26 => -1, _ => 0 };
                if (delta != 0 && !Held(0x11) && !Held(0x12) && !Held(0x5B) && !Held(0x5C) && !OwnWindowInFront())
                    ui.BeginInvoke(() => step(delta));
            }
        }
        catch (Exception e) { Log.Warn("teleprompter: slide key: " + e.Message); }
        return Win32.CallNextHookEx(hook, code, wParam, lParam);
    }

    private static bool Held(int vk) => (GetAsyncKeyState(vk) & 0x8000) != 0;

    private static bool OwnWindowInFront()
    {
        GetWindowThreadProcessId(GetForegroundWindow(), out var pid);
        return pid == (uint)Environment.ProcessId;
    }

    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);

    public void Dispose() => own?.BeginInvokeShutdown(DispatcherPriority.Send);
}
