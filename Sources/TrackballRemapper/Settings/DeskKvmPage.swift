import RemapperCore
import SwiftUI

/// Desk KVM Mode settings page using Perch's Material 3 Expressive components.
struct DeskKvmPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = DeskKvmService.shared

    @State private var feedback: String?
    @State private var settling: [String: Task<Void, Never>] = [:]

    private static let inputOptions: [(String, String)] = DdcInputs.all.map { ($0.id, $0.name) }
    private static let optionalInputOptions: [(String, String)] = [("", "Leave unchanged")] + DdcInputs.all.map { ($0.id, $0.name) }
    private static let iconOptions: [(String, String)] = [
        ("display.2", "Dual screens"),
        ("display", "Single screen"),
        ("sun.max", "Day"),
        ("moon", "Evening"),
        ("bolt", "Quick"),
        ("sparkles", "Preset"),
        ("rectangle.connected.to.line.below", "Easy-Switch"),
    ]
    private static let channelOptions: [(Int, String)] = [
        (0, "Leave unchanged"),
        (1, "Channel 1"),
        (2, "Channel 2"),
        (3, "Channel 3"),
    ]

    /// A dragged slider reports every step, and a monitor is slow: write once, when it has rested.
    private func settle(_ key: String, _ write: @escaping @MainActor () async -> Void) {
        settling[key]?.cancel()
        settling[key] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            if !Task.isCancelled { await write() }
        }
    }

    var body: some View {
        let settings = store.config.deskKvm
        let ddcMonitors = service.monitors.filter(\.ddcSupported)
        let esDevices = service.easySwitchDevices()

        MaterialSettingsPage {
            if let feedback {
                MaterialNoteItem(text: feedback)
            }

            MaterialSettingsSection("Monitors") {
                MaterialButtonItem(
                    headline: ddcMonitors.isEmpty ? "No DDC/CI monitors detected" : "\(ddcMonitors.count) DDC/CI \(ddcMonitors.count == 1 ? "monitor" : "monitors") ready",
                    supporting: "External displays connected over DisplayPort, HDMI or USB-C expose DDC/CI on Apple Silicon."
                ) {
                    MaterialButton(title: service.isRefreshing ? "Refreshing…" : "Refresh monitors", systemImage: "arrow.triangle.2.circlepath", style: .tonal, size: .small) {
                        Task { await service.refreshMonitors() }
                    }
                }
                .searchAnchor("desk-kvm.monitors")

                ForEach(service.monitors) { mon in
                    if !mon.ddcSupported {
                        MaterialNoteItem(text: "\(mon.name): DDC/CI not supported on this display.")
                    } else {
                        if mon.hdr == true {
                            MaterialNoteItem(text: "\(mon.name): HDR is on, so the monitor will usually ignore brightness and contrast.", warning: true)
                        }
                        MaterialSliderItem(
                            title: "\(mon.name): brightness",
                            value: Binding(
                                get: { Double(mon.brightness ?? 50) },
                                set: { v in
                                    settle("brightness:" + mon.id) {
                                        let res = await service.setBrightness(Int(v.rounded()), display: mon.id)
                                        if case .failure(let e) = res { feedback = e.message }
                                    }
                                }
                            ),
                            range: 0...100,
                            step: 5,
                            format: "%.0f%%",
                            defaultValue: 75
                        )
                        MaterialSliderItem(
                            title: "\(mon.name): contrast",
                            value: Binding(
                                get: { Double(mon.contrast ?? 50) },
                                set: { v in
                                    settle("contrast:" + mon.id) {
                                        let res = await service.setContrast(Int(v.rounded()), display: mon.id)
                                        if case .failure(let e) = res { feedback = e.message }
                                    }
                                }
                            ),
                            range: 0...100,
                            step: 5,
                            format: "%.0f%%",
                            defaultValue: 70
                        )
                    }
                }

                if let first = ddcMonitors.first {
                    MaterialPickItem(
                        title: "Monitor input source",
                        supporting: "Current input on \(first.name): \(first.inputName ?? "unknown").",
                        options: Self.inputOptions,
                        selection: Binding(
                            get: { DdcInputs.canonicalID(first.inputCode ?? 0x11) },
                            set: { code in
                                Task {
                                    let res = await service.setInput(code, display: "all")
                                    switch res {
                                    case .success(let msg): feedback = msg
                                    case .failure(let err): feedback = err.message
                                    }
                                }
                            }
                        )
                    )
                    .searchAnchor("desk-kvm.input")
                } else {
                    MaterialNoteItem(text: "Monitor input source: connect an external monitor with DDC/CI enabled in its on-screen menu to switch inputs.")
                        .searchAnchor("desk-kvm.input")
                }
            }

            MaterialSettingsSection("Logitech Easy-Switch") {
                MaterialSwitchItem(
                    "Allow Easy-Switch host switching",
                    supporting: "Off by default. Switching sends HID++ ChangeHost (0x1814 fn1), which disconnects the mouse immediately. Unpaired channels are always refused.",
                    isOn: Binding(
                        get: { store.config.deskKvm.allowHostSwitch },
                        set: { store.config.deskKvm.allowHostSwitch = $0 }
                    )
                )
                .searchAnchor("desk-kvm.host-switch")

                if esDevices.isEmpty {
                    MaterialNoteItem(text: "No connected Logitech Easy-Switch device detected right now.")
                } else {
                    ForEach(esDevices) { dev in
                        MaterialButtonItem(
                            headline: dev.name,
                            supporting: "Channel \(dev.current + 1) of \(dev.count)"
                        ) {
                            HStack(spacing: 6) {
                                ForEach(dev.hosts) { host in
                                    let ch = host.index + 1
                                    let current = dev.current == host.index
                                    let label = (host.name?.isEmpty == false ? "Ch \(ch): \(host.name!)" : "Ch \(ch)")
                                    MaterialButton(title: label, style: current ? .filled : .tonal, size: .small) {
                                        Task {
                                            let res = await service.switchHost(channel: ch, deviceKind: dev.kind)
                                            switch res {
                                            case .success(let msg): feedback = msg
                                            case .failure(let err): feedback = err.message
                                            }
                                        }
                                    }
                                    .disabled(!settings.allowHostSwitch || !host.paired || current)
                                }
                            }
                        }
                    }
                }
            }

            MaterialSettingsSection("Desk KVM presets") {
                MaterialActionsBlock {
                    MaterialButton(title: "Switch to Mac", systemImage: "plus", style: .tonal, size: .small) {
                        addPreset(DeskKvmPresets.switchToMac(existing: store.config.deskKvm.presets))
                    }
                    MaterialButton(title: "Switch to PC", systemImage: "plus", style: .tonal, size: .small) {
                        addPreset(DeskKvmPresets.switchToPC(existing: store.config.deskKvm.presets))
                    }
                    MaterialButton(title: "Bright Day", systemImage: "plus", style: .tonal, size: .small) {
                        addPreset(DeskKvmPresets.brightDay(existing: store.config.deskKvm.presets))
                    }
                    MaterialButton(title: "Evening", systemImage: "plus", style: .tonal, size: .small) {
                        addPreset(DeskKvmPresets.evening(existing: store.config.deskKvm.presets))
                    }
                    MaterialButton(title: "New preset", systemImage: "plus", style: .filled, size: .small) {
                        addPreset(DeskKvmPreset(name: DeskKvmNames.unique("New preset", existing: store.config.deskKvm.presets),
                                                monitors: [DeskKvmMonitorAction(display: "all")]))
                    }
                }
                .searchAnchor("desk-kvm.presets")
            }

            ForEach(settings.presets) { preset in
                DeskKvmPresetCard(
                    presetID: preset.id,
                    store: store,
                    service: service,
                    onFeedback: { feedback = $0 }
                )
                .searchAnchor("desk-kvm:\(preset.id)")
            }
        }
        .onAppear {
            Task { await service.refreshMonitors() }
        }
    }

    private func addPreset(_ preset: DeskKvmPreset) {
        store.config.deskKvm.presets.append(preset)
        feedback = "Added \(preset.name)."
    }
}

private struct DeskKvmPresetCard: View {
    let presetID: String
    @ObservedObject var store: SettingsStore
    @ObservedObject var service: DeskKvmService
    let onFeedback: (String) -> Void

    @State private var nameDraft = ""
    @State private var nameFocused = false

    private var index: Int? {
        store.config.deskKvm.presets.firstIndex { $0.id == presetID }
    }

    var body: some View {
        if let idx = index {
            let preset = store.config.deskKvm.presets[idx]
            let monitor = preset.monitors.first ?? DeskKvmMonitorAction(display: "all")
            MaterialSettingsSection(preset.name) {
                MaterialButtonItem(headline: preset.name, supporting: preset.summary) {
                    HStack(spacing: 6) {
                        MaterialButton(title: "Run", systemImage: "play.fill", style: .filled, size: .small) {
                            Task {
                                let res = await service.runPreset(preset.id)
                                switch res {
                                case .success(let msg): onFeedback(msg)
                                case .failure(let err): onFeedback(err.message)
                                }
                            }
                        }
                        MaterialButton(title: "Duplicate", style: .tonal, size: .small) {
                            var copy = preset
                            copy.id = DeskKvmPreset.newID()
                            copy.name = DeskKvmNames.unique("\(preset.name) Copy", existing: store.config.deskKvm.presets)
                            store.config.deskKvm.presets.append(copy)
                        }
                        MaterialButton(title: "Delete", systemImage: "trash", style: .text, size: .small) {
                            let name = preset.name
                            store.undoable("Deleted \(name)") { ConfigEdits.deleteDeskKvmPreset(preset.id, in: &$0) }
                        }
                    }
                }

                MaterialListBlock {
                    MaterialTextField(text: $nameDraft, label: "Preset name", style: .outlined)
                        .onFocusChange { focused in
                            nameFocused = focused
                            if !focused { commitName() }
                        }
                        .onSubmit { commitName() }
                }

                MaterialPickItem(
                    title: "Input source",
                    supporting: "Monitor input to switch when this preset runs.",
                    options: [(String, String)]([("", "Leave unchanged")] + DdcInputs.all.map { ($0.id, $0.name) }),
                    selection: Binding(
                        get: { monitor.input ?? "" },
                        set: { value in
                            editMonitor(idx) { $0.input = value.isEmpty ? nil : value }
                        }
                    )
                )

                MaterialPickItem(
                    title: "Easy-Switch channel",
                    supporting: "Runs last, only when Easy-Switch host switching is enabled.",
                    options: [(0, "Leave unchanged"), (1, "Channel 1"), (2, "Channel 2"), (3, "Channel 3")],
                    selection: Binding(
                        get: { preset.easySwitchHost ?? 0 },
                        set: { ch in
                            store.config.deskKvm.presets[idx].easySwitchHost = ch == 0 ? nil : ch
                        }
                    )
                )
            }
            .onAppear { nameDraft = preset.name }
            .onChange(of: preset.name) { _, newValue in
                if !nameFocused { nameDraft = newValue }
            }
        }
    }

    private func commitName() {
        guard let idx = index else { return }
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            nameDraft = store.config.deskKvm.presets[idx].name
            return
        }
        store.config.deskKvm.presets[idx].name = trimmed
    }

    private func editMonitor(_ presetIdx: Int, _ edit: (inout DeskKvmMonitorAction) -> Void) {
        if store.config.deskKvm.presets[presetIdx].monitors.isEmpty {
            store.config.deskKvm.presets[presetIdx].monitors.append(DeskKvmMonitorAction(display: "all"))
        }
        edit(&store.config.deskKvm.presets[presetIdx].monitors[0])
    }
}
