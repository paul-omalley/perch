import AppKit
import RemapperCore
import SwiftUI

// Backup & Sync (Task 15b: Material). A backup is a file you keep (in your Google Drive by default); sync keeps two or more Macs in step through a
// WebDAV folder you run yourself. Neither ever writes to a keyboard on its own. What the services do did not change: the same backup, restore (it saves
// the settings first and offers Undo), passphrase, folder, daily backup, connection test, first-sync question, conflicts and Disconnect (which still asks
// first). What changed is the look: a calm summary that turns tonal only when sync needs you, segmented sections, the page's one filled action (Back up
// now), and the sheets' forms in Material. The page is a thin wrapper that turns the live services into plain values (`BackupSyncModel`) and actions, so
// the pictures and the accessibility check hand it made-up values and actions that only write a line down: nothing reaches a file, the Keychain or a server.

extension BackupInspection: Identifiable { var id: URL { file } }

/// The words of the "That didn't work" dialog, as a value, so the dialog keeps its text while it fades out.
private struct ProblemBox: Identifiable { let text: String; var id: String { text } }

/// What the Backup & Sync page shows, as plain values.
struct BackupSyncModel {
    struct File: Identifiable, Equatable {
        var url: URL
        var date: Date
        var size: Int
        var isAutomatic: Bool
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }
    struct Waiting: Identifiable, Equatable {
        var id: String
        var name: String
        var source: String
        var date: Date
        var includesMacros: Bool
    }
    struct Sync: Equatable {
        var folder: String
        var username: String
        var enabled: Bool
        /// A folder, a username and a saved password (sync can run).
        var isConfigured: Bool
        var headers: String
        var hasSavedPassword: Bool
    }

    var status: SyncStatus
    var syncDetail: String?
    var lastBackup: Date?
    /// The backup folder, with ~ for the home folder.
    var folder: String
    var folderIsGoogleDrive: Bool
    var folderExists: Bool
    var includeMacros: Bool
    var hasSavedPassphrase: Bool
    var automatic: Bool
    var keep: Int
    var lastError: String?
    var files: [File]
    /// The sync connection (nil: not set up yet).
    var sync: Sync?
    var waiting: [Waiting]
    /// What the first sync found, when sync is waiting for the person to choose.
    var firstSync: (local: Int, remote: SyncSummary)?
    var conflicts: [SyncConflict]

    static func == (a: BackupSyncModel, b: BackupSyncModel) -> Bool {
        a.status == b.status && a.syncDetail == b.syncDetail && a.lastBackup == b.lastBackup && a.folder == b.folder && a.folderIsGoogleDrive == b.folderIsGoogleDrive
            && a.folderExists == b.folderExists && a.includeMacros == b.includeMacros && a.hasSavedPassphrase == b.hasSavedPassphrase && a.automatic == b.automatic
            && a.keep == b.keep && a.lastError == b.lastError && a.files == b.files && a.sync == b.sync && a.waiting == b.waiting && a.conflicts == b.conflicts
            && a.firstSync?.local == b.firstSync?.local && a.firstSync?.remote == b.firstSync?.remote
    }

    /// Where sync stands, in the words the summary uses.
    var summary: BackupSyncSummary.Shown {
        let state: BackupSyncSummary.State
        switch status {
        case .off: state = .off(lastBackupAgo: lastBackup.map { plainAgo($0) })
        case .idle: state = .idle
        case .syncing: state = .syncing
        case .upToDate(let date): state = .upToDate(ago: plainAgo(date), detail: syncDetail)
        case .failed(let message): state = .failed(message)
        case .needsChoice: state = .needsChoice
        case .conflicts: state = .conflicts
        }
        return BackupSyncSummary.shown(state)
    }
}

/// What the page's buttons do. In the app they drive the backup and sync services; in the pictures and the check they only write a line down.
@MainActor
struct BackupSyncActions {
    var refresh: () -> Void
    var chooseFolder: () -> Void
    var revealFolder: () -> Void
    var setIncludeMacros: (Bool) -> Void
    var savePassphrase: (String) -> Bool
    var forgetPassphrase: () -> Void
    /// Backs up now (with the passphrase typed for this one, if any). Nil, or the words of what went wrong.
    var backUpNow: (String?) -> String?
    /// Asks for a backup file to restore (the file panel); nil when none was chosen.
    var chooseRestoreFile: () -> URL?
    /// Reads a backup file and what restoring it would change.
    var inspect: (URL) throws -> BackupInspection
    var setAutomatic: (Bool) -> Void
    var setKeep: (Int) -> Void
    var setSyncEnabled: (Bool) -> Void
    var syncNow: () async -> Void
    var disconnect: () -> Void
    /// A waiting keyboard: what applying it would change, applying it (the summary and whether everything was read back), and keeping the keyboard as it is.
    var waitingChanges: (String) -> [String]
    var applyWaiting: (String) async -> (summary: String, complete: Bool)
    var keepKeyboard: (String) -> Void
    // The sheets.
    var testConnection: (_ address: String, _ user: String, _ password: String, _ headers: String) async -> WebDAVClient.TestReport
    var saveConnection: (_ folder: String, _ user: String, _ headers: String, _ password: String, _ conditionalWrites: Bool) -> Void
    var chooseFirst: (FirstSyncChoice) -> Void
    var resolve: ([String: SyncChoice]) -> Void
    var macroAccess: (BackupInspection) -> BackupService.MacroAccess
    /// Restores a backup (with the passphrase for its sealed macros, if typed). Nil, or the words of what went wrong.
    var restore: (BackupInspection, String?) -> String?
}

struct BackupSyncPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var demoState = BackupSyncDemoState.shared

    var body: some View {
        Group {
            if let demo = demoState.model {
                // Pictures and the accessibility check: made-up values; no file, Keychain item or server is touched.
                BackupSyncContent(model: demo, actions: BackupSyncPictures.actions)
            } else {
                BackupSyncLive(store: store)
            }
        }
        .pageHeader("Backup & Sync", detail: "A backup is a file you keep. Sync keeps your Macs and PCs in step.", nav: nav,
                    column: ShellLayout.headerColumn(for: .backup, side: 28), side: 50)
    }
}

/// The page on the live services.
private struct BackupSyncLive: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var sync = SyncService.shared
    @ObservedObject private var backup = BackupService.shared
    @ObservedObject private var waiting = PendingKeyboards.shared

    var body: some View {
        BackupSyncContent(model: model, actions: actions)
            .onAppear { backup.refresh() }
    }

    private var model: BackupSyncModel {
        BackupSyncModel(status: sync.status, syncDetail: sync.detail, lastBackup: backup.lastBackup,
                        folder: (backup.folder.path as NSString).abbreviatingWithTildeInPath,
                        folderIsGoogleDrive: backup.folderIsDefault && backup.folder.path.contains("GoogleDrive-"), folderExists: backup.folderExists,
                        includeMacros: backup.settings.includeMacros, hasSavedPassphrase: backup.hasSavedPassphrase, automatic: backup.settings.automatic,
                        keep: backup.settings.keep, lastError: backup.lastError,
                        files: backup.files.map { .init(url: $0.url, date: $0.date, size: $0.size, isAutomatic: $0.isAutomatic) },
                        sync: sync.settings.folder.isEmpty ? nil : .init(folder: sync.settings.folder, username: sync.settings.username, enabled: sync.settings.enabled,
                                                                       isConfigured: sync.isConfigured, headers: sync.settings.headers, hasSavedPassword: sync.hasSavedPassword),
                        waiting: waiting.items.keys.sorted().compactMap { id in
                            waiting.items[id].map { .init(id: id, name: $0.state.name, source: $0.source, date: $0.date, includesMacros: $0.macros != nil) }
                        },
                        firstSync: sync.firstSync, conflicts: sync.conflicts)
    }

    private var actions: BackupSyncActions {
        let backup = backup, sync = sync, store = store
        return BackupSyncActions(
            refresh: { backup.refresh() },
            chooseFolder: {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
                panel.prompt = "Use This Folder"; panel.message = "Where should Perch keep its backups?"
                panel.directoryURL = backup.folderExists ? backup.folder : backup.folder.deletingLastPathComponent()
                if panel.runModal() == .OK, let url = panel.url { backup.setFolder(url) }
            },
            revealFolder: { NSWorkspace.shared.activateFileViewerSelecting([backup.folder]) },
            setIncludeMacros: { backup.setIncludeMacros($0) },
            savePassphrase: { backup.savePassphrase($0) },
            forgetPassphrase: { backup.forgetPassphrase() },
            backUpNow: { passphrase in
                do {
                    let url = try backup.backUp(passphrase: passphrase)
                    ToastCenter.shared.show("Backed up to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "arrow.down.doc", actionTitle: "Show") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    return nil
                } catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            },
            chooseRestoreFile: {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
                panel.prompt = "Open Backup"; panel.directoryURL = backup.folderExists ? backup.folder : nil
                return panel.runModal() == .OK ? panel.url : nil
            },
            inspect: { try backup.inspect($0) },
            setAutomatic: { backup.setAutomatic($0) },
            setKeep: { backup.setKeep($0) },
            setSyncEnabled: { sync.setEnabled($0) },
            syncNow: { await sync.syncNow() },
            disconnect: { sync.disconnect() },
            waitingChanges: { id in
                guard let item = PendingKeyboards.shared.items[id] else { return [] }
                let kind = DeviceKind(id)
                guard let hardware = PerchItems.hardwareState(kind) else { return [] }
                let a = DeviceSnapshot(deviceID: id, deviceName: item.state.name, reason: .manual, keyboard: hardware.state())
                let b = DeviceSnapshot(deviceID: id, deviceName: item.state.name, reason: .manual, keyboard: item.state.state())
                return SnapshotDiff.between(a, b, naming: ConfigHistory.shared.naming(for: kind)).map { "\($0.area): \($0.text)" }
            },
            applyWaiting: { id in
                let report = await SyncService.shared.applyWaiting(id)
                return (report.summary, report.failure == nil && report.remaining.isEmpty)
            },
            keepKeyboard: { sync.keepKeyboard($0) },
            testConnection: { await sync.test(address: $0, user: $1, password: $2, headers: $3) },
            saveConnection: { folder, user, headers, password, conditional in
                sync.saveConnection(folder: folder, username: user, headers: headers, password: password, conditionalWrites: conditional)
                sync.setEnabled(true)
            },
            chooseFirst: { sync.chooseFirst($0) },
            resolve: { sync.resolve($0) },
            macroAccess: { BackupService.shared.macroAccess(for: $0.bundle) },
            restore: { inspection, passphrase in
                do {
                    let applied = try BackupService.shared.restore(inspection, passphrase: passphrase)
                    let waiting = applied.keyboardsWaiting.count
                    let text = "Restored" + (waiting > 0 ? ". \(waiting) keyboard\(waiting == 1 ? "" : "s") waiting for you" : "")
                    if let copy = applied.safetyCopy, applied.settingsChanged {
                        ToastCenter.shared.show(text, symbol: "arrow.uturn.backward.circle", actionTitle: "Undo") {
                            if PerchItems.undo(copy, store: store) { ToastCenter.shared.show("Put back the way it was", symbol: "arrow.uturn.backward") }
                        }
                    } else { ToastCenter.shared.show(text, symbol: "arrow.uturn.backward.circle") }
                    return nil
                } catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            })
    }
}

/// The page itself, drawn from the model.
struct BackupSyncContent: View {
    let model: BackupSyncModel
    let actions: BackupSyncActions

    @State private var showConnection = false
    @State private var showChoice = false
    @State private var showConflicts = false
    @State private var inspection: BackupInspection?
    @State private var passphrase = ""
    @State private var changingPassphrase = false
    @State private var problem: String?
    @State private var confirmDisconnect = false
    @State private var showWhat = false
    @State private var syncing = false
    @State private var backingUp = false
    @PerchTypeface private var interfaceFont
    /// Where keyboard focus goes as the passphrase item changes (see `passphraseItem`).
    @FocusState private var changeFocused: Bool
    @State private var focusField = false

    /// Puts keyboard focus on Change… once it is drawn again.
    private func focusChange() {
        focusField = false
        // After the button is drawn again (the item swaps on this turn; focus set in the same turn finds no button yet).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { changeFocused = true }
    }

    var body: some View {
        MaterialSettingsPage(column: .backup) {
            summary
            if !model.waiting.isEmpty { waitingSection }
            backupSection
            automaticSection
            if !model.files.isEmpty { recentSection }
            syncSection
            whatSection
        }
        // Sync asks a question (which copy, which version) by changing its state: the sheet opens, and closes when the answer is no longer wanted.
        .onChange(of: model.status, initial: true) { _, s in
            if s == .needsChoice { showChoice = true } else if s != .syncing { showChoice = false }
            if s == .conflicts { showConflicts = true } else if s != .syncing { showConflicts = false }
        }
        .materialNativeSheet(isPresented: $showConnection, title: "Connect to your WebDAV folder") {
            ConnectionSheet(isPresented: $showConnection, start: model.sync, test: actions.testConnection, save: actions.saveConnection)
        }
        .materialNativeSheet(isPresented: $showChoice, title: "A synced copy already exists") {
            FirstSyncSheet(isPresented: $showChoice, first: model.firstSync, choose: actions.chooseFirst)
        }
        .materialNativeSheet(isPresented: $showConflicts, title: "Pick which version to keep") {
            ConflictSheet(isPresented: $showConflicts, conflicts: model.conflicts, resolve: actions.resolve)
        }
        .materialNativeSheet(item: $inspection, title: { _ in "Restore this backup?" }) { item in
            RestoreSheet(inspection: item, macroAccess: actions.macroAccess, restore: actions.restore, onClose: { inspection = nil })
        }
        // An error, with one button: it was an alert and is a one-button Material dialog (the words are the same).
        .materialNativeDialog(item: Binding(get: { problem.map(ProblemBox.init) }, set: { if $0 == nil { problem = nil } })) { box in
            .notice("That didn't work", message: box.text, systemImage: "exclamationmark.triangle") { problem = nil }
        }
    }

    // MARK: Where it stands

    @ViewBuilder private var summary: some View {
        let shown = model.summary
        if let tone = shown.cardTone {
            SystemStatusCard(tone: tone, symbol: tone == .problem ? "exclamationmark.triangle.fill" : "questionmark.circle", title: shown.headline, message: shown.subline) {
                // On a tonal card the words say where it stands; only a question it can open gets a button (the chip would be the card's own colour).
                if let opens = shown.chipOpens {
                    MaterialButton(title: shown.chip, style: .filled, size: .small) { if opens == .firstSync { showChoice = true } else { showConflicts = true } }
                        .accessibilityLabel(opens == .firstSync ? "Choose which copy to keep" : "Review the conflicts")
                        .fixedSize()
                }
            }
        } else {
            SystemHero(symbol: model.sync == nil ? "externaldrive" : "arrow.triangle.2.circlepath") {
                Text(shown.headline).font(interfaceFont.materialFont(.headlineSmall, emphasised: true)).foregroundStyle(.material(.onSurface))
                    .accessibilityAddTraits(.isHeader)
                Text(shown.subline).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant))
                    .fixedSize(horizontal: false, vertical: true)
                SystemChip(text: shown.chip, tone: shown.chipTone)
            }
        }
    }

    // MARK: Waiting keyboards

    private var waitingSection: some View {
        MaterialSettingsSection("Keyboards waiting for you", footer: "Perch never changes a keyboard by itself. These settings arrived from a backup or another Mac. Apply them when you are ready (the keyboard must be plugged in by cable), or keep what the keyboard has.") {
            ForEach(model.waiting) { WaitingKeyboardItem(item: $0, actions: actions) }
        }
    }

    // MARK: Backup

    private var backupSection: some View {
        MaterialSettingsSection("Backup") {
            MaterialListItem(headline: "Folder", supporting: model.folderIsGoogleDrive ? "In Google Drive: \(model.folder)" : model.folder, leading: {
                MaterialListIcon(systemImage: model.folderIsGoogleDrive ? "externaldrive.badge.icloud" : "folder")
            }, trailing: {
                HStack(spacing: 4) {
                    MaterialButton(title: "Change…", style: .tonal, size: .small) { actions.chooseFolder() }
                        .accessibilityLabel("Change the backup folder…").fixedSize()
                    MaterialButton(title: "Show", style: .text, size: .small) { actions.revealFolder() }
                        .accessibilityLabel("Show the backup folder").fixedSize()
                        .disabled(!model.folderExists)
                }
            })
            MaterialSwitchItem("Include keyboard macros in Perch backups, sealed with a passphrase", isOn: Binding(get: { model.includeMacros }, set: { actions.setIncludeMacros($0) }),
                               anchor: "backup.macros")
            if model.includeMacros {
                passphraseItem
            } else {
                MaterialNoteItem(text: "Keyboard macros are left out of Perch backups. Everything else is plain, readable JSON. (Layout files saved from a keyboard's own page have their own macro setting.)")
            }
            SystemActionsBlock {
                MaterialButton(title: "Back up now", systemImage: "arrow.down.doc", style: .filled, size: .small) {
                    TypedEdits.commitPending()
                    backingUp = true
                    // As before, the button shows it is working for a moment before the backup (which runs on the main thread) is written.
                    Task {
                        await Task.yield()
                        if let failure = actions.backUpNow(passphrase.isEmpty ? nil : passphrase) { problem = failure }
                        backingUp = false
                    }
                }
                .disabled(backingUp || (model.includeMacros && !model.hasSavedPassphrase && passphrase.isEmpty))
                if backingUp { MaterialCircularProgress(value: nil, label: "Backing up").frame(height: 40) }
                MaterialButton(title: "Restore from file…", systemImage: "arrow.uturn.backward", style: .tonal, size: .small) {
                    if let url = actions.chooseRestoreFile() { open(url) }
                }
            }
            if let error = model.lastError { MaterialNoteItem(text: error, warning: true) }
        }
    }

    /// The passphrase that seals macros: saved in the Keychain so backups (including the daily one) never ask for it, or typed for one backup. It is
    /// never written to a file or into a backup. The item holds either the saved line or the field, so the control with keyboard focus goes away as it
    /// changes; focus is put where it belongs each time: Change… (and Forget) put it in the field that appears, Save in Keychain and Cancel back on Change….
    @ViewBuilder private var passphraseItem: some View {
        if model.hasSavedPassphrase && !changingPassphrase {
            MaterialListBlock(spacing: 8) {
                HStack(spacing: 12) {
                    Image(systemName: "key.fill").foregroundStyle(.material(AutomationPagesMetrics.grantedMark)).accessibilityHidden(true)
                    Text("Passphrase saved in this Mac's Keychain").frame(maxWidth: .infinity, alignment: .leading)
                    MaterialButton(title: "Change…", style: .tonal, size: .small) { passphrase = ""; focusField = true; changingPassphrase = true }
                        .focusBinding($changeFocused)
                        .accessibilityLabel("Change the passphrase…").fixedSize()
                    MaterialButton(title: "Forget", style: .text, size: .small, isDestructive: true) { focusField = true; actions.forgetPassphrase() }
                        .accessibilityLabel("Forget the passphrase").fixedSize()
                }
                MaterialRowNote(text: "Backups, including the daily one, seal your macros with it without asking. It stays on this Mac and is never written into a backup, so keep a copy somewhere safe: without it, the macros in a backup cannot be read, here or on another Mac.")
            }
        } else {
            MaterialListBlock(spacing: 8) {
                ChipFlow(spacing: 8, lineSpacing: 8) {
                    MaterialTextField(text: $passphrase, label: changingPassphrase ? "New passphrase" : "Passphrase to seal macros").secure()
                        .autofocused(focusField)
                        // Asked once: the field takes focus as it appears, then the flag is put down, so the item coming back later (macros off and on) does not.
                        .onAppear { if focusField { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focusField = false } } }
                        .frame(width: 300)
                    MaterialButton(title: "Save in Keychain", style: .tonal, size: .small) {
                        if actions.savePassphrase(passphrase) {
                            passphrase = ""; changingPassphrase = false; focusChange()
                            ToastCenter.shared.show("Passphrase saved in the Keychain", symbol: "key.fill")
                        } else { problem = "The passphrase could not be saved in the Keychain." }
                    }
                    .disabled(passphrase.trimmingCharacters(in: .whitespaces).isEmpty).fixedSize()
                    if changingPassphrase {
                        MaterialButton(title: "Cancel", style: .text, size: .small) { passphrase = ""; changingPassphrase = false; focusChange() }
                            .accessibilityLabel("Cancel changing the passphrase").fixedSize()
                    }
                }
                MaterialRowNote(text: "Macros can hold passwords, so they only go into a backup that is sealed. Save the passphrase here and every backup, including the automatic ones, includes them without asking. Or leave it unsaved and type it for each backup by hand. Keep a copy somewhere safe: without it the macros in a backup cannot be read.")
            }
        }
    }

    private var automaticSection: some View {
        MaterialSettingsSection("Automatic backups", footer: model.automatic ? (model.includeMacros
            ? (model.hasSavedPassphrase ? "Automatic backups include your macros, sealed with the saved passphrase. Ones you make by hand are never deleted."
                                        : "Automatic backups leave macros out until a passphrase is saved above. Ones you make by hand are never deleted.")
            : "Automatic backups leave macros out. Ones you make by hand are never deleted.") : nil) {
            MaterialSwitchItem("Back up automatically once a day", isOn: Binding(get: { model.automatic }, set: { actions.setAutomatic($0) }), anchor: "backup.auto")
            if model.automatic {
                MaterialListBlock {
                    HStack(spacing: 8) {
                        // The field's own label is the words shown (Label in Name), so a voice command can say what is seen; there is no second copy beside it.
                        MaterialTypedNumberField(label: "Keep the latest automatic backups", value: model.keep, range: 1...365, width: 300, stepLabel: "backups kept") { actions.setKeep($0) }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var recentSection: some View {
        MaterialSettingsSection("Recent backups") {
            ForEach(model.files.prefix(6)) { file in
                let when = file.date.formatted(date: .abbreviated, time: .shortened)
                MaterialListItem(headline: when, supporting: "\(file.isAutomatic ? "Automatic" : "By hand") · \(file.name) · \(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))",
                                 leading: { MaterialListIcon(systemImage: file.isAutomatic ? "clock" : "hand.tap") }, trailing: {
                    MaterialButton(title: "Restore…", style: .tonal, size: .small) { open(file.url) }
                        .accessibilityLabel("Restore the backup of \(when)…").fixedSize()
                })
            }
        }
    }

    // MARK: Sync

    private var syncSection: some View {
        MaterialSettingsSection("Sync between Macs") {
            MaterialListBlock(spacing: 8) {
                SystemChip(text: "Experimental", systemImage: "flask", tone: .attention)
                MaterialRowNote(text: "Keeps your settings the same on every Mac you sign in on, through a WebDAV folder on your own server. Changes on different things merge by themselves; if two Macs changed the same thing, Perch asks.")
            }
            if let sync = model.sync {
                MaterialSwitchItem("Sync this Mac", isOn: Binding(get: { sync.enabled }, set: { actions.setSyncEnabled($0) }))
                    .disabled(!sync.isConfigured)
                MaterialListItem(headline: sync.folder, supporting: "Signed in as \(sync.username) · password in the Keychain", leading: { MaterialListIcon(systemImage: "server.rack") }, trailing: {
                    MaterialButton(title: "Edit…", style: .tonal, size: .small) { showConnection = true }
                        .accessibilityLabel("Edit the connection…").fixedSize()
                })
                SystemActionsBlock {
                    MaterialButton(title: "Sync now", systemImage: "arrow.triangle.2.circlepath", style: .tonal, size: .small) {
                        syncing = true
                        Task { await actions.syncNow(); syncing = false }
                    }
                    .disabled(!sync.enabled || model.status == .syncing || syncing)
                    MaterialButton(title: "Disconnect…", style: .text, size: .small, isDestructive: true) { confirmDisconnect = true }
                        .materialNativeDialog(isPresented: $confirmDisconnect, .confirmation(
                            "Disconnect from the synced copy?",
                            message: "This Mac forgets the server and the password. The copy on the server and the settings on this Mac are not changed.",
                            confirmTitle: "Disconnect", isDestructive: true) { actions.disconnect() })
                }
                if case .failed(let message) = model.status {
                    MaterialNoteItem(text: "Automatic tries slow down after a failure; Sync now always tries.")
                    if message.contains("changed while Perch was working") {
                        MaterialNoteItem(text: "Perch checks the server's copy just before it writes, so it never overwrites something it has not read. That check kept failing. If another Mac or PC is syncing at the same moment, wait a minute and press Sync now. If it keeps happening, the brackets above show what Perch read and what the server said, and Test connection (in Edit…) shows how the server handles overwrite checks.")
                    }
                }
            } else {
                SystemActionsBlock {
                    MaterialButton(title: "Set up the connection…", systemImage: "link", style: .tonal, size: .small) { showConnection = true }
                }
            }
        }
        .searchAnchor("sync.toggle")
    }

    private var whatSection: some View {
        MaterialSettingsSection(nil) {
            MaterialDisclosureItem(title: "What is backed up and synced", isExpanded: $showWhat)
            if showWhat {
                MaterialNoteItem(text: "Travels: your button actions and gestures, effects, per-app profiles, each device's settings, device names, each keyboard's keys, knobs, lighting and Keychron options, and the macros on the Macros page. Those macros travel in plain text, like the Type some text action, so keep passwords out of them.")
                MaterialNoteItem(text: "Stays on each Mac: a keyboard's own macros (unless sealed in a backup), photos and pin positions, permissions, open-at-login, window positions, battery and key-use history, History snapshots, and the sync password.")
                MaterialNoteItem(text: "Keyboards are never written to by sync or restore. They wait here until you apply them.")
                MaterialNoteItem(text: "Use the same version of Perch on every Mac. The backup and sync files are plain JSON, so another app could read them one day.")
            }
        }
    }

    private func open(_ url: URL) {
        do { inspection = try actions.inspect(url) }
        catch { problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}

// MARK: - Waiting keyboards

private struct WaitingKeyboardItem: View {
    let item: BackupSyncModel.Waiting
    let actions: BackupSyncActions
    @State private var working = false
    @State private var result: String?
    @State private var showChanges = false

    var body: some View {
        MaterialListBlock(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).accessibilityAddTraits(.isHeader)
                    MaterialRowNote(text: "From \(item.source) · \(plainAgo(item.date))" + (item.includesMacros ? " · includes macros" : ""))
                }
                Spacer(minLength: 8)
                // One button whose words follow what it does, so keyboard focus stays on it.
                MaterialButton(title: showChanges ? "Hide changes" : "See changes", style: .text, size: .small) { showChanges.toggle() }
                    .accessibilityLabel(showChanges ? "Hide changes for \(item.name)" : "See changes for \(item.name)").fixedSize()
            }
            if showChanges {
                let list = actions.waitingChanges(item.id)
                if list.isEmpty { MaterialRowNote(text: "Nothing readable to compare (the keyboard has not been read yet, or the settings match).") }
                ForEach(Array(list.prefix(12).enumerated()), id: \.offset) { MaterialRowNote(text: $0.element) }
                if list.count > 12 { MaterialRowNote(text: "…and \(list.count - 12) more") }
            }
            ChipFlow(spacing: 8, lineSpacing: 8) {
                MaterialButton(title: "Apply to keyboard", style: .tonal, size: .small) { apply() }
                    .accessibilityLabel("Apply to keyboard: \(item.name)").disabled(working).fixedSize()
                MaterialButton(title: "Keep keyboard as it is", style: .text, size: .small) { actions.keepKeyboard(item.id) }
                    .accessibilityLabel("Keep keyboard as it is: \(item.name)").disabled(working).fixedSize()
                if working { MaterialCircularProgress(value: nil, label: "Applying").frame(height: 40) }
            }
            if let result { MaterialRowNote(text: result) }
        }
    }

    private func apply() {
        working = true
        Task {
            let report = await actions.applyWaiting(item.id)
            working = false
            result = report.summary
            if report.complete { ToastCenter.shared.show("\(item.name) updated and read back", symbol: "keyboard") }
        }
    }
}
