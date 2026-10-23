using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Native;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Keyboards;

/// <summary>
/// A low-level keyboard hook that only listens, installed while the key tester page is on screen and removed when it leaves. It never blocks or changes a key (every event is passed on),
/// ignores keys Perch sent itself, and hands each event to the page; nothing is written anywhere. Create, use and dispose on the UI thread.
/// </summary>
internal sealed class KeyTestHook : IDisposable
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetKeyNameTextW(int lParam, StringBuilder name, int size);

    private readonly Action<KeyTestEvent> sink;
    private readonly HookProc proc;
    private IntPtr hook;

    public KeyTestHook(Action<KeyTestEvent> sink)
    {
        this.sink = sink;
        proc = Callback;
        hook = Win32.SetWindowsHookEx(Win32.WH_KEYBOARD_LL, proc, Win32.GetModuleHandle(null), 0);
        if (hook == IntPtr.Zero) Log.Warn("Key tester: could not listen for keys (error " + Marshal.GetLastWin32Error() + ")");
    }

    public bool Active => hook != IntPtr.Zero;

    private IntPtr Callback(int code, IntPtr wParam, IntPtr lParam)
    {
        try
        {
            if (code >= 0)
            {
                var k = Marshal.PtrToStructure<KBDLLHOOKSTRUCT>(lParam);
                var msg = (int)wParam;
                var injected = (k.Flags & Win32.LLKHF_INJECTED) != 0;
                if (!injected && msg is Win32.WM_KEYDOWN or Win32.WM_SYSKEYDOWN or Win32.WM_KEYUP or Win32.WM_SYSKEYUP)
                {
                    var ext = (k.Flags & 1) != 0;
                    var down = msg is Win32.WM_KEYDOWN or Win32.WM_SYSKEYDOWN;
                    sink(new KeyTestEvent((int)k.VkCode, (int)k.ScanCode, ext, down, k.Time, NameOf((int)k.ScanCode, ext, (int)k.VkCode)));
                }
            }
        }
        catch (Exception e) { Log.Warn("Key tester: " + e.Message); }
        return Win32.CallNextHookEx(hook, code, wParam, lParam);
    }

    private static string NameOf(int scan, bool extended, int vk)
    {
        var sb = new StringBuilder(64);
        var lParam = scan << 16 | (extended ? 1 << 24 : 0);
        return GetKeyNameTextW(lParam, sb, sb.Capacity) > 0 ? sb.ToString() : $"Key 0x{vk:X2}";
    }

    public void Dispose()
    {
        if (hook != IntPtr.Zero) { Win32.UnhookWindowsHookEx(hook); hook = IntPtr.Zero; }
    }
}

/// <summary>
/// A tester for any keyboard: each key as it goes down and up (name, scan code, virtual key, modifiers, times), what is held, the most held at once, the repeat delay and rate,
/// and chatter (the same key going down twice within a few milliseconds). Keys are shown on screen only, never written to disk or the log, and the page forgets them when it closes.
/// Only keys pressed while Perch's own window is in front are shown, so what is typed in other programs (a password, say) is never displayed.
/// </summary>
internal sealed class KeyTesterPage : PerchPage
{
    private readonly KeyTesterModel model = new();
    private KeyTestHook? hook;
    private TextBlock? last, held, stats, hint;
    private ListBox? list;
    private DispatcherTimer? idle;

    public override string Id => "keyboards.keytester";
    public override string Title => "Key Tester";
    public override SymbolRegular Icon => SymbolRegular.KeyboardLayoutFloat24;
    public override int Order => 85;
    public override string? Subtitle => "Press keys in this window to test any keyboard.";

    public override FrameworkElement Build(PageContext ctx)
    {
        Closed();
        model.Reset();
        last = Ui.Text("Press a key", 26, FontWeights.SemiBold, wrap: false);
        held = Ui.Text("", 14);
        stats = Ui.Text("", 13, secondary: true);
        hint = Ui.Caption("");
        list = new ListBox { MinHeight = 200, MaxHeight = 420 };
        var reset = Ui.ButtonFor("Clear", () => { model.Reset(); Refresh(); last!.Text = "Press a key"; }, SymbolRegular.ArrowReset24);
        var chatter = Ui.Row("Chatter", "A key that goes down again within this many milliseconds of coming up is reported.",
            new ComboBox { Width = 120, ItemsSource = new[] { "20 ms", "30 ms", "50 ms", "80 ms" }, SelectedIndex = 2 }.Also(c => c.SelectionChanged += (_, _) => model.ChatterMs = new[] { 20, 30, 50, 80 }[Math.Max(0, c.SelectedIndex)]));
        hook = new KeyTestHook(OnKey);
        // The hook only lists keys while Perch is in front: this line says which it is.
        idle = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(400) };
        idle.Tick += (_, _) => hint!.Text = hook is { Active: false } ? "Perch could not listen for keys on this PC." : InFront() ? "Listening. Keys are shown here only, and are forgotten when you leave this page." : "Click in this window to test: keys pressed in other programs are never shown.";
        idle.Start();
        var header = Ui.PageHeader(Title, Subtitle);
        var page = Ui.ScrollPage(header,
            Ui.Card(Ui.Stack(last, held, stats), 16).WithMargin(0, 0, 0, 12),
            hint, reset.WithMargin(0, 6, 0, 8), chatter,
            Ui.Section("Keys, newest first", "Down and up times are from the first key since this page opened or was cleared.", list));
        Refresh();
        return page;
    }

    private static bool InFront()
    {
        var fg = Win32.GetForegroundWindow();
        if (fg == IntPtr.Zero) return false;
        Win32.GetWindowThreadProcessId(fg, out var pid);
        return pid == Environment.ProcessId;
    }

    private void OnKey(KeyTestEvent e)
    {
        if (!InFront()) return;
        model.Process(e);
        if (e.Down && model.HeldCount > 0) last!.Text = e.Name;
        Refresh();
    }

    private void Refresh()
    {
        if (list == null || held == null || stats == null) return;
        held.Text = "Held now: " + (model.HeldCount == 0 ? "nothing" : string.Join(" + ", model.HeldNames));
        var rate = model.RepeatRate is double r ? $"{r:0.#} a second" : "not measured (hold a key down)";
        var delay = model.RepeatDelayMs is double d ? $"{d:0} ms" : "not measured";
        stats.Text = $"Most held at once (rollover): {model.MaxHeld}    Presses: {model.Presses}    Chatter: {model.ChatterCount}\nRepeat delay: {delay}    Repeat rate: {rate}";
        list.ItemsSource = model.Lines.Select(l => (l.Kind == KeyTestKind.Chatter ? "! " : "") + l.Text).ToList();
    }

    public override void Closed()
    {
        idle?.Stop(); idle = null;
        hook?.Dispose(); hook = null;
        model.Reset();                  // nothing the person pressed is kept
        if (list != null) list.ItemsSource = null;
        last = held = stats = hint = null; list = null;
    }
}
