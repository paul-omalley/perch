import Foundation

// Undo instead of "are you sure?": a delete that can be taken back acts at once, and the window offers Undo for ten seconds. Each edit
// here is a pure function on `AppConfig`: it makes the change and hands back a `ConfigUndo` holding exactly what it replaced, so
// `restore(into:)` puts the file back as it was (the tests compare the whole config). The Mac and Windows follow the same list; the
// classification of which actions undo and which still ask is in docs/design-system.md.

/// The parts of `AppConfig` an undoable edit touched, as they were before it.
public struct ConfigUndo: Equatable, Sendable {
    public enum Slice: String, CaseIterable, Sendable {
        case workspaces, scenes, macros, profiles, deviceSettings, deviceOverrides, keepAwakeSchedules, home, deskKvm
    }

    public private(set) var workspaces: [Workspace]?
    public private(set) var scenes: [PerchScene]?
    public private(set) var macros: [PerchMacro]??
    public private(set) var profiles: [BindingProfile]?
    public private(set) var deviceSettings: [String: DeviceSettings]?
    public private(set) var deviceOverrides: [String: DeviceOverrides]?
    public private(set) var keepAwakeSchedules: [KeepAwakeSchedule]?
    public private(set) var home: HomeSettings?
    public private(set) var deskKvm: DeskKvmSettings?

    public init() {}

    /// What the given parts are now.
    public static func capture(_ slices: Set<Slice>, from config: AppConfig) -> ConfigUndo {
        var u = ConfigUndo()
        for s in slices {
            switch s {
            case .workspaces: u.workspaces = config.workspaces
            case .scenes: u.scenes = config.scenes
            case .macros: u.macros = .some(config.macros)
            case .profiles: u.profiles = config.profiles
            case .deviceSettings: u.deviceSettings = config.deviceSettings
            case .deviceOverrides: u.deviceOverrides = config.deviceOverrides
            case .keepAwakeSchedules: u.keepAwakeSchedules = config.keepAwake.schedules
            case .home: u.home = config.home
            case .deskKvm: u.deskKvm = config.deskKvm
            }
        }
        return u
    }

    /// Puts every captured part back exactly as it was. Parts that were not captured are left alone, so a change made since to anything else stays.
    public func restore(into config: inout AppConfig) {
        if let workspaces { config.workspaces = workspaces }
        if let scenes { config.scenes = scenes }
        if let macros { config.macros = macros }
        if let profiles { config.profiles = profiles }
        if let deviceSettings { config.deviceSettings = deviceSettings }
        if let deviceOverrides { config.deviceOverrides = deviceOverrides }
        if let keepAwakeSchedules { config.keepAwake.schedules = keepAwakeSchedules }
        if let home { config.home = home }
        if let deskKvm { config.deskKvm = deskKvm }
    }

    public var isEmpty: Bool {
        workspaces == nil && scenes == nil && macros == nil && profiles == nil && deviceSettings == nil && deviceOverrides == nil && keepAwakeSchedules == nil && home == nil && deskKvm == nil
    }
}

/// The reversible deletions. Each returns the undo, or nil if there was nothing to delete (so no toast is shown for a no-op).
public enum ConfigEdits {
    /// Delete a workspace. Its apps and windows are not touched; a Home tile for it simply stops showing.
    public static func deleteWorkspace(_ id: String, in config: inout AppConfig) -> ConfigUndo? {
        guard config.workspaces.contains(where: { $0.id == id }) else { return nil }
        let undo = ConfigUndo.capture([.workspaces], from: config)
        config.workspaces.removeAll { $0.id == id }
        return undo
    }

    /// Delete a scene. Its Home tile simply stops showing.
    public static func deleteScene(_ id: String, in config: inout AppConfig) -> ConfigUndo? {
        guard config.scenes.contains(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else { return nil }
        let undo = ConfigUndo.capture([.scenes], from: config)
        config.scenes.removeAll { $0.id.caseInsensitiveCompare(id) == .orderedSame }
        return undo
    }

    /// Delete a Desk KVM preset. Its Home tile simply stops showing.
    public static func deleteDeskKvmPreset(_ id: String, in config: inout AppConfig) -> ConfigUndo? {
        guard config.deskKvm.presets.contains(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else { return nil }
        let undo = ConfigUndo.capture([.deskKvm], from: config)
        config.deskKvm.presets.removeAll { $0.id.caseInsensitiveCompare(id) == .orderedSame }
        return undo
    }

    /// Take one or more apps out of a workspace.
    public static func removeWorkspaceItems(_ itemIDs: Set<String>, from workspaceID: String, in config: inout AppConfig) -> ConfigUndo? {
        guard let w = config.workspaces.firstIndex(where: { $0.id == workspaceID }),
              config.workspaces[w].items.contains(where: { itemIDs.contains($0.id) }) else { return nil }
        let undo = ConfigUndo.capture([.workspaces], from: config)
        config.workspaces[w].items.removeAll { itemIDs.contains($0.id) }
        return undo
    }

    /// Delete a macro. Bindings that played it stay (and show "Macro not found" until another is chosen), so only the macro list is captured.
    public static func deleteMacro(_ id: String, in config: inout AppConfig) -> ConfigUndo? {
        let wanted = id.lowercased()
        guard config.macroList.contains(where: { $0.id.lowercased() == wanted }) else { return nil }
        let undo = ConfigUndo.capture([.macros], from: config)
        config.removeMacro(withID: id)
        return undo
    }

    /// Remove an app's profile (its own button or gesture choices, for every device).
    public static func removeAppProfiles(_ appID: String, in config: inout AppConfig) -> ConfigUndo? {
        guard config.profiles.contains(where: { $0.app == appID }) else { return nil }
        let undo = ConfigUndo.capture([.profiles], from: config)
        config.profiles.removeAll { $0.app == appID }
        return undo
    }

    /// The configuration half of forgetting a device: its own settings, its overrides and its app profiles. (The registry entry and the photo
    /// are the app's to keep for the undo; they are not part of the config file.)
    public static func forgetDevice(_ key: String, in config: inout AppConfig) -> ConfigUndo {
        let undo = ConfigUndo.capture([.deviceSettings, .deviceOverrides, .profiles], from: config)
        config.deviceSettings[key] = nil
        config.deviceOverrides[key] = nil
        config.profiles.removeAll { $0.device?.rawValue == key }
        return undo
    }

    /// Delete one Keep Awake schedule.
    public static func deleteKeepAwakeSchedule(at index: Int, in config: inout AppConfig) -> ConfigUndo? {
        guard config.keepAwake.schedules.indices.contains(index) else { return nil }
        let undo = ConfigUndo.capture([.keepAwakeSchedules], from: config)
        config.keepAwake.schedules.remove(at: index)
        return undo
    }

    /// Put Home's quick actions back to the usual set.
    public static func resetQuickActions(in config: inout AppConfig) -> ConfigUndo? {
        guard config.home != HomeSettings() else { return nil }
        let undo = ConfigUndo.capture([.home], from: config)
        config.home.reset()
        return undo
    }

    /// Take one quick action off Home.
    public static func removeQuickAction(_ id: String, in config: inout AppConfig) -> ConfigUndo? {
        guard config.home.quickActions.contains(id) else { return nil }
        let undo = ConfigUndo.capture([.home], from: config)
        config.home.set(id, on: false)
        return undo
    }
}
