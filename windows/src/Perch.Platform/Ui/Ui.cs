using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Platform.Features;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using TextBox = Wpf.Ui.Controls.TextBox;
using TextBlock = System.Windows.Controls.TextBlock;
using PasswordBox = System.Windows.Controls.PasswordBox;

namespace Perch.Platform.Ui;

/// <summary>
/// The pieces of Perch's look, so every page agrees (the counterpart of the Mac app's Design.swift): quiet cards with a hairline
/// edge, status chips, rows with a label on the left and a control on the right, and the spaced "P E R C H" wordmark.
/// Pages are built in code from these. Colours come from the theme (light or dark, with Mica behind), never hard-coded, except the
/// status tones.
/// </summary>
public static class Ui
{
    public const double CardRadius = 12;
    public const double PagePadding = 28;

    // ---- theme brushes, looked up live so the page follows light and dark

    public static T Themed<T>(this T element, DependencyProperty property, string resourceKey) where T : FrameworkElement
    {
        element.SetResourceReference(property, resourceKey);
        return element;
    }

    private static void Themed(this Control c, DependencyProperty p, string key) => c.SetResourceReference(p, key);

    // ---- text

    public static TextBlock Text(string text, double size = 14, FontWeight? weight = null, bool secondary = false, bool wrap = true)
    {
        var t = new TextBlock { Text = text, FontSize = size, FontWeight = weight ?? FontWeights.Normal, TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap };
        t.SetResourceReference(TextBlock.ForegroundProperty, secondary ? "TextFillColorSecondaryBrush" : "TextFillColorPrimaryBrush");
        return t;
    }

    public static TextBlock Caption(string text) => Text(text, 12, null, secondary: true);

    /// <summary>"P E R C H" over the page title, as on the Mac.</summary>
    public static FrameworkElement PageHeader(string title, string? subtitle = null)
    {
        var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 20) };
        var mark = Text("P E R C H", 11, FontWeights.Light, secondary: true, wrap: false);
        stack.Children.Add(mark);
        stack.Children.Add(Text(title, 28, FontWeights.SemiBold, wrap: false).WithMargin(0, 2, 0, 0));
        if (!string.IsNullOrEmpty(subtitle)) stack.Children.Add(Text(subtitle!, 14, null, secondary: true).WithMargin(0, 4, 0, 0));
        return stack;
    }

    public static T WithMargin<T>(this T e, double l, double t, double r, double b) where T : FrameworkElement { e.Margin = new Thickness(l, t, r, b); return e; }
    public static T WithMargin<T>(this T e, double all) where T : FrameworkElement { e.Margin = new Thickness(all); return e; }

    // ---- containers

    public static StackPanel Stack(params UIElement[] children)
    {
        var s = new StackPanel();
        foreach (var c in children) s.Children.Add(c);
        return s;
    }

    public static StackPanel Stack(double gap, params UIElement[] children)
    {
        var s = new StackPanel();
        for (var i = 0; i < children.Length; i++)
        {
            if (children[i] is FrameworkElement fe && i > 0) fe.Margin = new Thickness(fe.Margin.Left, fe.Margin.Top + gap, fe.Margin.Right, fe.Margin.Bottom);
            s.Children.Add(children[i]);
        }
        return s;
    }

    public static StackPanel Horizontal(params UIElement[] children)
    {
        var s = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var c in children) s.Children.Add(c);
        return s;
    }

    /// <summary>A quiet card: a soft fill with a hairline edge. The caller sets the padding by what it puts inside.</summary>
    public static Border Card(UIElement content, double padding = 16)
    {
        var b = new Border { CornerRadius = new CornerRadius(CardRadius), BorderThickness = new Thickness(1), Padding = new Thickness(padding), Child = content };
        b.SetResourceReference(Border.BackgroundProperty, "CardBackgroundFillColorDefaultBrush");
        b.SetResourceReference(Border.BorderBrushProperty, "CardStrokeColorDefaultBrush");
        return b;
    }

    public static Border Divider()
    {
        var d = new Border { Height = 1, Margin = new Thickness(0, 10, 0, 10) };
        d.SetResourceReference(Border.BackgroundProperty, "DividerStrokeColorDefaultBrush");
        return d;
    }

    /// <summary>A titled group of rows in one card, with hairlines between the rows.</summary>
    public static FrameworkElement Section(string? title, string? description, params UIElement[] rows)
    {
        var s = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
        if (!string.IsNullOrEmpty(title)) s.Children.Add(Text(title!, 16, FontWeights.SemiBold).WithMargin(2, 0, 0, description == null ? 8 : 2));
        if (!string.IsNullOrEmpty(description)) s.Children.Add(Text(description!, 12, null, secondary: true).WithMargin(2, 0, 0, 8));
        var inner = new StackPanel();
        for (var i = 0; i < rows.Length; i++)
        {
            if (i > 0) inner.Children.Add(Divider());
            inner.Children.Add(rows[i]);
        }
        s.Children.Add(Card(inner));
        return s;
    }

    // ---- rows: a label (and optional description) on the left, a control on the right

    public static Grid Row(string title, string? description, UIElement control)
    {
        var g = new Grid { MinHeight = 34 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 160 });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 16, 0) };
        left.Children.Add(Text(title, 14));
        if (!string.IsNullOrEmpty(description)) left.Children.Add(Text(description!, 12, null, secondary: true).WithMargin(0, 2, 0, 0));
        Grid.SetColumn(left, 0);
        if (control is FrameworkElement fe) fe.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(control, 1);
        g.Children.Add(left);
        g.Children.Add(control);
        return g;
    }

    public static Grid ToggleRow(string title, string? description, bool value, Action<bool> changed)
    {
        var t = new ToggleSwitch { IsChecked = value };
        t.Checked += (_, _) => changed(true);
        t.Unchecked += (_, _) => changed(false);
        return Row(title, description, t);
    }

    /// <summary>
    /// A slider with its current value beside it. The value is a click-to-type field (<see cref="TypableSlider"/>): a typed number is limited to the
    /// slider's range and moved to its <paramref name="step"/>, then goes through <paramref name="changed"/> once, as a drag would.
    /// </summary>
    public static Grid SliderRow(string title, string? description, double min, double max, double value, Action<double> changed,
                                 Func<double, string>? format = null, double step = 0, string? unit = null)
    {
        format ??= v => v.ToString("0.##");
        var slider = new Slider { Minimum = min, Maximum = max, Value = Math.Clamp(value, min, max), Width = 200, VerticalAlignment = VerticalAlignment.Center };
        if (step > 0) { slider.TickFrequency = step; slider.IsSnapToTickEnabled = true; }
        var field = TypableSlider.Field(slider, title, format, step, 84, unit);
        slider.ValueChanged += (_, e) => changed(e.NewValue);
        return Row(title, description, Horizontal(slider, field));
    }

    /// <summary>
    /// A slider over a list of allowed values (the resolutions a mouse supports), moving one value at a time, with the number beside it
    /// clickable so a value can be typed instead. A typed value snaps to the nearest one the device has, and a note says so.
    /// </summary>
    public static FrameworkElement ChoiceSliderRow(string title, string? description, IReadOnlyList<int> choices, int current, Action<int> changed, string unit)
    {
        var value = Perch.Core.Devices.NumberSnap.Snap(current.ToString(), choices)?.Value ?? (choices.Count > 0 ? choices[0] : current);
        var index = Math.Max(0, IndexOf(choices, value));
        var slider = new Slider { Minimum = 0, Maximum = Math.Max(choices.Count - 1, 1), Value = index, Width = 200, VerticalAlignment = VerticalAlignment.Center };
        if (choices.Count <= 30) { slider.TickFrequency = 1; slider.IsSnapToTickEnabled = true; }
        string Format(int v) => $"{v:N0} {unit}";
        var editor = new EditableNumber(96) { Display = () => Format(value), EditText = () => value.ToString(), Suffix = unit };
        System.Windows.Automation.AutomationProperties.SetName(slider, title);
        editor.AutomationName = $"{title}, type a value; it moves to the nearest of the {choices.Count} settings";
        var note = Text("", 12, null, secondary: false, wrap: true).WithMargin(0, 2, 0, 0);
        note.Foreground = new SolidColorBrush(Color.FromRgb(0xE0, 0x8A, 0x1E));
        note.Visibility = Visibility.Collapsed;
        var updating = false;
        slider.ValueChanged += (_, e) =>
        {
            if (updating) return;
            var i = (int)Math.Round(e.NewValue);
            if (i < 0 || i >= choices.Count || choices[i] == value) return;
            value = choices[i]; editor.Refresh(); note.Visibility = Visibility.Collapsed;
            changed(value);
        };
        editor.Commit = typed =>
        {
            var snap = Perch.Core.Devices.NumberSnap.Snap(typed, choices);
            if (snap is not { } s) return null;                                   // not a number: leave it as it was
            var wanted = new string(typed.Where(char.IsDigit).ToArray());
            if (s.Value != value) { value = s.Value; updating = true; slider.Value = IndexOf(choices, value); updating = false; changed(value); }
            return s.Exact ? null : $"{int.Parse(wanted):N0} is not a setting this mouse has: using the closest, {Format(s.Value)}.";
        };
        editor.NoteChanged += n => { note.Text = n ?? ""; note.Visibility = string.IsNullOrEmpty(n) ? Visibility.Collapsed : Visibility.Visible; };
        var stack = new StackPanel();
        stack.Children.Add(Row(title, description, Horizontal(slider, editor)));
        stack.Children.Add(note);
        return stack;
    }

    private static int IndexOf(IReadOnlyList<int> list, int v)
    {
        for (var i = 0; i < list.Count; i++) if (list[i] == v) return i;
        return 0;
    }

    public static Grid ComboRow<T>(string title, string? description, IReadOnlyList<T> items, int selected, Func<T, string> label, Action<T> changed, double width = 200)
    {
        var box = new ComboBox { Width = width };
        foreach (var i in items) box.Items.Add(label(i));
        box.SelectedIndex = Math.Clamp(selected, 0, Math.Max(0, items.Count - 1));
        box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0 && box.SelectedIndex < items.Count) changed(items[box.SelectedIndex]); };
        return Row(title, description, box);
    }

    public static Grid TextRow(string title, string? description, string value, Action<string> changed, double width = 260, bool password = false, string? placeholder = null)
    {
        UIElement box;
        if (password)
        {
            var pb = new PasswordBox { Password = value, Width = width };
            pb.PasswordChanged += (_, _) => changed(pb.Password);
            box = pb;
        }
        else
        {
            var tb = new TextBox { Text = value, Width = width, PlaceholderText = placeholder ?? "" };
            tb.LostFocus += (_, _) => changed(tb.Text);
            box = tb;
        }
        return Row(title, description, box);
    }

    // ---- buttons, chips, notices

    public static Button ButtonFor(string text, Action onClick, SymbolRegular? icon = null, bool accent = false)
    {
        var b = new Button { Content = text, Appearance = accent ? ControlAppearance.Primary : ControlAppearance.Secondary, MinWidth = 80, Margin = new Thickness(0, 0, 8, 0) };
        if (icon != null) b.Icon = new SymbolIcon(icon.Value);
        b.Click += (_, _) => { try { onClick(); } catch (Exception e) { Log.Error("Button handler failed", e); } };
        return b;
    }

    private static bool LightTheme
    {
        get { try { return Wpf.Ui.Appearance.ApplicationThemeManager.GetAppTheme() == Wpf.Ui.Appearance.ApplicationTheme.Light; } catch { return false; } }
    }

    /// <summary>Status colours, darker on a light theme so text in them stays readable.</summary>
    public static Color ToneColor(StatusTone tone)
    {
        var light = LightTheme;
        return tone switch
        {
            StatusTone.Good => light ? Color.FromRgb(0x10, 0x7C, 0x10) : Color.FromRgb(0x3F, 0xB9, 0x50),
            StatusTone.Warning => light ? Color.FromRgb(0x9D, 0x5D, 0x00) : Color.FromRgb(0xF0, 0xA0, 0x20),
            StatusTone.Bad => light ? Color.FromRgb(0xB0, 0x20, 0x28) : Color.FromRgb(0xF0, 0x60, 0x60),
            StatusTone.Info => light ? Color.FromRgb(0x0F, 0x5F, 0xB8) : Color.FromRgb(0x5A, 0xA6, 0xF0),
            _ => light ? Color.FromRgb(0x60, 0x60, 0x60) : Color.FromRgb(0xA8, 0xA8, 0xA8),
        };
    }

    /// <summary>A small pill: a dot and a few words.</summary>
    public static FrameworkElement Chip(string text, StatusTone tone = StatusTone.Neutral)
    {
        var colour = ToneColor(tone);
        var dot = new System.Windows.Shapes.Ellipse { Width = 6, Height = 6, Fill = new SolidColorBrush(colour), Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
        var label = new TextBlock { Text = text, FontSize = 12, VerticalAlignment = VerticalAlignment.Center };
        if (tone == StatusTone.Neutral) label.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
        else label.Foreground = new SolidColorBrush(colour);
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(dot); row.Children.Add(label);
        return new Border
        {
            Child = row, CornerRadius = new CornerRadius(20), Padding = new Thickness(9, 3, 10, 3), HorizontalAlignment = HorizontalAlignment.Left,
            Background = new SolidColorBrush(Color.FromArgb(0x24, colour.R, colour.G, colour.B)),
        };
    }

    /// <summary>An inline notice with an icon and a message.</summary>
    public static FrameworkElement Notice(string message, StatusTone tone = StatusTone.Info)
    {
        var colour = ToneColor(tone);
        var icon = new SymbolIcon(tone switch { StatusTone.Good => SymbolRegular.CheckmarkCircle24, StatusTone.Warning => SymbolRegular.Warning24, StatusTone.Bad => SymbolRegular.ErrorCircle24, _ => SymbolRegular.Info24 })
        { Foreground = new SolidColorBrush(colour), Margin = new Thickness(0, 1, 10, 0), VerticalAlignment = VerticalAlignment.Top };
        var text = Text(message, 13);
        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(icon, 0); Grid.SetColumn(text, 1);
        row.Children.Add(icon); row.Children.Add(text);
        return new Border
        {
            Child = row, CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 10, 12, 10), Margin = new Thickness(0, 0, 0, 14),
            Background = new SolidColorBrush(Color.FromArgb(0x1A, colour.R, colour.G, colour.B)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(0x40, colour.R, colour.G, colour.B)), BorderThickness = new Thickness(1),
        };
    }

    /// <summary>A scrolling page body: header, then the content, with the standard margins.</summary>
    public static ScrollViewer ScrollPage(FrameworkElement header, params UIElement[] content)
    {
        var stack = new StackPanel { Margin = new Thickness(PagePadding, 22, PagePadding, PagePadding), MaxWidth = 1280, HorizontalAlignment = HorizontalAlignment.Stretch };
        stack.Children.Add(header);
        foreach (var c in content) stack.Children.Add(c);
        return new ScrollViewer { Content = stack, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }
}
