using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;
using MessageBoxButton = System.Windows.MessageBoxButton;
using MessageBoxImage = System.Windows.MessageBoxImage;
using MessageBoxResult = System.Windows.MessageBoxResult;

namespace Perch.Keyboards;

/// <summary>Small controls the keyboard pages share. Custom drawing uses theme brushes (looked up live) so it follows light and dark.</summary>
internal static class KeyboardUi
{
    // ---- key caps

    private static SolidColorBrush Tint(byte r, byte g, byte b, byte a)
    {
        var brush = new SolidColorBrush(Color.FromArgb(a, r, g, b));
        brush.Freeze();
        return brush;
    }

    /// <summary>The border of a key the person is asked to hold (to unlock a Vial keyboard).</summary>
    private static readonly SolidColorBrush HoldBorder = Tint(0xE0, 0x8A, 0x00, 0xFF);

    private static readonly SolidColorBrush Blue = Tint(0x2B, 0x7F, 0xD8, 0x55), Green = Tint(0x2E, 0xA0, 0x43, 0x55), Orange = Tint(0xE0, 0x8A, 0x00, 0x66),
        Purple = Tint(0x8E, 0x5B, 0xD6, 0x55), Pink = Tint(0xD6, 0x4F, 0x9B, 0x55), Faint = Tint(0x80, 0x80, 0x80, 0x1A);

    /// <summary>The tint a kind of key is drawn with, or null for an ordinary key (drawn with the theme's control fill).</summary>
    public static Brush? TintFor(KeyKind kind) => kind switch
    {
        KeyKind.None or KeyKind.Transparent => Faint,
        KeyKind.Modifier or KeyKind.Wrapped or KeyKind.ModTap or KeyKind.OneShotMod => Blue,
        KeyKind.Layer or KeyKind.LayerTap or KeyKind.LayerMod => Green,
        KeyKind.Macro or KeyKind.TapDance => Orange,
        KeyKind.Media or KeyKind.System or KeyKind.Mouse => Purple,
        KeyKind.Lighting or KeyKind.Custom or KeyKind.Quantum => Pink,
        _ => null,
    };

    /// <summary>A key cap: a rounded rectangle with the key's name, and for a key that does two things a small second line.</summary>
    public sealed class KeyCap : Border
    {
        private readonly TextBlock main = new() { TextAlignment = TextAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, FontWeight = FontWeights.Medium };
        private readonly TextBlock sub = new() { TextAlignment = TextAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, Visibility = Visibility.Collapsed };

        public KeyCap(double width, double height, double unit)
        {
            Width = width; Height = height;
            CornerRadius = new CornerRadius(Math.Max(3, unit * 0.14));
            BorderThickness = new Thickness(1);
            Cursor = Cursors.Hand;
            Focusable = true; KeyboardNavigation.SetIsTabStop(this, true);
            this.Attach();                    // dims on the press, and shows the accent ring for the keyboard
            MouseLeftButtonUp += (_, e) => { Activated?.Invoke(); e.Handled = true; };
            KeyDown += (_, e) => { if (e.Key is Key.Enter or Key.Space) { Activated?.Invoke(); e.Handled = true; } };
            main.FontSize = Math.Max(9, unit * 0.27);
            sub.FontSize = Math.Max(8, unit * 0.2);
            main.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
            sub.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
            var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(2) };
            stack.Children.Add(main);
            stack.Children.Add(sub);
            Child = stack;
            Apply(null, false);
        }

        /// <summary>The key cap was clicked, or chosen with Enter or Space.</summary>
        public event Action? Activated;

        /// <summary>A fill that replaces the key's tint (the matrix tester lights keys with it).</summary>
        public Brush? FillOverride { get; set; }

        public void Apply(KeyLabel? label, bool selected, bool highlighted = false)
        {
            main.Text = label?.Main ?? "";
            sub.Text = label?.Sub ?? "";
            sub.Visibility = string.IsNullOrEmpty(label?.Sub) ? Visibility.Collapsed : Visibility.Visible;
            var tint = label == null ? null : TintFor(label.Kind);
            if (tint == null) this.SetResourceReference(BackgroundProperty, "ControlFillColorDefaultBrush");
            else Background = tint;
            if (highlighted) { BorderBrush = HoldBorder; BorderThickness = new Thickness(3.5); }
            else if (selected) { this.SetResourceReference(BorderBrushProperty, "AccentFillColorDefaultBrush"); BorderThickness = new Thickness(2.5); }
            else { this.SetResourceReference(BorderBrushProperty, "ControlStrokeColorDefaultBrush"); BorderThickness = new Thickness(1); }
            if (FillOverride != null) Background = FillOverride;
            Opacity = label?.Kind == KeyKind.Transparent && FillOverride == null ? 0.7 : 1;
        }
    }

    /// <summary>The keys of a board drawn where they sit on it (rotated where the board is), scaled down to fit when the window is narrow.</summary>
    public sealed class KeyboardCanvas : Border
    {
        private readonly List<(ViaKey Key, KeyCap Cap)> caps = new();
        private readonly Func<ViaKey, KeyLabel?> label;
        public (int Row, int Col)? Selection { get; set; }
        /// <summary>Keys drawn with an orange border (the keys to hold to unlock a Vial keyboard), by matrix position.</summary>
        public IReadOnlySet<(int Row, int Col)>? Highlight { get; set; }
        /// <summary>A fill for a key, or null for its usual one.</summary>
        public Func<ViaKey, Brush?>? Paint { get; set; }
        /// <summary>A tooltip for a key (what it does, in words), or null for none.</summary>
        public Func<ViaKey, string?>? Tip { get; set; }

        public KeyboardCanvas(IReadOnlyList<ViaKey> keys, Func<ViaKey, KeyLabel?> label, Action<ViaKey> onSelect, double maxWidth = 700, double maxHeight = 300)
        {
            this.label = label;
            var picture = KeyboardGeometry.Fit(keys, maxWidth, maxHeight);
            var canvas = new Canvas { Width = picture.Width, Height = picture.Height };
            foreach (var shape in picture.Shapes)
            {
                var cap = new KeyCap(shape.Width, shape.Height, picture.Unit);
                Canvas.SetLeft(cap, shape.CenterX - shape.Width / 2);
                Canvas.SetTop(cap, shape.CenterY - shape.Height / 2);
                cap.RenderTransformOrigin = new Point(0.5, 0.5);
                if (shape.Angle != 0) cap.RenderTransform = new RotateTransform(shape.Angle);
                var key = shape.Key;
                cap.Activated += () => onSelect(key);
                canvas.Children.Add(cap);
                caps.Add((key, cap));
            }
            // Drawn at a comfortable size, then scaled to the width the window gives it (up to a sensible limit), keeping its shape.
            Child = new Viewbox { Child = canvas, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.Both, MaxWidth = picture.Width * 1.8, MaxHeight = picture.Height * 1.8, HorizontalAlignment = HorizontalAlignment.Center };
            Refresh();
        }

        public void Refresh()
        {
            foreach (var (key, cap) in caps)
            {
                var l = label(key);
                cap.FillOverride = Paint?.Invoke(key);
                cap.ToolTip = Tip?.Invoke(key);
                var hold = Highlight?.Contains((key.Row, key.Col)) == true;
                cap.Apply(l, Selection is { } s && s.Row == key.Row && s.Col == key.Col, hold);
                System.Windows.Automation.AutomationProperties.SetName(cap, (hold ? "Unlock key, " : "") + (l == null ? "Key" : $"Key {l.Main}"));
            }
        }
    }

    // ---- the keycode picker

    private static Button Small(string text, Action onClick, string? tip = null, bool accent = false)
    {
        var b = new Button { Content = text, MinWidth = 56, Height = 32, Padding = new Thickness(8, 3, 8, 3), Margin = new Thickness(0, 0, 6, 6), Appearance = accent ? ControlAppearance.Primary : ControlAppearance.Secondary };
        if (tip != null) b.ToolTip = tip;
        b.Click += (_, _) => { try { onClick(); } catch (Exception e) { Log.Error("Picker button failed", e); } };
        return b;
    }

    /// <summary>A searchable, grouped list of keycodes (as on the Mac), with a builder for combinations and a box for a hex code.</summary>
    public sealed class KeycodePicker : StackPanel
    {
        private readonly IReadOnlyList<KeycodeGroup> groups;
        private readonly Action<ushort> choose;
        private readonly KeyNaming naming;
        private readonly StackPanel list = new();
        private readonly TextBox search = new() { PlaceholderText = "Search keys (for example volume, ctrl, F5)" };

        private readonly int layerCount;

        public KeycodePicker(IReadOnlyList<KeycodeGroup> groups, Action<ushort> choose, bool builders = true, bool hex = true, double maxHeight = 340, KeyNaming naming = KeyNaming.Windows, int layerCount = 0)
        {
            this.groups = groups; this.choose = choose; this.naming = naming; this.layerCount = layerCount;
            Children.Add(search);
            var scroll = new ScrollViewer { Content = list, MaxHeight = maxHeight, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new Thickness(0, 10, 0, 0) };
            Children.Add(scroll);
            if (builders) Children.Add(Builders());
            if (hex) Children.Add(HexRow());
            search.TextChanged += (_, _) => Rebuild();
            Rebuild();
        }

        public void FocusSearch() => search.Focus();

        private void Rebuild()
        {
            list.Children.Clear();
            var shown = QmkKeycode.Search(groups, search.Text ?? "");
            if (shown.Count == 0) list.Children.Add(Ui.Caption("No key matches that.").WithMargin(0, 8, 0, 0));
            foreach (var group in shown)
            {
                list.Children.Add(Ui.Text(group.Title, 12, FontWeights.SemiBold, secondary: true).WithMargin(0, 10, 0, 6));
                var wrap = new WrapPanel();
                foreach (var item in group.Items)
                    wrap.Children.Add(Small(item.Label.Length == 0 ? "None" : item.Label, () => choose(item.Code), $"{item.Detail}\n0x{item.Code:X4}"));
                list.Children.Add(wrap);
            }
        }

        private UIElement Builders()
        {
            var box = new StackPanel { Margin = new Thickness(0, 14, 0, 0) };
            box.Children.Add(Ui.Text("Build a combination", 12, FontWeights.SemiBold, secondary: true).WithMargin(0, 0, 0, 6));
            var mods = KeyMods.None;
            var row = new WrapPanel();
            CheckBox Check(string text, KeyMods bit)
            {
                var c = new CheckBox { Content = text, Margin = new Thickness(0, 0, 14, 6) };
                c.Checked += (_, _) => mods |= bit;
                c.Unchecked += (_, _) => mods &= ~bit;
                return c;
            }
            row.Children.Add(Check("Ctrl", KeyMods.Control));
            row.Children.Add(Check("Shift", KeyMods.Shift));
            row.Children.Add(Check(naming == KeyNaming.Mac ? "Option" : "Alt", KeyMods.Alt));
            row.Children.Add(Check(naming == KeyNaming.Mac ? "Command" : "Win", KeyMods.Gui));
            row.Children.Add(Check("Right-hand keys", KeyMods.Right));
            box.Children.Add(row);
            var keys = QmkKeycode.Groups(1, 0).Where(g => g.Title is "Letters" or "Numbers and symbols" or "Editing" or "Navigation" or "Function keys").SelectMany(g => g.Items).ToList();
            var combo = new ComboBox { MinWidth = 120, Margin = new Thickness(0, 0, 10, 6) };
            foreach (var k in keys) combo.Items.Add(k.Label.Length == 0 ? k.Detail : k.Label);
            combo.SelectedIndex = 0;
            var buttons = new WrapPanel();
            buttons.Children.Add(combo);
            buttons.Children.Add(Small("Press together", () =>
            {
                if (combo.SelectedIndex >= 0 && (mods & ~KeyMods.Right) != 0) choose(QmkKeycode.Wrap((ushort)keys[combo.SelectedIndex].Code, mods));
            }, "The key with the chosen modifiers held, such as Ctrl+C"));
            buttons.Children.Add(Small("Tap for the key, hold for the modifier", () =>
            {
                if (combo.SelectedIndex >= 0 && (mods & ~KeyMods.Right) != 0) choose(QmkKeycode.ModTap((ushort)keys[combo.SelectedIndex].Code, mods));
            }, "A key that types the key when tapped and acts as the modifier when held"));
            box.Children.Add(buttons);
            if (layerCount > 1)
            {
                // Layer-tap: hold for a layer, tap for the key chosen above (QMK's LT; its layers go up to 15 and its key must be a basic one).
                var layer = new ComboBox { MinWidth = 100, Margin = new Thickness(0, 0, 10, 6) };
                for (var l = 0; l < Math.Min(layerCount, 16); l++) layer.Items.Add($"Layer {l}");
                layer.SelectedIndex = Math.Min(1, layer.Items.Count - 1);
                var lt = new WrapPanel();
                lt.Children.Add(layer);
                lt.Children.Add(Small("Tap for the key, hold for the layer", () =>
                {
                    if (combo.SelectedIndex >= 0 && layer.SelectedIndex >= 0) choose(QmkKeycode.LayerTap((ushort)keys[combo.SelectedIndex].Code, layer.SelectedIndex));
                }, "A key that types the key above when tapped and turns the chosen layer on while it is held"));
                box.Children.Add(lt);
            }
            return box;
        }

        private UIElement HexRow()
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
            var hex = new TextBox { PlaceholderText = "A keycode in hex, for example 0x0106", Width = 260, Margin = new Thickness(0, 0, 10, 0) };
            row.Children.Add(hex);
            row.Children.Add(Small("Use", () =>
            {
                var t = (hex.Text ?? "").Trim();
                if (t.StartsWith("0x", StringComparison.OrdinalIgnoreCase)) t = t.Substring(2);
                if (t.Length > 0 && t.All(Uri.IsHexDigit) && ushort.TryParse(t, System.Globalization.NumberStyles.HexNumber, null, out var code)) choose(code);
            }));
            return row;
        }
    }

    /// <summary>A button that shows a key and opens the picker in a popup when clicked.</summary>
    public sealed class KeyPickButton : Grid
    {
        private readonly Button button;
        private readonly Popup popup = new() { StaysOpen = false, AllowsTransparency = true, Placement = PlacementMode.Bottom, PopupAnimation = PopupAnimation.Fade };

        public KeyPickButton(string text, Func<IReadOnlyList<KeycodeGroup>> groups, Action<ushort> chosen, bool builders = false)
        {
            button = new Button { Content = text.Length == 0 ? "Choose a key" : text, MinWidth = 90 };
            popup.PlacementTarget = button;
            button.Click += (_, _) =>
            {
                var picker = new KeycodePicker(groups(), code => { popup.IsOpen = false; chosen(code); }, builders, hex: false, maxHeight: 300);
                var frame = new Border { Width = 470, Padding = new Thickness(14), CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), Child = picker, Margin = new Thickness(6) };
                frame.SetResourceReference(Border.BackgroundProperty, FirstResource("SolidBackgroundFillColorBaseBrush", "ApplicationBackgroundBrush") ?? "ControlFillColorDefaultBrush");
                frame.SetResourceReference(Border.BorderBrushProperty, "CardStrokeColorDefaultBrush");
                popup.Child = frame;
                popup.IsOpen = true;
                picker.FocusSearch();
            };
            Children.Add(button);
            Children.Add(popup);
        }

        private static string? FirstResource(params string[] keys) => keys.FirstOrDefault(k => Application.Current?.TryFindResource(k) != null);
    }

    // ---- small things

    /// <summary>A row of buttons of which one is chosen.</summary>
    public static FrameworkElement Segmented(IReadOnlyList<string> labels, int selected, Action<int> changed)
    {
        // The tabs wrap onto more rows rather than running off the edge, so none is cut off: a board with 16 layers (the Velvet) gets narrower tabs, and a few layers look as before.
        var row = new WrapPanel { Margin = new Thickness(0, 0, 0, 14) };
        var minWidth = labels.Count > 8 ? 52 : 76;
        for (var i = 0; i < labels.Count; i++)
        {
            var index = i;
            var b = new Button { Content = labels[i], Appearance = i == selected ? ControlAppearance.Primary : ControlAppearance.Secondary, MinWidth = minWidth, Margin = new Thickness(0, 0, 6, 6) };
            b.Click += (_, _) => changed(index);
            row.Children.Add(b);
        }
        return row;
    }

    /// <summary>The window a dialog belongs to: the one the person is using, else the main window.</summary>
    public static Window? DialogOwner() =>
        Application.Current?.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive && w.IsVisible) ?? Application.Current?.MainWindow;

    /// <summary>Buttons laid out in a row that wraps, for a row that would not fit beside its label.</summary>
    public static FrameworkElement Stacked(string title, string? description, params UIElement[] controls)
    {
        var stack = new StackPanel { Margin = new Thickness(0, 2, 0, 2) };
        stack.Children.Add(Ui.Text(title, 14));
        if (!string.IsNullOrEmpty(description)) stack.Children.Add(Ui.Text(description!, 12, null, secondary: true).WithMargin(0, 2, 0, 0));
        var wrap = new WrapPanel { Margin = new Thickness(0, 8, 0, 0) };
        foreach (var c in controls) wrap.Children.Add(c);
        stack.Children.Add(wrap);
        return stack;
    }

    public static bool Confirm(string title, string message, string yes = "Continue", bool warning = true)
    {
        var owner = DialogOwner();
        var text = message + $"\n\nChoose OK to {yes.ToLowerInvariant()}.";
        var result = owner != null
            ? System.Windows.MessageBox.Show(owner, text, title, MessageBoxButton.OKCancel, warning ? MessageBoxImage.Warning : MessageBoxImage.Question, MessageBoxResult.Cancel)
            : System.Windows.MessageBox.Show(text, title, MessageBoxButton.OKCancel, warning ? MessageBoxImage.Warning : MessageBoxImage.Question, MessageBoxResult.Cancel);
        return result == MessageBoxResult.OK;
    }

    /// <summary>
    /// A confirmation that cannot be given by pressing Enter: the person has to type <paramref name="phrase"/>. Cancel is the default. For changes that touch something
    /// that was set on purpose and must not be lost by a slip.
    /// </summary>
    public static bool TypedConfirm(string title, string message, string phrase, string yes = "Change it")
    {
        var window = new Window
        {
            Style = null,      // the theme style would crash a plain window as it is shown
            Title = title, Width = 500, SizeToContent = SizeToContent.Height, ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, Owner = DialogOwner(),
        };
        var back = new[] { "ApplicationBackgroundBrush", "SolidBackgroundFillColorBaseBrush" }.FirstOrDefault(k => Application.Current?.TryFindResource(k) != null);
        if (back != null) window.SetResourceReference(Window.BackgroundProperty, back);
        var stack = new StackPanel { Margin = new Thickness(22) };
        stack.Children.Add(Ui.Text(message, 14));
        stack.Children.Add(Ui.Text($"To go on, type: {phrase}", 13, FontWeights.SemiBold).WithMargin(0, 14, 0, 6));
        var box = new TextBox { PlaceholderText = phrase };
        stack.Children.Add(box);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 18, 0, 0) };
        var cancel = new Button { Content = "Cancel", IsCancel = true, IsDefault = true, MinWidth = 90, Margin = new Thickness(0, 0, 8, 0) };
        var go = new Button { Content = yes, IsEnabled = false, MinWidth = 90, Appearance = ControlAppearance.Danger };
        box.TextChanged += (_, _) => go.IsEnabled = string.Equals((box.Text ?? "").Trim(), phrase, StringComparison.OrdinalIgnoreCase);
        go.Click += (_, _) => window.DialogResult = true;
        cancel.Click += (_, _) => window.DialogResult = false;
        buttons.Children.Add(cancel);
        buttons.Children.Add(go);
        stack.Children.Add(buttons);
        window.Content = stack;
        window.Loaded += (_, _) => cancel.Focus();
        return window.ShowDialog() == true;
    }

    public static void Inform(string title, string message)
    {
        var owner = DialogOwner();
        if (owner != null) System.Windows.MessageBox.Show(owner, message, title, MessageBoxButton.OK, MessageBoxImage.Information);
        else System.Windows.MessageBox.Show(message, title, MessageBoxButton.OK, MessageBoxImage.Information);
    }

    /// <summary>A bar and a sentence for something the keyboard is doing.</summary>
    public static (FrameworkElement Element, ProgressBar Bar) Working(string text, double value = 0, bool indeterminate = false)
    {
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Value = value, IsIndeterminate = indeterminate, Height = 6, Margin = new Thickness(0, 8, 0, 0) };
        var stack = new StackPanel();
        stack.Children.Add(Ui.Text(text, 13));
        stack.Children.Add(bar);
        return (Ui.Card(stack).WithMargin(0, 0, 0, 14), bar);
    }

    public static void OpenLink(string url)
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Exception e) { Log.Warn("Could not open a link: " + e.Message); }
    }
}

internal static class KeyboardExtensions
{
    public static T Also<T>(this T value, Action<T> action) { action(value); return value; }
}
