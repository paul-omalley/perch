using System.Windows;
using System.Windows.Controls;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.WindowTools;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Windows.Pages;

/// <summary>
/// Choose an app to give its own buttons: one of the programs that are running now (named as the program names itself), a program from disk (an Open
/// dialog that starts in the Start menu, so a shortcut works too), or a program's file name typed in. The Windows counterpart of the Mac's "Add App"
/// menu. Looking at the list changes nothing.
/// </summary>
internal sealed class AppPickerWindow : FluentWindow
{
    private readonly ListBox list = new() { MinHeight = 200, MaxHeight = 280 };
    private readonly TextBox typed = new() { PlaceholderText = "chrome.exe" };
    private readonly TextBlock note = new() { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 0), Visibility = Visibility.Collapsed };
    private readonly IReadOnlyList<string> alreadyProfiled;
    private AppChoice? browsed;

    /// <summary>The app that was chosen, when the window was closed with Add.</summary>
    public AppChoice? Result { get; private set; }

    public AppPickerWindow(IReadOnlyList<string> alreadyProfiled)
    {
        this.alreadyProfiled = alreadyProfiled;
        Title = "Add an app";
        Width = 540; SizeToContent = SizeToContent.Height; MaxHeight = 760;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        WindowBackdropType = WindowBackdropType.Mica;
        ExtendsContentIntoTitleBar = true;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var bar = new TitleBar { Title = Title, ShowMinimize = false, ShowMaximize = false };
        Grid.SetRow(bar, 0);
        root.Children.Add(bar);

        var body = new StackPanel { Margin = new Thickness(24, 8, 24, 20) };
        body.Children.Add(Ui.Text("Which app should have its own buttons?", 20, FontWeights.SemiBold).WithMargin(0, 0, 0, 4));
        body.Children.Add(Ui.Caption("It starts with the same buttons as everywhere else. Only what you change for it is kept for it. Apps that already have buttons of their own are not listed."));
        body.Children.Add(Ui.Text("Running now", 13, FontWeights.SemiBold).WithMargin(0, 14, 0, 4));
        body.Children.Add(Ui.Card(list, 4));
        list.MouseDoubleClick += (_, _) => { if (list.SelectedItem is ListBoxItem { Tag: AppChoice }) Accept(); };
        list.SelectionChanged += (_, _) => { if (list.SelectedItem != null) { browsed = null; typed.Text = ""; } };

        var other = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 14, 0, 0) };
        other.Children.Add(Ui.ButtonFor("Look again", Fill, SymbolRegular.ArrowClockwise24));
        other.Children.Add(Ui.ButtonFor("Browse for a program...", Browse, SymbolRegular.FolderOpen24));
        body.Children.Add(other);

        body.Children.Add(Ui.Text("Or type its file name", 13, FontWeights.SemiBold).WithMargin(0, 10, 0, 4));
        typed.TextChanged += (_, _) => { if (typed.Text.Length > 0) { list.SelectedItem = null; browsed = null; } };
        body.Children.Add(typed);
        body.Children.Add(note);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 18, 0, 0) };
        var cancel = Ui.ButtonFor("Cancel", () => { DialogResult = false; });
        cancel.IsCancel = true;
        buttons.Children.Add(cancel);
        var add = Ui.ButtonFor("Add", Accept, null, accent: true);
        add.IsDefault = true;
        buttons.Children.Add(add);
        body.Children.Add(buttons);
        Grid.SetRow(body, 1);
        root.Children.Add(body);
        Content = root;
        Fill();
    }

    private void Fill()
    {
        list.Items.Clear();
        var apps = RunningApps.List(alreadyProfiled);
        if (apps.Count == 0)
        {
            list.Items.Add(new ListBoxItem { Content = Ui.Text("No other app with a window was found. Browse for one, or type its file name.", 13, null, secondary: true).WithMargin(6), IsEnabled = false });
            return;
        }
        foreach (var a in apps)
        {
            var row = new StackPanel { Margin = new Thickness(6, 4, 6, 4) };
            row.Children.Add(Ui.Text(a.Name, 14, wrap: false));
            row.Children.Add(Ui.Caption(a.Detail ?? a.Id));
            list.Items.Add(new ListBoxItem { Content = row, Tag = a });
        }
    }

    private void Browse()
    {
        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Title = "Choose a program", Filter = "Programs and shortcuts (*.exe;*.lnk)|*.exe;*.lnk|All files (*.*)|*.*", CheckFileExists = true, DereferenceLinks = true,
        };
        var start = Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms);
        if (System.IO.Directory.Exists(start)) dialog.InitialDirectory = start;
        if (dialog.ShowDialog(this) != true) return;
        var id = AppProfiles.IdFor(dialog.FileName);
        if (id == null) { Say("That is not a program Perch can tell apart. Choose the program's .exe file."); return; }
        list.SelectedItem = null;
        browsed = new AppChoice(id, RunningApps.NameOf(dialog.FileName) ?? AppProfiles.FriendlyName(id), id);
        typed.Text = "";
        Say("Chosen: " + browsed.Name + " (" + id + "). Press Add.", good: true);
    }

    private void Say(string text, bool good = false)
    {
        note.Text = text;
        note.Visibility = Visibility.Visible;
        note.SetResourceReference(TextBlock.ForegroundProperty, good ? "TextFillColorPrimaryBrush" : "SystemFillColorCautionBrush");
    }

    private void Accept()
    {
        AppChoice? choice = (list.SelectedItem as ListBoxItem)?.Tag as AppChoice ?? browsed;
        if (choice == null && typed.Text.Trim().Length > 0)
        {
            var id = AppProfiles.IdFor(typed.Text);
            if (id == null) { Say("That does not look like a program's file name. Try something like chrome.exe."); return; }
            choice = new AppChoice(id, AppProfiles.FriendlyName(id), id);
        }
        if (choice == null) { Say("Choose an app from the list, browse for one, or type its file name."); return; }
        if (alreadyProfiled.Contains(choice.Id, StringComparer.OrdinalIgnoreCase)) { Say(choice.Name + " already has buttons of its own. Pick it from the app list."); return; }
        Result = choice;
        DialogResult = true;
    }
}
