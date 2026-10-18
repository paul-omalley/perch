using System.Windows;
using System.Windows.Controls;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Sync.Core;
using Wpf.Ui.Controls;
using static Perch.Sync.PageSupport;

namespace Perch.Sync;

/// <summary>A device's history: every snapshot Perch has kept of what is set up for it, what each differs by from now, and a way back.</summary>
internal sealed class HistoryPage : PerchPage
{
    private readonly SyncFeature feature;
    private View? view;

    public HistoryPage(SyncFeature feature) { this.feature = feature; }

    public override string Id => "sync.history";
    public override string Title => "History";
    public override SymbolRegular Icon => SymbolRegular.History24;
    public override int Order => 710;
    public override string? Subtitle => "Earlier versions of this device's settings.";

    public override FrameworkElement Build(PageContext ctx)
    {
        view?.Dispose();
        if (feature.Services == null || ctx.Device == null) return NotReady();
        view = new View(feature.Services, ctx.Device);
        return view.Root;
    }

    public override void Closed() { view?.Dispose(); view = null; }

    private sealed class View : IDisposable
    {
        private readonly SyncServices s;
        private readonly DeviceInfo device;
        private readonly StackPanel body = new() { Margin = new Thickness(Ui.PagePadding, 22, Ui.PagePadding, Ui.PagePadding), MaxWidth = 1280, HorizontalAlignment = HorizontalAlignment.Stretch };
        public ScrollViewer Root { get; }
        private string? selectedId;
        private RestoreReport? report;
        private bool disposed;

        public View(SyncServices services, DeviceInfo device)
        {
            s = services; this.device = device;
            Root = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            s.History.Changed += Render;
            Render();
        }

        public void Dispose() { disposed = true; s.History.Changed -= Render; }

        private string Kind => device.Kind;

        private void Render()
        {
            if (disposed) return;
            body.Children.Clear();
            body.Children.Add(Ui.PageHeader("History", $"Earlier versions of {device.Title}'s settings."));
            body.Children.Add(Ui.Caption($"Perch keeps a copy of what is set up for {device.Title} when it starts, a little after you stop changing things, and before every restore. Pick one to see what is different from now, and put it back if you want. Everything stays on this PC.").WithMargin(2, 0, 0, 14));
            body.Children.Add(Section("history", Build));
        }

        private UIElement Build()
        {
            var panel = new StackPanel();
            var now = s.History.Current(Kind);
            var snapshots = s.History.Snapshots(Kind);
            var hasState = now.Mouse is { IsEmpty: false };
            var save = Button("Save a snapshot...", SaveByHand, SymbolRegular.Save24);
            save.IsEnabled = hasState;
            panel.Children.Add(Ui.Horizontal(save).WithMargin(0, 0, 0, 12));
            if (device.Class == DeviceClass.Keyboard)
                panel.Children.Add(Ui.Notice("This covers what Perch holds for the keyboard in its config (buttons and per-app profiles). The keys, knobs and lighting stored on the keyboard itself are read by the Keyboards feature and are not in this history.", StatusTone.Info));
            if (snapshots.Count == 0)
            {
                panel.Children.Add(Ui.Notice(hasState
                    ? "Nothing has been saved yet. The first snapshot appears a few seconds after Perch starts, or save one now."
                    : $"Nothing is set up for {device.Title} yet, so there is nothing to keep. Snapshots start once you change something.", StatusTone.Info));
            }
            else
            {
                var rows = snapshots.Select(snap => (UIElement)Row(snap, now, hasState)).ToArray();
                panel.Children.Add(Ui.Section(null, null, rows));
            }
            if (snapshots.FirstOrDefault(x => x.Id == selectedId) is { } selected) panel.Children.Add(Detail(selected, now, hasState));
            if (report != null) panel.Children.Add(ReportView(report));
            return panel;
        }

        private UIElement Row(DeviceSnapshot snap, DeviceSnapshot now, bool hasState)
        {
            var count = hasState ? SnapshotDiff.Between(now, snap, Kind).Count : (int?)null;
            var detail = string.Join(" · ", new[] { snap.Reason.Title(), snap.Note, count == null ? null : (count == 0 ? "Same as now" : $"{count} different") }.Where(x => !string.IsNullOrEmpty(x)));
            var select = Button(snap.Id == selectedId ? "Hide" : "Details", () => { selectedId = selectedId == snap.Id ? null : snap.Id; report = null; Render(); });
            var line = Ui.Row(Friendly.When(snap.Date), detail, select);
            return line;
        }

        private UIElement Detail(DeviceSnapshot snap, DeviceSnapshot now, bool hasState)
        {
            var panel = new StackPanel { Margin = new Thickness(0, 14, 0, 0) };
            var inner = new StackPanel();
            inner.Children.Add(Ui.Text(snap.Date.ToLocalTime().ToString("dddd d MMMM yyyy, h:mm tt"), 15, FontWeights.SemiBold));
            var changes = hasState ? SnapshotDiff.Between(now, snap, Kind) : new List<SnapshotChange>();
            if (!hasState) inner.Children.Add(Ui.Text("Nothing is set up for this device right now, so there is nothing to compare with.", 13, null, secondary: true).WithMargin(0, 6, 0, 0));
            else if (changes.Count == 0) inner.Children.Add(Ui.Text($"Exactly how {device.Title} is now.", 13, null, secondary: true).WithMargin(0, 6, 0, 0));
            else
            {
                inner.Children.Add(Ui.Text("Restoring this would change:", 13, null, secondary: true).WithMargin(0, 6, 0, 4));
                foreach (var group in changes.GroupBy(c => c.Area).OrderBy(g => g.Key, StringComparer.Ordinal))
                {
                    inner.Children.Add(Ui.Caption(group.Key).WithMargin(0, 6, 0, 2));
                    foreach (var c in group.Take(60)) inner.Children.Add(Ui.Text(c.Text, 13));
                    if (group.Count() > 60) inner.Children.Add(Ui.Caption($"and {group.Count() - 60} more"));
                }
            }
            panel.Children.Add(Ui.Card(inner));
            var restore = Button("Restore this...", () => RestoreSelected(snap, changes.Count), SymbolRegular.ArrowUndo24, accent: true);
            restore.IsEnabled = hasState && changes.Count > 0;
            panel.Children.Add(Ui.Horizontal(
                restore,
                Button("Delete", () => { if (Dialogs.Confirm("Delete this snapshot?", "It is removed from this PC. Nothing else changes.")) { selectedId = null; s.History.Delete(snap); } }, SymbolRegular.Delete24),
                Button("Show file", () => Dialogs.Reveal(s.History.Store.PathFor(snap.DeviceID, snap.Id)), SymbolRegular.Folder24)).WithMargin(0, 10, 0, 0));
            return panel;
        }

        private static UIElement ReportView(RestoreReport r)
        {
            var panel = new StackPanel { Margin = new Thickness(0, 14, 0, 0) };
            panel.Children.Add(Ui.Notice(r.Summary, r.Clean ? StatusTone.Good : StatusTone.Warning));
            foreach (var c in r.Remaining.Take(20)) panel.Children.Add(Ui.Caption(c.Text));
            return panel;
        }

        private void RestoreSelected(DeviceSnapshot snap, int count)
        {
            if (!Dialogs.Confirm($"Put {device.Title} back the way it was?",
                $"This changes {count} {(count == 1 ? "setting" : "settings")} for {device.Title}.\n\nPerch saves how it is now first (a snapshot, and a whole copy of the config), so you can undo this from here. It then reads the config back to check."))
                return;
            report = s.History.Restore(snap, Kind);
            Render();
        }

        private void SaveByHand()
        {
            var note = Dialogs.Ask($"Save a snapshot of {device.Title}?", "It is kept until you delete it. A name for it is optional.", false, null, "Save");
            if (note == null) return;
            s.History.SaveByHand(Kind, note);
            Render();
        }
    }
}
