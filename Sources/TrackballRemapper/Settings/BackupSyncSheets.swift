import AppKit
import RemapperCore
import SwiftUI

// The Backup & Sync page's four sheets (Task 15b: Material): the WebDAV connection with its test, the first sync's question, the conflicts, and a
// restore's preview. Each is handed what it shows and what its buttons do (the page's actions), so the pictures and the accessibility check draw them
// with made-up values and nothing reaches the server, the Keychain or a backup file. The words, the gating (Save only after a test that worked, Restore
// only when something would change or a passphrase is typed, Apply only when every conflict has a choice) and the keyboard (Return saves, Escape closes)
// are as before.

// MARK: - Connection

struct ConnectionSheet: View {
    @Binding var isPresented: Bool
    /// The connection there is (nil: none yet).
    let start: BackupSyncModel.Sync?
    let test: (_ address: String, _ user: String, _ password: String, _ headers: String) async -> WebDAVClient.TestReport
    let save: (_ folder: String, _ user: String, _ headers: String, _ password: String, _ conditionalWrites: Bool) -> Void
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var headers = ""
    @State private var testing = false
    @State private var report: WebDAVClient.TestReport?
    @State private var showDiagnostics = false
    @State private var showHeaders = false
    @Environment(\.material) private var material

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    MaterialRowNote(text: "Use the folder address from your own server. Perch keeps a single file called state.json in it. The address must be https (plain http is only allowed for this Mac).")
                    MaterialTextField(text: $address, label: "Folder address", placeholder: "https://sync.example.com/perch-sync")
                    MaterialTextField(text: $user, label: "Username")
                    MaterialTextField(text: $password, label: "Password", supporting: start?.hasSavedPassword == true ? "Saved in the Keychain; leave blank to keep it" : nil).secure()
                    MaterialListSection(title: nil) {
                        MaterialDisclosureItem(title: "Custom headers (for a proxy in front of the server)", isExpanded: $showHeaders)
                        if showHeaders {
                            MaterialListBlock(spacing: 6) {
                                TextEditor(text: $headers)
                                    .font(.system(size: 13, design: .monospaced))
                                    .scrollContentBackground(.hidden)
                                    .frame(height: 60)
                                    .padding(6)
                                    .background(material.color(.surfaceContainerHighest), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .accessibilityLabel("Custom headers")
                                MaterialRowNote(text: "One per line, as Name: value")
                            }
                        }
                    }
                    ChipFlow(spacing: 8, lineSpacing: 8) {
                        MaterialButton(title: "Test connection", systemImage: "checkmark.shield", style: .tonal, size: .small) { runTest() }
                            .disabled(testing || address.isEmpty || user.isEmpty).fixedSize()
                        if testing { MaterialCircularProgress(value: nil, label: "Testing").frame(height: 40) }
                        if let report {
                            SystemChip(text: report.ok ? "Works" : "Failed", tone: report.ok ? .good : .problem)
                            MaterialButton(title: "Details", style: .text, size: .small) { showDiagnostics = true }
                                .accessibilityLabel("Details of the connection test").fixedSize()
                        }
                    }
                    if let report {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(report.steps.enumerated()), id: \.offset) { _, step in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: step.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .foregroundStyle(material.color(step.ok ? AutomationPagesMetrics.grantedMark : AutomationPagesMetrics.missingMark))
                                        .accessibilityLabel(step.ok ? "Passed" : "Failed")
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(step.title).foregroundStyle(material.color(.onSurface))
                                        if !step.detail.isEmpty { MaterialRowNote(text: step.detail) }
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                            MaterialRowNote(text: report.summary, warning: !report.ok)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            HStack {
                Spacer()
                MaterialButton(title: "Cancel", style: .text) { isPresented = false }.keyboardShortcut(.cancelAction)
                MaterialButton(title: "Save and turn on sync", style: .filled) {
                    save(address, user, headers, password, report?.supportsConditionalWrites ?? true)
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(report?.ok != true)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20).frame(width: 560, height: 560)       // the sheet around it adds the 64 point title row
        .onAppear {
            address = start?.folder ?? ""
            user = start?.username ?? ""
            headers = start?.headers ?? ""
        }
        .onChange(of: address) { report = nil }
        .onChange(of: user) { report = nil }
        .onChange(of: password) { report = nil }
        .materialNativeSheet(isPresented: $showDiagnostics, title: "Connection details") {
            VStack(alignment: .leading, spacing: 12) {
                MaterialRowNote(text: "For support. The password is never in here.")
                ScrollView { Text(report?.diagnostics ?? "").font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .padding(8).background(material.color(.surfaceContainerHighest), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack {
                    MaterialButton(title: "Copy", style: .text) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report?.diagnostics ?? "", forType: .string) }
                        .accessibilityLabel("Copy the details")
                    Spacer()
                    MaterialButton(title: "Done", style: .filled) { showDiagnostics = false }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 20).frame(width: 560, height: 360)
        }
    }

    private func runTest() {
        testing = true
        Task {
            let result = await test(address, user, password, headers)
            report = result; testing = false
        }
    }
}

// MARK: - First sync

struct FirstSyncSheet: View {
    @Binding var isPresented: Bool
    let first: (local: Int, remote: SyncSummary)?
    let choose: (FirstSyncChoice) -> Void
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let first {
                Text("The server has \(first.remote.items) items, last written by \(first.remote.writerName) \(plainAgo(first.remote.updatedAt)). This Mac has \(first.local). Nothing has been changed on either side yet. Which should Perch use?")
                    .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
            }
            MaterialListSection(title: nil) {
                choice("Merge both", "Suggested. Keep everything from both. Anything different on both sides is asked about, item by item.", symbol: "arrow.triangle.merge", suggested: true) { choose(.merge) }
                choice("Use the synced copy", "This Mac takes the synced settings. Your current ones are saved to History first, so you can go back.", symbol: "square.and.arrow.down") { choose(.useSyncedCopy) }
                choice("Use this Mac", "Replace the synced copy with this Mac's settings.", symbol: "square.and.arrow.up") { choose(.useThisMac) }
            }
            Spacer(minLength: 0)
            HStack { Spacer(); MaterialButton(title: "Decide later", style: .text) { isPresented = false }.keyboardShortcut(.cancelAction) }
        }
        .padding(.horizontal, 24).padding(.bottom, 20).frame(width: 520, height: 420)
    }

    /// Each answer is an item that is a button. The suggested one, Merge both, comes first, says "Suggested" and has its symbol in the primary colour.
    private func choice(_ title: String, _ detail: String, symbol: String, suggested: Bool = false, action: @escaping () -> Void) -> some View {
        MaterialListItem(headline: title, supporting: detail, action: { action(); isPresented = false }, leading: {
            MaterialListIcon(systemImage: symbol).foregroundStyle(.material(suggested ? AutomationPagesMetrics.grantedMark : .onSurfaceVariant))
        },
                         trailing: { Image(systemName: "chevron.right").accessibilityHidden(true) })
    }
}

// MARK: - Conflicts

struct ConflictSheet: View {
    @Binding var isPresented: Bool
    let conflicts: [SyncConflict]
    let resolve: ([String: SyncChoice]) -> Void
    @State private var picks: [String: SyncChoice] = [:]
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MaterialRowNote(text: "These were changed on this Mac and on another. Nothing has been sent or changed yet.")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(conflicts, id: \.key) { c in
                        let title = SyncItems.title(c.key, deviceName: { DeviceKind($0).title })
                        MaterialListSection(title: nil, tier: .high) {
                            MaterialListBlock(spacing: 8) {
                                Text(title).accessibilityAddTraits(.isHeader)
                                row("This Mac", c.local)
                                row("Synced copy", c.remote)
                                MaterialButtonGroup(label: "Which to keep for \(title)",
                                                    items: [MaterialButtonGroupItem(id: SyncChoice.mine, title: "Keep this Mac's"), MaterialButtonGroupItem(id: SyncChoice.theirs, title: "Use the synced copy")],
                                                    selected: Binding(get: { picks[c.key] }, set: { picks[c.key] = $0 }))
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            ChipFlow(spacing: 8, lineSpacing: 8) {
                MaterialButton(title: "Keep all of this Mac's", style: .text) { for c in conflicts { picks[c.key] = .mine } }.fixedSize()
                MaterialButton(title: "Use all synced", style: .text) { for c in conflicts { picks[c.key] = .theirs } }.fixedSize()
            }
            HStack {
                Spacer()
                MaterialButton(title: "Later", style: .text) { isPresented = false }.keyboardShortcut(.cancelAction)
                MaterialButton(title: "Apply choices", style: .filled) { resolve(picks.compactMapValues { $0 }); isPresented = false }
                    .disabled(conflicts.contains { picks[$0.key] == nil })
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20).frame(width: 640, height: 500)
    }

    private func row(_ who: String, _ value: JSONValue?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(who).font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(.material(.onSurfaceVariant)).frame(width: 96, alignment: .leading)
            Text(value?.briefly(110) ?? "removed").font(.system(size: 12, design: .monospaced)).foregroundStyle(.material(.onSurface)).lineLimit(2).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Restore

struct RestoreSheet: View {
    let inspection: BackupInspection
    let macroAccess: (BackupInspection) -> BackupService.MacroAccess
    /// Restores (with the passphrase typed, if any): nil, or the words of what went wrong.
    let restore: (BackupInspection, String?) -> String?
    let onClose: () -> Void
    @State private var passphrase = ""
    @State private var problem: String?
    /// Worked out once when the sheet opens (it opens the sealed macros to find out, which is slow and must not repeat on every redraw).
    @State private var access: BackupService.MacroAccess?

    private var bundle: PerchBundle { inspection.bundle }
    private var preview: RestorePreview { inspection.preview }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MaterialRowNote(text: "Made on \(bundle.host) · \(bundle.createdAt.formatted(date: .abbreviated, time: .shortened)) · Perch \(bundle.appVersion)")
            if preview.isEmpty {
                SystemStatusCard(tone: .good, symbol: "checkmark.circle", title: "Nothing would change", message: "This Mac already matches that backup.")
            } else {
                ChipFlow(spacing: 8, lineSpacing: 8) {
                    if preview.count(.changed) > 0 { SystemChip(text: "\(preview.count(.changed)) changed", tone: .attention) }
                    if preview.count(.added) > 0 { SystemChip(text: "\(preview.count(.added)) added", tone: .good) }
                    if preview.count(.removed) > 0 { SystemChip(text: "\(preview.count(.removed)) removed", tone: .problem) }
                }
                ScrollView {
                    MaterialListSection(title: nil) {
                        ForEach(preview.entries) { entry in
                            MaterialListBlock(spacing: 2) {
                                HStack {
                                    Text(SyncItems.title(entry.key, deviceName: { DeviceKind($0).title }))
                                    Spacer()
                                    Text(entry.kind.rawValue).foregroundStyle(.material(.onSurfaceVariant))
                                }
                                ForEach(entry.details.prefix(6)) { d in MaterialRowNote(text: "\(d.area): \(d.text)") }
                                if entry.details.count > 6 { MaterialRowNote(text: "…and \(entry.details.count - 6) more") }
                                if entry.key.hasPrefix("keyboard/") { MaterialRowNote(text: "Waits for you to apply it to the keyboard.") }
                            }
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
            if bundle.hasMacros {
                if access == .openedWithSavedPassphrase {
                    MaterialRowNote(text: "This backup has sealed macros. They open with the passphrase saved on this Mac.")
                } else {
                    MaterialTextField(text: $passphrase, label: "Passphrase to include the sealed macros (optional)").secure()
                }
            }
            MaterialRowNote(text: "Your current settings are saved first (a full copy, and each mouse's History), so a restore can be undone.")
            if let problem { MaterialRowNote(text: problem, warning: true) }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                MaterialButton(title: "Cancel", style: .text, action: onClose).keyboardShortcut(.cancelAction)
                MaterialButton(title: "Restore", style: .filled) {
                    if let failure = restore(inspection, passphrase.isEmpty ? nil : passphrase) { problem = failure } else { onClose() }
                }
                .keyboardShortcut(.defaultAction).disabled(preview.isEmpty && passphrase.isEmpty)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 20).frame(width: 600, height: 540)
        .task { access = macroAccess(inspection) }
    }
}
