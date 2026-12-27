using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using Perch.Core.Config;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Sync.Core;
using Wpf.Ui.Controls;
using static Perch.Sync.PageSupport;

namespace Perch.Sync;

/// <summary>How a device is doing: whether what is set up for it makes sense, its battery over time, and how fast a mouse reports. All measured and kept on this PC.</summary>
internal sealed class HealthPage : PerchPage
{
    private readonly SyncFeature feature;
    private View? view;

    public HealthPage(SyncFeature feature) { this.feature = feature; }

    public override string Id => "sync.health";
    public override string Title => "Health";
    public override SymbolRegular Icon => SymbolRegular.HeartPulse24;
    public override int Order => 720;
    public override string? Subtitle => "Checks, battery and report rate.";

    public override FrameworkElement Build(PageContext ctx)
    {
        view?.Dispose();
        if (feature.Services == null || ctx.Device == null) return NotReady();
        view = new View(feature.Services, ctx.Device, ctx.Navigate);
        return view.Root;
    }

    public override void Closed() { view?.Dispose(); view = null; }

    private sealed class View : IDisposable
    {
        private readonly SyncServices s;
        private readonly DeviceInfo device;
        private readonly Action<string> navigate;
        private readonly StackPanel body = new() { Margin = new Thickness(Ui.PagePadding, 22, Ui.PagePadding, Ui.PagePadding), MaxWidth = 1280, HorizontalAlignment = HorizontalAlignment.Stretch };
        public ScrollViewer Root { get; }
        private int batteryDays = 7;
        private int keyDays = 30, lastPresses = -1;
        private bool disposed;
        private readonly StackPanel keyHost = new();
        private StackPanel batteryHost = new();
        private readonly System.Windows.Threading.DispatcherTimer tick = new() { Interval = TimeSpan.FromSeconds(2) };

        public View(SyncServices services, DeviceInfo device, Action<string> navigate)
        {
            s = services; this.device = device; this.navigate = navigate;
            Root = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            s.Health.Changed += Render;
            BatteryStores.Recorded += OnBatteryRecorded;
            if (device.Class == DeviceClass.Keyboard) { tick.Tick += OnTick; tick.Start(); }
            Render();
        }

        public void Dispose() { disposed = true; tick.Stop(); tick.Tick -= OnTick; s.Health.Changed -= Render; BatteryStores.Recorded -= OnBatteryRecorded; }

        /// <summary>A part of Perch noted a new battery reading (a Logitech mouse, say): redraw the battery card if it is for this device. Arrives on any thread.</summary>
        private void OnBatteryRecorded(string kind)
        {
            if (disposed || kind != device.Kind) return;
            s.Host.RunOnUi(() => { if (!disposed) RenderBattery(); });
        }

        private void Render()
        {
            if (disposed) return;
            body.Children.Clear();
            body.Children.Add(Ui.PageHeader("Health", $"How {device.Title} is doing."));
            body.Children.Add(Ui.Caption("Measured and kept on this PC only. Nothing here needs an account or sends anything anywhere.").WithMargin(2, 0, 0, 14));
            body.Children.Add(Section("checks", Checks));
            batteryHost = new StackPanel();
            body.Children.Add(batteryHost);
            RenderBattery();
            if (device.Class == DeviceClass.Keyboard) body.Children.Add(Section("key use", KeyUse));
            else body.Children.Add(Section("report rate", ReportRate));
        }

        // ---- checks over the config

        private UIElement Checks()
        {
            var findings = ConfigHealth.Check(s.Host.Config, device.Kind);
            var rows = findings.Select(f => (UIElement)Ui.Row(f.Title, f.Detail, Ui.Chip(f.Tone switch { FindingTone.Good => "OK", FindingTone.Warning => "Check", _ => "Note" },
                f.Tone switch { FindingTone.Good => StatusTone.Good, FindingTone.Warning => StatusTone.Warning, _ => StatusTone.Info }))).ToArray();
            return Ui.Section("Set-up", "Checks over what Perch holds for this device. They look at the config only, not at the device.", rows);
        }

        // ---- battery

        private void RenderBattery()
        {
            batteryHost.Children.Clear();
            batteryHost.Children.Add(Section("battery", Battery));
            var folder = System.IO.Path.Combine(s.Host.DataDir, "health");
            batteryHost.Children.Add(Ui.Section(null, null, Ui.ToggleRow("Tell me when a battery is low", "A notification at 20% and again at 10%, for Logitech mice whose battery Perch reads. This PC only.",
                LowBatteryAlerts.Enabled(folder), v => { LowBatteryAlerts.SetEnabled(folder, v); if (v) BatteryStores.Announce(device.Kind); })));
        }

        private UIElement Battery()
        {
            var all = s.Health.Batteries.Samples(device.Kind);
            var panel = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
            panel.Children.Add(Heading("Battery"));
            if (all.Count == 0)
            {
                panel.Children.Add(Ui.Notice($"No readings yet. Perch notes the battery whenever {device.Title} reports it: Logitech mice do, every couple of minutes while they are awake. A wired keyboard or mouse has none, and Bluetooth batteries are not read yet. Readings are kept in health\\battery-{device.Kind}.jsonl in Perch's data folder.", StatusTone.Info));
                return panel;
            }
            var inner = new StackPanel();
            var last = all[^1];
            inner.Children.Add(Ui.Horizontal(Ui.Text($"{last.Percent}%", 32, FontWeights.SemiBold), Ui.Text(last.Charging ? "  charging" : "  at the last reading", 14, null, secondary: true).Also(t => t.VerticalAlignment = VerticalAlignment.Bottom)));
            inner.Children.Add((BatteryTrend.EstimateFrom(all) is { } e
                ? Ui.Text(BatteryTrend.Describe(e), 13, null, secondary: true)
                : Ui.Caption("A battery-life estimate appears once there are a few hours of readings since the last charge.")).WithMargin(0, 4, 0, 8));
            var cutoff = DateTimeOffset.UtcNow.AddDays(-batteryDays);
            var shown = all.Where(x => x.Date >= cutoff).ToList();
            if (shown.Count >= 2) inner.Children.Add(Chart(shown));
            else inner.Children.Add(Ui.Caption("Not enough readings in this period to draw a line."));
            inner.Children.Add(Ui.Caption($"{all.Count} readings since {all[0].Date.ToLocalTime():d MMM yyyy}").WithMargin(0, 6, 0, 0));
            panel.Children.Add(Ui.Card(inner));
            var days = new[] { 7, 30, 90 };
            panel.Children.Add(Ui.Section(null, null, Ui.ComboRow("Show", null, days, Array.IndexOf(days, batteryDays), d => $"Last {d} days", d => { batteryDays = d; RenderBattery(); }, 160)).WithMargin(0, 10, 0, 0));
            return panel;
        }

        /// <summary>A simple line of charge against time, drawn with theme colours so it follows light and dark.</summary>
        private static UIElement Chart(IReadOnlyList<BatterySample> samples)
        {
            var t0 = samples[0].Date; var span = Math.Max((samples[^1].Date - t0).TotalSeconds, 1);
            var points = new PointCollection(samples.Select(x => new Point((x.Date - t0).TotalSeconds / span * 1000, 100 - Math.Clamp(x.Percent, 0, 100))));
            var line = new Polyline { Points = points, StrokeThickness = 2, Stretch = Stretch.Fill, StrokeLineJoin = PenLineJoin.Round };
            line.SetResourceReference(Shape.StrokeProperty, "AccentFillColorDefaultBrush");
            var frame = new Border { Height = 120, BorderThickness = new Thickness(0, 0, 0, 1), Child = line, Margin = new Thickness(0, 4, 0, 0) };
            frame.SetResourceReference(Border.BorderBrushProperty, "DividerStrokeColorDefaultBrush");
            var panel = new StackPanel();
            panel.Children.Add(Ui.Caption("100%"));
            panel.Children.Add(frame);
            panel.Children.Add(Ui.Caption("0% at the bottom"));
            return panel;
        }

        // ---- report rate

        private UIElement ReportRate()
        {
            var h = s.Health;
            var panel = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
            panel.Children.Add(Heading("Report rate"));
            panel.Children.Add(Ui.Caption("How often a mouse reports its movement to Perch. Press Test, then move the mouse you want to check in circles for a few seconds. Perch listens to every mouse and shows each. A wired gaming mouse is usually 1000 Hz or more; Bluetooth is much lower by design.").WithMargin(2, 0, 0, 8));
            var inner = new StackPanel();
            switch (h.Probe)
            {
                case HealthService.ProbeKind.Idle:
                    inner.Children.Add(Button("Test...", () => h.StartPollingTest(), SymbolRegular.Play24));
                    break;
                case HealthService.ProbeKind.Listening:
                    inner.Children.Add(Ui.Text("Move the mouse now... (about 6 seconds)", 14));
                    break;
                case HealthService.ProbeKind.Failed:
                    inner.Children.Add(Ui.Notice(h.ProbeMessage ?? "Nothing was heard.", StatusTone.Warning));
                    inner.Children.Add(Button("Try again", () => { h.ResetProbe(); h.StartPollingTest(); }));
                    break;
                default:
                    foreach (var r in h.Results)
                    {
                        var name = string.IsNullOrEmpty(r.Kind) ? "A mouse Perch could not tell apart" : DeviceKinds.Title(r.Kind);
                        var mine = r.Kind == device.Kind;
                        inner.Children.Add(Ui.Text(name + (mine ? " (this device)" : ""), 14, mine ? FontWeights.SemiBold : FontWeights.Normal).WithMargin(0, 8, 0, 0));
                        if (r.Result is { } p)
                        {
                            inner.Children.Add(Ui.Text($"{p.Hertz:0} Hz (a report every {p.MedianMilliseconds:0.00} ms)", 18, FontWeights.SemiBold));
                            inner.Children.Add(Ui.Caption($"Slowest 1% of gaps: {p.P99Milliseconds:0.0} ms. {p.LateShare * 100:0}% of reports came late."));
                        }
                        else inner.Children.Add(Ui.Caption($"Heard {r.Reports} reports, too few to say. Move it more."));
                    }
                    inner.Children.Add(Ui.Caption("Measured as Perch receives the reports, so it includes a little scheduling noise. Wireless links also batch reports, which reads as late ones.").WithMargin(0, 8, 0, 8));
                    inner.Children.Add(Button("Test again", () => { h.ResetProbe(); h.StartPollingTest(); }));
                    break;
            }
            panel.Children.Add(Ui.Card(inner));
            return panel;
        }

        // ---- key use

        private UIElement KeyUse()
        {
            keyHost.Children.Clear();
            RenderKeys();
            return keyHost;
        }

        private void RenderKeys()
        {
            if (disposed) return;
            try
            {
                keyHost.Children.Clear();
                lastPresses = -1;
                keyHost.Children.Add(KeyUseContent());
            }
            catch (Exception e)
            {
                Perch.Platform.Log.Warn("The key use section could not be built: " + e.GetType().Name);
                keyHost.Children.Clear();
                keyHost.Children.Add(Ui.Notice("The key use section could not be shown.", StatusTone.Warning));
            }
        }

        /// <summary>Every couple of seconds, redraw the counts if they moved (and only then, so nothing flickers).</summary>
        private void OnTick(object? sender, EventArgs e)
        {
            if (disposed || !s.KeyUse.IsEnabled(device.Kind)) return;
            try
            {
                var now = s.KeyUse.Snapshot(device.Kind).Totals(keyDays).Presses.Values.Sum();
                if (now != lastPresses) { RenderKeys(); lastPresses = now; }
            }
            catch (Exception ex) { Perch.Platform.Log.Warn("Key use could not refresh: " + ex.GetType().Name); }
        }

        private UIElement KeyUseContent()
        {
            var kind = device.Kind;
            var on = s.KeyUse.IsEnabled(kind);
            var panel = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
            panel.Children.Add(Heading("Key use"));
            panel.Children.Add(Ui.Section(null,
                "It counts how many times each key is pressed, to show where your fingers work hardest and to spot a switch that types twice. It never records what you type, the order, or the time of day: only a total for each key for each day. It pauses whenever a password field might have the focus, and it sees nothing from the lock screen or from apps running as administrator. Everything stays on this PC.",
                Ui.ToggleRow($"Count my key presses on {device.Title}", "Off until you switch it on. Nothing is read from the keyboard until then.", on, v =>
                {
                    s.KeyUse.SetEnabled(kind, v);
                    RenderKeys();
                })));
            if (on) panel.Children.Add(KeyResults());
            return panel;
        }

        private static string KeyName(int usage)
        {
            try
            {
                var label = Perch.Keyboards.Core.QmkKeycode.Label((ushort)usage).Main;
                if (!string.IsNullOrWhiteSpace(label)) return label;
            }
            catch (Exception) { }
            return "0x" + usage.ToString("X2");
        }

        private HealthBoard? LoadBoard() => HealthKeyboard.Load(s.Host.DataDir, device.Kind);

        /// <summary>The Mac's heat map: the base layer drawn on the board, busier keys more orange. Needs the keys as last read from the keyboard.</summary>
        private UIElement Heatmap(IReadOnlyDictionary<int, int> presses)
        {
            var board = LoadBoard();
            if (board == null)
                return Ui.Caption("The picture needs the keyboard's layout and the keys Perch last read from it. Plug the keyboard in by cable and open its Keys page once, then come back.").Anchor("device.heatmap");
            var stack = new System.Windows.Controls.StackPanel();
            stack.Anchor("device.heatmap");
            stack.Children.Add(HealthKeyboard.HeatCanvas(board, presses));
            stack.Children.Add(Ui.Caption($"Base layer, as last read from the keyboard on {board.Keys.SavedUtc.ToLocalTime():d MMM yyyy}. Orange is busier. Keys on other layers are counted too, but only the base layer is drawn.").WithMargin(0, 8, 0, 0));
            return stack;
        }

        /// <summary>The Mac's "Never pressed": base layer keys that were not pressed, shown only after enough counting to mean something.</summary>
        private UIElement? NeverPressedSection(IReadOnlyDictionary<int, int> presses, int total, int days)
        {
            if (!KeyHeatReport.ShowNeverPressed(days, total) || LoadBoard() is not { } board) return null;
            var names = HealthKeyboard.NeverPressed(board, presses);
            if (names.Count == 0) return null;
            var stack = new System.Windows.Controls.StackPanel();
            stack.Children.Add(Ui.Text(string.Join("   ", names), 14));
            stack.Children.Add(Ui.Caption("These keys on the base layer were not pressed in this period. A key that never gets used could become something you do use, such as a macro or a layer.").WithMargin(0, 6, 0, 8));
            stack.Children.Add(Button("Open Keys", () => navigate("keyboards.keys")));
            return Ui.Section("Never pressed", null, stack).Anchor("device.never-pressed");
        }

        private UIElement KeyResults()
        {
            var log = s.KeyUse.Snapshot(device.Kind);
            var totals = log.Totals(keyDays);
            var total = totals.Presses.Values.Sum();
            var panel = new StackPanel();
            if (total == 0)
            {
                panel.Children.Add(Ui.Notice("Nothing counted yet. Type as usual and come back. The counts here update as you type.", StatusTone.Info));
                return panel;
            }
            var days = new[] { 7, 30, 90 };
            panel.Children.Add(Ui.Section(null, null,
                Ui.ComboRow($"{total:N0} presses over {log.Days.Count} day{(log.Days.Count == 1 ? "" : "s")}", "Counted on this PC only.", days, Array.IndexOf(days, keyDays),
                            d => $"Last {d} days", d => { keyDays = d; RenderKeys(); }, 160)));

            panel.Children.Add(Ui.Section("Your layout", null, Heatmap(totals.Presses)));

            // Most pressed
            var top = totals.Presses.OrderByDescending(p => p.Value).ThenBy(p => p.Key).Take(8).ToList();
            var most = new StackPanel();
            foreach (var (usage, count) in top)
            {
                var fraction = Math.Clamp((double)count / top[0].Value, 0.02, 1);
                var row = new Grid { Margin = new Thickness(0, 3, 0, 3) };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(90) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(150) });
                var name = Ui.Text(KeyName(usage), 14, FontWeights.SemiBold, wrap: false);
                var bar = new Grid { Height = 10, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 12, 0) };
                bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(fraction, GridUnitType.Star) });
                bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1 - fraction, GridUnitType.Star) });
                var fill = new Border { CornerRadius = new CornerRadius(5) };
                fill.SetResourceReference(Border.BackgroundProperty, "AccentFillColorDefaultBrush");
                bar.Children.Add(fill);
                var figures = Ui.Text($"{count:N0} · {(double)count / total * 100:0.0}%", 13, null, secondary: true, wrap: false);
                Grid.SetColumn(name, 0); Grid.SetColumn(bar, 1); Grid.SetColumn(figures, 2);
                row.Children.Add(name); row.Children.Add(bar); row.Children.Add(figures);
                most.Children.Add(row);
            }
            panel.Children.Add(Ui.Section("Most pressed", null, most));

            // Keys that may type twice
            var flagged = totals.Chatter.Where(c => c.Value >= 2).OrderByDescending(c => c.Value).Take(6).ToList();
            var twice = new StackPanel();
            if (flagged.Count == 0)
                twice.Children.Add(Ui.Text("No key came back down within 30 ms of being let go. That is what a healthy switch looks like.", 13, null, secondary: true));
            else
            {
                foreach (var (usage, count) in flagged)
                {
                    var presses = totals.Presses.GetValueOrDefault(usage, count);
                    twice.Children.Add(Ui.Text($"{KeyName(usage)}: {count} suspected double-type{(count == 1 ? "" : "s")} in {presses:N0} presses ({(double)count / Math.Max(presses, 1) * 100:0.0}%)", 13).WithMargin(0, 2, 0, 2));
                }
                twice.Children.Add(Ui.Caption("A key that does this is usually a worn or dirty switch. If this keyboard's switches are hot-swappable, replacing that one is the fix.").WithMargin(0, 8, 0, 0));
            }
            panel.Children.Add(Ui.Section("Keys that may type twice", null, twice));

            if (NeverPressedSection(totals.Presses, total, log.Days.Count) is { } never) panel.Children.Add(never);

            panel.Children.Add(Button("Reset counts", () =>
            {
                if (!Dialogs.Confirm("Reset the counts?", $"This forgets every key count kept for {device.Title}. Counting carries on afterwards.")) return;
                s.KeyUse.Reset(device.Kind);
                RenderKeys();
            }, SymbolRegular.Delete24));
            return panel;
        }
    }
}
