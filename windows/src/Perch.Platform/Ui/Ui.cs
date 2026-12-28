using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Core.Design;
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
    /// <summary>The radius of a card and a hub row (docs/home-design.md); a quick tile is 14, a chip 12.</summary>
    public const double CardRadius = 16;
    /// <summary>The side padding of a page: 24, and 16 when the window is narrow (see <see cref="SidePadding"/>).</summary>
    public const double PagePadding = 24;
    public const double NarrowPagePadding = 16;
    /// <summary>The widths that tell a page it is narrow.</summary>
    public const double NarrowPage = Perch.Core.Design.ResponsiveLayout.NarrowPage, NarrowRow = Perch.Core.Design.ResponsiveLayout.NarrowRow;
    /// <summary>How wide a column of form rows is (Mac: about 704 plus its padding), a hub page 980, a wide page (Macros, the key drawings) 1100.</summary>
    public const double FormColumn = 760, HubColumn = 1020, WideColumn = 1280, CanvasColumn = 2400;

    /// <summary>The side padding for a page of this width.</summary>
    public static double SidePadding(double width) => Perch.Core.Design.ResponsiveLayout.SidePadding(width);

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
        // Nothing is drawn below 12 (the type scale's floor); older pages that asked for 10 or 11 get 12.
        var t = new TextBlock { Text = text, FontSize = PerchTheme.ClampSize(size), FontWeight = weight ?? FontWeights.Normal, TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap };
        t.SetResourceReference(TextBlock.ForegroundProperty, secondary ? "TextFillColorSecondaryBrush" : "TextFillColorPrimaryBrush");
        return t;
    }

    public static TextBlock Caption(string text) => Text(text, 12, null, secondary: true);

    /// <summary>
    /// The page's one title: a large title set once, and a line on what the page is for. The way back (named for the parent: Home, Presenting, Shared
    /// settings, Your devices) is the shell's button above it and there is no spaced wordmark: the title is the only "Perch" a page says (Home's header
    /// is the one place the name is the title).
    /// </summary>
    public static FrameworkElement PageHeader(string title, string? subtitle = null)
    {
        var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
        stack.Children.Add(PerchText.Line(PerchTypeScale.LargeTitle, title, FontWeights.Bold, heading: true));
        if (!string.IsNullOrEmpty(subtitle))
            stack.Children.Add(Text(subtitle!, PerchTypeScale.Callout.Size, null, secondary: true).WithMargin(0, 4, 0, 0));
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
        if (!string.IsNullOrEmpty(title)) s.Children.Add(Text(title!, PerchTypeScale.Title3.Size, FontWeights.SemiBold).WithMargin(2, 0, 0, description == null ? 8 : 2));
        if (!string.IsNullOrEmpty(description)) s.Children.Add(Text(description!, 12, null, secondary: true).WithMargin(2, 0, 0, 8));
        var inner = new StackPanel();
        for (var i = 0; i < rows.Length; i++)
        {
            if (i > 0) inner.Children.Add(Divider());
            inner.Children.Add(rows[i]);
        }
        s.Children.Add(Card(inner));
        SectionColumns.SetIsSection(s, true);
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
        StackWhenNarrow(g, left, control);
        return g;
    }

    /// <summary>
    /// A row of a label and a control that puts the control under the label when the row is narrow (under <see cref="NarrowRow"/>), so a slider or a
    /// field never pushes a page sideways in a small window. Used by every row here; a page that builds its own two-column row can call it too.
    /// </summary>
    public static void StackWhenNarrow(Grid row, UIElement left, UIElement control)
    {
        if (row.RowDefinitions.Count == 0) { row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); row.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); }
        var stacked = false;
        // What the control and the label looked like when the row was wide, so they go back exactly.
        var wideAlign = (control as FrameworkElement)?.HorizontalAlignment ?? HorizontalAlignment.Right;
        var wideLeftMargin = (left as FrameworkElement)?.Margin ?? default;
        var wideControlMargin = (control as FrameworkElement)?.Margin ?? default;
        row.SizeChanged += (_, e) =>
        {
            var narrow = e.NewSize.Width > 0 && e.NewSize.Width < NarrowRow;
            if (narrow == stacked) return;
            stacked = narrow;
            if (control is FrameworkElement fe)
            {
                if (narrow)
                {
                    Grid.SetRow(fe, 1); Grid.SetColumn(fe, 0); Grid.SetColumnSpan(fe, 2);
                    fe.HorizontalAlignment = wideAlign == HorizontalAlignment.Stretch ? HorizontalAlignment.Stretch : HorizontalAlignment.Left;
                    fe.Margin = new Thickness(wideControlMargin.Left, 6, wideControlMargin.Right, wideControlMargin.Bottom);
                }
                else
                {
                    Grid.SetRow(fe, 0); Grid.SetColumn(fe, 1); Grid.SetColumnSpan(fe, 1);
                    fe.HorizontalAlignment = wideAlign; fe.Margin = wideControlMargin;
                }
            }
            if (left is FrameworkElement l) l.Margin = narrow ? new Thickness(0) : wideLeftMargin;
        };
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

    /// <summary>
    /// A way back inside a page (from one effect's settings to the list of effects): a chevron and the parent's name in the accent colour, the same look as the
    /// shell's back button, with press, hover and focus feedback.
    /// </summary>
    public static FrameworkElement BackLink(string title, Action click)
    {
        var chevron = new SymbolIcon(SymbolRegular.ChevronLeft24) { FontSize = 14, Margin = new Thickness(0, 0, 4, 0), VerticalAlignment = VerticalAlignment.Center };
        chevron.SetResourceReference(Control.ForegroundProperty, PerchTheme.Accent);
        var label = new TextBlock { Text = title, FontSize = PerchTypeScale.Callout.Size, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center };
        label.SetResourceReference(TextBlock.ForegroundProperty, PerchTheme.Accent);
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(chevron); row.Children.Add(label);
        var button = new PressSurface { Radius = 8, Content = row, Padding = new Thickness(8, 4, 10, 4), HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(-8, 0, 0, 8) }
            .Describe("Back to " + title);
        button.Click += (_, _) => click();
        return button;
    }

    /// <summary>A scrolling page body: header, then the content, with the standard margins (24 at the sides, 16 when narrow).</summary>
    public static ScrollViewer ScrollPage(FrameworkElement header, params UIElement[] content) => ScrollPage(WideColumn, header, content);

    /// <summary>A scrolling page body that widens with the window, its sections side by side when there is room (<see cref="SectionColumns"/>).</summary>
    public static ScrollViewer ScrollPage(double column, FrameworkElement header, params UIElement[] content)
    {
        var stack = new SectionColumns { Margin = new Thickness(PagePadding, 20, PagePadding, PagePadding), MaxWidth = Math.Max(column, CanvasColumn), HorizontalAlignment = HorizontalAlignment.Stretch };
        stack.Children.Add(header);
        foreach (var c in content) stack.Children.Add(c);
        var scroller = new ScrollViewer { Content = stack, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        scroller.SizeChanged += (_, e) =>
        {
            var side = SidePadding(e.NewSize.Width);
            if (Math.Abs(stack.Margin.Left - side) > 0.5) stack.Margin = new Thickness(side, stack.Margin.Top, side, stack.Margin.Bottom);
        };
        return scroller;
    }
}
