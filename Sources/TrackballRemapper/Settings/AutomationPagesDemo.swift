import AppKit
import RemapperCore
import SwiftUI

/// Made-up state for the app's own pages (Task 15b: Automation, Backup & Sync and its sheets, Perch Settings, Macros, Typing Test and the Welcome window),
/// for the pictures (`--material-snapshot-shell`) and the accessibility check only. Everything is plain values in memory: the automation server, the
/// Keychain, backup files, the sync server, login items, saved preferences, the macro player and System Settings are never touched, and a page's buttons
/// write a line in `AutomationPictures.recorded` instead. Nothing in the app calls any of this.
@MainActor
enum AutomationPagesDemo {
    enum Scene: String, CaseIterable {
        case automation, automationOff = "automation-off"
        case backup, backupNew = "backup-new", backupFailed = "backup-failed", backupConflicts = "backup-conflicts"
        case backupConnection = "backup-connection", backupFirstSync = "backup-firstsync", backupConflictSheet = "backup-conflict-sheet", backupRestore = "backup-restore"
        case perchSettings = "perch-settings", perchSettingsMissing = "perch-settings-missing"
        case macros, macrosRunning = "macros-running", macrosEmpty = "macros-empty"
        case typing, typingResults = "typing-results"
        case welcome, welcomeMissing = "welcome-missing"

        var isSheet: Bool { [.backupConnection, .backupFirstSync, .backupConflictSheet, .backupRestore, .welcome, .welcomeMissing].contains(self) }
    }

    /// Fills `AutomationPictures` for one scene and opens its page.
    static func apply(_ scene: Scene, store: SettingsStore, nav: SettingsNavigation) {
        AutomationPictures.reset()
        AutomationPictures.active = true
        PresentingPictures.active = true          // a system menu button registers its menu, for the check
        switch scene {
        case .automation, .automationOff:
            AutomationPictures.automation = AutomationModel(enabled: scene == .automation, links: true, linksAny: false,
                                                            toolPath: "/Applications/Perch.app/Contents/Resources/bin/perch", port: 47_210, nativeActionsReady: false)
            nav.openHub(.shared); nav.openAutomation()
        case .backup, .backupNew, .backupFailed, .backupConflicts, .backupConnection, .backupFirstSync, .backupConflictSheet, .backupRestore:
            AutomationPictures.backup = backup(scene)
            nav.openHub(.shared); nav.openBackup()
        case .perchSettings, .perchSettingsMissing:
            AutomationPictures.perchSettings = perchSettings(missing: scene == .perchSettingsMissing)
            nav.openPerchSettings()
        case .macros, .macrosRunning, .macrosEmpty:
            store.config.macroList = scene == .macrosEmpty ? [] : macros
            AutomationPictures.macroAccessibility = scene != .macrosRunning
            if scene == .macrosRunning { AutomationPictures.macrosRunning = ["demo-signoff"] }
            nav.openHub(.shared); nav.openMacros()
        case .typing, .typingResults:
            AutomationPictures.typing = TypingTestModel(demo: scene == .typing ? "running" : "finished")
            nav.openHub(.shared); nav.openTypingTest()
        case .welcome, .welcomeMissing:
            break
        }
    }

    // MARK: Backup & Sync

    private static let now = Date()
    private static let home = "~/Library/CloudStorage/GoogleDrive-you@example.com/My Drive/Apps/Perch"

    static func backup(_ scene: Scene) -> BackupSyncModel {
        let files: [BackupSyncModel.File] = (0..<4).map { i in
            let auto = i != 1
            return .init(url: URL(fileURLWithPath: "/tmp/perch-demo/Perch \(auto ? "auto " : "")2026-11-\(18 - i).perch"), date: now.addingTimeInterval(-Double(i) * 86_400 - 3600),
                         size: 48_000 + i * 1200, isAutomatic: auto)
        }
        let sync = BackupSyncModel.Sync(folder: "https://sync.example.com/perch-sync", username: "perch", enabled: true, isConfigured: true, headers: "", hasSavedPassword: true)
        var model = BackupSyncModel(status: .upToDate(now.addingTimeInterval(-120)), syncDetail: "Sent 2 changes and took 1 from the MacBook Air.", lastBackup: now.addingTimeInterval(-3600),
                                    folder: home, folderIsGoogleDrive: true, folderExists: true, includeMacros: true, hasSavedPassphrase: true, automatic: true, keep: 14,
                                    lastError: nil, files: files, sync: sync,
                                    waiting: [.init(id: "keyboard:4F57:4110", name: "QK Alice Duo", source: "the MacBook Air", date: now.addingTimeInterval(-5400), includesMacros: true)],
                                    firstSync: nil, conflicts: [])
        switch scene {
        case .backupNew:
            model.status = .off; model.syncDetail = nil; model.lastBackup = nil; model.includeMacros = false; model.hasSavedPassphrase = false
            model.automatic = false; model.files = []; model.sync = nil; model.waiting = []; model.folder = "~/Documents/Perch Backups"; model.folderIsGoogleDrive = false
        case .backupFailed:
            model.status = .failed("The synced copy changed while Perch was working, five times in a row. [read etag \"a1\", server said 412]")
            model.hasSavedPassphrase = false; model.waiting = []
            model.lastError = "The last automatic backup could not be written: the folder is not there."
        case .backupConflicts, .backupConflictSheet:
            model.status = .conflicts; model.waiting = []
            model.conflicts = [SyncConflict(key: "global/keepAwake", local: .object(["defaultMinutes": .number(30)]), remote: .object(["defaultMinutes": .number(60)])),
                               SyncConflict(key: "global/scroll", local: .object(["speed": .number(3)]), remote: nil)]
        case .backupFirstSync:
            model.status = .needsChoice; model.waiting = []
            model.firstSync = (local: 18, remote: SyncSummary(items: 21, writerName: "MacBook Air", updatedAt: now.addingTimeInterval(-7200)))
        default: break
        }
        return model
    }

    /// A restore's inspection made from made-up items (no file is read).
    static var inspection: BackupInspection {
        let bundle = PerchBundle(createdAt: now.addingTimeInterval(-86_400), appVersion: "3.4.0", host: "MacBook Air",
                                 items: ["global/keepAwake": .object(["defaultMinutes": .number(60)]), "global/mirror": .object(["shape": .string("squircle")]),
                                         "global/zoomTools": .object(["breakMinutes": .number(10)])])
        let preview = BackupRestore.preview(incoming: bundle.items, current: ["global/keepAwake": .object(["defaultMinutes": .number(30)]),
                                                                              "global/zoomTools": .object(["breakMinutes": .number(10)]),
                                                                              "device/mxMaster3S": .object(["dpi": .number(1600)])])
        return BackupInspection(file: URL(fileURLWithPath: "/tmp/perch-demo/Perch 2026-11-17.perch"), bundle: bundle, preview: preview)
    }

    static var testReport: WebDAVClient.TestReport {
        WebDAVClient.TestReport(steps: [.init(title: "Reach the server", ok: true, detail: "https, answered in 84 ms"), .init(title: "Sign in", ok: true, detail: ""),
                                        .init(title: "Write and read back a test file", ok: true, detail: "The server refuses a write over a copy that changed.")],
                                ok: true, supportsConditionalWrites: true, folderWasMissing: false, summary: "Everything works. Save to turn on sync.", diagnostics: "PROPFIND 207\nPUT 201\nGET 200")
    }

    /// A sheet drawn in a stand-in for its window (as the workspace sheets are), with made-up values and recording actions.
    static func sheetView(_ scene: Scene) -> (view: AnyView, width: CGFloat) {
        if scene == .welcome || scene == .welcomeMissing { return welcomeView(scene) }
        let actions = BackupSyncPictures.actions
        let model = backup(scene)
        func stand<V: View>(_ title: String, width: CGFloat, _ content: V) -> (view: AnyView, width: CGFloat) {
            let sheet = MaterialSheet(title: title, kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) { content }
                .background(.material(MaterialSheetMetrics.container(kind: .centred)))
            return (AnyView(sheet.frame(width: width)), width)
        }
        switch scene {
        case .backupConnection:
            return stand("Connect to your WebDAV folder", width: 560, ConnectionSheet(isPresented: .constant(true), start: model.sync, test: actions.testConnection, save: actions.saveConnection))
        case .backupFirstSync:
            return stand("A synced copy already exists", width: 520, FirstSyncSheet(isPresented: .constant(true), first: model.firstSync, choose: actions.chooseFirst))
        case .backupConflictSheet:
            return stand("Pick which version to keep", width: 640, ConflictSheet(isPresented: .constant(true), conflicts: model.conflicts, resolve: actions.resolve))
        default:
            return stand("Restore this backup?", width: 600, RestoreSheet(inspection: inspection, macroAccess: actions.macroAccess, restore: actions.restore, onClose: {}))
        }
    }

    static func sheetVariant(_ scene: Scene, dark: Bool, contrast: MaterialContrast) -> MaterialSnapshot.Variant {
        let size: (w: CGFloat, h: CGFloat)
        switch scene {
        case .welcome, .welcomeMissing: size = (540, 760)
        case .backupConnection: size = (560, 640)
        case .backupFirstSync: size = (520, 500)
        case .backupConflictSheet: size = (640, 580)
        default: size = (600, 620)
        }
        return MaterialSnapshot.Variant(dark: dark, contrast: contrast, width: size.w, height: size.h)
    }

    // MARK: Macros

    /// Three macros: a sign-off that types, waits and presses a key; a mute that holds a shortcut; and one that repeats a click and a scroll.
    static var macros: [PerchMacro] {
        [PerchMacro(id: "demo-signoff", name: "Sign-off", steps: [.text("Kind regards,"), .wait(100), .key(0x04)]),
         PerchMacro(id: "demo-mute", name: "Zoom mute", mode: .toggle, steps: [.key(0xE3, .down), .key(0x04), .key(0xE3, .up)]),
         PerchMacro(id: "demo-paste", name: "Paste three times", mode: .repeatCount, repeatCount: 3, gapMs: 50,
                    steps: [.mouse(.left, .click, count: 2), .scroll(y: -3), .action(ActionSpec(.shortcut))])]
    }

    // MARK: Welcome

    static func welcomeView(_ scene: Scene) -> (view: AnyView, width: CGFloat) {
        let model = WelcomeModel(accessibility: scene == .welcome, inputMonitoring: false, screenRecording: false, login: .on, logiRunning: scene == .welcomeMissing)
        return (AnyView(WelcomeView(model: model, actions: .recording).frame(width: 540, height: 760)), 540)
    }

    // MARK: Perch Settings

    static func perchSettings(missing: Bool) -> PerchSettingsModel {
        PerchSettingsModel(accessibility: true, inputMonitoring: !missing, screenRecording: !missing, conflicts: missing ? ["Logi Options+"] : [],
                           appearance: .system, menuBarIcon: MenuBarIcon.allCases.first ?? MenuBarIcon.saved, awakeIcon: AwakeIconStyle.allCases.first ?? AwakeIconStyle.saved,
                           dockWhileOpen: true, colourSeed: .perchGreen, paletteStyle: .vivid, font: .robotoFlex, haptics: true, login: missing ? .needsApproval : .on)
    }

    /// How tall a page's picture is: the whole page, so every section is seen. Nil for a scene this does not draw.
    static func height(_ scene: Scene, width: CGFloat) -> CGFloat {
        let narrow = width < 900
        switch scene {
        case .automation: return narrow ? 2500 : 2250
        case .automationOff: return 800
        case .backup: return narrow ? 2050 : 1900
        case .backupNew: return narrow ? 1500 : 1300
        case .backupFailed: return narrow ? 2200 : 1900
        case .backupConflicts: return narrow ? 1700 : 1500
        case .perchSettings, .perchSettingsMissing: return narrow ? 3100 : 2150
        case .macros: return narrow ? 1750 : 1650
        case .macrosRunning: return narrow ? 1750 : 1650
        case .macrosEmpty: return 900
        case .typing: return narrow ? 1300 : 1200
        case .typingResults: return narrow ? 1900 : 1550
        default: return 800
        }
    }
}

/// The Backup & Sync page's actions for the pictures and the check: each writes a line down and answers with made-up values (a test that works, a backup
/// written, nothing wrong); none reaches a file, the Keychain or a server.
@MainActor
enum BackupSyncPictures {
    static var actions: BackupSyncActions {
        let r = AutomationPictures.record
        return BackupSyncActions(
            refresh: { r("backup.refresh") }, chooseFolder: { r("backup.chooseFolder") }, revealFolder: { r("backup.revealFolder") },
            setIncludeMacros: { r("backup.includeMacros \($0)") }, savePassphrase: { r("backup.savePassphrase \($0.count)"); AutomationPictures.backup?.hasSavedPassphrase = true; return true },
            forgetPassphrase: { r("backup.forgetPassphrase"); AutomationPictures.backup?.hasSavedPassphrase = false }, backUpNow: { r("backup.now \($0 == nil ? "saved" : "typed")"); return nil },
            chooseRestoreFile: { r("backup.chooseRestoreFile"); return nil }, inspect: { r("backup.inspect \($0.lastPathComponent)"); return AutomationPagesDemo.inspection },
            setAutomatic: { r("backup.automatic \($0)") }, setKeep: { r("backup.keep \($0)") }, setSyncEnabled: { r("sync.enabled \($0)") },
            syncNow: { r("sync.now") }, disconnect: { r("sync.disconnect") },
            waitingChanges: { r("backup.waitingChanges \($0)"); return ["Layer 0: Q is now Esc", "Layer 1: F1 is now Brightness down"] },
            applyWaiting: { r("backup.applyWaiting \($0)"); return ("Wrote 2 keys and read them back.", true) },
            keepKeyboard: { r("backup.keepKeyboard \($0)") },
            testConnection: { address, user, _, _ in r("sync.test \(address) \(user)"); return AutomationPagesDemo.testReport },
            saveConnection: { folder, user, _, password, conditional in r("sync.save \(folder) \(user) \(password.isEmpty ? "kept" : "typed") \(conditional)") },
            chooseFirst: { r("sync.first \($0.rawValue)") }, resolve: { choices in r("sync.resolve " + choices.keys.sorted().map { "\($0)=\(choices[$0]?.rawValue ?? "-")" }.joined(separator: ",")) },
            macroAccess: { _ in .none }, restore: { _, p in r("backup.restore \(p == nil ? "nopass" : "pass")"); return nil })
    }
}
