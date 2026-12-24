using System.Runtime.InteropServices;
using System.Windows.Threading;
using Perch.Platform.Native;
using Perch.Pointer.Core;

namespace Perch.Pointer;

/// <summary>
/// The cheat sheet's shortcut, which is held. Windows only says when a hotkey is pressed, so while it is down the one key is asked about a few
/// times a second to see it come up. Make and use it on the UI thread.
/// </summary>
internal sealed class CheatSheetHotKey : IDisposable
{
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int vk);

    private readonly GlobalHotKey hotKey = new();
    private readonly DispatcherTimer watch = new() { Interval = TimeSpan.FromMilliseconds(40) };
    private HotKeySpec? registered;
    private readonly Action released;

    public CheatSheetHotKey(Action pressed, Action released)
    {
        this.released = released;
        hotKey.Pressed += () => { if (watch.IsEnabled) return; pressed(); watch.Start(); };
        watch.Tick += (_, _) =>
        {
            if (registered is { } key && (GetAsyncKeyState((int)key.Vk) & 0x8000) != 0) return;
            watch.Stop();
            released();
        };
    }

    public void Apply(CheatSheetSettings s)
    {
        var wanted = HotKeySpec.From(s.KeyCode, s.Modifiers);
        if (Equals(wanted, registered)) return;
        if (watch.IsEnabled) { watch.Stop(); released(); }
        hotKey.Unregister();
        registered = wanted is { } spec && hotKey.Register(spec.Modifiers, spec.Vk) ? spec : null;
    }

    public void Dispose()
    {
        watch.Stop();
        hotKey.Dispose();
    }
}
