import AppKit
import RemapperCore
import SwiftUI
import UniformTypeIdentifiers

/// The Script section: the open script (its words, time, where it came from, Use raw text and what the cleaner removed), the ways in (drop a
/// file, Open file, Paste) and the library, grouped Pinned, From files and Pasted. Every file is read on the importer's queue, never on the
/// main thread, and the view never touches the disk: the library and whether each source file still exists come from `TeleprompterPageState`'s
/// background read.
struct TeleprompterScriptSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var state: TeleprompterPageState
    @State private var renaming: String?
    @State private var pendingDelete: ScriptRef?
    @State private var showRemoved = false
    @State private var report: (key: ReportKey, removed: [RemovedItem])?
    @State private var dropTargeted = false

    /// A script waiting for the delete question.
    struct ScriptRef: Identifiable { let id: String; let title: String; let hasFile: Bool }

    /// What the cleaning report was made from, so it is made again only when one of these changes.
    private struct ReportKey: Equatable {
        var id: String, length: Int, modified: Date?, useRaw: Bool, options: CleanerOptions
    }

    /// The file kinds the Open panel offers (anything else dropped is tried as text).
    static let fileTypes: [UTType] = ["txt", "text", "md", "markdown", "docx", "rtf", "rtfd", "odt", "pdf", "pptx", "html", "htm"]
        .compactMap { UTType(filenameExtension: $0) } + [.plainText]

    private var home: String { NSHomeDirectory() }

    var body: some View {
        Group {
            MaterialSettingsSection("Script", footer: "A script from a file remembers the file: when the file changes, the script is read again the next time you open it, and your place is kept. Pasted scripts are removed 30 days after you last opened them unless you pin them.") {
                currentScript
                importBlock
            }
            ForEach(TeleprompterLibraryGroups.make(state.scripts), id: \.id) { group in
                MaterialSettingsSection(group.title) {
                    ForEach(group.scripts, id: \.id) { script in row(script) }
                }
            }
        }
        .materialNativeDialog(item: $pendingDelete) { ref in
            .confirmation("Delete \u{201C}\(ref.title)\u{201D}?",
                          message: ref.hasFile ? "It is removed from the teleprompter's library. The file it came from is not touched."
                                               : "It is removed from the teleprompter's library. Pasted text cannot be brought back.",
                          confirmTitle: "Delete", isDestructive: true) {
                TeleprompterService.shared.deleteScript(id: ref.id)
                state.reload()
                state.refreshLibrary()
            }
        }
    }

    // MARK: The open script

    @ViewBuilder private var currentScript: some View {
        if let open = state.open {
            MaterialListItem(headline: open.title,
                             supporting: TeleprompterPageText.summary(words: state.words, wpm: store.config.teleprompter.wpm) + "\n"
                                 + TeleprompterPageText.source(path: open.sourcePath, home: home, exists: state.openSourceExists),
                             leading: { MaterialListIcon(systemImage: "text.alignleft") })
            MaterialListItem(headline: TeleprompterPageText.place(position: state.position, wordCount: state.words),
                             supporting: "Opening a script again carries on from where you left it.",
                             leading: { MaterialListIcon(systemImage: "arrow.up.to.line") },
                             trailing: {
                                 MaterialButton(title: "Start from the top", style: .tonal, size: .small) {
                                     TeleprompterService.shared.startFromTop()
                                     state.reload()
                                 }
                                 .disabled(state.words == 0 || state.position <= 0)
                             })
            MaterialSwitchItem("Use raw text", supporting: "Read this script exactly as it was imported, with no cleaning",
                               isOn: Binding(get: { state.open?.useRaw ?? false },
                                             set: { on in TeleprompterService.shared.updateScript(id: open.id) { $0.useRaw = on }; state.reload() }))
            MaterialDisclosureItem(title: "What was removed", supporting: report?.key == key(open) ? reportSummary(open) : nil, isExpanded: $showRemoved)
            if showRemoved { removedList(open) }
        } else {
            MaterialNoteItem(text: "No script is open. Drop a file below, open one, or paste some text.")
        }
    }

    private func key(_ s: StoredScript) -> ReportKey {
        ReportKey(id: s.id, length: s.raw.utf8.count, modified: s.sourceModified, useRaw: s.useRaw, options: store.config.teleprompter.cleaner)
    }

    private func reportSummary(_ s: StoredScript) -> String {
        s.useRaw ? "Use raw text is on, so nothing is removed." : TeleprompterPageText.removedSummary(report?.removed ?? [])
    }

    @ViewBuilder private func removedList(_ open: StoredScript) -> some View {
        let k = key(open)
        MaterialListBlock(spacing: 6) {
            if let report, report.key == k {
                MaterialRowNote(text: reportSummary(open))
                if !open.useRaw {
                    ForEach(Array(report.removed.prefix(40).enumerated()), id: \.offset) { _, item in
                        MaterialRowNote(text: TeleprompterPageText.ruleTitle(item.rule) + ": " + Self.oneLine(item.text))
                    }
                    if report.removed.count > 40 { MaterialRowNote(text: "and \(report.removed.count - 40) more") }
                }
            } else {
                MaterialRowNote(text: "Checking the script…")
            }
        }
        .task(id: k) {
            // The cleaner runs off the main thread: a long script takes a moment.
            let raw = open.raw, options = k.options
            let removed = await Task.detached(priority: .userInitiated) { ScriptCleaner.clean(raw, options: options).removed }.value
            report = (k, removed)
        }
    }

    private static func oneLine(_ text: String) -> String {
        let flat = text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        return flat.count > 140 ? String(flat.prefix(140)) + "…" : flat
    }

    // MARK: Import

    private var importBlock: some View {
        MaterialListBlock(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 18)).accessibilityHidden(true)
                Text(dropTargeted ? "Let go to import the file" : "Drop a file here to import it")
            }
            MaterialRowNote(text: "Text, Markdown, Word, RTF, OpenDocument, PDF with a text layer, PowerPoint speaker notes and HTML slide decks.")
            HStack(spacing: 8) {
                MaterialButton(title: "Open file…", systemImage: "folder", style: .tonal, size: .small) { chooseFile() }
                MaterialButton(title: "Paste", systemImage: "doc.on.clipboard", style: .tonal, size: .small) { state.paste() }
            }
            .disabled(state.importing != nil)
            if let name = state.importing {
                MaterialLinearProgress(value: nil, label: "Importing \(name)")
                MaterialRowNote(text: "Reading \(name)…")
            }
            if let message = state.importMessage { MaterialRowNote(text: message + ". The open script is unchanged.", warning: true) }
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .foregroundStyle(.material(.primary)).opacity(dropTargeted ? 1 : 0).allowsHitTesting(false))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            state.importFile(url)
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.fileTypes
        panel.message = "Choose a script to import"
        panel.prompt = "Import"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { state.importFile(url) }
        }
    }

    // MARK: The library

    @ViewBuilder private func row(_ s: ScriptSummary) -> some View {
        let isOpen = s.id == state.open?.id
        if renaming == s.id {
            MaterialListBlock { ScriptRenameField(id: s.id, name: s.title, editing: $renaming, done: { state.reload(); state.refreshLibrary() }) }
        } else {
            MaterialListItem(headline: s.title, supporting: supporting(s, isOpen: isOpen), isSelected: isOpen,
                             leading: { MaterialListIcon(systemImage: s.sourcePath == nil ? "doc.on.clipboard" : "doc.text") },
                             trailing: {
                                 HStack(spacing: 4) {
                                     MaterialActionMenuButton(look: .icon(systemImage: "ellipsis"), label: "More for \(s.title)",
                                                              entries: { TeleprompterScriptMenu.entries(s) }) { choose($0, s) }
                                     MaterialButton(title: isOpen ? "Open now" : "Open", style: .tonal, size: .small) {
                                         state.openScript(id: s.id)
                                     }
                                     .accessibilityLabel(isOpen ? "\(s.title) is open" : "Open \(s.title)")
                                     .disabled(isOpen)
                                 }
                             })
        }
    }

    private func supporting(_ s: ScriptSummary, isOpen: Bool) -> String {
        var line = TeleprompterPageText.source(path: s.sourcePath, home: home, exists: s.sourceExists)
        if s.sourcePath == nil, !s.pinned { line += ". " + TeleprompterPageText.recentNote(lastOpened: s.lastOpened, now: Date()) }
        if s.useRaw { line += ". Raw text" }
        return line
    }

    private func choose(_ id: String, _ s: ScriptSummary) {
        switch id {
        case "rename": renaming = s.id
        case "pin":
            TeleprompterService.shared.updateScript(id: s.id) { $0.pinned.toggle() }
            state.reload()
            state.refreshLibrary()
        case "reload": TeleprompterService.shared.reloadFromFile(id: s.id)
        case "reveal": if let path = s.sourcePath { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        case "delete": pendingDelete = ScriptRef(id: s.id, title: s.title, hasFile: s.sourcePath != nil)
        default: break
        }
    }
}

/// A script's name as a field (Rename): kept on Return or when you click away; an empty name changes nothing.
private struct ScriptRenameField: View {
    let id: String
    let name: String
    @Binding var editing: String?
    let done: () -> Void
    @State private var draft = ""

    var body: some View {
        MaterialTextField(text: $draft, label: "Name")
            .autofocused()
            .onFocusChange { now in if !now { commit() } }
            .onSubmit { commit() }
            .onAppear { draft = name }
    }

    private func commit() {
        guard editing == id else { return }
        editing = nil
        let title = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !title.isEmpty, title != name else { return }
        TeleprompterService.shared.updateScript(id: id) { $0.title = title }
        done()
    }
}
