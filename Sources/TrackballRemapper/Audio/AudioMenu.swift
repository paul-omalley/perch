import AppKit
import RemapperCore

/// The Output Device and Input Device submenus for the menu bar. Built from the plain menu model and two callbacks, so it knows nothing
/// about the controller and the Material panel can reuse the model. Rebuilt every time the menu opens, so the checkmarks match the system.
@MainActor
enum AudioMenu {
    /// What a device or Mute item carries in `representedObject`: which device and scope it is for, and what clicking it does.
    final class Payload: NSObject {
        let uid: String
        let scope: AudioScope
        fileprivate let run: () -> Void
        init(uid: String, scope: AudioScope, run: @escaping () -> Void) { self.uid = uid; self.scope = scope; self.run = run }
    }

    /// Menu items keep their target unretained, so one shared object receives every click and hands it to the item's payload.
    private final class Responder: NSObject {
        static let shared = Responder()
        @objc func fire(_ sender: NSMenuItem) { (sender.representedObject as? Payload)?.run() }
    }

    /// The two parent items, or nil when there is nothing to show (the feature is off, or no device is listed and no default is hidden).
    static func items(model: AudioMenuModel,
                      onChoose: @escaping (String, AudioScope) -> Void,
                      onMute: @escaping (String, AudioScope, Bool) -> Void) -> (output: NSMenuItem, input: NSMenuItem)? {
        guard !model.outputs.isEmpty || !model.inputs.isEmpty || model.hiddenDefaultOutput != nil || model.hiddenDefaultInput != nil else { return nil }
        let output = parent("Output Device", symbol: "speaker.wave.2", scope: .output, rows: model.outputs, hiddenDefault: model.hiddenDefaultOutput,
                            onChoose: onChoose, onMute: onMute)
        let input = parent("Input Device", symbol: "mic", scope: .input, rows: model.inputs, hiddenDefault: model.hiddenDefaultInput,
                           onChoose: onChoose, onMute: onMute)
        return (output, input)
    }

    private static func parent(_ title: String, symbol: String, scope: AudioScope, rows: [AudioMenuRow], hiddenDefault: String?,
                               onChoose: @escaping (String, AudioScope) -> Void,
                               onMute: @escaping (String, AudioScope, Bool) -> Void) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        let menu = NSMenu()
        if let hiddenDefault {
            let now = NSMenuItem(title: "Now: \(hiddenDefault) (hidden)", action: nil, keyEquivalent: "")
            now.isEnabled = false
            menu.addItem(now)
        }
        if rows.isEmpty && hiddenDefault == nil {
            let none = NSMenuItem(title: "No devices", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for row in rows {
            let device = clickable(row.title, uid: row.uid, scope: scope) { onChoose(row.uid, scope) }
            device.state = row.isDefault ? .on : .off
            menu.addItem(device)
        }
        let muteRows = rows.filter { $0.muteControl != .none }
        if !muteRows.isEmpty {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for row in muteRows {
                let mute = clickable("Mute \(row.title)", uid: row.uid, scope: scope) { onMute(row.uid, scope, !row.isMuted) }
                mute.state = row.isMuted ? .on : .off
                if row.muteControl == .volumeOnly { mute.toolTip = "This device has no mute switch, so Perch turns its volume down to 0." }
                menu.addItem(mute)
            }
        }
        parent.submenu = menu
        return parent
    }

    private static func clickable(_ title: String, uid: String, scope: AudioScope, run: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(Responder.fire(_:)), keyEquivalent: "")
        item.target = Responder.shared
        item.representedObject = Payload(uid: uid, scope: scope, run: run)
        return item
    }
}
