import Foundation
import AppKit
import RemapperCore

/// Saves the mice Perch has registered (`devices.json`) and their photos (`device-art/`), next to
/// the config file, and keeps `DeviceCatalog` in step with what is on disk.
enum DeviceRegistryStore {
    private struct File: Codable {
        var order: [String]
        var devices: [String: DeviceTraits]
        var ignored: [String]?
    }

    static var folder: URL {
        // For tests: keep the registry somewhere else.
        if let override = ProcessInfo.processInfo.environment["PERCH_REGISTRY_DIR"] { return URL(fileURLWithPath: override, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrackballRemapper", isDirectory: true)
    }
    static var fileURL: URL { folder.appendingPathComponent("devices.json") }
    static var artFolder: URL { folder.appendingPathComponent("device-art", isDirectory: true) }

    static func artURL(for name: String) -> URL { artFolder.appendingPathComponent(name) }

    /// Reads `devices.json` into the catalog. A missing file is normal (nothing registered yet); a
    /// damaged one is left alone and logged.
    static func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            let file = try JSONDecoder().decode(File.self, from: data)
            DeviceCatalog.shared.load(file.devices, order: file.order, ignored: file.ignored ?? [])
            Log.info("registered mice: \(file.order.joined(separator: ", "))")
        } catch {
            Log.info("devices.json could not be read, ignoring it this run (left untouched): \(error)")
        }
    }

    static func save() {
        let snap = DeviceCatalog.shared.snapshot()
        let file = File(order: snap.order, devices: snap.entries, ignored: snap.ignored.isEmpty ? nil : snap.ignored)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try encoder.encode(file).write(to: fileURL, options: .atomic)
        } catch {
            Log.info("could not save devices.json: \(error)")
        }
    }

    /// Copies a photo into the art folder for `kind` and returns the stored file name. Only images
    /// are accepted, and they are re-encoded as PNG so nothing else is ever kept or shown.
    static func storePhoto(_ image: Data, for kind: DeviceKind) -> String? {
        guard image.count <= 20_000_000, let rep = NSBitmapImageRep(data: image),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let name = "\(kind.rawValue)-\(Int(Date().timeIntervalSince1970)).png"
        do {
            try FileManager.default.createDirectory(at: artFolder, withIntermediateDirectories: true)
            try png.write(to: artURL(for: name), options: .atomic)
            return name
        } catch {
            Log.info("could not store the photo: \(error)")
            return nil
        }
    }

    /// Forgets a registered mouse and saves the registry, but keeps its photo file: used when its settings move to a built-in kind,
    /// so an Undo (or a look in History) still finds the picture.
    static func forgetKeepingPhoto(_ kind: DeviceKind) {
        DeviceCatalog.shared.forget(kind)
        save()
    }

    static func removePhoto(named name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: artURL(for: name))
    }
}

/// Logitech kind moves the person has undone (`LogitechKindMigration`), by the old kind's ID. Kept in UserDefaults, not in the config,
/// so the Undo's own restore of the config cannot wipe it and it is never synced or backed up into another Mac's file. A declined move
/// is never offered again on this Mac.
enum LogitechMigrationDeclines {
    private static let key = "logitechKindMigrationDeclined"

    static var kinds: Set<DeviceKind> { Set((UserDefaults.standard.stringArray(forKey: key) ?? []).map { DeviceKind($0) }) }

    static func add(_ kinds: [DeviceKind]) {
        let all = Set(UserDefaults.standard.stringArray(forKey: key) ?? []).union(kinds.map(\.rawValue))
        UserDefaults.standard.set(all.sorted(), forKey: key)
    }
}
