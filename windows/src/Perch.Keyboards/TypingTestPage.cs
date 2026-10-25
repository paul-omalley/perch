using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Keyboards;

/// <summary>
/// A typing speed test inside Perch's window. It reads keys only from this page's own focused control (WPF key events: never a global hook), and keeps only scores and per-key counts
/// in <c>typing-test.json</c> beside Perch's other data: never the text that was typed.
/// </summary>
internal sealed class TypingTestPage : PerchPage
{
    private readonly Func<string?> dataDir;
    private TypingOptions options = new(TypingLimit.Seconds30, false, false, false, false);
    private TypingSession? session;
    private TypingStore store = new();
    private readonly Stopwatch clock = new();
    private DispatcherTimer? timer;
    private ContentControl? holder;
    private TextBlock? text, status;
    private Border? focusBox;
    private TypingKeyboardView? keyboardView;

    public TypingTestPage(Func<string?> dataDir) { this.dataDir = dataDir; }

    public override string Id => "keyboards.typing";
    public override string Title => "Typing Test";
    public override SymbolRegular Icon => SymbolRegular.TextFont24;
    public override int Order => 86;
    public override string? Subtitle => "How fast and how cleanly you type.";

    private string? StorePath => dataDir() is { } d ? Path.Combine(d, "typing-test.json") : null;

    public override FrameworkElement Build(PageContext ctx)
    {
        Closed();
        try { store = TypingStore.FromJson(StorePath is { } p && File.Exists(p) ? File.ReadAllText(p) : null); } catch (Exception e) { Log.Warn("Typing test: could not read its scores: " + e.Message); store = new TypingStore(); }
        holder = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
        NewTest();
        timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(100) };
        timer.Tick += (_, _) => Tick();
        timer.Start();
        return holder;
    }

    public override void Closed()
    {
        timer?.Stop(); timer = null;
        session = null; text = null; status = null; focusBox = null; keyboardView = null; holder = null;     // the text typed is dropped with the page
    }

    private long Now => clock.ElapsedMilliseconds;

    private void NewTest()
    {
        var count = options.IsTimed ? 350 : options.WordCount;
        var rng = new Random();
        var words = TypingWordGenerator.Generate(options, count, rng, options.Adaptive ? store.WeakKeys() : null);
        clock.Restart();
        session = new TypingSession(string.Join(" ", words), options);
        ShowTest();
    }

    private void Tick()
    {
        if (session == null) return;
        session.Tick(Now);
        if (session.IsFinished) { Finish(); return; }
        UpdateStatus();
    }

    private void Finish()
    {
        if (session == null) return;
        var result = session.Result();
        if (result.Keystrokes > 0)
        {
            store.Add(result, options, DateTime.Now);
            try { if (StorePath is { } p) { Directory.CreateDirectory(Path.GetDirectoryName(p)!); File.WriteAllText(p, store.ToJson()); } }
            catch (Exception e) { Log.Warn("Typing test: could not keep the scores: " + e.Message); }
        }
        session = null;
        ShowResult(result);
    }

    // ---- the test

    private void ShowTest()
    {
        if (holder == null) return;
        var header = Ui.PageHeader(Title, Subtitle);
        text = new TextBlock { FontFamily = new FontFamily("Consolas"), FontSize = 22, TextWrapping = TextWrapping.Wrap, LineHeight = 36 };
        status = Ui.Text("", 14, FontWeights.SemiBold);
        focusBox = new Border { Padding = new Thickness(18), CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1.5), Focusable = true, Child = text, MinHeight = 150 };
        focusBox.SetResourceReference(Border.BackgroundProperty, "ControlFillColorDefaultBrush");
        focusBox.SetResourceReference(Border.BorderBrushProperty, "ControlStrokeColorDefaultBrush");
        // Keys are only taken from this control while it has the focus in Perch's own window.
        focusBox.PreviewTextInput += (_, e) => { foreach (var c in e.Text) if (!char.IsControl(c)) session?.Type(c, Now); Update(); e.Handled = true; };
        focusBox.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Back) { session?.Backspace(Now); Update(); e.Handled = true; }
            else if (e.Key == Key.Escape || e.Key == Key.Tab) { NewTest(); e.Handled = true; }
            else if (e.Key == Key.Space) e.Handled = false;
        };
        focusBox.MouseLeftButtonDown += (_, _) => focusBox.Focus();
        focusBox.GotKeyboardFocus += (_, _) => UpdateStatus();
        focusBox.LostKeyboardFocus += (_, _) => UpdateStatus();
        keyboardView = store.ShowKeyboard ? new TypingKeyboardView() : null;
        var parts = new List<UIElement> { Options(), status.WithMargin(2, 4, 0, 8), focusBox };
        if (keyboardView != null) parts.Add(Ui.Card(keyboardView, 14).WithMargin(0, 10, 0, 0));
        parts.Add(Ui.Caption("Click the box and start typing. Esc or Tab starts a new test. Backspace takes a character back.").WithMargin(2, 8, 0, 12));
        parts.Add(History());
        var content = Ui.ScrollPage(header, parts.ToArray());
        holder.Content = content;
        Update();
        holder.Dispatcher.BeginInvoke(DispatcherPriority.Input, () => focusBox?.Focus());
    }

    private UIElement Options()
    {
        var rows = new List<UIElement>();
        var limits = new (string, TypingLimit)[] { ("15 s", TypingLimit.Seconds15), ("30 s", TypingLimit.Seconds30), ("60 s", TypingLimit.Seconds60), ("120 s", TypingLimit.Seconds120),
            ("10 words", TypingLimit.Words10), ("25 words", TypingLimit.Words25), ("50 words", TypingLimit.Words50), ("100 words", TypingLimit.Words100) };
        var wrap = new WrapPanel();
        foreach (var (label, limit) in limits)
        {
            var b = new Button { Content = label, MinWidth = 76, Margin = new Thickness(0, 0, 6, 6), Appearance = options.Limit == limit ? ControlAppearance.Primary : ControlAppearance.Secondary };
            b.Click += (_, _) => { options = options with { Limit = limit }; NewTest(); };
            wrap.Children.Add(b);
        }
        rows.Add(wrap);
        var toggles = new WrapPanel();
        void Toggle(string label, bool on, Func<TypingOptions, bool, TypingOptions> set)
        {
            var c = new CheckBox { Content = label, IsChecked = on, Margin = new Thickness(0, 0, 16, 4) };
            c.Click += (_, _) => { options = set(options, c.IsChecked == true); NewTest(); };
            toggles.Children.Add(c);
        }
        Toggle("Numbers", options.Numbers, (o, v) => o with { Numbers = v });
        Toggle("Punctuation", options.Punctuation, (o, v) => o with { Punctuation = v });
        Toggle("Symbols (for programmers)", options.Symbols, (o, v) => o with { Symbols = v });
        Toggle("Adaptive (more of the keys you miss)", options.Adaptive, (o, v) => o with { Adaptive = v });
        var show = new CheckBox { Content = "Show keyboard", IsChecked = store.ShowKeyboard, Margin = new Thickness(0, 0, 16, 4) };
        show.Anchor("typing.keyboard");
        show.Click += (_, _) => { store.ShowKeyboard = show.IsChecked == true; SaveStore(); ShowTest(); };
        toggles.Children.Add(show);
        rows.Add(toggles);
        return Ui.Stack(rows.ToArray()).WithMargin(0, 0, 0, 6);
    }

    private void Update()
    {
        if (session == null || text == null) return;
        if (session.IsFinished) { Finish(); return; }
        // Show a window of the text around the caret: up to about four lines.
        var target = session.Target;
        var start = Math.Max(0, session.Caret - 50);
        while (start > 0 && target[start - 1] != ' ') start--;
        var end = Math.Min(target.Length, start + 330);
        text.Inlines.Clear();
        var good = Brushes.Transparent;
        for (var i = start; i < end; i++)
        {
            var state = session.StateAt(i);
            var run = new Run(target[i].ToString());
            switch (state)
            {
                case TypingCharState.Correct: run.Foreground = new SolidColorBrush(Color.FromRgb(0x3F, 0xB9, 0x50)); break;
                case TypingCharState.Wrong:
                    run.Foreground = new SolidColorBrush(Color.FromRgb(0xF8, 0x51, 0x49));
                    if (target[i] == ' ') run.Text = "·";           // a missed space is shown as a dot
                    break;
                default: run.SetResourceReference(TextElement.ForegroundProperty, "TextFillColorSecondaryBrush"); break;
            }
            if (i == session.Caret) { run.TextDecorations = TextDecorations.Underline; run.FontWeight = FontWeights.Bold; run.Background = new SolidColorBrush(Color.FromArgb(0x44, 0x80, 0x80, 0x80)); }
            text.Inlines.Add(run);
        }
        keyboardView?.Show(session.Caret < session.Target.Length ? session.Target[session.Caret] : null, null);
        UpdateStatus();
    }

    private void UpdateStatus()
    {
        if (session == null || status == null) return;
        var focused = focusBox?.IsKeyboardFocused == true;
        var left = options.IsTimed ? $"{Math.Ceiling(session.SecondsLeft(Now))} s left" : $"{Math.Min(session.Caret, session.Target.Length)} of {session.Target.Length} characters";
        status.Text = focused ? (session.Started ? left : "Start typing...") : "Click the box to start typing.";
    }

    // ---- the result

    private void ShowResult(TypingResult r)
    {
        if (holder == null) return;
        var header = Ui.PageHeader(Title, Subtitle);
        var big = new WrapPanel();
        void Stat(string name, string value) { var s = new StackPanel { Margin = new Thickness(0, 0, 28, 8) }; s.Children.Add(Ui.Caption(name)); s.Children.Add(Ui.Text(value, 28, FontWeights.SemiBold, wrap: false)); big.Children.Add(s); }
        Stat("WPM", r.Wpm.ToString("0.#")); Stat("Raw WPM", r.RawWpm.ToString("0.#")); Stat("Accuracy", r.Accuracy.ToString("0.#") + "%"); Stat("Consistency", r.Consistency.ToString("0") + "%"); Stat("Time", r.Seconds.ToString("0.#") + " s");
        var parts = new List<UIElement> { Ui.Caption(options.Label).WithMargin(2, 0, 0, 6), Ui.Card(big, 16).WithMargin(0, 0, 0, 12) };
        var misses = r.ErrorsByKey.OrderByDescending(e => e.Value).ThenBy(e => e.Key).Take(12).ToList();
        parts.Add(Ui.Section("Keys you missed", misses.Count == 0 ? "None: a clean run." : "Wrong presses for each key the text asked for.",
            misses.Count == 0 ? new UIElement[] { Ui.Text("No misses.", 13, secondary: true) }
                : misses.Select(m => (UIElement)Ui.Row(KeyName(m.Key), null, Ui.Text($"{m.Value} of {r.KeystrokesByKey.GetValueOrDefault(m.Key)} presses", 13, secondary: true, wrap: false))).ToArray()));
        if (store.ShowKeyboard)
        {
            var view = new TypingKeyboardView();
            view.Show(null, r.ErrorsByKey);
            var shown = new StackPanel();
            shown.Children.Add(view);
            if (misses.Count > 0) shown.Children.Add(Ui.Caption("Keys you missed are shaded red.").WithMargin(0, 6, 0, 0));
            parts.Add(Ui.Card(shown, 14).WithMargin(0, 0, 0, 12));
        }
        parts.Add(Ui.ButtonFor("Again", NewTest, SymbolRegular.ArrowReset24, accent: true).WithMargin(0, 4, 0, 14));
        parts.Add(History());
        holder.Content = Ui.ScrollPage(header, parts.ToArray());
    }

    private static string KeyName(char c) => c == ' ' ? "Space" : c.ToString();

    private UIElement History()
    {
        var rows = store.History.Take(10).Select(h => (UIElement)Ui.Row($"{h.Wpm:0.#} WPM, {h.Accuracy:0.#}% accuracy", $"{h.When:d MMM HH:mm}, {h.Label}, raw {h.RawWpm:0.#}, consistency {h.Consistency:0}%", new Border())).ToList();
        var clear = Ui.ButtonFor("Forget my key counts", () => { store.ClearKeyCounts(); SaveStore(); }, SymbolRegular.Delete24);
        rows.Add(clear.WithMargin(0, 6, 0, 0));
        return Ui.Section("Recent results", "Only the scores and how often each key was missed are kept, in typing-test.json: never what you typed.", rows.ToArray());
    }

    private void SaveStore()
    {
        try { if (StorePath is { } p) { Directory.CreateDirectory(Path.GetDirectoryName(p)!); File.WriteAllText(p, store.ToJson()); } }
        catch (Exception e) { Log.Warn("Typing test: could not keep the scores: " + e.Message); }
    }
}
