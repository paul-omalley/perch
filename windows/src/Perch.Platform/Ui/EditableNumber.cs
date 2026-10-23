using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Perch.Platform.Ui;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = System.Windows.Controls.TextBox;

namespace Perch.Platform.Ui;

/// <summary>
/// A value shown as text ("1,600 DPI") that can be clicked and typed over, like the number beside the Mac app's resolution sliders:
/// click it, type, press Enter (or click away) to take it, Esc to leave it. What is typed is handed to <see cref="Commit"/>, which
/// snaps it to a value the device has and says so in words if it had to.
/// </summary>
public sealed class EditableNumber : Grid
{
    private readonly Border shown;
    private readonly TextBlock label;
    private readonly TextBox box;
    private bool editing;

    /// <summary>The text to show now, such as "1,600 DPI".</summary>
    public Func<string> Display { get; set; } = () => "";
    /// <summary>The number as shown for editing, without its unit.</summary>
    public Func<string> EditText { get; set; } = () => "";
    /// <summary>Take what was typed. Returns a note to show under the slider (an empty or null one clears it).</summary>
    public Func<string, string?> Commit { get; set; } = _ => null;
    /// <summary>Called with the note after a commit (or null), so the page can show it.</summary>
    public event Action<string?>? NoteChanged;

    public EditableNumber(double width = 96)
    {
        Width = width;
        VerticalAlignment = VerticalAlignment.Center;
        label = Ui.Text("", 13, null, secondary: true, wrap: false);
        label.TextAlignment = TextAlignment.Right;
        label.VerticalAlignment = VerticalAlignment.Center;
        shown = new Border { CornerRadius = new CornerRadius(6), Padding = new Thickness(6, 2, 6, 2), Cursor = Cursors.IBeam, Child = label, Background = Brushes.Transparent };
        shown.SetResourceReference(Border.BackgroundProperty, "ControlFillColorSecondaryBrush");
        shown.ToolTip = "Click to type a number";
        shown.MouseLeftButtonUp += (_, _) => StartEditing();
        box = new TextBox { Visibility = Visibility.Collapsed, TextAlignment = TextAlignment.Right, Padding = new Thickness(4, 2, 4, 2), MinWidth = 60 };
        box.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter) { e.Handled = true; Finish(commit: true); }
            else if (e.Key == Key.Escape) { e.Handled = true; Finish(commit: false); }
        };
        box.LostKeyboardFocus += (_, _) => { if (editing) Finish(commit: true); };
        Children.Add(shown);
        Children.Add(box);
        Refresh();
    }

    /// <summary>Show the current value again (after a slider moved, or a reset).</summary>
    public void Refresh() => label.Text = Display();

    private void StartEditing()
    {
        editing = true;
        box.Text = EditText();
        shown.Visibility = Visibility.Collapsed;
        box.Visibility = Visibility.Visible;
        box.Focus();
        box.SelectAll();
    }

    private void Finish(bool commit)
    {
        if (!editing) return;
        editing = false;
        var text = box.Text;
        box.Visibility = Visibility.Collapsed;
        shown.Visibility = Visibility.Visible;
        if (commit) NoteChanged?.Invoke(Commit(text));
        Refresh();
    }
}
