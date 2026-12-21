using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Perch.Core.Actions;
using Perch.Platform.Ui;

namespace Perch.Windows.Pages;

/// <summary>
/// A box that records a keyboard shortcut for a button: click it, then press the keys. It shows the shortcut as Windows people read it ("Ctrl + Alt + T")
/// and hands back the text the planner runs ("ctrl+alt+t"). Windows keeps some combinations for itself (Win+L, Ctrl+Alt+Delete, Alt+Tab): those never
/// reach the box, which is why the picker also keeps a text box to type them in.
/// </summary>
internal sealed class ChordRecorder : StackPanel
{
    private readonly System.Windows.Controls.Button box;
    private readonly TextBlock note = new() { Margin = new Thickness(0, 4, 0, 0), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed, MaxWidth = 420 };
    private readonly Action<string?> changed;
    private string? chord;
    private bool recording;

    public ChordRecorder(string? chord, Action<string?> changed)
    {
        this.chord = chord; this.changed = changed;
        box = new System.Windows.Controls.Button { MinWidth = 220, Focusable = true, HorizontalContentAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) };
        System.Windows.Automation.AutomationProperties.SetName(box, "Shortcut");
        box.Click += (_, _) => Begin();
        box.PreviewKeyDown += OnKey;
        box.LostKeyboardFocus += (_, _) => { if (recording) End(); };
        var hyper = Ui.ButtonFor("Hyper", () =>
        {
            if (string.IsNullOrWhiteSpace(chord)) return;
            var keys = Perch.Core.Actions.VirtualKeys.ParseChord(chord);
            if (keys == null || keys.Length == 0) return;
            var nonMod = keys.FirstOrDefault(k => !Perch.Core.Actions.VirtualKeys.IsModifier(k));
            if (nonMod == 0) return;
            var allFour = keys.Contains(Perch.Core.Actions.VirtualKeys.LControl)
                && keys.Contains(Perch.Core.Actions.VirtualKeys.LMenu)
                && keys.Contains(Perch.Core.Actions.VirtualKeys.LShift)
                && keys.Contains(Perch.Core.Actions.VirtualKeys.LWin);
            chord = ChordText.FromKeys(!allFour, !allFour, !allFour, !allFour, nonMod);
            End();
            this.changed(chord);
        });
        hyper.Margin = new Thickness(0, 0, 8, 0);
        var clear = Ui.ButtonFor("Clear", () => { this.chord = null; End(); this.changed(null); });
        Orientation = Orientation.Vertical;
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(box); row.Children.Add(hyper); row.Children.Add(clear);
        Children.Add(row); Children.Add(note);
        End();
    }

    /// <summary>Show a shortcut that was typed in the text box beside this one.</summary>
    public void Set(string? text) { chord = string.IsNullOrWhiteSpace(text) ? null : text.Trim(); if (!recording) End(); }

    private void Begin()
    {
        recording = true;
        box.Content = "Press the keys...";
        note.Visibility = Visibility.Collapsed;
        box.Focus();
        Keyboard.Focus(box);
    }

    private void End()
    {
        recording = false;
        box.Content = string.IsNullOrWhiteSpace(chord) ? "Click, then press the keys" : ChordText.Describe(chord);
    }

    private void Say(string text) { note.Text = text; note.Visibility = Visibility.Visible; }

    private void OnKey(object sender, KeyEventArgs e)
    {
        if (!recording) return;
        e.Handled = true;
        var key = e.Key switch { Key.System => e.SystemKey, Key.ImeProcessed => e.ImeProcessedKey, Key.DeadCharProcessed => e.DeadCharProcessedKey, _ => e.Key };
        if (key is Key.LeftCtrl or Key.RightCtrl or Key.LeftAlt or Key.RightAlt or Key.LeftShift or Key.RightShift or Key.LWin or Key.RWin or Key.None) return;   // wait for the real key
        if (key == Key.Escape && Keyboard.Modifiers == ModifierKeys.None) { End(); return; }
        var vk = KeyInterop.VirtualKeyFromKey(key);
        var m = Keyboard.Modifiers;
        var text = vk is > 0 and < 256
            ? ChordText.FromKeys((m & ModifierKeys.Control) != 0, (m & ModifierKeys.Alt) != 0, (m & ModifierKeys.Shift) != 0, (m & ModifierKeys.Windows) != 0, (ushort)vk)
            : null;
        if (text == null) { Say("That key has no name Perch can use. Try another, or type the shortcut in the box below."); return; }
        chord = text;
        End();
        note.Visibility = Visibility.Collapsed;
        changed(chord);
    }
}
