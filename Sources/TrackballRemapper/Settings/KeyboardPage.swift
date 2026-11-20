import AppKit
import RemapperCore
import SwiftUI

/// Keyboard: what the whole Mac's keyboard does, which for now is the Hyper key (Command, Option, Control and Shift held together by one key, Caps Lock
/// by default). See docs/hyper-key.md. The switch, the key and the tap action are saved settings (`hyperKey.*`); the status line is the controller's
/// own report of whether the keyboards were remapped. Under `PresentingPictures.active` the status and the Karabiner note are made up and nothing is run.
struct KeyboardPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var hyper = HyperKeyController.shared
    @State private var capture = ShortcutCapture()
    @State private var choosing = false
    @State private var chooseNotice: String?

    /// What the key menu offers: the five named keys, any other key chosen earlier, and "Another key…" (which records one).
    private enum Choice: Hashable { case source(HyperSource), another }

    private var settings: HyperKeySettings { store.config.hyperKey }
    private var status: HyperKeyStatus { PresentingPictures.hyperStatus ?? hyper.status }
    private var karabiner: Bool { PresentingPictures.karabiner ?? HyperKeyController.karabinerRunning }

    private var bindingKeyCodes: Set<Int> {
        var codes = Set(store.config.bindings.filter { $0.trigger.kind == .key }.map(\.trigger.value))
        for p in store.config.profiles { codes.formUnion(p.bindings.filter { $0.trigger.kind == .key }.map(\.trigger.value)) }
        return codes
    }

    private var options: [(value: Choice, title: String)] {
        var list: [(value: Choice, title: String)] = HyperSource.presets.map { (.source($0), $0.title) }
        if !HyperSource.presets.contains(settings.source) { list.append((.source(settings.source), settings.source.title)) }
        list.append((.another, "Another key…"))
        return list
    }

    /// What a tap on its own can do (`HyperTapAction.offered`).
    private var tapOptions: [(value: HyperTapAction, title: String)] {
        HyperTapAction.offered(source: settings.source, saved: settings.tapAction).map { ($0, $0.title) }
    }

    private var tapKeyCode: Binding<Int?> {
        Binding(get: { store.config.hyperKey.tapKeyCode }, set: { store.config.hyperKey.tapKeyCode = $0 })
    }
    private var tapModifiers: Binding<[String]> {
        Binding(get: { store.config.hyperKey.tapModifiers }, set: { store.config.hyperKey.tapModifiers = $0 })
    }

    var body: some View {
        let s = settings
        MaterialSettingsPage {
            if s.enabled && !PresentingPictures.hasAccessibility {
                PagePermissionCard(text: "Accessibility permission is off. Perch turns the Hyper key into Command, Option, Control and Shift through the event tap, which needs that permission. Until it is on, the key does nothing.",
                                   actionTitle: "Open Accessibility settings") { PresentingPictures.perform("hyper.permission") { Permissions.openSettings(.accessibility) } }
            }
            if let message = status.failureReason, s.enabled { PageNoticeCard(text: "The Hyper key could not be set up: \(message)") }

            MaterialSettingsSection(nil, footer: "Hyper holds Command, Option, Control and Shift together. Caps Lock stops toggling capitals while this is on.") {
                MaterialSwitchItem("Use a Hyper key", isOn: Binding(get: { store.config.hyperKey.enabled }, set: { store.config.hyperKey.enabled = $0 }), anchor: "hyper.enabled")
            }

            MaterialSettingsSection("The key") {
                MaterialPickItem(title: "Hyper key", options: options,
                                 selection: Binding(get: { .source(store.config.hyperKey.source) }, set: { choose($0) }), anchor: "hyper.key")
                if choosing {
                    MaterialNoteItem(text: "Press the key you want to use. Esc cancels.")
                    MaterialActionsBlock { MaterialButton(title: "Cancel", style: .text, size: .small) { cancelChoosing() } }
                }
                if let chooseNotice { MaterialNoteItem(text: chooseNotice, warning: true) }
                if let warning = HyperKeyMapping.warning(for: s.source, bindingKeyCodes: bindingKeyCodes) { MaterialNoteItem(text: warning, warning: true) }
                MaterialPickItem(title: "When tapped on its own", supporting: "Pressed and let go with no other key between.",
                                 options: tapOptions,
                                 selection: Binding(get: { store.config.hyperKey.tapAction }, set: { store.config.hyperKey.tapAction = $0 }), anchor: "hyper.tap")
                if s.tapAction == .capsLock {
                    if s.source == .capsLock {
                        MaterialNoteItem(text: "A quick tap toggles capitals and the keyboard light. Holding it, or pressing another key or a mouse button while it is down, is Hyper and leaves Caps Lock alone.")
                    } else {
                        MaterialNoteItem(text: "Caps Lock is chosen here, but Caps Lock is not the Hyper key now, so a tap does nothing. Choose another action, or make Caps Lock the Hyper key.", warning: true)
                    }
                }
                if s.tapAction == .shortcut {
                    MaterialListBlock(spacing: 8) {
                        HStack {
                            Text("Shortcut to press").fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 12)
                            ShortcutRecorder(keyCode: tapKeyCode, modifiers: tapModifiers, name: "Shortcut to press", material: true)
                        }
                        MaterialRowNote(text: s.hasTapShortcut
                                        ? "A quick tap presses \(KeyNames.description(keyCode: s.tapKeyCode, modifiers: s.tapModifiers)). Any of the four modifiers can be used."
                                        : "No shortcut is set, so a tap does nothing. Record one, or choose its key and modifiers.")
                    }
                }
            }

            MaterialSettingsSection("Status") {
                MaterialValueItem(title: "Right now", value: s.enabled ? status.text : "Off")
                    .searchAnchor("hyper.status")
                if s.enabled, status.failureReason != nil {
                    MaterialActionsBlock {
                        MaterialButton(title: "Try again", systemImage: "arrow.clockwise", style: .tonal, size: .small) {
                            PresentingPictures.perform("hyper.retry") { HyperKeyController.shared.apply(store.config.hyperKey, launching: true) }
                        }
                    }
                }
                if karabiner {
                    MaterialNoteItem(text: "Karabiner-Elements is running. It grabs the physical keyboards before Perch does, so Hyper will not take effect. Quit Karabiner-Elements first, or remove its Caps Lock rule and then quit it.", warning: true)
                }
            }
        }
        .pageHeader("Keyboard", detail: "Make a key into Hyper: Command, Option, Control and Shift held together.", nav: nav)
        .onDisappear { cancelChoosing() }
    }

    // MARK: Choosing another key

    private func choose(_ choice: Choice) {
        chooseNotice = nil
        switch choice {
        case .source(let source): store.config.hyperKey.source = source
        case .another: startChoosing()
        }
    }

    private func startChoosing() {
        choosing = true
        capture.start { code, _ in
            choosing = false
            guard let code else { return }
            guard let usage = HyperKeyMapping.usage(forMacKeyCode: code), let source = HyperSource(encoded: "usage:\(usage)") else {
                chooseNotice = code == HyperKeyMapping.triggerKeyCode
                    ? "F19 is the key Perch uses inside to make Hyper work. Choose a different key."
                    : "That key cannot be used as Hyper. Choose another, or pick Caps Lock or a Right-hand modifier from the list."
                return
            }
            store.config.hyperKey.source = source
        }
    }

    private func cancelChoosing() {
        choosing = false
        capture.stop()
    }
}

extension HyperKeyStatus {
    /// The reason, when it could not be set up.
    var failureReason: String? { if case .failed(let r) = self { return r } else { return nil } }
}
