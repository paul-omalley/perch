import AppKit
import RemapperCore

/// What the settings area needs from the Mac app: values read and written through the same `SettingsStore.config` the settings window binds to (so the
/// engine, the config file, undo, sync and the config revision all see a change as they see a click), the per-computer preferences, and the Keychain's
/// "is there one" answers (a secret is never read).
final class AppSettingsHost: SettingsHost {
    unowned let bridge: HostBridge
    let registry = SettingsRegistry.standard
    init(bridge: HostBridge) { self.bridge = bridge }

    /// `SettingsStore.onConfigDidChange` (HostBridge) bumps the revision and raises `setting.changed` for every write, whoever made it.
    var raisesConfigEvents: Bool { true }
    var supportsResetAll: Bool { true }

    private var store: SettingsStore { bridge.store }

    func deviceIds() -> [String]? {
        bridge.onMain {
            MainActor.assumeIsolated {
                var ids = Set(DeviceKind.allCases.map(\.rawValue))
                ids.formUnion(DeviceCatalog.shared.registeredKinds.map(\.rawValue))
                ids.formUnion(self.store.connectedDevices.map(\.rawValue))
                ids.formUnion(self.store.config.deviceSettings.keys)
                ids.formUnion(self.store.config.deviceOverrides.keys)
                return ids.sorted()
            }
        }
    }

    func read(_ refs: [SettingRef]) -> [SettingReading]? {
        bridge.onMain {
            MainActor.assumeIsolated {
                let config = self.store.config
                return refs.map { ref in
                    guard let d = self.registry.find(ref.key) else { return SettingReading(value: .null) }
                    if d.scopeKind == .computer { return SettingReading(value: ComputerSettings.read(d.key) ?? d.defaultValue) }
                    return ConfigSettings.read(d, in: config, device: ref.device)
                }
            }
        }
    }

    func isSet(_ key: String) -> Bool? { bridge.onMain { MainActor.assumeIsolated { ComputerSettings.isSet(key) } } ?? nil }

    func apply(_ changes: [SettingChange], source: String) -> Result<[SettingApplied], Failure> {
        let result: Result<[SettingApplied], Failure>? = bridge.onMain {
            MainActor.assumeIsolated {
                let (previousSource, _) = self.bridge.swapSource(source)
                defer { _ = self.bridge.swapSource(previousSource) }
                var config = self.store.config
                var configChanges: [(descriptor: SettingDescriptor, ref: SettingRef, value: JSONValue)] = []
                var computer: [(SettingDescriptor, SettingRef, JSONValue)] = []
                for c in changes {
                    guard let d = self.registry.find(c.ref.key) else { return .failure(.notFound(kind: "setting", ref: c.ref.key)) }
                    if d.scopeKind == .computer { computer.append((d, c.ref, c.value)) } else { configChanges.append((d, c.ref, c.value)) }
                }
                let applied: [SettingApplied]
                do { applied = try ConfigSettings.apply(configChanges, to: &config) } catch let f as Failure { return .failure(f) } catch { return .failure(.internalError()) }
                var computerApplied: [SettingApplied] = []
                for (d, ref, value) in computer {
                    let before = ComputerSettings.read(d.key) ?? d.defaultValue
                    let target = value.isNull && !d.isNullable ? d.defaultValue : value
                    if !ConfigSettings.same(before, target) { if let f = ComputerSettings.write(d.key, target) { return .failure(f) } }
                    let after = ComputerSettings.read(d.key) ?? d.defaultValue
                    computerApplied.append(SettingApplied(ref: ref, previous: before, value: after, changed: !ConfigSettings.same(before, after)))
                }
                if config != self.store.config { self.store.config = config }
                // Back in the order they came in.
                var cfg = applied.makeIterator(), cmp = computerApplied.makeIterator()
                return .success(changes.compactMap { c in (self.registry.find(c.ref.key)?.scopeKind == .computer) ? cmp.next() : cfg.next() })
            }
        }
        return result ?? .failure(Failure(.busy, "Perch's main thread did not answer in time.", hint: "Try again in a moment."))
    }

    func saveSafetyCopy(label: String) -> String? {
        bridge.onMain { MainActor.assumeIsolated { PerchItems.saveSafetyCopy(of: self.store.config, label: label)?.path } } ?? nil
    }

    func resetAll(source: String) -> Result<JSONValue, Failure> {
        let result: Result<JSONValue, Failure>? = bridge.onMain {
            MainActor.assumeIsolated {
                let (previousSource, _) = self.bridge.swapSource(source)
                defer { _ = self.bridge.swapSource(previousSource) }
                self.bridge.engine.cancelEverything()
                self.store.config = AppConfig.default       // exactly what "Reset everything to defaults" does
                return .success([:])
            }
        }
        return result ?? .failure(Failure(.busy, "Perch's main thread did not answer in time.", hint: "Try again in a moment."))
    }
}

/// The per-computer preferences that are user settings (docs/schemas/settings/computer.json): where the app keeps them, one place per key.
@MainActor
enum ComputerSettings {
    static func read(_ key: String) -> JSONValue? {
        switch key {
        case "computer.appearance.mode": return .string(AppearanceMode.saved.rawValue)
        case "computer.appearance.menuBarIcon": return .string(MenuBarIcon.saved.rawValue)
        case "computer.appearance.menuBarAwakeStyle": return .string(AwakeIconStyle.saved.rawValue)
        case "computer.appearance.interfaceFont": return .string(InterfaceFontStore.shared.selected.rawValue)
        case "computer.appearance.colourSeed": return .string(ColourSeedStore.shared.selected.rawValue)
        case "computer.appearance.paletteStyle": return .string(PaletteStyleStore.shared.selected.rawValue)
        case "computer.appearance.showInDock": return .bool(DockPresence.enabled)
        case "computer.appearance.hapticFeedback": return .bool(Haptics.enabled)
        case "computer.automation.enabled": return .bool(AutomationService.enabled)
        case "computer.automation.links": return .bool(AutomationService.linksAllowed)
        case "computer.automation.linksAny": return .bool(AutomationService.linksMayRunAnything)
        case "computer.sync.enabled": return .bool(SyncService.shared.settings.enabled)
        case "computer.sync.folder": return .string(SyncService.shared.settings.folder)
        case "computer.sync.username": return .string(SyncService.shared.settings.username)
        case "computer.sync.conditionalWrites": return .bool(SyncService.shared.settings.conditionalWrites)
        case "computer.backup.folder": return BackupService.shared.settings.folderPath.map { .string($0) } ?? .null
        case "computer.backup.automatic": return .bool(BackupService.shared.settings.automatic)
        case "computer.backup.keep": return .num(BackupService.shared.settings.keep)
        case "computer.backup.includeMacros": return .bool(BackupService.shared.settings.includeMacros)
        default: return nil
        }
    }

    /// Whether a secret has a value. Looks at the Keychain item's attributes only, so it never asks for permission.
    static func isSet(_ key: String) -> Bool? {
        switch key {
        case "computer.sync.password": return SyncService.shared.hasSavedPassword
        case "computer.sync.headers": return !SyncService.shared.settings.headers.isEmpty
        case "computer.backup.passphrase": return BackupService.shared.hasSavedPassphrase
        case "computer.automation.token": return !AutomationService.shared.token.isEmpty
        default: return nil
        }
    }

    /// Stores a value that has passed its descriptor's checks. Nil on success.
    static func write(_ key: String, _ value: JSONValue) -> Failure? {
        let s = value.asString, b = value.asBool
        switch key {
        case "computer.appearance.mode": if let s, let v = AppearanceMode(rawValue: s) { AppearanceMode.saved = v; return nil }
        case "computer.appearance.menuBarIcon": if let s, let v = MenuBarIcon(rawValue: s) { MenuBarIcon.saved = v; return nil }
        case "computer.appearance.menuBarAwakeStyle": if let s, let v = AwakeIconStyle(rawValue: s) { AwakeIconStyle.saved = v; return nil }
        case "computer.appearance.interfaceFont": if let s, let v = InterfaceFont(rawValue: s) { InterfaceFontStore.shared.selected = v; return nil }
        case "computer.appearance.colourSeed": if let s, let v = ColourSeed(rawValue: s) { ColourSeedStore.shared.selected = v; return nil }
        case "computer.appearance.paletteStyle": if let s, let v = PaletteStyle(rawValue: s) { PaletteStyleStore.shared.selected = v; return nil }
        case "computer.appearance.showInDock": if let b { DockPresence.enabled = b; return nil }
        case "computer.appearance.hapticFeedback": if let b { Haptics.enabled = b; return nil }
        case "computer.sync.enabled": if let b { SyncService.shared.setEnabled(b, runNow: false); return nil }
        case "computer.sync.folder", "computer.sync.username", "computer.sync.conditionalWrites":
            let cur = SyncService.shared.settings
            var folder = cur.folder, user = cur.username, conditional = cur.conditionalWrites
            if key == "computer.sync.folder", let s { folder = s } else if key == "computer.sync.username", let s { user = s } else if key == "computer.sync.conditionalWrites", let b { conditional = b } else { break }
            SyncService.shared.saveConnection(folder: folder, username: user, headers: cur.headers, password: nil, conditionalWrites: conditional)
            return nil
        case "computer.backup.folder": BackupService.shared.setFolder(s.map { URL(fileURLWithPath: $0, isDirectory: true) }); return nil
        case "computer.backup.automatic": if let b { BackupService.shared.setAutomatic(b); return nil }
        case "computer.backup.keep": if let n = value.asInt { BackupService.shared.setKeep(n); return nil }
        case "computer.backup.includeMacros": if let b { BackupService.shared.setIncludeMacros(b); return nil }
        default: break
        }
        return Failure(.internal, "\(key) could not be stored.")
    }
}
