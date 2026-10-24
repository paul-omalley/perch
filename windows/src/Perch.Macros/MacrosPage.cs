using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Macros.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using CheckBox = System.Windows.Controls.CheckBox;
using ComboBox = System.Windows.Controls.ComboBox;
using ContextMenu = System.Windows.Controls.ContextMenu;
using MenuItem = System.Windows.Controls.MenuItem;
using TextBlock = System.Windows.Controls.TextBlock;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Macros;

/// <summary>
/// The Macros page: your macros, and an editor for the selected one (name, how it plays, and its steps as rows), with Test, Record and
/// Stop all. Every change is saved as it is made, as on the other pages. Recording writes nothing until you press Stop.
/// </summary>
internal sealed class MacrosPage : PerchPage
{
    private readonly Func<MacroRuntime?> runtime;
    private View? view;

    public MacrosPage(Func<MacroRuntime?> runtime) { this.runtime = runtime; }

    public override string Id => "macros";
    public override string Title => "Macros";
    public override SymbolRegular Icon => SymbolRegular.PlayCircle24;
    public override int Order => 790;     // just before Backup & Sync (800)
    public override string? Subtitle => "Several keys, text, waits and clicks in one go, from any button, wheel notch or gesture.";

    public override FrameworkElement Build(PageContext ctx)
    {
        view?.Dispose();
        view = null;
        try
        {
            var rt = runtime();
            if (rt == null)
                return Ui.ScrollPage(Ui.PageHeader(Title, Subtitle), Ui.Notice("Macros have not started yet. Close this page and open it again in a moment.", StatusTone.Warning));
            view = new View(ctx.Host, rt);
            return view.Build(Subtitle);
        }
        catch (Exception e)
        {
            Log.Error("The Macros page could not be built", e);
            return Ui.ScrollPage(Ui.PageHeader(Title, Subtitle), Ui.Notice("The Macros page could not be shown: " + e.Message, StatusTone.Bad));
        }
    }

    /// <summary>Leaving the page throws away a recording that was not stopped, and lets go of the keyboard.</summary>
    public override void Closed() { view?.Dispose(); view = null; }

    // =================================================================================================

    private sealed class RowUi
    {
        public TextBlock Name = null!;
        public TextBlock Detail = null!;
        public FrameworkElement Chip = null!;
        public Button Test = null!;
        public bool? Running;
    }

    private sealed class View : IDisposable
    {
        private static readonly string[] KeyActionTitles = { "Tap (press and release)", "Hold down", "Let go" };
        private static readonly string[] MouseActionTitles = { "Click", "Hold down", "Let go" };
        private static readonly string[] ClickCountTitles = { "Once", "Twice", "Three times" };
        private static readonly Lazy<List<(string Id, string Title)>> ActionChoices = new(BuildActionChoices);

        private readonly IPerchHost host;
        private readonly MacroRuntime rt;
        private readonly DispatcherTimer tick = new() { Interval = TimeSpan.FromMilliseconds(300) };
        private readonly Dictionary<string, RowUi> rows = new(StringComparer.OrdinalIgnoreCase);
        private readonly CheckBox keepTiming = new() { Content = "Keep my timing", IsChecked = true, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0), ToolTip = "Off: every gap is a fixed 50 ms" };

        private StackPanel body = null!;
        private StackPanel noticeHost = null!;
        private StackPanel? problemHost;
        private StackPanel? stepsHost;
        private StackPanel? recordHost;
        private TextBlock? stepCount;
        private List<Macro> macros = new();
        private Dictionary<string, int> uses = new(StringComparer.OrdinalIgnoreCase);
        private string? selectedId;
        private Macro? editing;
        private string lastSection = "";
        private string? saveProblem;
        private bool committing, disposed;

        private MacroRecorderLogic? recorder;
        private IDisposable? keyHandle;
        private readonly Stopwatch recordClock = new();
        private string? recordNote;

        public View(IPerchHost host, MacroRuntime rt) { this.host = host; this.rt = rt; }

        public FrameworkElement Build(string? subtitle)
        {
            body = new StackPanel();
            var page = Ui.ScrollPage(Ui.PageHeader("Macros", subtitle), body);
            host.ConfigChanged += OnConfigChanged;
            rt.RunsChanged += OnRunsChanged;
            tick.Tick += (_, _) => OnTick();
            tick.Start();
            Render();
            return page;
        }

        public void Dispose()
        {
            if (disposed) return;
            disposed = true;
            tick.Stop();
            host.ConfigChanged -= OnConfigChanged;
            rt.RunsChanged -= OnRunsChanged;
            StopRecording(keep: false);     // an unfinished recording is thrown away
        }

        // ---- the whole page

        private void Render()
        {
            if (recorder != null) StopRecording(keep: false);     // moving to another macro, or closing this one, throws a recording away
            body.Children.Clear();
            rows.Clear();
            problemHost = null; stepsHost = null; recordHost = null; stepCount = null;
            lastSection = SectionJson(host.Config);

            body.Children.Add(Ui.Notice("Do not put passwords in macros: text is stored in plain text in your config and in backups.", StatusTone.Warning));
            noticeHost = new StackPanel();
            body.Children.Add(noticeHost);
            RefreshNotices();

            if (MacroStore.SectionIsUnreadable(host.Config))
            {
                body.Children.Add(Ui.Notice("The macros in your config file are in a shape this version of Perch does not understand, so they are being left alone. Nothing here can change them.", StatusTone.Bad));
                return;
            }

            macros = MacroStore.Read(host.Config);
            uses = MacroStore.References(host.Config).GroupBy(r => r.MacroId, StringComparer.OrdinalIgnoreCase).ToDictionary(g => g.Key, g => g.Count(), StringComparer.OrdinalIgnoreCase);
            var stored = MacroStore.Find(macros, selectedId);
            if (stored == null || stored.IsUnreadable) { selectedId = null; editing = null; }
            else if (editing == null || !string.Equals(editing.Id, stored.Id, StringComparison.OrdinalIgnoreCase)) editing = stored.Clone();
            else editing = stored.Clone();

            body.Children.Add(Toolbar());
            body.Children.Add(ListSection());
            if (editing != null) body.Children.Add(Editor());
            OnTick();
        }

        private FrameworkElement Toolbar() => new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 16) }
            .Add(Ui.ButtonFor("New macro", NewMacro, SymbolRegular.Add24, accent: true))
            .Add(Ui.ButtonFor("Stop all macros", () => rt.StopAll(), SymbolRegular.Stop24));

        // ---- notices

        private void RefreshNotices()
        {
            noticeHost.Children.Clear();
            try
            {
                var missing = MacroStore.MissingReferences(host.Config);
                if (missing.Count > 0)
                {
                    var where = missing.Take(5).Select(r =>
                        $"{DeviceKinds.Title(r.Device)}, {ControlCatalog.Title(r.Trigger, r.Device)}" + (r.App == null ? "" : $" (in {r.App})"));
                    var text = (missing.Count == 1 ? "One binding runs a macro" : $"{missing.Count} bindings run macros")
                        + " that cannot be found (deleted, or not synced to this PC yet), so they do nothing: "
                        + string.Join("; ", where) + (missing.Count > 5 ? "; and more" : "")
                        + ". Pick a macro again on the Buttons page, or make one.";
                    noticeHost.Children.Add(Ui.Notice(text, StatusTone.Warning));
                }
            }
            catch (Exception e) { Log.Warn("Could not check macro bindings: " + e.GetType().Name); }
            if (saveProblem != null) noticeHost.Children.Add(Ui.Notice(saveProblem, StatusTone.Bad));
        }

        // ---- the list

        private FrameworkElement ListSection()
        {
            if (macros.Count == 0)
                return Ui.Section("Your macros", null, Ui.Text("No macros yet. Press New macro, then add steps or record them. Once you have one, pick it on the Buttons page as the action for a button.", 13, secondary: true));
            var items = macros.Select(MacroRow).Cast<UIElement>().ToArray();
            return Ui.Section("Your macros", "Test plays one once. Bind a macro to a button, wheel notch or gesture from the Buttons page (Run a macro).", items);
        }

        private UIElement MacroRow(Macro m)
        {
            var ui = new RowUi();
            ui.Name = Ui.Text(MacroStore.DisplayName(m), 14, FontWeights.SemiBold, wrap: false);
            ui.Detail = Ui.Caption(m.IsUnreadable ? "Could not be read. It is kept exactly as it is." : Describe(m));
            ui.Chip = Ui.Chip("Running...", StatusTone.Info);
            ui.Chip.Visibility = Visibility.Collapsed;
            ui.Chip.Margin = new Thickness(10, 0, 0, 0);
            var left = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            left.Children.Add(new StackPanel { Orientation = Orientation.Horizontal }.Add(ui.Name).Add(ui.Chip));
            left.Children.Add(ui.Detail);

            var id = m.Id;
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            if (!m.IsUnreadable)
            {
                ui.Test = Ui.ButtonFor("Test", () => ToggleTest(id), SymbolRegular.Play24);
                buttons.Children.Add(ui.Test);
                var selected = string.Equals(selectedId, id, StringComparison.OrdinalIgnoreCase);
                buttons.Children.Add(Ui.ButtonFor(selected ? "Close" : "Edit", () => { selectedId = selected ? null : id; Render(); }, SymbolRegular.Edit24));
                buttons.Children.Add(Ui.ButtonFor("Duplicate", () => DuplicateMacro(id), SymbolRegular.Copy24));
            }
            buttons.Children.Add(Ui.ButtonFor("Delete", () => DeleteMacro(id), SymbolRegular.Delete24));

            var g = new Grid { MinHeight = 44 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 160 });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(left, 0); Grid.SetColumn(buttons, 1);
            g.Children.Add(left); g.Children.Add(buttons);
            Ui.StackWhenNarrow(g, left, buttons);
            if (!string.IsNullOrEmpty(id)) rows[id] = ui;
            return g;
        }

        private string Describe(Macro m)
        {
            var mode = m.EffectiveMode switch
            {
                MacroModes.RepeatWhileHeld => "Repeats while held",
                MacroModes.Toggle => "Toggles on and off",
                MacroModes.RepeatCount => $"Repeats {m.EffectiveRepeatCount} times",
                _ => "Plays once",
            };
            var n = m.Steps.Count;
            var u = uses.GetValueOrDefault(m.Id);
            var used = u == 0 ? "not used by a button yet" : u == 1 ? "used by 1 binding" : $"used by {u} bindings";
            return $"{mode}  ·  {n} {(n == 1 ? "step" : "steps")}  ·  {used}";
        }

        private void OnTick()
        {
            if (disposed) return;
            foreach (var (id, ui) in rows)
            {
                if (ui.Test == null) continue;
                var running = rt.IsRunning(id);
                if (ui.Running != running)
                {
                    ui.Running = running;
                    ui.Chip.Visibility = running ? Visibility.Visible : Visibility.Collapsed;
                    ui.Test.Content = running ? "Stop" : "Test";
                    ui.Test.Icon = new SymbolIcon(running ? SymbolRegular.Stop24 : SymbolRegular.Play24);
                }
                var macro = ForTest(id);
                ui.Test.IsEnabled = recorder == null && (running || (macro != null && MacroPlanner.PassOps(macro).Count > 0));
                ui.Test.ToolTip = recorder != null ? "Finish recording first" : macro != null && MacroPlanner.PassOps(macro).Count == 0 && !running ? "This macro has nothing to play yet" : null;
            }
            if (recorder != null)
            {
                var elapsed = recordClock.Elapsed;
                if (elapsed.TotalMilliseconds >= MacroLimits.RecordingMaxMs)
                {
                    recordNote = "Recording stopped by itself after 2 minutes. Your steps were kept.";
                    StopRecording(keep: true);
                }
                else UpdateRecordUi();
            }
        }

        private void OnRunsChanged() => host.RunOnUi(() => { if (!disposed) OnTick(); });

        private Macro? ForTest(string id)
        {
            if (editing != null && string.Equals(editing.Id, id, StringComparison.OrdinalIgnoreCase)) return editing;
            return MacroStore.Find(macros, id);
        }

        private void ToggleTest(string id)
        {
            if (rt.IsRunning(id)) { rt.Stop(id); return; }
            var m = ForTest(id);
            if (m == null || m.IsUnreadable || recorder != null) return;
            rt.Test(MacroValidator.Normalise(m));
            OnTick();
        }

        // ---- list actions

        private void NewMacro()
        {
            var m = MacroStore.NewMacro(macros.Select(x => x.Name));
            if (!Write(list => list.Add(m))) return;
            selectedId = m.Id;
            Render();
        }

        private void DuplicateMacro(string id)
        {
            var src = MacroStore.Find(macros, id);
            if (src == null) return;
            var copy = MacroStore.Duplicate(src, macros.Select(x => x.Name));
            if (!Write(list => { var i = list.FindIndex(x => string.Equals(x.Id, id, StringComparison.OrdinalIgnoreCase)); list.Insert(i < 0 ? list.Count : i + 1, copy); })) return;
            selectedId = copy.Id;
            Render();
        }

        /// <summary>
        /// Deletes the macro at once and offers Undo for ten seconds, which puts the whole macro list back as it was. A binding that played it stays and
        /// shows "Macro not found" until another is picked (or the macro is back), so only the list changes.
        /// </summary>
        private void DeleteMacro(string id)
        {
            var m = MacroStore.Find(macros, id);
            if (m == null) return;
            var n = uses.GetValueOrDefault(id);
            var name = MacroStore.DisplayName(m);
            System.Text.Json.JsonElement? before = host.Config.Extra != null && host.Config.Extra.TryGetValue(MacroStore.Section, out var section) ? section.Clone() : null;
            rt.Stop(id);
            if (!Write(list => list.RemoveAll(x => string.Equals(x.Id, id, StringComparison.OrdinalIgnoreCase)))) return;
            if (string.Equals(selectedId, id, StringComparison.OrdinalIgnoreCase)) { selectedId = null; editing = null; }
            Render();
            UndoableEdit.Offer(host, n == 0 ? $"Deleted {name}" : $"Deleted {name}, used by {n}", back =>
            {
                if (before is { } was) { back.Extra ??= new Dictionary<string, System.Text.Json.JsonElement>(); back.Extra[MacroStore.Section] = was; }
                else back.Extra?.Remove(MacroStore.Section);
            });
        }

        /// <summary>Change the macros on a copy of the config and hand it to the host. Returns false (and says why) if that failed.</summary>
        private bool Write(Action<List<Macro>> change)
        {
            try
            {
                var updated = MacroStore.Edit(host.Config, change);
                committing = true;
                try { host.UpdateConfig(updated); }
                finally { committing = false; }
                lastSection = SectionJson(updated);
                saveProblem = null;
                return true;
            }
            catch (Exception e)
            {
                Log.Error("Could not save the macros", e);
                saveProblem = "Perch could not save that change: " + e.Message;
                RefreshNotices();
                return false;
            }
        }

        private static string SectionJson(AppConfig config)
        {
            if (config.Extra != null && config.Extra.TryGetValue(MacroStore.Section, out var el)) return JsonSerializer.Serialize(el);
            return "";
        }

        private void OnConfigChanged()
        {
            if (committing) return;
            host.RunOnUi(() =>
            {
                if (disposed) return;
                if (recorder != null || SectionJson(host.Config) == lastSection) { RefreshNotices(); return; }   // not ours to redraw mid-recording; the notice still updates
                Render();
            });
        }

        // ---- the editor

        private void Commit()
        {
            if (editing == null || disposed) return;
            var normalised = MacroValidator.Normalise(editing);
            var id = editing.Id;
            if (Write(list =>
            {
                var i = list.FindIndex(x => string.Equals(x.Id, id, StringComparison.OrdinalIgnoreCase));
                if (i >= 0) list[i] = normalised; else list.Add(normalised);
            }))
            {
                var i = macros.FindIndex(x => string.Equals(x.Id, id, StringComparison.OrdinalIgnoreCase));
                if (i >= 0) macros[i] = normalised.Clone();
                if (rows.TryGetValue(id, out var ui))
                {
                    ui.Name.Text = MacroStore.DisplayName(normalised);
                    ui.Detail.Text = Describe(normalised);
                }
                RefreshNotices();
            }
            RefreshProblems();
            if (stepCount != null) stepCount.Text = $"{editing.Steps.Count} of {MacroLimits.MaxSteps} steps";
        }

        private FrameworkElement Editor()
        {
            var e = editing!;
            Grid? repeatRow = null, gapRow = null;
            void ShowModeRows()
            {
                var mode = e.EffectiveMode;
                if (repeatRow != null) repeatRow.Visibility = mode == MacroModes.RepeatCount ? Visibility.Visible : Visibility.Collapsed;
                if (gapRow != null) gapRow.Visibility = mode == MacroModes.Once ? Visibility.Collapsed : Visibility.Visible;
            }

            var nameRow = Ui.TextRow("Name", "Shown when you pick this macro for a button.", e.Name, v => { if (v == e.Name) return; e.Name = v; Commit(); });
            var modeRow = Ui.ComboRow("When the button is pressed", "A wheel notch or gesture cannot be held, so \"repeat while held\" plays once for those.",
                MacroModes.All, Math.Max(0, MacroModes.All.ToList().IndexOf(e.EffectiveMode)), MacroModes.Title,
                m => { e.Mode = m; if (m == MacroModes.RepeatCount) e.RepeatCount = e.EffectiveRepeatCount; Commit(); ShowModeRows(); }, width: 290);
            repeatRow = Ui.Row("Number of times", "1 to 1000.", NumberBox(e.EffectiveRepeatCount, MacroLimits.MinRepeatCount, MacroLimits.MaxRepeatCount, v => { e.RepeatCount = v; Commit(); }));
            gapRow = Ui.Row("Pause between repeats", "In milliseconds, 0 to 60000. A loop never runs faster than once every 10 ms.", NumberBox(e.EffectiveGapMs, MacroLimits.MinGapMs, MacroLimits.MaxGapMs, v => { e.GapMs = v; Commit(); }));
            var ifRunningRow = Ui.ComboRow("If it is pressed while it is playing", "A toggle always stops.",
                MacroIfRunning.All, Math.Max(0, MacroIfRunning.All.ToList().IndexOf(e.EffectiveIfRunning)), MacroIfRunning.Title,
                v => { e.IfRunning = v; Commit(); }, width: 230);
            ShowModeRows();

            var general = Ui.Section("Edit macro", null, nameRow, modeRow, repeatRow, gapRow, ifRunningRow);

            stepCount = Ui.Caption($"{e.Steps.Count} of {MacroLimits.MaxSteps} steps");
            stepsHost = new StackPanel();
            problemHost = new StackPanel();
            recordHost = new StackPanel { Margin = new Thickness(0, 10, 0, 0) };
            RenderSteps();
            UpdateRecordUi();
            RefreshProblems();

            var steps = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
            steps.Children.Add(Ui.Text("Steps", 16, FontWeights.SemiBold).WithMargin(2, 0, 0, 2));
            steps.Children.Add(Ui.Text("Played from the top. A key you hold down stays down until a step lets go of it, or the macro ends.", 12, null, secondary: true).WithMargin(2, 0, 0, 8));
            steps.Children.Add(problemHost);
            steps.Children.Add(Ui.Card(new StackPanel().Add(stepsHost).Add(recordHost)));
            steps.Children.Add(stepCount.WithMargin(4, 6, 0, 0));
            return new StackPanel().Add(general).Add(steps);
        }

        private void RefreshProblems()
        {
            if (problemHost == null || editing == null) return;
            problemHost.Children.Clear();
            var general = MacroValidator.Validate(editing).Where(p => !p.StartsWith("Step ", StringComparison.Ordinal)).ToList();
            foreach (var p in general) problemHost.Children.Add(Ui.Notice(p, StatusTone.Warning));
        }

        // ---- steps

        private readonly Dictionary<MacroStep, TextBlock> numbers = new();

        private void RenderSteps()
        {
            if (stepsHost == null || editing == null) return;
            stepsHost.Children.Clear();
            numbers.Clear();
            if (editing.Steps.Count == 0)
                stepsHost.Children.Add(Ui.Text("No steps yet. Use Add step, or press Record and type the keys.", 13, secondary: true).WithMargin(0, 4, 0, 4));
            else
            {
                // Drag the handle on a step to put the steps in order. A step is the same step before and after a move (its row is looked up by the step, not by a number).
                var column = new ReorderableColumn<MacroStep>(editing.Steps.ToList(), StepRow, StepName, MoveStep);
                stepsHost.Children.Add(column);
            }
            if (stepCount != null) stepCount.Text = $"{editing.Steps.Count} of {MacroLimits.MaxSteps} steps";
        }

        private static string StepName(MacroStep s) => string.IsNullOrEmpty(s.Type) ? "step" : StepTypes.Title(s.Type!) + " step";

        /// <summary>A step was dropped in a new place: one change to the macro, one save.</summary>
        private void MoveStep(int from, int to)
        {
            var e = editing;
            if (e == null || from < 0 || from >= e.Steps.Count || to < 0 || to >= e.Steps.Count || from == to) return;
            var step = e.Steps[from];
            e.Steps.RemoveAt(from); e.Steps.Insert(to, step);
            Commit();
            for (var i = 0; i < e.Steps.Count; i++) if (numbers.TryGetValue(e.Steps[i], out var number)) number.Text = (i + 1).ToString(CultureInfo.InvariantCulture);
        }

        private void Later(Action a) => body.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() => { if (!disposed) a(); }));

        private void AddStep(int at, string type)
        {
            if (editing == null) return;
            if (editing.Steps.Count >= MacroLimits.MaxSteps) { saveProblem = $"A macro can have {MacroLimits.MaxSteps} steps at most."; RefreshNotices(); return; }
            saveProblem = null;
            editing.Steps.Insert(Math.Clamp(at, 0, editing.Steps.Count), MacroStep.Default(type));
            Commit();
            RenderSteps();
        }

        private Button AddStepButton(Func<int> at, string text, bool iconOnly)
        {
            var b = new Button { Icon = new SymbolIcon(SymbolRegular.Add24), Appearance = iconOnly ? ControlAppearance.Transparent : ControlAppearance.Secondary, Margin = new Thickness(0, 0, 8, 0) };
            if (iconOnly) b.ToolTip = "Add a step below"; else b.Content = text;
            b.Click += (_, _) =>
            {
                var menu = new ContextMenu { PlacementTarget = b, Placement = PlacementMode.Bottom };
                foreach (var t in StepTypes.All)
                {
                    var type = t;
                    var item = new MenuItem { Header = StepTypes.Title(t) };
                    item.Click += (_, _) => AddStep(at(), type);
                    menu.Items.Add(item);
                }
                menu.IsOpen = true;
            };
            return b;
        }

        private static Button IconButton(SymbolRegular icon, string tip, Action click, bool enabled = true)
        {
            var b = new Button { Icon = new SymbolIcon(icon), Appearance = ControlAppearance.Transparent, ToolTip = tip, IsEnabled = enabled, Margin = new Thickness(2, 0, 0, 0) };
            b.Click += (_, _) => { try { click(); } catch (Exception e) { Log.Error("Macro editor button failed", e); } };
            return b;
        }

        private FrameworkElement StepRow(MacroStep s)
        {
            var e = editing!;
            int Index() => e.Steps.IndexOf(s);
            var g = new Grid { Margin = new Thickness(0, 4, 0, 4) };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(30) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            var number = Ui.Caption((Index() + 1).ToString(CultureInfo.InvariantCulture));
            number.VerticalAlignment = VerticalAlignment.Center;
            numbers[s] = number;
            Grid.SetColumn(number, 0);

            // The step type. An unknown type (from a newer version) is shown as it is and kept until another type is chosen.
            var known = StepTypes.All.ToList();
            var labels = known.Select(StepTypes.Title).ToList();
            var index = known.IndexOf(s.Type ?? "");
            if (index < 0) { labels.Add($"Unknown ({s.Type})"); index = labels.Count - 1; }
            var typeBox = new ComboBox { Width = 150, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0) };
            foreach (var l in labels) typeBox.Items.Add(l);
            typeBox.SelectedIndex = index;
            typeBox.SelectionChanged += (_, _) =>
            {
                var k = typeBox.SelectedIndex;
                if (k < 0 || k >= known.Count || known[k] == s.Type) return;
                var type = known[k];
                Later(() => { var at = Index(); if (at < 0) return; e.Steps[at] = MacroStep.Default(type); Commit(); RenderSteps(); });
            };
            Grid.SetColumn(typeBox, 1);

            var fields = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            fields.Children.Add(Fields(s));
            if (MacroValidator.StepProblem(s) is { } problem)
            {
                var t = Ui.Caption(problem);
                t.Foreground = new SolidColorBrush(Ui.ToneColor(StatusTone.Warning));
                t.Margin = new Thickness(0, 4, 0, 0);
                fields.Children.Add(t);
            }
            Grid.SetColumn(fields, 2);

            // Moving a step is by its handle (drag, or Alt+Up and Alt+Down, or its menu): no arrow buttons here.
            var tools = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            tools.Children.Add(AddStepButton(() => Index() + 1, "", iconOnly: true));
            tools.Children.Add(IconButton(SymbolRegular.Delete24, "Delete this step", () => { var at = Index(); if (at >= 0) e.Steps.RemoveAt(at); Commit(); RenderSteps(); }));
            Grid.SetColumn(tools, 3);

            g.Children.Add(number); g.Children.Add(typeBox); g.Children.Add(fields); g.Children.Add(tools);

            // In a narrow window the fields drop under the type, using the whole width.
            var stacked = false;
            g.SizeChanged += (_, args) =>
            {
                var narrow = args.NewSize.Width > 0 && args.NewSize.Width < Perch.Core.Design.ResponsiveLayout.MacroStepStackBelow;
                if (narrow == stacked) return;
                stacked = narrow;
                if (narrow) { Grid.SetRow(fields, 1); Grid.SetColumn(fields, 1); Grid.SetColumnSpan(fields, 3); fields.Margin = new Thickness(0, 6, 0, 0); }
                else { Grid.SetRow(fields, 0); Grid.SetColumn(fields, 2); Grid.SetColumnSpan(fields, 1); fields.Margin = new Thickness(0); }
            };
            return g;
        }

        private FrameworkElement Fields(MacroStep s)
        {
            var wrap = new WrapPanel { Orientation = Orientation.Horizontal };
            void Add(UIElement el) { if (el is FrameworkElement f) { f.Margin = new Thickness(0, 2, 8, 2); f.VerticalAlignment = VerticalAlignment.Center; } wrap.Children.Add(el); }

            switch (s.Type)
            {
                case StepTypes.Key:
                {
                    Add(KeyBox(s.Usage, usage => { s.Usage = usage; Commit(); Later(RenderSteps); }));
                    var current = Math.Max(0, KeyActions.All.ToList().IndexOf((s.GetActionName() ?? KeyActions.Tap).ToLowerInvariant()));
                    Add(Combo(KeyActionTitles, current, k => { s.SetActionName(KeyActions.All[k]); Commit(); }, 190));
                    break;
                }
                case StepTypes.Text:
                {
                    var tb = new TextBox { Text = s.Text ?? "", MinWidth = 320, Width = 420, PlaceholderText = "Text to type" };
                    tb.LostFocus += (_, _) => { if (tb.Text != (s.Text ?? "")) { s.Text = tb.Text; Commit(); } };
                    Add(tb);
                    break;
                }
                case StepTypes.Wait:
                    Add(NumberBox(s.Ms ?? MacroLimits.DefaultWaitMs, MacroLimits.MinWaitMs, MacroLimits.MaxWaitMs, v => { s.Ms = v; Commit(); }));
                    Add(Ui.Caption("milliseconds (10 to 60000)"));
                    break;
                case StepTypes.Mouse:
                {
                    var buttons = MouseButtons.All.ToList();
                    Add(Combo(buttons.Select(MouseButtons.Title).ToList(), Math.Max(0, buttons.IndexOf((s.Button ?? MouseButtons.Left).ToLowerInvariant())), k => { s.Button = buttons[k]; Commit(); }, 150));
                    var actions = MouseActions.All.ToList();
                    var isClick = (s.GetActionName() ?? MouseActions.Click).ToLowerInvariant() == MouseActions.Click;
                    var countBox = Combo(ClickCountTitles, Math.Clamp((s.Count ?? 1) - 1, 0, 2), k => { s.Count = k + 1; Commit(); }, 120);
                    countBox.Visibility = isClick ? Visibility.Visible : Visibility.Collapsed;
                    Add(Combo(MouseActionTitles, Math.Max(0, actions.IndexOf((s.GetActionName() ?? MouseActions.Click).ToLowerInvariant())), k =>
                    {
                        s.SetActionName(actions[k]);
                        s.Count = actions[k] == MouseActions.Click ? Math.Clamp(countBox.SelectedIndex + 1, 1, 3) : null;
                        countBox.Visibility = actions[k] == MouseActions.Click ? Visibility.Visible : Visibility.Collapsed;
                        Commit();
                    }, 130));
                    Add(countBox);
                    Add(Ui.Caption("at the pointer"));
                    break;
                }
                case StepTypes.Scroll:
                    Add(Ui.Caption("Up (+) or down (-)"));
                    Add(DoubleBox(s.Y ?? 0, v => { s.Y = v; Commit(); }));
                    Add(Ui.Caption("Right (+) or left (-)"));
                    Add(DoubleBox(s.X ?? 0, v => { s.X = v; Commit(); }));
                    Add(Ui.Caption("lines"));
                    break;
                case StepTypes.Action:
                    foreach (var el in ActionChooser(s)) Add(el);
                    break;
                default:
                    Add(Ui.Caption("This step was made by a different version of Perch. It is kept as it is and skipped when the macro plays."));
                    break;
            }
            return wrap;
        }

        // ---- small controls

        private static ComboBox Combo(IReadOnlyList<string> labels, int selected, Action<int> changed, double width)
        {
            var box = new ComboBox { Width = width };
            foreach (var l in labels) box.Items.Add(l);
            box.SelectedIndex = Math.Clamp(selected, 0, Math.Max(0, labels.Count - 1));
            box.SelectionChanged += (_, _) => { if (box.SelectedIndex >= 0) changed(box.SelectedIndex); };
            return box;
        }

        private static TextBox NumberBox(int value, int min, int max, Action<int> apply)
        {
            var current = Math.Clamp(value, min, max);
            var tb = new TextBox { Text = current.ToString(CultureInfo.InvariantCulture), Width = 84, ToolTip = $"{min} to {max}" };
            tb.LostFocus += (_, _) =>
            {
                // Read as leniently as a slider's number ("1,000", "500 ms"), kept in range and whole; something that is not a number goes back.
                var v = Perch.Core.Devices.NumberEntry.Resolve(tb.Text, min, max, 1) is { } r ? (int)r.Value : current;
                tb.Text = v.ToString(CultureInfo.InvariantCulture);
                if (v != current) { current = v; apply(v); }
            };
            return tb;
        }

        private static TextBox DoubleBox(double value, Action<double> apply)
        {
            var current = Math.Clamp(value, -MacroLimits.MaxScrollLines, MacroLimits.MaxScrollLines);
            var tb = new TextBox { Text = current.ToString("0.##", CultureInfo.InvariantCulture), Width = 76, ToolTip = $"-{MacroLimits.MaxScrollLines:0} to {MacroLimits.MaxScrollLines:0}" };
            tb.LostFocus += (_, _) =>
            {
                var v = Perch.Core.Devices.NumberEntry.Resolve(tb.Text, -MacroLimits.MaxScrollLines, MacroLimits.MaxScrollLines, 0) is { } r ? r.Value : current;
                tb.Text = v.ToString("0.##", CultureInfo.InvariantCulture);
                if (v != current) { current = v; apply(v); }
            };
            return tb;
        }

        /// <summary>A button that, once clicked, takes the next key you press (Esc included; clicking elsewhere cancels) and shows its name.</summary>
        private static Button KeyBox(int? usage, Action<int> picked)
        {
            var current = usage;
            string Idle() => current.HasValue ? UsageNames.Name(current.Value) : "Click, then press a key";
            var b = new Button { MinWidth = 150, Content = Idle(), Appearance = ControlAppearance.Secondary, ToolTip = "Click, then press the key you want" };
            var capturing = false;
            b.Click += (_, _) => { capturing = true; b.Content = "Press a key..."; b.Focus(); };
            b.LostKeyboardFocus += (_, _) => { if (capturing) { capturing = false; b.Content = Idle(); } };
            b.PreviewKeyDown += (_, e) =>
            {
                if (!capturing) return;
                e.Handled = true;
                var key = e.Key switch { Key.System => e.SystemKey, Key.ImeProcessed => e.ImeProcessedKey, Key.DeadCharProcessed => e.DeadCharProcessedKey, _ => e.Key };
                if (key == Key.None) return;
                var u = UsageOf(key);
                if (u == null) { b.Content = "Perch cannot press that key. Try another"; return; }
                capturing = false;
                current = u;
                b.Content = Idle();
                picked(u.Value);
            };
            return b;
        }

        /// <summary>WPF key to HID usage, through the scan code Windows gives the key and Perch's scan code table.</summary>
        private static int? UsageOf(Key key)
        {
            var vk = KeyInterop.VirtualKeyFromKey(key);
            if (vk == 0) return null;
            if (vk == UsageKeys.VkPause) return UsageKeys.FromScan(0, false, vk);
            var sc = MacroInput.ScanOfVirtualKey(vk);
            if (sc == 0) return null;
            var scan = (int)(sc & 0xFF);
            var extended = (sc & 0xFF00) == 0xE000;
            return UsageKeys.FromScan(scan, extended) ?? UsageKeys.FromScan(scan, !extended);
        }

        // ---- the action step's chooser

        private static List<(string Id, string Title)> BuildActionChoices()
        {
            var list = new List<(string, string)>();
            foreach (var e in ActionCatalog.Entries)
            {
                var plain = e.Id is "shortcut" or "launch" or "text";
                if (!plain)
                {
                    if (e.Spec == null || !MacroKinds.IsAllowedStepAction(e.Spec.Kind)) continue;
                    var spec = ActionCatalog.SpecFor(e.Id);
                    if (spec == null || !ActionPlanner.IsRunnable(spec)) continue;
                }
                list.Add((e.Id, ActionCatalog.CategoryTitle(e.Category) + ": " + e.Title));
            }
            return list;
        }

        private static string? ChoiceIdOf(ActionSpec spec)
        {
            var choices = ActionChoices.Value;
            if (spec.Preset != null && choices.Any(c => c.Id == spec.Preset)) return spec.Preset;
            if (spec.Kind == ActionKinds.Shortcut && !string.IsNullOrWhiteSpace(spec.Target)) return ActionCatalog.Shortcut;
            if (spec.Kind == ActionKinds.Launch) return ActionCatalog.Launch;
            if (spec.Kind == ActionKinds.TypeText) return ActionCatalog.TypeText;
            var bare = spec.Clone();
            bare.Preset = null;
            var json = ConfigJson.Serialize(bare);
            foreach (var c in choices)
                if (!ActionCatalog.NeedsTarget(c.Id) && ActionCatalog.Entry(c.Id)?.Spec is { } es && ConfigJson.Serialize(es) == json) return c.Id;
            return null;
        }

        private IEnumerable<UIElement> ActionChooser(MacroStep s)
        {
            var spec = s.GetActionSpec();
            var choices = new List<(string Id, string Title)>(ActionChoices.Value);
            var currentId = spec == null ? null : ChoiceIdOf(spec);
            if (currentId == null) choices.Insert(0, ("", spec == null ? "Choose an action" : "Other action (kept as it is)"));
            var selected = Math.Max(0, choices.FindIndex(c => c.Id == (currentId ?? "")));

            var target = new TextBox { Width = 280, Text = spec?.Target ?? "" };
            void ShowTarget(string? id)
            {
                var needs = id != null && ActionCatalog.NeedsTarget(id);
                target.Visibility = needs ? Visibility.Visible : Visibility.Collapsed;
                target.PlaceholderText = id == ActionCatalog.Shortcut ? "For example ctrl+alt+t" : id == ActionCatalog.Launch ? "App, file or web address" : "Text to type";
            }
            ShowTarget(currentId);

            var combo = Combo(choices.Select(c => c.Title).ToList(), selected, k =>
            {
                var id = choices[k].Id;
                if (id == "") return;
                var next = ActionCatalog.SpecFor(id, ActionCatalog.NeedsTarget(id) ? target.Text : null);
                if (next == null) return;
                s.SetActionSpec(next);
                ShowTarget(id);
                Commit();
            }, 340);
            target.LostFocus += (_, _) =>
            {
                var now = s.GetActionSpec();
                if (now == null || !ActionCatalog.NeedsTarget(ChoiceIdOf(now) ?? "")) return;
                if (now.Target == target.Text) return;
                now.Target = target.Text;
                s.SetActionSpec(now);
                Commit();
            };
            return new UIElement[] { combo, target };
        }

        // ---- recording

        private bool recordUiRecording;

        private FrameworkElement RecordingNotice()
        {
            var seconds = (int)recordClock.Elapsed.TotalSeconds;
            return Ui.Notice(
                $"Recording... {seconds / 60}:{seconds % 60:00}, {recorder?.Count ?? 0} steps so far. Type the keys you want, then press Stop with the mouse. " +
                "Nothing is saved until you press Stop, nothing is recorded while a password box has the focus, and it stops by itself after 2 minutes."
                + (recorder?.IsFull == true ? " The macro is full, so no more keys are being recorded." : ""), StatusTone.Bad);
        }

        /// <summary>Redraws the recording controls. While recording only the status text is replaced, so a click on Stop is never lost to a redraw.</summary>
        private void UpdateRecordUi()
        {
            if (recordHost == null) return;
            if (recorder != null && recordUiRecording && recordHost.Children.Count == 2)
            {
                recordHost.Children[0] = RecordingNotice();
                return;
            }
            recordHost.Children.Clear();
            recordUiRecording = recorder != null;
            if (recorder == null)
            {
                if (recordNote != null) recordHost.Children.Add(Ui.Notice(recordNote, StatusTone.Info));
                var bar = new StackPanel { Orientation = Orientation.Horizontal };
                bar.Children.Add(AddStepButton(() => editing?.Steps.Count ?? 0, "Add step", iconOnly: false));
                bar.Children.Add(Ui.ButtonFor("Record", StartRecording, SymbolRegular.Record24));
                if (keepTiming.Parent is Panel old) old.Children.Remove(keepTiming);
                bar.Children.Add(keepTiming);
                recordHost.Children.Add(bar);
                return;
            }
            recordHost.Children.Add(RecordingNotice());
            var stop = new StackPanel { Orientation = Orientation.Horizontal };
            stop.Children.Add(Ui.ButtonFor("Stop and keep", () => StopRecording(keep: true), SymbolRegular.Stop24, accent: true));
            stop.Children.Add(Ui.ButtonFor("Discard", () => StopRecording(keep: false), SymbolRegular.Dismiss24));
            recordHost.Children.Add(stop);
        }

        private void StartRecording()
        {
            if (editing == null || recorder != null) return;
            var room = MacroLimits.MaxSteps - editing.Steps.Count;
            if (room <= 2) { saveProblem = "This macro is full. Delete some steps before recording more."; RefreshNotices(); return; }
            saveProblem = null;
            recordNote = null;
            RefreshNotices();
            var r = new MacroRecorderLogic(keepTiming.IsChecked == true, room);
            try { keyHandle = host.RequestKeyPresses(new[] { "*" }, p => r.Add(p.Usage, p.Down, p.TimeNanoseconds)); }
            catch (Exception ex)
            {
                Log.Error("Recording could not listen to the keyboard", ex);
                saveProblem = "Perch could not start listening to the keyboard: " + ex.Message;
                RefreshNotices();
                return;
            }
            recorder = r;
            recordClock.Restart();
            Log.Info("Macro recording started");
            UpdateRecordUi();
            OnTick();
        }

        /// <summary>Stop listening. If <paramref name="keep"/>, the recorded steps are added to the end of the macro (one save); otherwise they are thrown away.</summary>
        private void StopRecording(bool keep)
        {
            var r = recorder;
            recorder = null;
            try { keyHandle?.Dispose(); } catch (Exception e) { Log.Error("Could not stop listening to the keyboard", e); }
            keyHandle = null;
            recordClock.Reset();
            if (r == null) return;
            Log.Info("Macro recording stopped");
            if (keep && editing != null && !disposed)
            {
                var steps = r.Finish();
                var room = MacroLimits.MaxSteps - editing.Steps.Count;
                if (steps.Count > room) steps = steps.Take(room).ToList();
                if (steps.Count > 0)
                {
                    editing.Steps.AddRange(steps);
                    Commit();
                    RenderSteps();
                }
                else recordNote ??= "Nothing was recorded.";
            }
            if (!disposed) { UpdateRecordUi(); OnTick(); }
        }
    }
}

internal static class PanelExtensions
{
    public static StackPanel Add(this StackPanel p, UIElement child) { p.Children.Add(child); return p; }
}
