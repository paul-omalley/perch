using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Perch.Core.Config;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Sync.Core;
using Wpf.Ui.Controls;
using static Perch.Sync.PageSupport;
using Perch.Sync;

namespace Perch.Sync;

/// <summary>
/// Backups and sync on one page, as on the Mac: a backup is a file you keep (in your Google Drive by default); sync keeps your PCs and
/// Macs in step through a WebDAV folder you run yourself. Neither ever writes to a keyboard.
/// </summary>
internal sealed class BackupSyncPage : PerchPage
{
    private readonly SyncFeature feature;
    private View? view;

    public BackupSyncPage(SyncFeature feature) { this.feature = feature; }

    public override string Id => "sync.backup";
    public override string Title => "Backup & Sync";
    public override SymbolRegular Icon => SymbolRegular.CloudArrowUp24;
    public override int Order => 800;
    public override string? Subtitle => "Back up to a file, and keep your PCs and Macs matching.";

    public override FrameworkElement Build(PageContext ctx)
    {
        view?.Dispose();
        if (feature.Services == null) return NotReady();
        view = new View(feature.Services);
        return view.Root;
    }

    public override void Closed() { view?.Dispose(); view = null; }

    private sealed class View : IDisposable
    {
        private readonly SyncServices s;
        private readonly StackPanel body = new() { Margin = new Thickness(Ui.PagePadding, 22, Ui.PagePadding, Ui.PagePadding), MaxWidth = 820, HorizontalAlignment = HorizontalAlignment.Stretch };
        public ScrollViewer Root { get; }

        // what the person is in the middle of
        private BackupInspection? inspection;
        private string restorePassphrase = "";
        private string? restoreNote; private string? restoreUndo;
        private bool changingPassphrase; private string passphraseDraft = "";
        private bool editingConnection; private string address = "", user = "", headers = "", password = "";
        private WebDavClient.TestReport? report; private bool testing;
        private readonly Dictionary<string, SyncChoice> picks = new();
        private readonly HashSet<string> showingChanges = new(), applyingKeyboards = new();
        private readonly Dictionary<string, RestoreReport> waitingResults = new();
        private bool disposed, renderPending;

        public View(SyncServices services)
        {
            s = services;
            Root = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            Root.IsKeyboardFocusWithinChanged += OnFocusLeft;
            s.Sync.Changed += OnChanged; s.Backup.Changed += OnChanged;
            s.Backup.Refresh();
            Render();
        }

        public void Dispose()
        {
            disposed = true;
            Root.IsKeyboardFocusWithinChanged -= OnFocusLeft;
            s.Sync.Changed -= OnChanged; s.Backup.Changed -= OnChanged;
        }

        /// <summary>A background change (a sync finished) must not wipe what the person is half-way through typing.</summary>
        private void OnChanged()
        {
            // Never take the keyboard away from a box on this page: draw again once focus leaves the page.
            if (Keyboard.FocusedElement is System.Windows.Controls.TextBox or System.Windows.Controls.PasswordBox && Keyboard.FocusedElement is DependencyObject d && Root.IsAncestorOf(d))
            { renderPending = true; return; }
            Render();
        }

        private void OnFocusLeft(object sender, DependencyPropertyChangedEventArgs e)
        {
            if (!(bool)e.NewValue && renderPending) Render();
        }

        private void Render()
        {
            if (disposed) return;
            renderPending = false;
            body.Children.Clear();
            body.Children.Add(Ui.PageHeader("Backup & Sync", "Back up to a file, and keep your PCs and Macs matching."));
            body.Children.Add(Section("status", Banner));
            if (s.Applier.Pending.Items.Count > 0) body.Children.Add(Section("keyboards waiting", WaitingKeyboards));
            body.Children.Add(Section("backup", BackupSection));
            if (inspection != null) body.Children.Add(Section("restore", RestorePanel));
            body.Children.Add(Section("recent backups", RecentBackups));
            body.Children.Add(Section("sync", SyncSection));
            body.Children.Add(Section("what travels", Travels));
        }

        // ---- status

        private UIElement Banner()
        {
            var sync = s.Sync;
            var (headline, subline, chip, tone) = sync.Status switch
            {
                SyncStatus.UpToDate => ($"Synced {Friendly.Ago(sync.LastSynced ?? DateTimeOffset.UtcNow)}", sync.Detail ?? "This PC matches the synced copy.", "Up to date", StatusTone.Good),
                SyncStatus.Syncing => ("Syncing...", "Reading the synced copy before sending anything.", "Syncing", StatusTone.Info),
                SyncStatus.Failed => ("Sync needs attention", sync.FailureMessage ?? "", "Problem", StatusTone.Bad),
                SyncStatus.NeedsChoice => ("Choose which copy to keep", "A synced copy already exists. Nothing has been changed on either side.", "Choose", StatusTone.Warning),
                SyncStatus.Conflicts => ("Two machines changed the same thing", "Pick which version to keep for each. Nothing has been sent.", "Review", StatusTone.Warning),
                SyncStatus.Idle => ("Ready to sync", "Sync is on. The first round runs in a moment.", "Syncing", StatusTone.Info),
                _ => (s.Backup.LastBackup is { } last ? $"Backed up {Friendly.Ago(last)}" : "No backup yet",
                      "Back up to a file whenever you like, and turn on sync to keep your machines matching. Nothing leaves this PC until you do.", "Sync off", StatusTone.Neutral),
            };
            return Ui.Card(Ui.Stack(6, Ui.Text(headline, 20, FontWeights.SemiBold), Ui.Text(subline, 13, null, secondary: true), Ui.Chip(chip, tone))).WithMargin(0, 0, 0, 18);
        }

        // ---- keyboards that arrived

        private UIElement WaitingKeyboards()
        {
            var panel = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
            panel.Children.Add(Heading("Keyboards waiting for you"));
            panel.Children.Add(Ui.Caption("Perch never changes a keyboard by itself. These settings arrived from a backup or another machine. Apply them when you are ready (the keyboard must be plugged in by cable and unlocked), or keep what the keyboard has.").WithMargin(2, 0, 0, 8));
            foreach (var (kind, item) in s.Applier.Pending.Items) panel.Children.Add(WaitingRow(kind, item));
            return panel;
        }

        private UIElement WaitingRow(string kind, PendingKeyboard item)
        {
            var working = applyingKeyboards.Contains(kind);
            var connected = s.History.KeyboardConnected(kind);
            var inner = new StackPanel();
            var shown = showingChanges.Contains(kind);
            var title = Ui.Stack(2, Ui.Text(item.Name, 14, FontWeights.SemiBold),
                Ui.Caption($"From {item.Source} · {Friendly.Ago(item.Date)}" + (item.HasMacros ? " · includes macros" : "")));
            var see = Button(shown ? "Hide changes" : "See changes", () => { if (shown) showingChanges.Remove(kind); else showingChanges.Add(kind); Render(); });
            var head = new Grid();
            head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(title, 0); Grid.SetColumn(see, 1); see.VerticalAlignment = VerticalAlignment.Center;
            head.Children.Add(title); head.Children.Add(see);
            inner.Children.Add(head);
            if (shown)
            {
                var list = s.Applier.WaitingChanges(kind);
                if (list.Count == 0) inner.Children.Add(Ui.Caption("Nothing readable to compare (the keyboard has not been read here yet, or the settings match).").WithMargin(0, 6, 0, 0));
                foreach (var change in list.Take(12)) inner.Children.Add(Ui.Caption($"{change.Area}: {change.Text}").WithMargin(0, 3, 0, 0));
                if (list.Count > 12) inner.Children.Add(Ui.Caption($"...and {list.Count - 12} more").WithMargin(0, 3, 0, 0));
            }
            var apply = Button(working ? "Applying..." : "Apply to keyboard", () => ApplyWaiting(kind, item), SymbolRegular.Keyboard24, accent: true);
            apply.IsEnabled = !working && connected;
            var keep = Button("Keep keyboard as it is", () => { s.Applier.KeepKeyboard(kind); waitingResults.Remove(kind); s.Sync.ConfigChanged(); Render(); });
            keep.IsEnabled = !working;
            inner.Children.Add(Ui.Horizontal(apply, keep).WithMargin(0, 10, 0, 0));
            if (!connected) inner.Children.Add(Ui.Caption("This keyboard is not on a cable now. Plug it in to apply these settings.").WithMargin(0, 6, 0, 0));
            if (waitingResults.TryGetValue(kind, out var result))
            {
                inner.Children.Add(Ui.Notice(result.Summary, result.Clean ? StatusTone.Good : StatusTone.Warning).WithMargin(0, 8, 0, 0));
                foreach (var c in result.Remaining.Take(12)) inner.Children.Add(Ui.Caption($"{c.Area}: {c.Text}"));
            }
            return Ui.Card(inner).WithMargin(0, 0, 0, 8);
        }

        private void ApplyWaiting(string kind, PendingKeyboard item)
        {
            var count = s.Applier.WaitingChanges(kind).Count;
            var what = count > 0 ? $"This changes {count} {(count == 1 ? "setting" : "settings")} on {item.Name}." : $"This puts {item.Name} back the way {item.Source} had it.";
            if (!Dialogs.Confirm($"Apply these settings to {item.Name}?",
                    what + "\n\nPerch saves how the keyboard is now first (so you can undo this from its History page), writes only what differs, never anything that restarts or erases the keyboard, reads each change back, then reads the whole keyboard again to check. The keyboard has to be unlocked."
                    + (item.HasMacros ? " Its macros are replaced too." : "")))
                return;
            applyingKeyboards.Add(kind); waitingResults.Remove(kind); Render();
            _ = RunApply(kind, item);
        }

        private async Task RunApply(string kind, PendingKeyboard item)
        {
            RestoreReport report;
            try { report = await s.Applier.ApplyWaitingAsync(kind).ConfigureAwait(true); }
            catch (Exception e) { report = RestoreReport.Failed("That did not work: " + e.Message); }
            applyingKeyboards.Remove(kind);
            waitingResults[kind] = report;
            if (report.Clean) s.Sync.ConfigChanged();                // what the keyboard holds now is what syncs
            if (!disposed) Render();
        }

        // ---- backup

        private UIElement BackupSection()
        {
            var b = s.Backup;
            var rows = new List<UIElement>();
            var folderButtons = Ui.Horizontal();
            if (b.FolderIsDefault && BackupFolders.IsGoogleDrive(b.Folder)) folderButtons.Children.Add(Ui.Chip("Google Drive", StatusTone.Info).WithMargin(0, 0, 10, 0));
            folderButtons.Children.Add(Button("Change...", ChooseFolder, SymbolRegular.Folder24));
            folderButtons.Children.Add(Button("Show", () => Dialogs.Reveal(b.Folder)));
            ((Wpf.Ui.Controls.Button)folderButtons.Children[^1]).IsEnabled = b.FolderExists;
            rows.Add(Ui.Row("Backup folder", b.Folder + (b.FolderExists ? "" : "  (it will be made when you back up)"), folderButtons));
            rows.Add(Ui.ToggleRow("Include keyboard macros in Perch backups, sealed with a passphrase",
                b.Settings.IncludeMacros ? "Macros from keyboards Perch has read go into the backup inside a passphrase-protected section; everything else stays plain, readable JSON. Keyboards are read when you open one of their pages." : "Keyboard macros are left out of Perch backups. Everything else is plain, readable JSON. (Layout files saved from a keyboard's own page have their own macro setting.)",
                b.Settings.IncludeMacros, on => { b.SetIncludeMacros(on); Render(); }).Anchor("backup.macros"));
            if (b.Settings.IncludeMacros || b.HasSavedPassphrase) rows.Add(PassphraseRow());
            rows.Add(Ui.Row("Back up now", "Writes one .perch file: plain, readable JSON that the Mac app can open too.", Ui.Horizontal(
                Working.Button("Back up now", () => { PageSupport.Guard(BackUpNow)(); return Task.CompletedTask; }, SymbolRegular.ArrowDownload24, accent: true),
                Button("Restore from file...", ChooseRestoreFile, SymbolRegular.ArrowUndo24))));
            rows.Add(Ui.ToggleRow("Back up automatically once a day", "Off until you switch it on. Backups you make by hand are never deleted.", b.Settings.Automatic, on => { b.SetAutomatic(on); Render(); }).Anchor("backup.auto"));
            if (b.Settings.Automatic)
            {
                var keeps = new[] { 3, 7, 14, 30, 60, 90 };
                var idx = Array.IndexOf(keeps, b.Settings.Keep);
                rows.Add(Ui.ComboRow("Keep the latest automatic backups", null, keeps, idx < 0 ? 2 : idx, k => $"{k} backups", k => b.SetKeep(k)));
            }
            var section = new StackPanel();
            section.Children.Add(Ui.Section("Backup", "Everything that sync carries, in one file you keep: your settings, and each keyboard's keys, knobs and lighting as Perch last read them. Macros are only ever included when a passphrase seals them.", rows.ToArray()));
            if (b.LastError != null) section.Children.Add(Ui.Notice(b.LastError, StatusTone.Warning));
            return section;
        }

        private UIElement PassphraseRow()
        {
            var b = s.Backup;
            if (b.HasSavedPassphrase && !changingPassphrase)
                return Ui.Row("Passphrase for sealed macros", "Saved on this PC, encrypted for your Windows account. It is never written into a backup, so keep a copy somewhere safe: without it, sealed macros cannot be read.",
                    Ui.Horizontal(Ui.Chip("Saved", StatusTone.Good).WithMargin(0, 0, 10, 0), Button("Change...", () => { passphraseDraft = ""; changingPassphrase = true; Render(); }),
                                  Button("Forget", () => { if (Dialogs.Confirm("Forget the passphrase?", "Backups made without a passphrase leave macros out. Backups you already have are not changed.")) { b.ForgetPassphrase(); Render(); } })));
            var box = new System.Windows.Controls.PasswordBox { Width = 200, Password = passphraseDraft };
            box.PasswordChanged += (_, _) => passphraseDraft = box.Password;
            var controls = Ui.Horizontal(box, Button("Save", () =>
            {
                if (!b.SavePassphrase(passphraseDraft)) { Dialogs.Problem("The passphrase could not be saved."); return; }
                passphraseDraft = ""; changingPassphrase = false; Render();
            }).WithMargin(8, 0, 0, 0));
            if (changingPassphrase) controls.Children.Add(Button("Cancel", () => { passphraseDraft = ""; changingPassphrase = false; Render(); }));
            return Ui.Row("Passphrase for sealed macros", "Seals the macros of keyboards Perch has read, and opens the sealed macros in a backup from a Mac. Write it down: without it a sealed backup cannot be read.", controls);
        }

        private void ChooseFolder()
        {
            var picked = Dialogs.PickFolder("Where should Perch keep its backups?", Directory.Exists(s.Backup.Folder) ? s.Backup.Folder : Path.GetDirectoryName(s.Backup.Folder));
            if (picked != null) { s.Backup.SetFolder(picked); Render(); }
        }

        private void BackUpNow()
        {
            var path = s.Backup.BackUp();
            Dialogs.Tell($"Backed up to {Path.GetDirectoryName(path)}.\n\n{Path.GetFileName(path)}", "Backup made");
            Render();
        }

        private void ChooseRestoreFile()
        {
            var file = Dialogs.PickFile("Open a Perch backup", "Perch backups (*.perch)|*.perch|All files (*.*)|*.*", s.Backup.FolderExists ? s.Backup.Folder : null);
            if (file != null) OpenBackup(file);
        }

        private void OpenBackup(string path)
        {
            restoreNote = null; restoreUndo = null; restorePassphrase = "";
            inspection = s.Backup.Inspect(path);
            Render();
        }

        private UIElement RecentBackups()
        {
            var files = s.Backup.Files.Take(6).ToList();
            if (files.Count == 0) return new StackPanel();
            var rows = files.Select(f => (UIElement)Ui.Row(Friendly.When(f.Date), $"{(f.IsAutomatic ? "Automatic" : "By hand")} · {f.Name} · {Friendly.Size(f.Size)}",
                Button("Restore...", () => OpenBackup(f.Path)))).ToArray();
            return Ui.Section("Recent backups", null, rows);
        }

        // ---- restore

        private UIElement RestorePanel()
        {
            var ins = inspection!; var bundle = ins.Bundle; var preview = ins.Preview;
            var panel = new StackPanel();
            panel.Children.Add(Heading("Restore this backup?"));
            panel.Children.Add(Ui.Caption($"Made on {bundle.Host} · {Friendly.When(bundle.CreatedAt)} · Perch {bundle.AppVersion}").WithMargin(2, 0, 0, 8));
            var inner = new StackPanel();
            if (preview.IsEmpty) inner.Children.Add(Ui.Text("Nothing would change. This PC already matches that backup.", 14));
            else
            {
                var chips = Ui.Horizontal();
                if (preview.Count(RestorePreview.Kind.Changed) > 0) chips.Children.Add(Ui.Chip($"{preview.Count(RestorePreview.Kind.Changed)} changed", StatusTone.Warning).WithMargin(0, 0, 8, 0));
                if (preview.Count(RestorePreview.Kind.Added) > 0) chips.Children.Add(Ui.Chip($"{preview.Count(RestorePreview.Kind.Added)} added", StatusTone.Good).WithMargin(0, 0, 8, 0));
                if (preview.Count(RestorePreview.Kind.Removed) > 0) chips.Children.Add(Ui.Chip($"{preview.Count(RestorePreview.Kind.Removed)} removed", StatusTone.Bad));
                inner.Children.Add(chips);
                foreach (var entry in preview.Entries.Take(60))
                {
                    var line = new StackPanel { Margin = new Thickness(0, 8, 0, 0) };
                    line.Children.Add(Ui.Text($"{ConfigItems.Title(entry.Key, DeviceKinds.Title)}  ({entry.Kind.ToString().ToLowerInvariant()})", 13));
                    foreach (var d in entry.Details.Take(6)) line.Children.Add(Ui.Caption($"{d.Area}: {d.Text}"));
                    if (entry.Details.Count > 6) line.Children.Add(Ui.Caption($"...and {entry.Details.Count - 6} more"));
                    if (KeyboardItems.Is(entry.Key)) line.Children.Add(Ui.Caption("A keyboard is never changed by a restore. This is set aside under Keyboards waiting for you, and you apply it to the keyboard yourself."));
                    else if (RegistryItems.Is(entry.Key)) line.Children.Add(Ui.Caption("A device's name. It is applied to a mouse this PC knows, and kept for the others."));
                    else if (!ConfigItems.IsNative(entry.Key)) line.Children.Add(Ui.Caption("This PC cannot use this one. It is kept aside untouched, so syncing never loses it."));
                    inner.Children.Add(line);
                }
                if (preview.Entries.Count > 60) inner.Children.Add(Ui.Caption($"...and {preview.Entries.Count - 60} more items"));
            }
            panel.Children.Add(Ui.Card(inner));
            if (bundle.HasMacros)
            {
                var access = s.Backup.MacroAccessFor(bundle);
                var pass = new System.Windows.Controls.PasswordBox { Width = 220, Password = restorePassphrase };
                pass.PasswordChanged += (_, _) => restorePassphrase = pass.Password;
                panel.Children.Add(Ui.Row("Sealed macros", access == BackupService.MacroAccess.OpenedWithSavedPassphrase
                    ? "This backup has sealed macros. The passphrase saved on this PC opens them. They wait with their keyboard (under Keyboards waiting for you); nothing is put on a keyboard until you apply it."
                    : "This backup has sealed macros. Type the passphrase to open them: they then wait with their keyboard, encrypted for your Windows account, until you apply it. Leave it blank to restore without them.", pass).WithMargin(0, 10, 0, 0));
            }
            panel.Children.Add(Ui.Caption("Your current settings are saved first (a whole copy, and each device's History), so a restore can be undone.").WithMargin(2, 10, 0, 8));
            if (restoreNote != null)
            {
                panel.Children.Add(Ui.Notice(restoreNote, StatusTone.Good));
                if (restoreUndo != null) panel.Children.Add(Button("Undo this restore", () => UndoRestore(restoreUndo), SymbolRegular.ArrowUndo24).WithMargin(0, 0, 0, 8));
            }
            panel.Children.Add(Ui.Horizontal(
                Button("Restore", () => Restore(), SymbolRegular.ArrowUndo24, accent: true).Also(b => b.IsEnabled = !preview.IsEmpty && restoreNote == null),
                Button(restoreNote == null ? "Cancel" : "Close", () => { inspection = null; Render(); })));
            panel.Margin = new Thickness(0, 0, 0, 18);
            return panel;
        }

        private void Restore()
        {
            var ins = inspection!;
            var p = ins.Preview;
            if (!Dialogs.Confirm("Restore this backup?",
                $"This changes {p.Entries.Count} {(p.Entries.Count == 1 ? "item" : "items")} on this PC ({p.Count(RestorePreview.Kind.Changed)} changed, {p.Count(RestorePreview.Kind.Added)} added, {p.Count(RestorePreview.Kind.Removed)} removed).\n\n" +
                "Your current settings are saved first, so you can undo it. Nothing is written to any device by this.")) return;
            var (applied, macroSets) = s.Backup.Restore(ins, string.IsNullOrEmpty(restorePassphrase) ? null : restorePassphrase);
            restoreNote = (applied.SettingsChanged ? "Restored." : "Nothing needed changing.") + (applied.ForeignItems > 0 ? $" {applied.ForeignItems} item{(applied.ForeignItems == 1 ? "" : "s")} from a Mac were kept aside." : "") +
                          (applied.NamesApplied > 0 ? $" {applied.NamesApplied} device name{(applied.NamesApplied == 1 ? "" : "s")} updated." : "") +
                          (applied.Waiting.Count > 0 ? $" {applied.Waiting.Count} keyboard{(applied.Waiting.Count == 1 ? " is" : "s are")} waiting for you to apply." : "") +
                          (macroSets > 0 ? $" The passphrase opened the macros for {macroSets} keyboard{(macroSets == 1 ? "" : "s")}; they wait with {(macroSets == 1 ? "it" : "them")}." : "");
            restoreUndo = applied.SettingsChanged ? applied.SafetyCopy : null;
            Render();
        }

        private void UndoRestore(string copy)
        {
            restoreNote = s.Applier.Undo(copy) ? "Put back the way it was." : null;
            if (restoreNote == null) Dialogs.Problem("The safety copy could not be read.");
            restoreUndo = null;
            Render();
        }

        // ---- sync

        private UIElement SyncSection()
        {
            var sync = s.Sync;
            var panel = new StackPanel { Margin = new Thickness(0, 0, 0, 18) };
            panel.Children.Add(Heading("Sync between machines", Ui.Chip("Experimental", StatusTone.Warning)));
            panel.Children.Add(Ui.Caption("Keeps your settings the same on every PC and Mac you set it up on, through a WebDAV folder on your own server. Changes to different things merge by themselves; if two machines changed the same thing, Perch asks. It is off until you turn it on, and nothing is sent without the address, username and password you type.").WithMargin(2, 0, 0, 10));

            if (sync.Status == SyncStatus.NeedsChoice && sync.FirstSync is { } first) panel.Children.Add(FirstSyncCard(first));
            if (sync.Status == SyncStatus.Conflicts) panel.Children.Add(ConflictsCard());

            if (editingConnection || string.IsNullOrEmpty(sync.Settings.Folder))
            {
                panel.Children.Add(ConnectionCard());
                return panel;
            }
            var rows = new List<UIElement>
            {
                Ui.ToggleRow("Sync this PC", sync.IsConfigured ? "Sends a change a little after you make it, and checks every few minutes." : "Add the password first (Edit).", sync.Settings.Enabled, on => { sync.SetEnabled(on); Render(); }).Anchor("sync.toggle"),
                Ui.Row(sync.Settings.Folder, $"Signed in as {sync.Settings.Username} · password {(sync.HasSavedPassword ? "saved on this PC, encrypted for your Windows account" : "not saved")}",
                       Button("Edit...", () => { StartEditing(); Render(); })),
                Ui.Row("Sync now", sync.Status == SyncStatus.Failed ? "Automatic tries slow down after a failure; Sync now always tries." : (sync.Detail ?? "Reads the synced copy first, then sends only what changed."), Ui.Horizontal(
                    sync.Status == SyncStatus.Syncing
                        ? Working.Busy("Syncing")
                        : Working.Button("Sync now", () => sync.SyncNowAsync(true), SymbolRegular.ArrowSync24).Also(b => b.IsEnabled = sync.Settings.Enabled),
                    Button("Disconnect...", () =>
                    {
                        if (Dialogs.Confirm("Disconnect from the synced copy?", "This PC forgets the server and the password. The copy on the server and the settings on this PC are not changed."))
                        { sync.Disconnect(); editingConnection = false; Render(); }
                    }))),
            };
            if (sync.UndoCopy != null)
                rows.Add(Ui.Row("Undo the last change from the server", "Puts the settings back as they were just before the last sync changed them.",
                    Button("Undo", () => { if (Dialogs.Confirm("Undo the last change from the server?", "Your settings go back to how they were before. The next sync will send that to the synced copy.")) { sync.Undo(); Render(); } }, SymbolRegular.ArrowUndo24)));
            panel.Children.Add(Ui.Section(null, null, rows.ToArray()));
            return panel;
        }

        private void StartEditing()
        {
            var st = s.Sync.Settings;
            editingConnection = true; report = null; password = "";
            address = st.Folder ?? "";
            user = st.Username ?? "";
            headers = st.Headers;
        }

        private UIElement ConnectionCard()
        {
            var sync = s.Sync;
            if (!editingConnection && string.IsNullOrEmpty(sync.Settings.Folder)) StartEditing();
            var panel = new StackPanel();
            var headerBox = new Wpf.Ui.Controls.TextBox { Text = headers, AcceptsReturn = true, Height = 56, Width = 260, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            headerBox.LostFocus += (_, _) => headers = headerBox.Text;
            var rows = new List<UIElement>
            {
                Ui.TextRow("Folder address", "The folder on your server. Perch keeps one file called state.json in it. https only (plain http is allowed only to this PC, for testing).", address, v => { address = v; report = null; }, 300, false, "https://sync.example.com/perch-sync"),
                Ui.TextRow("Username", null, user, v => { user = v; report = null; }),
                Ui.TextRow("Password", sync.HasSavedPassword ? "Saved on this PC. Leave blank to keep it." : "Typed here, kept encrypted for your Windows account, never in a file or a log.", password, v => { password = v; report = null; }, 260, true),
                Ui.Row("Custom headers", "One per line as Name: value. Only for a proxy in front of the server.", headerBox),
            };
            panel.Children.Add(Ui.Section("Connect to your WebDAV folder", null, rows.ToArray()));
            var testButton = Button(testing ? "Testing..." : "Test connection", RunTest, SymbolRegular.ShieldCheckmark24);
            testButton.IsEnabled = !testing;
            var actions = Ui.Horizontal(testButton);
            if (report != null) actions.Children.Add(Ui.Chip(report.Ok ? "Works" : "Failed", report.Ok ? StatusTone.Good : StatusTone.Bad));
            panel.Children.Add(actions.WithMargin(2, 0, 0, 10));
            if (report != null)
            {
                foreach (var step in report.Steps)
                    panel.Children.Add(Ui.Text($"{(step.Ok ? "ok" : "failed")}  {step.Title}: {step.Detail}", 12, null, secondary: !(!step.Ok)).WithMargin(2, 0, 0, 2));
                panel.Children.Add(Ui.Notice(report.Summary, report.Ok ? StatusTone.Good : StatusTone.Bad).WithMargin(0, 8, 0, 8));
                panel.Children.Add(Button("Copy details", () => { try { Clipboard.SetText(report.Diagnostics); } catch (Exception) { Dialogs.Problem("Windows would not let Perch use the clipboard just now."); } }).WithMargin(2, 0, 0, 8));
            }
            var save = Button("Save and turn on sync", () =>
            {
                if (report?.Ok != true) return;
                sync.SaveConnection(address, user, headers, password, report.SupportsConditionalWrites);
                editingConnection = false; password = "";
                sync.SetEnabled(true);
                Render();
            }, SymbolRegular.CloudArrowUp24, accent: true);
            save.IsEnabled = report?.Ok == true;
            var buttons = Ui.Horizontal(save);
            if (!string.IsNullOrEmpty(sync.Settings.Folder)) buttons.Children.Add(Button("Cancel", () => { editingConnection = false; Render(); }));
            panel.Children.Add(buttons);
            return panel;
        }

        private void RunTest()
        {
            testing = true; report = null; Render();
            var (a, u, p, h) = (address, user, password, headers);
            _ = Task.Run(async () =>
            {
                var result = await s.Sync.TestAsync(a, u, p, h).ConfigureAwait(false);
                s.Host.RunOnUi(() => { testing = false; report = result; Render(); });
            });
        }

        private UIElement FirstSyncCard((int Local, SyncSummary Remote) first)
        {
            var p = new StackPanel();
            p.Children.Add(Ui.Notice($"A synced copy already exists. The server has {first.Remote.Items} items, last written by {first.Remote.WriterName} {Friendly.Ago(first.Remote.UpdatedAt)}. This PC has {first.Local}. Nothing has been changed on either side yet. Which should Perch use?", StatusTone.Warning));
            p.Children.Add(Ui.Section(null, null,
                Ui.Row("Merge both", "Keep everything from both. Anything different on both sides is asked about, item by item.", Button("Merge", () => s.Sync.ChooseFirst(FirstSyncChoice.Merge), SymbolRegular.ArrowSync24, accent: true)),
                Ui.Row("Use the synced copy", "This PC takes the synced settings. Your current ones are saved first, so you can go back.", Button("Use synced copy", () =>
                {
                    if (Dialogs.Confirm("Use the synced copy?", "Your settings on this PC are replaced by the synced ones. A whole copy of yours is saved first.")) s.Sync.ChooseFirst(FirstSyncChoice.UseSyncedCopy);
                })),
                Ui.Row("Use this PC", "Replace the synced copy with this PC's settings.", Button("Use this PC", () =>
                {
                    if (Dialogs.Confirm("Replace the synced copy?", "The copy on the server is replaced by this PC's settings. Other machines will pick that up.")) s.Sync.ChooseFirst(FirstSyncChoice.UseThisPc);
                }))));
            return p;
        }

        private UIElement ConflictsCard()
        {
            var list = s.Sync.Conflicts;
            var p = new StackPanel();
            p.Children.Add(Heading("Pick which version to keep"));
            p.Children.Add(Ui.Caption("These were changed on this PC and on another machine. Nothing has been sent or changed yet.").WithMargin(2, 0, 0, 8));
            var choices = new[] { "Choose...", "Keep this PC's", "Use the synced copy" };
            var rows = new List<UIElement>();
            foreach (var c in list)
            {
                var key = c.Key;
                var box = new System.Windows.Controls.ComboBox { Width = 200 };
                foreach (var x in choices) box.Items.Add(x);
                box.SelectedIndex = picks.TryGetValue(key, out var chosen) ? (chosen == SyncChoice.Mine ? 1 : 2) : 0;
                box.SelectionChanged += (_, _) =>
                {
                    if (box.SelectedIndex == 1) picks[key] = SyncChoice.Mine; else if (box.SelectedIndex == 2) picks[key] = SyncChoice.Theirs; else picks.Remove(key);
                };
                var text = Ui.Stack(2, Ui.Text(ConfigItems.Title(key, DeviceKinds.Title), 14), Ui.Caption("This PC: " + ConfigItems.Briefly(c.Local, 110)), Ui.Caption("Synced copy: " + ConfigItems.Briefly(c.Remote, 110)));
                var row = new Grid();
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                Grid.SetColumn(text, 0); Grid.SetColumn(box, 1); box.VerticalAlignment = VerticalAlignment.Center;
                row.Children.Add(text); row.Children.Add(box);
                rows.Add(row);
            }
            p.Children.Add(Ui.Section(null, null, rows.ToArray()));
            p.Children.Add(Ui.Horizontal(
                Button("Keep all of this PC's", () => { foreach (var c in list) picks[c.Key] = SyncChoice.Mine; Render(); }),
                Button("Use all synced", () => { foreach (var c in list) picks[c.Key] = SyncChoice.Theirs; Render(); }),
                Button("Apply choices", () =>
                {
                    if (list.Any(c => !picks.ContainsKey(c.Key))) { Dialogs.Tell("Choose a version for each item first.", "Pick which version to keep"); return; }
                    var chosen = picks.ToDictionary(e => e.Key, e => e.Value);
                    picks.Clear();
                    s.Sync.Resolve(chosen);
                }, SymbolRegular.Checkmark24, accent: true)).WithMargin(0, 0, 0, 14));
            return p;
        }

        // ---- what travels

        private static UIElement Travels()
        {
            var lines = new[]
            {
                "Travels: your button actions, effects, per-app profiles and each device's settings. They use the same names as the Mac, so the same files work on both.",
                "Stays on each machine: keyboard macros (unless sealed in a backup), photos and pin positions, permissions, start-up choice, window positions, battery and key-use history, History snapshots, and the sync password.",
                "Keyboards: each keyboard's keys, knobs, layout choices, lighting and settings (and a Keychron's extras and a Vial-RMK keyboard's native key actions) travel as Perch last read them. They are never written to a keyboard by sync or restore: what arrives waits under Keyboards waiting for you until you apply it.",
                "Device names: a mouse another machine has named shows that name here too, and a name you give one that another machine already has goes back to it.",
                "Use the same version of Perch on every machine. The backup and sync files are plain JSON, so another app could read them one day.",
            };
            var expander = new Expander { Header = "What is backed up and synced", Content = Ui.Stack(8, lines.Select(l => (UIElement)Ui.Text(l, 13, null, secondary: true)).ToArray()).WithMargin(4, 6, 4, 6), Margin = new Thickness(0, 0, 0, 12) };
            return expander;
        }
    }
}

internal static class UiExtras
{
    /// <summary>Do one small thing to a control as it is made, and hand it back.</summary>
    public static T Also<T>(this T control, Action<T> change) { change(control); return control; }
}
