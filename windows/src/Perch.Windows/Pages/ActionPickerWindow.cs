using System.Windows;
using System.Windows.Controls;
using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;
using TextBox = Wpf.Ui.Controls.TextBox;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Windows.Pages;

/// <summary>
/// Choose what a control does: a searchable list of every action that works on Windows, plus keyboard shortcut (recorded by pressing the keys), open,
/// run and type, and the five pointer choices (Highlighter / magnifier, Slow pointer, Scroll mode, Gesture button, Short press and long press), each
/// with the options the Mac offers. The editors for those are in <c>ActionPickerEditors.cs</c>. An action inside a gesture or a press opens this window
/// again with <c>nested</c> set, which leaves out gestures, presses and macros.
/// </summary>
internal sealed partial class ActionPickerWindow : FluentWindow
{
    private sealed record Choice(string Id, string Title, string Category, bool NeedsTarget);

    private const string KeepId = "__keep__";
    private const string MacroPrefix = "macro:";
    private readonly List<Choice> all = new();
    private readonly ListBox listBox = new() { MinHeight = 240, MaxHeight = 280 };
    private readonly TextBox search = new() { PlaceholderText = "Search actions" };
    private readonly TextBox target = new();
    private readonly TextBlock targetLabel;
    private readonly TextBlock hint;
    private readonly StackPanel extra = new();
    private readonly ActionSpec? original;
    private readonly bool nested;
    private readonly bool allowRing;
    private readonly bool allowMacrosWhenNested;
    private readonly bool isTrackball;
    private readonly double globalSlowPercent;
    private ChordRecorder? recorder;
    private bool settingTarget;

    public ActionSpec? Result { get; private set; }

    private readonly IReadOnlyList<(string Id, string Name)> macros;

    /// <param name="nested">The action sits inside a gesture, a short and long press or an Actions Ring slot.</param>
    /// <param name="globalSlowPercent">The shared Slow pointer speed, shown beside "use the shared speed".</param>
    /// <param name="allowRing">Whether Actions Ring can be picked on this trigger.</param>
    /// <param name="allowMacrosWhenNested">Whether macros remain selectable while nested (true for Actions Ring slots).</param>
    /// <param name="isTrackball">Whether the device is a trackball (defaults new gestures to Ball style vs Mouse style).</param>
    public ActionPickerWindow(string controlTitle, ActionSpec? current, IReadOnlyList<(string Id, string Name)>? macros = null, bool nested = false, double globalSlowPercent = 30, bool allowRing = true, bool allowMacrosWhenNested = false, bool isTrackball = false)
    {
        original = current;
        this.nested = nested;
        this.allowRing = allowRing && !nested;
        this.allowMacrosWhenNested = allowMacrosWhenNested;
        this.isTrackball = isTrackball;
        this.globalSlowPercent = globalSlowPercent;
        this.macros = nested && !allowMacrosWhenNested ? Array.Empty<(string, string)>() : macros ?? Array.Empty<(string, string)>();
        Title = (nested ? "Choose " : "Action for ") + controlTitle;
        Width = 580; SizeToContent = SizeToContent.Height; MaxHeight = 800;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        WindowBackdropType = WindowBackdropType.Mica;
        ExtendsContentIntoTitleBar = true;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;

        LoadState(current);
        Build();
        targetLabel = Ui.Text("", 13, FontWeights.SemiBold);
        hint = Ui.Caption("");

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var bar = new TitleBar { Title = Title, ShowMinimize = false, ShowMaximize = false };
        Grid.SetRow(bar, 0);
        root.Children.Add(bar);

        var body = new StackPanel { Margin = new Thickness(24, 8, 24, 8) };
        body.Children.Add(Ui.Text(nested ? "What should this do?" : "What should it do?", 20, FontWeights.SemiBold).WithMargin(0, 0, 0, 12));
        search.Margin = new Thickness(0, 0, 0, 10);
        search.TextChanged += (_, _) => Fill();
        body.Children.Add(search);
        body.Children.Add(Ui.Card(listBox, 4));
        targetLabel.Margin = new Thickness(0, 14, 0, 4);
        extra.Margin = new Thickness(0, 14, 0, 0);
        body.Children.Add(extra);
        body.Children.Add(targetLabel);
        body.Children.Add(target);
        hint.Margin = new Thickness(0, 4, 0, 0);
        body.Children.Add(hint);
        var scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = body };
        Grid.SetRow(scroll, 1);
        root.Children.Add(scroll);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(24, 10, 24, 20) };
        var cancelButton = Ui.ButtonFor("Cancel", () => { DialogResult = false; });
        var saveButton = Ui.ButtonFor("Save", Commit, null, accent: true);
        if (cancelButton is System.Windows.Controls.Button cb) cb.IsCancel = true;
        if (saveButton is System.Windows.Controls.Button sb) sb.IsDefault = true;
        buttons.Children.Add(cancelButton);
        buttons.Children.Add(saveButton);
        Grid.SetRow(buttons, 2);
        root.Children.Add(buttons);
        Content = root;

        target.TextChanged += (_, _) => { if (!settingTarget && Selected?.Id == ActionCatalog.Shortcut) recorder?.Set(target.Text); };
        listBox.SelectionChanged += (_, _) => UpdateTarget();
        Fill();
        SelectCurrent(current);
    }

    private void Build()
    {
        if (original != null && Describe(original) is { } keep && !IsEditable(original))
            all.Add(new Choice(KeepId, "Keep the current action: " + keep, "Current", false));
        all.Add(new Choice(ActionCatalog.Disable, nested ? "Nothing" : "Do nothing (swallow the control)", "Other", false));
        var sawRing = false;
        foreach (var cat in Enum.GetValues<CatalogCategory>())
        {
            foreach (var e in ActionCatalog.Entries.Where(x => x.Category == cat))
            {
                if (e.Id == ActionCatalog.Disable) continue;
                if (e.Id == PointerActions.Ring) { sawRing = true; if (!this.allowRing) continue; }
                if (nested && !(allowMacrosWhenNested ? PointerActions.AllowedInRingSlot(e.Id) : PointerActions.AllowedInside(e.Id))) continue;
                // The pointer choices have no fixed action in the catalogue: each one is built here from its options.
                if (PointerActions.IsChoice(e.Id)) { all.Add(new Choice(e.Id, e.Title, ActionCatalog.CategoryTitle(cat), false)); continue; }
                var spec = ActionCatalog.SpecFor(e.Id);
                if (spec == null || !ActionPlanner.IsRunnable(spec)) continue;
                all.Add(new Choice(e.Id, e.Title, ActionCatalog.CategoryTitle(cat), false));
            }
        }
        if (!sawRing && this.allowRing)
            all.Add(new Choice(PointerActions.Ring, "Actions Ring", "Mouse & pointer", false));
        foreach (var (id, name) in macros) all.Add(new Choice(MacroPrefix + id, "Run macro: " + name, "Macros", false));
        all.Add(new Choice(ActionCatalog.Shortcut, "Keyboard shortcut…", "Launch & automate", true));
        all.Add(new Choice(ActionCatalog.Launch, "Open an app, file or web page…", "Launch & automate", true));
        all.Add(new Choice(ActionCatalog.Shell, "Run a command…", "Launch & automate", true));
        all.Add(new Choice(ActionCatalog.TypeText, "Type some text…", "Launch & automate", true));
    }

    /// <summary>What the Buttons list and the "keep" row say about an action.</summary>
    internal static string Describe(ActionSpec a) => PointerActions.ChoiceOf(a) != null ? PointerActions.Summary(a) : ActionCatalog.Title(a);

    /// <summary>True if the current action is one of the choices in the list (so it can be edited here).</summary>
    private bool IsEditable(ActionSpec a)
    {
        if (a.Kind == ActionKinds.None) return true;
        if (PointerActions.ChoiceOf(a) is { } pointer)
        {
            if (pointer == PointerActions.Ring && !allowRing) return false;
            return !nested || (allowMacrosWhenNested ? PointerActions.AllowedInRingSlot(pointer) : PointerActions.AllowedInside(pointer));
        }
        if (Perch.Macros.MacroCatalog.IsMacro(a)) return macros.Any(m => m.Id == a.Target);
        if (a.Kind is ActionKinds.Launch or ActionKinds.Shell or ActionKinds.TypeText) return true;
        if (a.Kind == ActionKinds.Shortcut && (!string.IsNullOrWhiteSpace(a.Target) || MacShortcuts.ToChordText(a) != null)) return true;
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
            else if (PointerActions.ChoiceOf(current) is { } pointer) id = pointer;
            else if (Perch.Macros.MacroCatalog.IsMacro(current)) id = MacroPrefix + current.Target;
            else if (current.Kind == ActionKinds.None) id = ActionCatalog.Disable;
            else if (current.Kind == ActionKinds.Shortcut && (!string.IsNullOrWhiteSpace(current.Target) || MacShortcuts.ToChordText(current) != null)) id = ActionCatalog.Shortcut;
            else if (current.Kind == ActionKinds.Launch && MatchLaunchPreset(current) is { } launchPreset) id = launchPreset;
            else if (current.Kind == ActionKinds.Launch) id = ActionCatalog.Launch;
            else if (current.Kind == ActionKinds.Shell) id = ActionCatalog.Shell;
            else if (current.Kind == ActionKinds.TypeText) id = ActionCatalog.TypeText;
            else id = current.Preset ?? current.SystemAction;
            settingTarget = true;
            if (current.Kind == ActionKinds.Shortcut) target.Text = !string.IsNullOrWhiteSpace(current.Target) ? current.Target! : MacShortcuts.ToChordText(current) ?? "";
            else if (id == ActionCatalog.Launch || current.Kind is ActionKinds.Shell or ActionKinds.TypeText) target.Text = current.Target ?? "";
            settingTarget = false;
        }
        foreach (ListBoxItem it in listBox.Items)
            if (it.Tag is Choice c && c.Id == id) { it.IsSelected = true; listBox.ScrollIntoView(it); break; }
        UpdateTarget();
    }

    private static string? MatchLaunchPreset(ActionSpec a)
    {
        if (a.Preset != null && a.Preset != ActionCatalog.Launch && ActionCatalog.Entry(a.Preset)?.Spec != null)
            return a.Preset;
        var t = a.Target?.Trim();
        return t switch
        {
            "/System/Library/CoreServices/Finder.app" => "openFinder",
            "~/Downloads" => "openDownloads",
            "~" => "openHome",
            _ => null,
        };
    }

    private Choice? Selected => (listBox.SelectedItem as ListBoxItem)?.Tag as Choice;

    private void UpdateTarget()
    {
        var c = Selected;
        var needs = c is { NeedsTarget: true };
        target.Visibility = targetLabel.Visibility = hint.Visibility = needs ? Visibility.Visible : Visibility.Collapsed;
        extra.Children.Clear();
        extra.Visibility = Visibility.Collapsed;
        recorder = null;
        if (c == null) return;
        targetLabel.Text = c.Id switch { "shortcut" => "Or type the keys", "launch" => "What to open", "shell" => "Command", "text" => "Text", _ => "" };
        hint.Text = c.Id switch
        {
            "shortcut" => "Windows keeps a few combinations for itself (such as Win+L), so the box above cannot record them. Type them here, joined with +, for example ctrl+alt+t or win+shift+s.",
            "launch" => "A program, folder, file or web address, for example notepad.exe or https://example.com.",
            "shell" => "A command run through cmd.exe, without showing a window.",
            "text" => "Typed out at the cursor, character by character.",
            _ => "",
        };
        if (c.Id == ActionCatalog.Shortcut)
        {
            recorder = new ChordRecorder(target.Text, text => { settingTarget = true; target.Text = text ?? ""; settingTarget = false; });
            extra.Children.Add(recorder);
            extra.Visibility = Visibility.Visible;
        }
        if (PointerActions.IsChoice(c.Id)) { ShowPointerEditor(c.Id); extra.Visibility = Visibility.Visible; }
    }

    private void Commit()
    {
        var c = Selected;
        if (c == null) { System.Windows.MessageBox.Show(this, "Pick an action from the list.", "Perch"); return; }
        if (c.Id == KeepId) { Result = original; DialogResult = true; return; }
        if (c.Id.StartsWith(MacroPrefix, StringComparison.Ordinal)) { Result = Perch.Macros.MacroCatalog.SpecFor(c.Id.Substring(MacroPrefix.Length)); DialogResult = true; return; }
        if (PointerActions.IsChoice(c.Id)) { Result = BuildPointerAction(c.Id); DialogResult = true; return; }
        var text = target.Text.Trim();
        if (c.NeedsTarget && c.Id != ActionCatalog.TypeText && text.Length == 0) { System.Windows.MessageBox.Show(this, "Please fill in the box.", "Perch"); return; }
        var spec = c.Id == ActionCatalog.Disable ? new ActionSpec(ActionKinds.None)
            : ActionCatalog.SpecFor(c.Id, c.NeedsTarget ? (c.Id == ActionCatalog.TypeText ? target.Text : text) : null);
        if (spec == null || !ActionPlanner.IsRunnable(spec)) { System.Windows.MessageBox.Show(this, "That does not look valid. Check the keys or text.", "Perch"); return; }
        Result = spec;
        DialogResult = true;
    }
}
