import AppKit
import RemapperCore
import SwiftUI

extension BackupInspection: Identifiable { var id: URL { file } }

/// Backups and sync, on one page: a backup is a file you keep (in your Google Drive by default); sync keeps two or more Macs in step
/// through a WebDAV folder you run yourself. Neither ever writes to a keyboard on its own.
struct BackupSyncPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var sync = SyncService.shared
    @ObservedObject private var backup = BackupService.shared
    @ObservedObject private var waiting = PendingKeyboards.shared

    @State private var showConnection = false
    @State private var showChoice = false
    @State private var showConflicts = false
    @State private var inspection: BackupInspection?
    @State private var passphrase = ""
    @State private var changingPassphrase = false
    @State private var problem: String?
    @State private var confirmDisconnect = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { nav.goHome() } label: { Label("Home", systemImage: "chevron.left") }.buttonStyle(.borderless)
                Spacer()
                Text("Backup & Sync").perchFont(.headline)
                Spacer()
                Label("Home", systemImage: "chevron.left").hidden()
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    banner
                    if !waiting.items.isEmpty { waitingKeyboards }
                    backupCard
                    syncCard
                    travelsCard
                }
                .padding(.horizontal, 28).padding(.vertical, 18)
                .frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
        .onAppear { backup.refresh() }
        .onReceive(sync.$status) { s in
            if s == .needsChoice { showChoice = true }
            if s == .conflicts { showConflicts = true }
        }
        .sheet(isPresented: $showConnection) { ConnectionSheet(isPresented: $showConnection) }
        .sheet(isPresented: $showChoice) { FirstSyncSheet(isPresented: $showChoice) }
        .sheet(isPresented: $showConflicts) { ConflictSheet(isPresented: $showConflicts) }
        .sheet(item: $inspection) { item in RestoreSheet(inspection: item, store: store, onClose: { inspection = nil }) }
        .alert("That didn't work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
    }

    // MARK: Status

    @ViewBuilder private var banner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Wordmark()
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).perchFont(.title, .bold)
                    Text(subline).perchFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                statusChip
            }
        }
        .perchCard(radius: 20)
    }

    private var headline: String {
        switch sync.status {
        case .upToDate(let date): return "Synced \(plainAgo(date))"
        case .syncing: return "Syncing…"
        case .failed: return "Sync needs attention"
        case .needsChoice: return "Choose which copy to keep"
        case .conflicts: return "Two Macs changed the same thing"
        case .idle: return "Ready to sync"
        case .off: return backup.lastBackup.map { "Backed up \(plainAgo($0))" } ?? "No backup yet"
        }
    }

    private var subline: String {
        switch sync.status {
        case .upToDate: return sync.detail ?? "This Mac matches the synced copy."
        case .failed(let message): return message
        case .needsChoice: return "A synced copy already exists. Nothing has been changed on either side."
        case .conflicts: return "Pick which version to keep for each. Nothing has been sent."
        case .syncing: return "Reading the synced copy before sending anything."
        case .idle: return "Sync is on. The first round runs in a moment."
        case .off: return "Back up to a file whenever you like, and turn on sync to keep your Macs matching."
        }
    }

    @ViewBuilder private var statusChip: some View {
        switch sync.status {
        case .off: StatusChip(text: "Sync off")
        case .idle, .syncing: StatusChip(text: "Syncing", tone: .info)
        case .upToDate: StatusChip(text: "Up to date", tone: .good)
        case .failed: StatusChip(text: "Problem", tone: .bad)
        case .needsChoice: Button { showChoice = true } label: { StatusChip(text: "Choose", tone: .warning) }.buttonStyle(PressableStyle())
        case .conflicts: Button { showConflicts = true } label: { StatusChip(text: "Review", tone: .warning) }.buttonStyle(PressableStyle())
        }
    }

    // MARK: Waiting keyboards

    private var waitingKeyboards: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboards waiting for you").perchFont(.headline)
            Text("Perch never changes a keyboard by itself. These settings arrived from a backup or another Mac. Apply them when you are ready (the keyboard must be plugged in by cable), or keep what the keyboard has.")
                .perchFont(.caption).foregroundStyle(.secondary)
            ForEach(waiting.items.keys.sorted(), id: \.self) { id in
                if let item = waiting.items[id] { WaitingKeyboardRow(id: id, item: item) }
            }
        }
        .perchCard()
    }

    // MARK: Backup

    private var backupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Backup").perchFont(.headline)
                if backup.folderIsDefault && backup.folder.path.contains("GoogleDrive-") { StatusChip(text: "Google Drive", tone: .info, symbol: "externaldrive.badge.icloud") }
                Spacer()
            }
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(abbreviated(backup.folder)).perchFont(.callout).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button("Change…") { chooseFolder() }
                Button("Show") { reveal(backup.folder) }.disabled(!backup.folderExists)
            }
            Toggle("Include keyboard macros in Perch backups, sealed with a passphrase", isOn: Binding(get: { backup.settings.includeMacros }, set: { backup.setIncludeMacros($0) }))
            if backup.settings.includeMacros {
                passphraseControls
            } else {
                Text("Keyboard macros are left out of Perch backups. Everything else is plain, readable JSON. (Layout files saved from a keyboard's own page have their own macro setting.)").perchFont(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button { backUpNow() } label: { Label("Back up now", systemImage: "arrow.down.doc") }
                    .buttonStyle(.borderedProminent).disabled(backup.settings.includeMacros && !backup.hasSavedPassphrase && passphrase.isEmpty)
                Button { chooseRestoreFile() } label: { Label("Restore from file…", systemImage: "arrow.uturn.backward") }
            }
            Divider()
            Toggle("Back up automatically once a day", isOn: Binding(get: { backup.settings.automatic }, set: { backup.setAutomatic($0) }))
            if backup.settings.automatic {
                Stepper("Keep the latest \(backup.settings.keep) automatic backups", value: Binding(get: { backup.settings.keep }, set: { backup.setKeep($0) }), in: 1...365)
                    .perchFont(.callout)
                Text(backup.settings.includeMacros
                     ? (backup.hasSavedPassphrase ? "Automatic backups include your macros, sealed with the saved passphrase. Ones you make by hand are never deleted."
                                                  : "Automatic backups leave macros out until a passphrase is saved above. Ones you make by hand are never deleted.")
                     : "Automatic backups leave macros out. Ones you make by hand are never deleted.")
                    .perchFont(.caption).foregroundStyle(.secondary)
            }
            if let error = backup.lastError { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).perchFont(.caption) }
            if !backup.files.isEmpty {
                Divider()
                Text("Recent backups").perchFont(.subheadline).foregroundStyle(.secondary)
                ForEach(backup.files.prefix(6)) { file in
                    HStack {
                        Image(systemName: file.isAutomatic ? "clock" : "hand.tap").foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.date.formatted(date: .abbreviated, time: .shortened)).perchFont(.callout)
                            Text("\(file.name) · \(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))")
                                .perchFont(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Restore…") { open(file.url) }
                    }
                }
            }
        }
        .perchCard()
    }

    /// The passphrase that seals macros: saved in the Keychain so backups (including the daily one) never ask for it, or typed for
    /// one backup. It is never written to a file or into a backup.
    @ViewBuilder private var passphraseControls: some View {
        if backup.hasSavedPassphrase && !changingPassphrase {
            HStack {
                Label("Passphrase saved in this Mac's Keychain", systemImage: "key.fill").foregroundStyle(.green).perchFont(.callout)
                Spacer()
                Button("Change…") { passphrase = ""; changingPassphrase = true }
                Button("Forget", role: .destructive) { backup.forgetPassphrase() }
            }
            Text("Backups, including the daily one, seal your macros with it without asking. It stays on this Mac and is never written into a backup, so keep a copy somewhere safe: without it, the macros in a backup cannot be read, here or on another Mac.")
                .perchFont(.caption).foregroundStyle(.secondary)
        } else {
            HStack {
                SecureField(changingPassphrase ? "New passphrase" : "Passphrase to seal macros", text: $passphrase)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                Button("Save in Keychain") {
                    if backup.savePassphrase(passphrase) { passphrase = ""; changingPassphrase = false; ToastCenter.shared.show("Passphrase saved in the Keychain", symbol: "key.fill") }
                    else { problem = "The passphrase could not be saved in the Keychain." }
                }
                .disabled(passphrase.trimmingCharacters(in: .whitespaces).isEmpty)
                if changingPassphrase { Button("Cancel") { passphrase = ""; changingPassphrase = false } }
            }
            Text("Macros can hold passwords, so they only go into a backup that is sealed. Save the passphrase here and every backup, including the automatic ones, includes them without asking. Or leave it unsaved and type it for each backup by hand. Keep a copy somewhere safe: without it the macros in a backup cannot be read.")
                .perchFont(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Sync

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Sync between Macs").perchFont(.headline)
                StatusChip(text: "Experimental", tone: .warning)
                Spacer()
            }
            Text("Keeps your settings the same on every Mac you sign in on, through a WebDAV folder on your own server. Changes on different things merge by themselves; if two Macs changed the same thing, Perch asks.")
                .perchFont(.caption).foregroundStyle(.secondary)
            if sync.settings.folder.isEmpty {
                Button { showConnection = true } label: { Label("Set up the connection…", systemImage: "link") }.buttonStyle(.borderedProminent)
            } else {
                Toggle("Sync this Mac", isOn: Binding(get: { sync.settings.enabled }, set: { sync.setEnabled($0) }))
                    .disabled(!sync.isConfigured)
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "server.rack").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(sync.settings.folder).perchFont(.callout).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        Text("Signed in as \(sync.settings.username) · password in the Keychain").perchFont(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Edit…") { showConnection = true }
                }
                HStack {
                    Button { Task { await sync.syncNow() } } label: { Label("Sync now", systemImage: "arrow.triangle.2.circlepath") }
                        .disabled(!sync.settings.enabled || sync.status == .syncing)
                    Button("Disconnect…", role: .destructive) { confirmDisconnect = true }
                        .confirmationDialog("Disconnect from the synced copy?", isPresented: $confirmDisconnect) {
                            Button("Disconnect", role: .destructive) { sync.disconnect() }
                        } message: { Text("This Mac forgets the server and the password. The copy on the server and the settings on this Mac are not changed.") }
                    if case .failed = sync.status { Text("Automatic tries slow down after a failure; Sync now always tries.").perchFont(.caption).foregroundStyle(.secondary) }
                }
                if case .failed(let message) = sync.status, message.contains("changed while Perch was working") {
                    Label("Perch checks the server's copy just before it writes, so it never overwrites something it has not read. That check kept failing. If another Mac or PC is syncing at the same moment, wait a minute and press Sync now. If it keeps happening, the brackets above show what Perch read and what the server said, and Test connection (below) shows how the server handles overwrite checks.",
                          systemImage: "info.circle").perchFont(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .perchCard()
    }

    private var travelsCard: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text("**Travels:** your button actions and gestures, effects, per-app profiles, each device's settings, device names, each keyboard's keys, knobs, lighting and Keychron options, and the macros on the Macros page. Those macros travel in plain text, like the Type some text action, so keep passwords out of them.")
                Text("**Stays on each Mac:** a keyboard's own macros (unless sealed in a backup), photos and pin positions, permissions, open-at-login, window positions, battery and key-use history, History snapshots, and the sync password.")
                Text("**Keyboards** are never written to by sync or restore. They wait here until you apply them.")
                Text("Use the same version of Perch on every Mac. The backup and sync files are plain JSON, so another app could read them one day.")
            }
            .perchFont(.callout).foregroundStyle(.secondary).padding(.top, 6)
        } label: { Text("What is backed up and synced").perchFont(.headline) }
        .perchCard()
    }

    // MARK: Actions

    private func backUpNow() {
        do {
            let url = try backup.backUp(passphrase: passphrase.isEmpty ? nil : passphrase)
            ToastCenter.shared.show("Backed up to \(url.deletingLastPathComponent().lastPathComponent)", symbol: "arrow.down.doc", actionTitle: "Show") { reveal(url) }
        } catch { problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = "Use This Folder"; panel.message = "Where should Perch keep its backups?"
        panel.directoryURL = backup.folderExists ? backup.folder : backup.folder.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { backup.setFolder(url) }
    }

    private func chooseRestoreFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        panel.prompt = "Open Backup"; panel.directoryURL = backup.folderExists ? backup.folder : nil
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    private func open(_ url: URL) {
        do { inspection = try backup.inspect(url) }
        catch { problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    private func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    private func abbreviated(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
}

// MARK: - Waiting keyboards

private struct WaitingKeyboardRow: View {
    let id: String
    let item: PendingKeyboard
    @State private var working = false
    @State private var result: String?
    @State private var showChanges = false

    private var changes: [SnapshotChange] {
        let kind = DeviceKind(id)
        guard let hardware = PerchItems.hardwareState(kind) else { return [] }
        let a = DeviceSnapshot(deviceID: id, deviceName: item.state.name, reason: .manual, keyboard: hardware.state())
        let b = DeviceSnapshot(deviceID: id, deviceName: item.state.name, reason: .manual, keyboard: item.state.state())
        return SnapshotDiff.between(a, b, naming: ConfigHistory.shared.naming(for: kind))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.state.name).perchFont(.callout, .semibold)
                    Text("From \(item.source) · \(plainAgo(item.date))" + (item.macros == nil ? "" : " · includes macros")).perchFont(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(showChanges ? "Hide changes" : "See changes") { showChanges.toggle() }.buttonStyle(.link)
            }
            if showChanges {
                let list = changes
                if list.isEmpty { Text("Nothing readable to compare (the keyboard has not been read yet, or the settings match).").perchFont(.caption).foregroundStyle(.secondary) }
                ForEach(list.prefix(12)) { change in
                    Text("\(change.area): \(change.text)").perchFont(.caption).foregroundStyle(.secondary)
                }
                if list.count > 12 { Text("…and \(list.count - 12) more").perchFont(.caption).foregroundStyle(.secondary) }
            }
            HStack {
                Button { apply() } label: { if working { ProgressView().controlSize(.small) } else { Text("Apply to keyboard") } }
                    .buttonStyle(.borderedProminent).disabled(working)
                Button("Keep keyboard as it is") { SyncService.shared.keepKeyboard(id) }.disabled(working)
            }
            if let result { Text(result).perchFont(.caption).foregroundStyle(.secondary) }
        }
        .padding(12).perchCardSurface(radius: 12)
    }

    private func apply() {
        working = true
        Task {
            let report = await SyncService.shared.applyWaiting(id)
            working = false
            result = report.summary
            if report.failure == nil, report.remaining.isEmpty { ToastCenter.shared.show("\(item.state.name) updated and read back", symbol: "keyboard") }
        }
    }
}

// MARK: - Connection

private struct ConnectionSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject private var sync = SyncService.shared
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var headers = ""
    @State private var testing = false
    @State private var report: WebDAVClient.TestReport?
    @State private var showDiagnostics = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect to your WebDAV folder").perchFont(.title2, .bold)
            Text("Use the folder address from your own server. Perch keeps a single file called state.json in it. The address must be https (plain http is only allowed for this Mac).")
                .perchFont(.caption).foregroundStyle(.secondary)
            Form {
                TextField("Folder address", text: $address, prompt: Text("https://sync.example.com/perch-sync"))
                TextField("Username", text: $user)
                SecureField("Password", text: $password, prompt: Text(sync.hasSavedPassword ? "Saved in the Keychain; leave blank to keep it" : ""))
                DisclosureGroup("Custom headers (for a proxy in front of the server)") {
                    TextEditor(text: $headers).font(.system(.caption, design: .monospaced)).frame(height: 60)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.15)))
                    Text("One per line, as Name: value").perchFont(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button { runTest() } label: { if testing { ProgressView().controlSize(.small) } else { Label("Test connection", systemImage: "checkmark.shield") } }
                    .disabled(testing || address.isEmpty || user.isEmpty)
                if let report {
                    StatusChip(text: report.ok ? "Works" : "Failed", tone: report.ok ? .good : .bad)
                    Button("Details") { showDiagnostics = true }.buttonStyle(.link)
                }
            }
            if let report {
                ForEach(Array(report.steps.enumerated()), id: \.offset) { _, step in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: step.ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(step.ok ? .green : .red)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(step.title).perchFont(.callout)
                            if !step.detail.isEmpty { Text(step.detail).perchFont(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                Text(report.summary).perchFont(.caption).foregroundStyle(report.ok ? Color.secondary : Color.red)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button("Save and turn on sync") {
                    sync.saveConnection(folder: address, username: user, headers: headers, password: password, conditionalWrites: report?.supportsConditionalWrites ?? true)
                    sync.setEnabled(true)
                    isPresented = false
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(report?.ok != true)
            }
        }
        .padding(24).frame(width: 560, height: 560)
        .onAppear {
            address = sync.settings.folder.isEmpty ? "https://sync.omalley.biz/perch-sync" : sync.settings.folder
            user = sync.settings.username.isEmpty ? "paul" : sync.settings.username
            headers = sync.settings.headers
        }
        .onChange(of: address) { report = nil }
        .onChange(of: user) { report = nil }
        .onChange(of: password) { report = nil }
        .sheet(isPresented: $showDiagnostics) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Connection details").perchFont(.title2, .bold)
                Text("For support. The password is never in here.").perchFont(.caption).foregroundStyle(.secondary)
                ScrollView { Text(report?.diagnostics ?? "").font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .padding(8).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report?.diagnostics ?? "", forType: .string) }
                    Spacer()
                    Button("Done") { showDiagnostics = false }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(24).frame(width: 560, height: 420)
        }
    }

    private func runTest() {
        testing = true
        Task {
            let result = await sync.test(address: address, user: user, password: password, headers: headers)
            report = result; testing = false
        }
    }
}

// MARK: - First sync

private struct FirstSyncSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject private var sync = SyncService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("A synced copy already exists").perchFont(.title2, .bold)
            if let first = sync.firstSync {
                Text("The server has \(first.remote.items) items, last written by \(first.remote.writerName) \(plainAgo(first.remote.updatedAt)). This Mac has \(first.local). Nothing has been changed on either side yet. Which should Perch use?")
                    .perchFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            choice("Merge both", "Keep everything from both. Anything different on both sides is asked about, item by item.", symbol: "arrow.triangle.merge", prominent: true) { sync.chooseFirst(.merge) }
            choice("Use the synced copy", "This Mac takes the synced settings. Your current ones are saved to History first, so you can go back.", symbol: "square.and.arrow.down") { sync.chooseFirst(.useSyncedCopy) }
            choice("Use this Mac", "Replace the synced copy with this Mac's settings.", symbol: "square.and.arrow.up") { sync.chooseFirst(.useThisMac) }
            Spacer(minLength: 0)
            HStack { Spacer(); Button("Decide later") { isPresented = false }.keyboardShortcut(.cancelAction) }
        }
        .padding(24).frame(width: 520, height: 420)
        .onReceive(sync.$status) { if $0 != .needsChoice, $0 != .syncing { isPresented = false } }
    }

    private func choice(_ title: String, _ detail: String, symbol: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button { action(); isPresented = false } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 26).foregroundStyle(prominent ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).perchFont(.callout, .semibold)
                    Text(detail).perchFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .perchCardSurface(radius: 12)
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - Conflicts

private struct ConflictSheet: View {
    @Binding var isPresented: Bool
    @ObservedObject private var sync = SyncService.shared
    @State private var picks: [String: SyncChoice] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Pick which version to keep").perchFont(.title2, .bold)
            Text("These were changed on this Mac and on another. Nothing has been sent or changed yet.").perchFont(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(sync.conflicts, id: \.key) { c in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(SyncItems.title(c.key, deviceName: { DeviceKind($0).title })).perchFont(.callout, .semibold)
                            row("This Mac", c.local)
                            row("Synced copy", c.remote)
                            Picker("", selection: Binding(get: { picks[c.key] }, set: { picks[c.key] = $0 })) {
                                Text("Keep this Mac's").tag(SyncChoice?.some(.mine))
                                Text("Use the synced copy").tag(SyncChoice?.some(.theirs))
                            }
                            .pickerStyle(.segmented).labelsHidden()
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).perchCardSurface(radius: 12)
                    }
                }
            }
            HStack {
                Button("Keep all of this Mac's") { for c in sync.conflicts { picks[c.key] = .mine } }.buttonStyle(.link)
                Button("Use all synced") { for c in sync.conflicts { picks[c.key] = .theirs } }.buttonStyle(.link)
                Spacer()
                Button("Later") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button("Apply choices") { sync.resolve(picks.compactMapValues { $0 }); isPresented = false }
                    .buttonStyle(.borderedProminent).disabled(sync.conflicts.contains { picks[$0.key] == nil })
            }
        }
        .padding(24).frame(width: 640, height: 520)
        .onReceive(sync.$status) { if $0 != .conflicts, $0 != .syncing { isPresented = false } }
    }

    private func row(_ who: String, _ value: JSONValue?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(who).perchFont(.caption).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            Text(value?.briefly(110) ?? "removed").font(.system(.caption, design: .monospaced)).lineLimit(2).textSelection(.enabled)
        }
    }
}

// MARK: - Restore

private struct RestoreSheet: View {
    let inspection: BackupInspection
    @ObservedObject var store: SettingsStore
    let onClose: () -> Void
    @State private var passphrase = ""
    @State private var problem: String?
    /// Worked out once when the sheet opens (it opens the sealed macros to find out, which is slow and must not repeat on every redraw).
    @State private var macroAccess: BackupService.MacroAccess?

    private var bundle: PerchBundle { inspection.bundle }
    private var preview: RestorePreview { inspection.preview }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Restore this backup?").perchFont(.title2, .bold)
            Text("Made on \(bundle.host) · \(bundle.createdAt.formatted(date: .abbreviated, time: .shortened)) · Perch \(bundle.appVersion)")
                .perchFont(.caption).foregroundStyle(.secondary)
            if preview.isEmpty {
                ContentUnavailableView("Nothing would change", systemImage: "checkmark.circle", description: Text("This Mac already matches that backup."))
            } else {
                HStack(spacing: 8) {
                    if preview.count(.changed) > 0 { StatusChip(text: "\(preview.count(.changed)) changed", tone: .warning) }
                    if preview.count(.added) > 0 { StatusChip(text: "\(preview.count(.added)) added", tone: .good) }
                    if preview.count(.removed) > 0 { StatusChip(text: "\(preview.count(.removed)) removed", tone: .bad) }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(preview.entries) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(SyncItems.title(entry.key, deviceName: { DeviceKind($0).title })).perchFont(.callout)
                                    Spacer()
                                    Text(entry.kind.rawValue).perchFont(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(entry.details.prefix(6)) { d in Text("\(d.area): \(d.text)").perchFont(.caption).foregroundStyle(.secondary) }
                                if entry.details.count > 6 { Text("…and \(entry.details.count - 6) more").perchFont(.caption).foregroundStyle(.secondary) }
                                if entry.key.hasPrefix("keyboard/") { Text("Waits for you to apply it to the keyboard.").perchFont(.caption).foregroundStyle(.secondary) }
                            }
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
            if bundle.hasMacros {
                if macroAccess == .openedWithSavedPassphrase {
                    Label("This backup has sealed macros. They open with the passphrase saved on this Mac.", systemImage: "key.fill")
                        .perchFont(.caption).foregroundStyle(.secondary)
                } else {
                    SecureField("Passphrase to include the sealed macros (optional)", text: $passphrase).textFieldStyle(.roundedBorder)
                }
            }
            Text("Your current settings are saved first (a full copy, and each mouse's History), so a restore can be undone.").perchFont(.caption).foregroundStyle(.secondary)
            if let problem { Text(problem).foregroundStyle(.red).perchFont(.caption) }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Cancel", action: onClose).keyboardShortcut(.cancelAction)
                Button("Restore") { restore() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(preview.isEmpty && passphrase.isEmpty)
            }
        }
        .padding(24).frame(width: 600, height: 560)
        .task { macroAccess = BackupService.shared.macroAccess(for: bundle) }
    }

    private func restore() {
        do {
            let applied = try BackupService.shared.restore(inspection, passphrase: passphrase.isEmpty ? nil : passphrase)
            let waiting = applied.keyboardsWaiting.count
            let text = "Restored" + (waiting > 0 ? ". \(waiting) keyboard\(waiting == 1 ? "" : "s") waiting for you" : "")
            if let copy = applied.safetyCopy, applied.settingsChanged {
                ToastCenter.shared.show(text, symbol: "arrow.uturn.backward.circle", actionTitle: "Undo") {
                    if PerchItems.undo(copy, store: store) { ToastCenter.shared.show("Put back the way it was", symbol: "arrow.uturn.backward") }
                }
            } else { ToastCenter.shared.show(text, symbol: "arrow.uturn.backward.circle") }
            onClose()
        } catch { problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }
}
