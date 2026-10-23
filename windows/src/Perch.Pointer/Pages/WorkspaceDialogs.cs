using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;
using ComboBox = System.Windows.Controls.ComboBox;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Pointer.Pages;

/// <summary>A small dialog frame the two workspace dialogs share: a title, a body and Cancel and an accent button.</summary>
internal abstract class WorkspaceDialogBase : FluentWindow
{
    protected readonly TextBlock Note = new() { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0), Visibility = Visibility.Collapsed };

    protected readonly StackPanel Body = new();

    /// <summary>Called when the main button is pressed: true closes the dialog with OK, false stays open (after saying why).</summary>
    protected abstract bool Accept();

    protected WorkspaceDialogBase(string title, string heading, string? help, string okText, double width = 520)
    {
        Title = title;
        Width = width; SizeToContent = SizeToContent.Height;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        WindowBackdropType = WindowBackdropType.Mica;
        ExtendsContentIntoTitleBar = true;
        ShowInTaskbar = false;
        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var bar = new TitleBar { Title = title, ShowMinimize = false, ShowMaximize = false };
        Grid.SetRow(bar, 0);
        root.Children.Add(bar);
        var panel = new StackPanel { Margin = new Thickness(24, 8, 24, 20) };
        panel.Children.Add(Ui.Text(heading, 20, FontWeights.SemiBold).WithMargin(0, 0, 0, 4));
        if (help != null) panel.Children.Add(Ui.Caption(help));
        var holder = new StackPanel { Margin = new Thickness(0, 14, 0, 0) };
        holder.Children.Add(Body);
        panel.Children.Add(holder);
        panel.Children.Add(Note);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 14, 0, 0) };
        var cancel = Ui.ButtonFor("Cancel", () => { DialogResult = false; });
        cancel.IsCancel = true;
        buttons.Children.Add(cancel);
        var save = Ui.ButtonFor(okText, () => { if (Accept()) DialogResult = true; }, null, accent: true);
        save.IsDefault = true;
        buttons.Children.Add(save);
        panel.Children.Add(buttons);
        Grid.SetRow(panel, 1);
        root.Children.Add(panel);
        Content = root;
    }

    protected void Say(string text) { Note.Text = text; Note.Visibility = Visibility.Visible; }

    protected static FrameworkElement Labelled(string label, UIElement control)
    {
        var p = new StackPanel { Margin = new Thickness(0, 0, 0, 10) };
        p.Children.Add(Ui.Text(label, 13, FontWeights.SemiBold).WithMargin(0, 0, 0, 4));
        p.Children.Add(control);
        return p;
    }
}

/// <summary>Add an app that is not open: its program (an Open dialog that starts in the Start menu, so shortcuts can be chosen too), a screen and a place. It is added with "open it if it is closed" on.</summary>
internal sealed class AddAppWindow : WorkspaceDialogBase
{
    private readonly TextBox pathBox = new() { PlaceholderText = @"C:\Program Files\...\app.exe" };
    private readonly ComboBox displayBox = new() { MinWidth = 300 };
    private readonly ComboBox presetBox = new() { MinWidth = 300 };
    private readonly IReadOnlyList<WorkDisplay> displays;

    public string? Exe { get; private set; }
    public DisplayRef? Display { get; private set; }
    public LayoutPreset Preset { get; private set; }

    public AddAppWindow(IReadOnlyList<WorkDisplay> displays) : base("Add an app", "Add an app that is not open",
        "Choose the program, the screen it goes on and where on that screen. It is opened when the workspace runs and it is closed. You can change all of this later.",
        "Add to workspace")
    {
        this.displays = displays;
        var body = Body;
        var pick = new Grid();
        pick.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        pick.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(pathBox, 0);
        var browse = Ui.ButtonFor("Choose...", Browse);
        browse.Margin = new Thickness(8, 0, 0, 0);
        Grid.SetColumn(browse, 1);
        pick.Children.Add(pathBox); pick.Children.Add(browse);
        body.Children.Add(Labelled("Program", pick));

        foreach (var d in displays) displayBox.Items.Add(d.Title + (d.IsMain ? " (main)" : ""));
        if (displayBox.Items.Count == 0) displayBox.Items.Add("The main display");
        displayBox.SelectedIndex = Math.Max(displays.ToList().FindIndex(d => d.IsMain), 0);
        body.Children.Add(Labelled("Screen", displayBox));

        foreach (var p in WorkspacePresets.All) presetBox.Items.Add(WorkspacePresets.Title(p));
        presetBox.SelectedIndex = 0;
        body.Children.Add(Labelled("Where on the screen", presetBox));
    }

    /// <summary>The Open dialog starts in the Start menu's programs; a shortcut there gives its program.</summary>
    private void Browse()
    {
        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Title = "Choose a program", Filter = "Programs and shortcuts (*.exe;*.lnk)|*.exe;*.lnk|All files (*.*)|*.*", CheckFileExists = true, DereferenceLinks = true,
        };
        var start = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms));
        if (System.IO.Directory.Exists(start)) dialog.InitialDirectory = start;
        if (dialog.ShowDialog(this) == true) pathBox.Text = dialog.FileName;
    }

    protected override bool Accept()
    {
        var path = pathBox.Text.Trim().Trim('"');
        if (path.Length == 0) { Say("Choose a program first."); return false; }
        if (path.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase)) { Say("That is a shortcut Windows would not turn into a program. Choose the program itself."); return false; }
        Exe = path;
        var index = displayBox.SelectedIndex;
        Display = index >= 0 && index < displays.Count ? new DisplayRef(displays[index].Index, displays[index].Title) : null;
        Preset = WorkspacePresets.All[Math.Max(presetBox.SelectedIndex, 0)];
        return true;
    }
}

/// <summary>Advanced: an exact place for one item, in percent of the screen's usable area.</summary>
internal sealed class PercentWindow : WorkspaceDialogBase
{
    private readonly TextBox x = new() { Width = 90 }, y = new() { Width = 90 }, w = new() { Width = 90 }, h = new() { Width = 90 };

    public FrameFraction? Result { get; private set; }

    public PercentWindow(FrameFraction? current) : base("Exact place", "Set an exact place",
        "Left, top, width and height as a percentage of the screen (without the taskbar). 0, 0, 100, 100 is the whole screen.", "Save", 460)
    {
        var f = current ?? new FrameFraction(0, 0, 1, 1);
        string P(double v) => Math.Round(v * 100, 1).ToString("0.#", CultureInfo.InvariantCulture);
        x.Text = P(f.X); y.Text = P(f.Y); w.Text = P(f.W); h.Text = P(f.H);
        var body = Body;
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var (label, box) in new[] { ("Left", x), ("Top", y), ("Width", w), ("Height", h) })
        {
            var p = new StackPanel { Margin = new Thickness(0, 0, 10, 0) };
            p.Children.Add(Ui.Text(label + " %", 12, null, secondary: true).WithMargin(0, 0, 0, 2));
            p.Children.Add(box);
            row.Children.Add(p);
        }
        body.Children.Add(row);
    }

    protected override bool Accept()
    {
        double V(TextBox b) => double.TryParse(b.Text.Trim().TrimEnd('%'), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : double.NaN;
        var (a, b2, c, d2) = (V(x), V(y), V(w), V(h));
        if (double.IsNaN(a) || double.IsNaN(b2) || double.IsNaN(c) || double.IsNaN(d2)) { Say("Type each one as a number, such as 25 or 33.3."); return false; }
        Result = WorkspacePresets.FromPercent(a, b2, c, d2);
        return true;
    }
}
