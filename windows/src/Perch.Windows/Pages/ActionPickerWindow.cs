using System.Windows;
using System.Windows.Controls;
using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using TextBox = Wpf.Ui.Controls.TextBox;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

/// <summary>Choose what a control does: a searchable list of every action that works on Windows, plus keyboard shortcut, open, run and type.</summary>
internal sealed class ActionPickerWindow : FluentWindow
{
    private sealed record Choice(string Id, string Title, string Category, bool NeedsTarget);

    private const string KeepId = "__keep__";
    private readonly List<Choice> all = new();
    private readonly ListBox listBox = new() { MinHeight = 240, MaxHeight = 280 };
    private readonly TextBox search = new() { PlaceholderText = "Search actions" };
    private readonly TextBox target = new();
    private readonly TextBlock targetLabel;
    private readonly TextBlock hint;
    private readonly ActionSpec? original;

    public ActionSpec? Result { get; private set; }

    private readonly IReadOnlyList<(string Id, string Name)> macros;

    public ActionPickerWindow(string controlTitle, ActionSpec? current, IReadOnlyList<(string Id, string Name)>? macros = null)
    {
        original = current;
        this.macros = macros ?? Array.Empty<(string, string)>();
        Title = "Action for " + controlTitle;
        Width = 560; SizeToContent = SizeToContent.Height; MaxHeight = 760;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        WindowBackdropType = WindowBackdropType.Mica;
        ExtendsContentIntoTitleBar = true;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;

        Build();
        targetLabel = Ui.Text("", 13, FontWeights.SemiBold);
        hint = Ui.Caption("");

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var bar = new TitleBar { Title = Title, ShowMinimize = false, ShowMaximize = false };
        Grid.SetRow(bar, 0);
        root.Children.Add(bar);

        var body = new StackPanel { Margin = new Thickness(24, 8, 24, 20) };
        body.Children.Add(Ui.Text("What should it do?", 20, FontWeights.SemiBold).WithMargin(0, 0, 0, 12));
        search.Margin = new Thickness(0, 0, 0, 10);
        search.TextChanged += (_, _) => Fill();
        body.Children.Add(search);
        body.Children.Add(Ui.Card(listBox, 4));
        targetLabel.Margin = new Thickness(0, 14, 0, 4);
        body.Children.Add(targetLabel);
        body.Children.Add(target);
        hint.Margin = new Thickness(0, 4, 0, 0);
        body.Children.Add(hint);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 18, 0, 0) };
        var cancelButton = Ui.ButtonFor("Cancel", () => { DialogResult = false; });
        var saveButton = Ui.ButtonFor("Save", Commit, null, accent: true);
        if (cancelButton is System.Windows.Controls.Button cb) cb.IsCancel = true;
        if (saveButton is System.Windows.Controls.Button sb) sb.IsDefault = true;
        buttons.Children.Add(cancelButton);
        buttons.Children.Add(saveButton);
        body.Children.Add(buttons);
        Grid.SetRow(body, 1);
        root.Children.Add(body);
        Content = root;

        listBox.SelectionChanged += (_, _) => UpdateTarget();
        Fill();
        SelectCurrent(current);
    }

    private void Build()
    {
        if (original != null && Describe(original) is { } keep && !IsEditable(original))
            all.Add(new Choice(KeepId, "Keep the current action: " + keep, "Current", false));
        all.Add(new Choice(ActionCatalog.Disable, "Do nothing (swallow the control)", "Other", false));
        foreach (var cat in Enum.GetValues<CatalogCategory>())
        {
            foreach (var e in ActionCatalog.Entries.Where(x => x.Category == cat))
            {
                if (e.Id == ActionCatalog.Disable) continue;
                var spec = ActionCatalog.SpecFor(e.Id);
                if (spec == null || !ActionPlanner.IsRunnable(spec)) continue;
                all.Add(new Choice(e.Id, e.Title, ActionCatalog.CategoryTitle(cat), false));
            }
        }
        foreach (var (id, name) in macros) all.Add(new Choice(MacroPrefix + id, "Run macro: " + name, "Macros", false));
        all.Add(new Choice(ActionCatalog.Shortcut, "Keyboard shortcut…", "Launch & automate", true));
        all.Add(new Choice(ActionCatalog.Launch, "Open an app, file or web page…", "Launch & automate", true));
        all.Add(new Choice(ActionCatalog.Shell, "Run a command…", "Launch & automate", true));
        all.Add(new Choice(ActionCatalog.TypeText, "Type some text…", "Launch & automate", true));
    }

    private const string MacroPrefix = "macro:";

    private static string Describe(ActionSpec a) => ActionCatalog.Title(a);

    /// <summary>True if the current action is one of the choices in the list (so it can be edited here).</summary>
    private bool IsEditable(ActionSpec a)
    {
        if (a.Kind == ActionKinds.None) return true;
        if (Perch.Macros.MacroCatalog.IsMacro(a)) return macros.Any(m => m.Id == a.Target);
        if (a.Kind is ActionKinds.Launch or ActionKinds.Shell or ActionKinds.TypeText) return true;
        if (a.Kind == ActionKinds.Shortcut && !string.IsNullOrWhiteSpace(a.Target)) return true;
        var id = a.Preset ?? a.SystemAction;
        if (id == null) return false;
        var spec = ActionCatalog.SpecFor(id);
        return spec != null && ActionPlanner.IsRunnable(spec);
    }

    private void Fill()
    {
        var q = search.Text.Trim();
        var selected = (listBox.SelectedItem as ListBoxItem)?.Tag as Choice;
        listBox.Items.Clear();
        foreach (var c in all.Where(c => q.Length == 0 || c.Title.Contains(q, StringComparison.OrdinalIgnoreCase) || c.Category.Contains(q, StringComparison.OrdinalIgnoreCase)))
        {
            var row = new StackPanel { Margin = new Thickness(6, 4, 6, 4) };
            row.Children.Add(Ui.Text(c.Title, 14));
            row.Children.Add(Ui.Caption(c.Category));
            var item = new ListBoxItem { Content = row, Tag = c };
            listBox.Items.Add(item);
            if (selected != null && selected.Id == c.Id) item.IsSelected = true;
        }
    }

    private void SelectCurrent(ActionSpec? current)
    {
        string? id = null;
        if (current != null)
        {
            if (!IsEditable(current)) id = KeepId;
            else if (Perch.Macros.MacroCatalog.IsMacro(current)) id = MacroPrefix + current.Target;
            else if (current.Kind == ActionKinds.None) id = ActionCatalog.Disable;
            else if (current.Kind == ActionKinds.Shortcut && !string.IsNullOrWhiteSpace(current.Target)) id = ActionCatalog.Shortcut;
            else if (current.Kind == ActionKinds.Launch) id = ActionCatalog.Launch;
            else if (current.Kind == ActionKinds.Shell) id = ActionCatalog.Shell;
            else if (current.Kind == ActionKinds.TypeText) id = ActionCatalog.TypeText;
            else id = current.Preset ?? current.SystemAction;
            if (current.Kind is ActionKinds.Shortcut or ActionKinds.Launch or ActionKinds.Shell or ActionKinds.TypeText) target.Text = current.Target ?? "";
        }
        foreach (ListBoxItem it in listBox.Items)
            if (it.Tag is Choice c && c.Id == id) { it.IsSelected = true; listBox.ScrollIntoView(it); break; }
        UpdateTarget();
    }

    private Choice? Selected => (listBox.SelectedItem as ListBoxItem)?.Tag as Choice;

    private void UpdateTarget()
    {
        var c = Selected;
        var needs = c is { NeedsTarget: true };
        target.Visibility = targetLabel.Visibility = hint.Visibility = needs ? Visibility.Visible : Visibility.Collapsed;
        if (c == null) return;
        targetLabel.Text = c.Id switch { "shortcut" => "Keys", "launch" => "What to open", "shell" => "Command", "text" => "Text", _ => "" };
        hint.Text = c.Id switch
        {
            "shortcut" => "Keys joined with +, for example ctrl+alt+t, win+shift+s or ctrl+shift+tab.",
            "launch" => "A program, folder, file or web address, for example notepad.exe or https://example.com.",
            "shell" => "A command run through cmd.exe, without showing a window.",
            "text" => "Typed out at the cursor, character by character.",
            _ => "",
        };
    }

    private void Commit()
    {
        var c = Selected;
        if (c == null) { System.Windows.MessageBox.Show(this, "Pick an action from the list.", "Perch"); return; }
        if (c.Id == KeepId) { Result = original; DialogResult = true; return; }
        if (c.Id.StartsWith(MacroPrefix, StringComparison.Ordinal)) { Result = Perch.Macros.MacroCatalog.SpecFor(c.Id.Substring(MacroPrefix.Length)); DialogResult = true; return; }
        var text = target.Text.Trim();
        if (c.NeedsTarget && c.Id != ActionCatalog.TypeText && text.Length == 0) { System.Windows.MessageBox.Show(this, "Please fill in the box.", "Perch"); return; }
        var spec = c.Id == ActionCatalog.Disable ? new ActionSpec(ActionKinds.None)
            : ActionCatalog.SpecFor(c.Id, c.NeedsTarget ? (c.Id == ActionCatalog.TypeText ? target.Text : text) : null);
        if (spec == null || !ActionPlanner.IsRunnable(spec)) { System.Windows.MessageBox.Show(this, "That does not look valid. Check the keys or text.", "Perch"); return; }
        Result = spec;
        DialogResult = true;
    }
}
