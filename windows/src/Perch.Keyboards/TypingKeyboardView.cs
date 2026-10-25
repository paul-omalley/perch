using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Keyboards.Core;

namespace Perch.Keyboards;

/// <summary>
/// The typing test's on-screen keyboard: a plain QWERTY (no keys are read from it, it only shows) where the next key is lit, Shift is lit when the next character needs it, and
/// after a test the keys that were missed are shaded red. Theme brushes only, so it suits light and dark. What it draws comes from <see cref="TypingKeyboardLayout"/>.
/// </summary>
internal sealed class TypingKeyboardView : StackPanel
{
    private const double KeySize = 34, Gap = 4;
    private readonly Dictionary<char, Border> caps = new();
    private readonly List<Border> shifts = new();

    public TypingKeyboardView()
    {
        HorizontalAlignment = HorizontalAlignment.Center;
        IsHitTestVisible = false;
        for (var r = 0; r < TypingKeyboardLayout.Rows.Count; r++)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(r == 3 ? 0 : TypingKeyboardLayout.Indents[r], 0, 0, Gap) };
            if (r == 3) row.Children.Add(Shift());
            foreach (var key in TypingKeyboardLayout.Rows[r]) { var cap = Cap(TypingKeyboardLayout.Cap(key), KeySize); caps[key] = cap; row.Children.Add(cap); }
            if (r == 3) row.Children.Add(Shift());
            Children.Add(row);
        }
        var space = Cap("space", 260);
        caps[' '] = space;
        Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(120, 0, 0, 0), Children = { space } });
        Show(null, null);
    }

    private Border Shift() { var b = Cap("⇧", 46); shifts.Add(b); return b; }

    private static Border Cap(string label, double width)
    {
        var text = new TextBlock { Text = label, FontSize = 13, FontWeight = FontWeights.Medium, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        var border = new Border { Width = width, Height = KeySize, CornerRadius = new CornerRadius(7), Margin = new Thickness(0, 0, Gap, 0), Child = text };
        return border;
    }

    /// <summary>Light the key under <paramref name="next"/> (and Shift if it needs it); with no next character, shade the keys in <paramref name="errors"/> instead.</summary>
    public void Show(char? next, IReadOnlyDictionary<char, int>? errors)
    {
        var target = next is char c ? TypingKeyboardLayout.KeyFor(c) : ((char Key, bool Shift)?)null;
        foreach (var (key, cap) in caps)
        {
            var lit = target is { } t && t.Key == key;
            Paint(cap, lit, lit ? 0 : errors == null ? 0 : TypingKeyboardLayout.Shade(errors, key));
        }
        foreach (var s in shifts) Paint(s, target?.Shift == true, 0, shiftHint: true);
    }

    private static void Paint(Border cap, bool lit, double shade, bool shiftHint = false)
    {
        var label = (TextBlock)cap.Child;
        if (lit)
        {
            if (shiftHint) cap.Background = new SolidColorBrush(Color.FromArgb(0x8C, 0x00, 0x78, 0xD4));
            else cap.SetResourceReference(Border.BackgroundProperty, "AccentFillColorDefaultBrush");
            label.SetResourceReference(TextBlock.ForegroundProperty, "TextOnAccentFillColorPrimaryBrush");
        }
        else
        {
            if (shade > 0) cap.Background = new SolidColorBrush(Color.FromArgb((byte)Math.Round(255 * shade), 0xE5, 0x39, 0x35));
            else cap.SetResourceReference(Border.BackgroundProperty, "ControlFillColorSecondaryBrush");
            label.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
        }
    }
}
