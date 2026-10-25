using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Platform.Ui;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = System.Windows.Controls.TextBox;

namespace Perch.Platform.Ui;

/// <summary>
/// A value shown as text ("1,600 DPI") that can be clicked and typed over, like the number beside the Mac app's resolution sliders:
/// click it, type, press Enter (or click away, or Tab on) to take it, Esc to leave it. What is typed is handed to <see cref="Commit"/>, which
/// snaps it to a value the slider can hold and says so in words if it had to. The field has one fixed width and the typing box sits exactly
/// over the text, so nothing around it moves when it changes between the two.
/// </summary>
public sealed class EditableNumber : Grid
{
    private static readonly Brush NoteBrush = Frozen(new SolidColorBrush(Color.FromRgb(0xE0, 0x8A, 0x1E)));

    private readonly Border shown;
    private readonly TextBlock label;
    private readonly Border editor;
    private readonly TextBox box;
    private readonly TextBlock suffix;
    private readonly DispatcherTimer noteTimer = new() { Interval = TimeSpan.FromSeconds(4) };
    private Popup? notePopup;
    private TextBlock? noteText;
    private bool editing;

    private Func<string> display = () => "";

    /// <summary>
    /// The text to show now, such as "1,600 DPI". Setting it shows the value straight away: callers hand it over in an object initialiser, after the
    /// constructor has run, so without this the box stayed empty until something happened to call <see cref="Refresh"/> (a slider that never moved
    /// never did, which left every value box on a freshly opened page blank).
    /// </summary>
    public Func<string> Display
    {
        get => display;
        set { display = value ?? (() => ""); Refresh(); }
    }

    /// <summary>The text the box is showing right now (what a screen reader reads). Empty means the box is blank, which is a bug on any row with a value.</summary>
    public string ShownText => label.Text;
    /// <summary>The number as shown for editing, without its unit.</summary>
    public Func<string> EditText { get; set; } = () => "";
    /// <summary>Take what was typed. Returns a note to show under the slider (an empty or null one clears it).</summary>
    public Func<string, string?> Commit { get; set; } = _ => null;
    /// <summary>Called with the note after a commit (or null), so the page can show it. Not needed when <see cref="ShowNoteBeside"/> is on.</summary>
    public event Action<string?>? NoteChanged;

    /// <summary>When on, the note from <see cref="Commit"/> appears beside the field for a few seconds, over the row, so nothing moves.</summary>
    public bool ShowNoteBeside { get; set; }

    /// <summary>The unit shown quietly after the number while it is being typed ("s", "%", "px"). Empty for none.</summary>
    public string Suffix
    {
        get => suffix.Text;
        set { suffix.Text = value ?? ""; suffix.Visibility = string.IsNullOrEmpty(value) ? Visibility.Collapsed : Visibility.Visible; }
    }

    /// <summary>When set, asked each time editing starts for the unit to show (so a row that reads "Click or Esc" at zero still shows "s" once it has a number).</summary>
    public Func<string>? SuffixSource { get; set; }

    /// <summary>What a screen reader calls the field, for example "Circle size, type a value from 60 to 400".</summary>
    public string AutomationName
    {
        set
        {
            AutomationProperties.SetName(shown, value);
            AutomationProperties.SetName(box, value);
        }
    }

    public EditableNumber(double width = 96)
    {
        Width = width;
        VerticalAlignment = VerticalAlignment.Center;
        // Primary, not secondary: the box sits on WPF-UI's translucent ControlFillColorSecondaryBrush, which Perch does not override, and the quiet
        // secondary text dipped to 4.49 to 1 on it in dark over a hovered card. The number is the point of the row, so it gets the strong colour.
        label = Ui.Text("", 13, null, secondary: false, wrap: false);
        label.TextAlignment = TextAlignment.Right;
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        label.VerticalAlignment = VerticalAlignment.Center;
        shown = new Border { CornerRadius = new CornerRadius(6), Padding = new Thickness(6, 2, 6, 2), Cursor = Cursors.IBeam, Child = label, Background = Brushes.Transparent, Focusable = true };
        shown.SetResourceReference(Border.BackgroundProperty, "ControlFillColorSecondaryBrush");
        shown.ToolTip = "Click to type a number";
        shown.MouseLeftButtonUp += (_, _) => StartEditing();
        shown.KeyDown += (_, e) =>
        {
            if (e.Key is Key.Enter or Key.Space or Key.F2) { e.Handled = true; StartEditing(); }
        };
        box = new TextBox { TextAlignment = TextAlignment.Right, Padding = new Thickness(4, 2, 4, 2), MinWidth = 36, VerticalContentAlignment = VerticalAlignment.Center };
        box.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter) { e.Handled = true; Finish(commit: true, refocus: true); }
            else if (e.Key == Key.Escape) { e.Handled = true; Finish(commit: false, refocus: true); }
        };
        box.LostKeyboardFocus += (_, _) => { if (editing) Finish(commit: true, refocus: false); };
        suffix = Ui.Text("", 12, null, secondary: true, wrap: false);
        suffix.Margin = new Thickness(4, 0, 6, 0);
        suffix.VerticalAlignment = VerticalAlignment.Center;
        suffix.Visibility = Visibility.Collapsed;
        var inner = new Grid();
        inner.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        inner.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(box, 0); Grid.SetColumn(suffix, 1);
        inner.Children.Add(box); inner.Children.Add(suffix);
        editor = new Border { Child = inner, Visibility = Visibility.Collapsed };
        Children.Add(shown);
        Children.Add(editor);
        noteTimer.Tick += (_, _) => HideNote();
        Unloaded += (_, _) => HideNote();
        Loaded += (_, _) => Refresh();                                              // belt and braces: whatever the value became since it was built
        Refresh();
    }

    /// <summary>
    /// Every value box under a page (or any element) that is showing nothing, as the accessible name of each (for the self-test: a value box with no
    /// value is always a bug, and it cannot be seen without a screen). Walks the logical tree, so the page does not have to be on screen.
    /// </summary>
    public static IEnumerable<string> BlankUnder(DependencyObject root)
    {
        if (root is EditableNumber n && string.IsNullOrEmpty(n.ShownText)) yield return AutomationProperties.GetName(n.shown) is { Length: > 0 } name ? name : "(unnamed value box)";
        foreach (var child in LogicalTreeHelper.GetChildren(root))
            if (child is DependencyObject d) foreach (var x in BlankUnder(d)) yield return x;
    }

    /// <summary>Show the current value again (after a slider moved, or a reset).</summary>
    public void Refresh() => label.Text = display();

    /// <summary>Show a short orange note beside the field for a few seconds (null or empty clears it).</summary>
    public void FlashNote(string? text)
    {
        if (string.IsNullOrEmpty(text) || !IsLoaded) { HideNote(); return; }       // a page that was rebuilt by the change has nothing to show it beside
        if (notePopup == null)
        {
            noteText = new TextBlock { Foreground = NoteBrush, FontSize = 12, TextWrapping = TextWrapping.NoWrap, TextAlignment = TextAlignment.Right };
            var frame = new Border { Padding = new Thickness(8, 3, 8, 3), CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(1), BorderBrush = NoteBrush, Child = noteText };
            frame.SetResourceReference(Border.BackgroundProperty, "ApplicationBackgroundBrush");
            notePopup = new Popup
            {
                Child = frame, PlacementTarget = this, Placement = PlacementMode.Left, StaysOpen = true, AllowsTransparency = true, PopupAnimation = PopupAnimation.Fade,
                VerticalOffset = 0, HorizontalOffset = -4,
            };
            AutomationProperties.SetLiveSetting(noteText, AutomationLiveSetting.Polite);
            Children.Add(notePopup);
        }
        noteText!.Text = text;
        notePopup.IsOpen = true;
        noteTimer.Stop(); noteTimer.Start();
    }

    private void HideNote()
    {
        noteTimer.Stop();
        if (notePopup != null) notePopup.IsOpen = false;
    }

    private void StartEditing()
    {
        if (editing) return;
        editing = true;
        if (SuffixSource != null) Suffix = SuffixSource();
        box.Text = EditText();
        shown.Visibility = Visibility.Collapsed;
        editor.Visibility = Visibility.Visible;
        box.Focus();
        box.SelectAll();
    }

    private void Finish(bool commit, bool refocus)
    {
        if (!editing) return;
        editing = false;
        var text = box.Text;
        editor.Visibility = Visibility.Collapsed;
        shown.Visibility = Visibility.Visible;
        if (refocus) shown.Focus();                                                // Enter or Esc: keyboard focus stays on this field
        if (commit)
        {
            var note = Commit(text);
            if (ShowNoteBeside) FlashNote(note);
            NoteChanged?.Invoke(note);
        }
        Refresh();
    }

    private static Brush Frozen(SolidColorBrush b) { b.Freeze(); return b; }
}
