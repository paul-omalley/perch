using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;

namespace Perch.Pointer.Pages;

/// <summary>A box that records a shortcut: click it, press the keys (shared by the Mouse Jump row on the Pointer tools page and the cursor ring's on and off shortcut). Shows it as Windows people read it ("Ctrl + Alt + J") and stores it as the shared config does (a Mac key code and modifier names).</summary>
internal sealed class ShortcutRecorder : StackPanel
{
    private readonly System.Windows.Controls.Button box;
    private readonly System.Windows.Controls.TextBlock note = new() { Margin = new Thickness(0, 4, 0, 0), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed, MaxWidth = 260 };
    private readonly Action<int?, IReadOnlyList<string>> changed;
    private int? code;
    private IReadOnlyList<string> modifiers;
    private bool recording;

    public ShortcutRecorder(int? keyCode, IReadOnlyList<string> modifierNames, Action<int?, IReadOnlyList<string>> changed)
    {
        code = keyCode; modifiers = modifierNames; this.changed = changed;
        box = new System.Windows.Controls.Button { MinWidth = 200, Focusable = true, HorizontalContentAlignment = HorizontalAlignment.Center };
        System.Windows.Automation.AutomationProperties.SetName(box, "Shortcut");
        box.Click += (_, _) => Begin();
        box.PreviewKeyDown += OnKey;
        box.LostKeyboardFocus += (_, _) => { if (recording) End(); };
        var hyper = Ui.ButtonFor("Hyper", () =>
        {
            var isHyper = Perch.Pointer.Core.HyperKey.ShortcutModifiers.IsHyper(modifiers);
            modifiers = isHyper ? Array.Empty<string>() : Perch.Pointer.Core.HyperKey.ShortcutModifiers.Hyper.ToList();
            End();
            if (code != null) changed(code, modifiers);
        });
        hyper.Margin = new Thickness(8, 0, 0, 0);
        var clear = Ui.ButtonFor("Clear", () => { code = null; modifiers = Array.Empty<string>(); End(); changed(null, modifiers); });
        clear.Margin = new Thickness(8, 0, 0, 0);
        Orientation = Orientation.Vertical;
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(box); row.Children.Add(hyper); row.Children.Add(clear);
        Children.Add(row); Children.Add(note);
        End();
    }

    private void Begin()
    {
        recording = true;
        box.Content = "Press the keys...";
        note.Visibility = Visibility.Collapsed;
        box.Focus();
    }

    private void End()
    {
        recording = false;
        box.Content = MacKeyMap.Describe(code, modifiers) ?? "Not set";
    }

    private void Say(string text) { note.Text = text; note.Visibility = Visibility.Visible; }

    private void OnKey(object sender, KeyEventArgs e)
    {
        if (!recording) return;
        e.Handled = true;
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        if (key is Key.LeftCtrl or Key.RightCtrl or Key.LeftAlt or Key.RightAlt or Key.LeftShift or Key.RightShift or Key.LWin or Key.RWin or Key.None) return;   // wait for the real key
        if (key == Key.Escape) { End(); return; }
        var vk = KeyInterop.VirtualKeyFromKey(key);
        var mac = vk is > 0 and < 256 ? MacKeyMap.MacCode((ushort)vk) : null;
        if (mac == null) { Say("That key cannot be used for a shortcut. Try a letter, a number, an F key or an arrow."); return; }
        uint flags = 0;
        var m = Keyboard.Modifiers;
        if ((m & ModifierKeys.Control) != 0) flags |= MacKeyMap.ModControl;
        if ((m & ModifierKeys.Alt) != 0) flags |= MacKeyMap.ModAlt;
        if ((m & ModifierKeys.Shift) != 0) flags |= MacKeyMap.ModShift;
        if ((m & ModifierKeys.Windows) != 0) flags |= MacKeyMap.ModWin;
        var isFunctionKey = vk is >= 0x70 and <= 0x87;
        if (flags == 0 && !isFunctionKey) { Say("Hold Ctrl, Alt, Shift or the Windows key as well, so the key still works everywhere else."); return; }
        code = mac;
        modifiers = MacKeyMap.ModifierNames(flags);
        End();
        note.Visibility = Visibility.Collapsed;
        changed(code, modifiers);
    }
}

/// <summary>The shortcut row the presenting tools' pages share: a recorder, with a notice under it when Windows would not give the shortcut (another program, or another Perch tool, has it). No tool has a shortcut until one is set.</summary>
internal static class ToolShortcutRow
{
    public static UIElement Make(PresentingTool tool, string title, string description, int? code, IReadOnlyList<string> mods, Action<int?, List<string>> store, Action commit)
    {
        var problems = new StackPanel();
        void Refresh()
        {
            problems.Children.Clear();
            if (PointerFeature.Current?.ToolShortcutProblem(tool) is { } problem) problems.Children.Add(Ui.Notice(problem, StatusTone.Warning));
        }
        Refresh();
        var row = Ui.Row(title, description + " Click the box, then press the keys. Use Ctrl, Alt, Shift or the Windows key with another key. Alt is Option on a Mac, and the Windows key is Command.",
            new ShortcutRecorder(code, mods, (c, m) =>
            {
                store(c, m.ToList());
                commit();
                // Windows says whether it took the shortcut a moment after the setting is saved.
                var wait = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
                wait.Tick += (_, _) => { wait.Stop(); Refresh(); };
                wait.Start();
            }));
        var panel = new StackPanel();
        panel.Children.Add(row);
        panel.Children.Add(problems);
        return panel;
    }
}
