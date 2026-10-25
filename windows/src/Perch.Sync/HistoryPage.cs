using System.Windows;
using System.Windows.Controls;
using Perch.Keyboards.Core;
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
        private bool working;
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
            var isKeyboard = device.Class == DeviceClass.Keyboard;
            var hasState = now.Mouse is { IsEmpty: false } || now.Keyboard.HasValue;
            var save = Button("Save a snapshot...", SaveByHand, SymbolRegular.Save24);
            save.IsEnabled = hasState;
            var actions = Ui.Horizontal(save);
            // A keyboard is only read when a page of it is opened (or when asked here): until then there is nothing from it to compare with.
            var unread = isKeyboard && !now.Keyboard.HasValue && s.History.KeyboardConnected(Kind);
            if (unread) actions.Children.Add(Button("Read the keyboard now", () => { KeyboardSync.Source?.ReadNow(Kind); Render(); }, SymbolRegular.ArrowSync24));
            panel.Children.Add(actions.WithMargin(0, 0, 0, 12));
            if (isKeyboard)
                panel.Children.Add(Ui.Notice(s.History.KeyboardConnected(Kind)
                    ? "This covers the keys, knobs, layout choices, lighting and settings stored on the keyboard (and a Keychron's own settings and a Vial-RMK keyboard's native key actions), as well as what Perch holds for it in its config. Macros are never in a snapshot: they can hold passwords, so Perch keeps them only on the keyboard. Putting a snapshot back writes to the keyboard, only when you press Restore, only while it is unlocked, and it reads everything back to check."
                    : "This keyboard is not on a cable now, so you can look at its snapshots but not put one back. Macros are never in a snapshot.", StatusTone.Info));
            if (snapshots.Count == 0)
            {
                panel.Children.Add(Ui.Notice(hasState
                    ? "Nothing has been saved yet. The first snapshot appears a few seconds after Perch starts" + (isKeyboard ? " or reads the keyboard" : "") + ", or save one now."
                    : isKeyboard ? $"Perch has not read {device.Title} yet. Open one of its pages, or press Read the keyboard now, and a snapshot appears a few seconds later."
                                 : $"Nothing is set up for {device.Title} yet, so there is nothing to keep. Snapshots start once you change something.", StatusTone.Info));
            }
            else
            {
                var rows = snapshots.Select(snap => (UIElement)Row(snap, now, hasState)).ToArray();
                panel.Children.Add(Ui.Section(null, null, rows));
            }
            if (snapshots.FirstOrDefault(x => x.Id == selectedId) is { } selected) panel.Children.Add(Detail(selected, now, hasState));
            if (working) panel.Children.Add(Ui.Notice("Putting it back and reading it again. Do not unplug the keyboard.", StatusTone.Info).WithMargin(0, 14, 0, 0));
            if (report != null) panel.Children.Add(ReportView(report));
            return panel;
        }

        /// <summary>A snapshot can be compared with now if now has something for what the snapshot holds (a keyboard's own state has to have been read this session).</summary>
        private static bool Comparable(DeviceSnapshot now, DeviceSnapshot snap, bool hasState) =>
            hasState && (!snap.Keyboard.HasValue || now.Keyboard.HasValue);

        private UIElement Row(DeviceSnapshot snap, DeviceSnapshot now, bool hasState)
        {
            var count = Comparable(now, snap, hasState) ? SnapshotDiff.Between(now, snap, Kind, s.History.NamingFor(Kind)).Count : (int?)null;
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
            var comparable = Comparable(now, snap, hasState);
            var changes = comparable ? SnapshotDiff.Between(now, snap, Kind, s.History.NamingFor(Kind)) : new List<SnapshotChange>();
            if (!comparable) inner.Children.Add(Ui.Text(hasState ? "Perch has not read this keyboard in this session, so there is nothing to compare with yet." : "Nothing is set up for this device right now, so there is nothing to compare with.", 13, null, secondary: true).WithMargin(0, 6, 0, 0));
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
            restore.IsEnabled = !working && comparable && changes.Count > 0 && (!snap.Keyboard.HasValue || s.History.KeyboardConnected(Kind));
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
            if (working) return;
            var keyboard = snap.Keyboard.HasValue;
            if (!Dialogs.Confirm($"Put {device.Title} back the way it was?",
                $"This changes {count} {(count == 1 ? "setting" : "settings")} for {device.Title}.\n\nPerch saves how it is now first (a snapshot" + (keyboard ? "" : ", and a whole copy of the config") + "), so you can undo this from here. "
                + (keyboard ? "It writes to the keyboard itself, only the things that differ, never anything that restarts or erases it, reads each one back, then reads the whole keyboard again to check. The keyboard has to be on a cable and unlocked. Macros are not touched."
                            : "It then reads the config back to check.")))
                return;
            if (!keyboard) { report = s.History.Restore(snap, Kind); Render(); return; }
            working = true; report = null; Render();
            _ = RestoreKeyboardAsync(snap);
        }

        private async Task RestoreKeyboardAsync(DeviceSnapshot snap)
        {
            try { report = await s.History.RestoreAsync(snap, Kind).ConfigureAwait(true); }
            catch (Exception e) { report = RestoreReport.Failed("The restore did not work: " + e.Message); }
            working = false;
            if (!disposed) Render();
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
