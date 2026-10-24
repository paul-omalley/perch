import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// `--vial-check <prefix>`: find the first raw-HID keyboard that answers as Vial, read its definition, lock state, counts, settings and keymap, and
/// write what was found to `<prefix>-report.txt`. Read only: the transport it uses refuses every command that changes a keyboard, so this
/// cannot unlock, lock or write anything.
enum VialCheck {
    /// Run from the main thread. The device replies arrive on the main run loop, so the questions are asked from another thread while the
    /// main one keeps running, and the process exits when the report is written.
    static func start(prefix: String) {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDPrimaryUsagePageKey: VIA.usagePage, kIOHIDPrimaryUsageKey: VIA.usage] as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let opened = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        // Let the keyboards be found. A single call of CFRunLoopRunInMode can return at once, before they have been, so keep going until some are
        // there or three seconds have passed.
        var devices: [IOHIDDevice] = []
        let deadline = Date().addingTimeInterval(3)
        repeat {
            CFRunLoopRunInMode(.defaultMode, 0.25, false)
            devices = ((IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []).sorted { name(of: $0) < name(of: $1) }
        } while devices.isEmpty && Date() < deadline
        // Replies arrive on the main run loop: make sure each keyboard is on it.
        for device in devices { IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) }
        Log.info("vial check: manager open \(opened == kIOReturnSuccess ? "ok" : String(format: "0x%08x", opened)), \(devices.count) raw-HID interfaces")
        DispatchQueue.global(qos: .userInitiated).async {
            let text = report(devices)
            let url = URL(fileURLWithPath: prefix + "-report.txt")
            do { try text.write(to: url, atomically: true, encoding: .utf8); print("wrote \(url.path)") } catch { print("could not write \(url.path): \(error.localizedDescription)") }
            print(text)
            exit(0)
        }
    }

    private static func name(of device: IOHIDDevice) -> String { (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "" }

    private static func hex(_ bytes: [UInt8]?, _ count: Int = 16) -> String {
        bytes.map { $0.prefix(count).map { String(format: "%02x", $0) }.joined(separator: " ") } ?? "no reply"
    }

    static func report(_ devices: [IOHIDDevice]) -> String {
        var out = "Perch Vial check (read only: no write, unlock or lock command is sent)\n"
        out += "raw-HID keyboards found: \(devices.count)\n"
        for device in devices {
            func prop<T>(_ key: String) -> T? { IOHIDDeviceGetProperty(device, key as CFString) as? T }
            let vendor: Int = prop(kIOHIDVendorIDKey) ?? 0, product: Int = prop(kIOHIDProductIDKey) ?? 0
            let productName: String = prop(kIOHIDProductKey) ?? "?"
            let transport = VIATransport(device: device)
            transport.readOnly = true
            guard transport.open() else { out += "  \(productName) (\(KeyboardDefinitions.key(vendor, product))): could not open it (Input Monitoring permission?)\n"; continue }
            defer { transport.close() }
            // Longer and more patient than the app's own question: this runs once, by hand, and may share the keyboard with the running app.
            guard let identity = VialReader.identify(transport, timeout: 1.0, retries: 3) else {
                let raw = transport.transact(Vial.requestKeyboardID(), timeout: 1.0, retries: 1)
                out += "  \(productName) (\(KeyboardDefinitions.key(vendor, product))): does not answer as Vial. First report back to FE 00: \(hex(raw, 12))\n"
                continue
            }
            out += "\nKeyboard: \(productName), USB \(KeyboardDefinitions.key(vendor, product)), maker \(prop(kIOHIDManufacturerKey) as String? ?? "?")\n"
            out += "VIA protocol: \(transport.transact(VIA.requestProtocolVersion()).flatMap(VIA.protocolVersion(from:)).map(String.init) ?? "no reply")\n"
            out += "Vial protocol: \(identity.protocolVersion), keyboard id \(identity.keyboardIDText)\n"
            out += describe(transport, vendor: vendor, product: product, identity: identity)
            return out                                               // the first one that answers, as asked
        }
        out += "\nNo keyboard answered as Vial.\n"
        out += "If a keyboard that is plugged in said \"no reply\" above: macOS gives Input Monitoring to an app, not to a command, so launch this check as the app, with\n"
        out += "  open -a Perch --args --vial-check <prefix>\n"
        out += "and quit any other copy of Perch first, because two copies ask the same keyboard questions and read each other's answers.\n"
        return out
    }

    private static func describe(_ transport: VIATransport, vendor: Int, product: Int, identity: Vial.Identity) -> String {
        var out = ""
        let size = transport.transact(Vial.requestDefinitionSize()).flatMap(Vial.definitionSize(from:))
        out += "Definition size (compressed): \(size.map { "\($0) bytes, \(Vial.blockCount(forSize: $0)) blocks" } ?? "no answer")\n"
        var vialDefinition: VialDefinition?
        do {
            let started = Date()
            let def = try VialReader.readDefinition(transport)
            vialDefinition = def
            let d = def.definition
            out += "Definition read and unpacked in \(String(format: "%.2f", Date().timeIntervalSince(started))) s: \(def.json.count) bytes of JSON\n"
            out += "  name: \(d.name); maker: \(def.extras.manufacturer ?? "?"); firmware: \(def.extras.firmwareText ?? "?")\n"
            out += "  matrix: \(d.matrix.rows) x \(d.matrix.cols); keys with default layout options: \(d.visibleKeys(options: d.optionChoiceCounts.map { _ in 0 }).count); knobs: \(d.encoderCount)\n"
            out += "  layout option groups: \((d.layouts.labels ?? []).map(\.name))\n"
            out += "  custom keycodes: \((d.customKeycodes ?? []).count) (\((d.customKeycodes ?? []).map(\.name).joined(separator: ", ")))\n"
            out += "  settings groups: \(def.extras.settings.map { "\($0.name) (\($0.fields.count) fields)" }.joined(separator: ", "))\n"
            if let e = def.extras.entropy { out += "  entropy: battery halves \(e.batteryHalves), live features \(e.liveFeatures), firmware update asset \(e.firmwareUpdateAsset ?? "none")\n" }
            KeyboardDefinitions.cacheVial(def, vendorID: vendor, productID: product, keyboardID: identity.keyboardIDText)
            out += "  cached as \(KeyboardDefinitions.vialCacheURL(vendorID: vendor, productID: product, keyboardID: identity.keyboardIDText).lastPathComponent)\n"
        } catch {
            out += "Definition could not be read: \(error.localizedDescription)\n"
        }

        if let status = transport.transact(Vial.requestUnlockStatus()).flatMap(Vial.unlockStatus(from:)) {
            out += "Lock: \(status.unlocked ? "unlocked" : "locked"), unlock in progress: \(status.inProgress), keys to hold: \(status.keys.map { "(row \($0.row), col \($0.col))" }.joined(separator: " "))\n"
        } else { out += "Lock: no answer\n" }
        if let c = transport.transact(Vial.requestDynamicEntryCounts()).flatMap(Vial.dynamicEntryCounts(from:)) {
            out += "Dynamic entries: tap dance \(c.tapDance), combos \(c.combos), key overrides \(c.keyOverrides), alt repeat \(c.altRepeat), feature bits \(c.featureBits)\n"
        }
        let options = transport.transact(VIA.requestLayoutOptions()).flatMap(VIA.layoutOptions(from:))
        out += "Layout options value: \(options.map { String(format: "0x%08x", $0) } ?? "no answer")\n"
        out += "Macros: \(transport.transact(VIA.requestMacroCount()).flatMap(VIA.macroCount(from:)).map(String.init) ?? "?") slots, \(transport.transact(VIA.requestMacroBufferSize()).flatMap(VIA.macroBufferSize(from:)).map(String.init) ?? "?") bytes\n"
        out += "Ergohaven battery (08 E8 01): \(hex(transport.transact(VIA.pad([0x08, 0xE8, 0x01])), 12))\n"
        out += "Ergohaven capabilities (08 E8 02): \(hex(transport.transact(VIA.pad([0x08, 0xE8, 0x02])), 12))\n"

        // The keymap, the way the board will read it.
        if let layers = transport.transact(VIA.requestLayerCount()).flatMap(VIA.layerCount(from:)), let d = vialDefinition?.definition {
            let rows = d.matrix.rows, cols = d.matrix.cols
            if let bytes = transport.readBuffer(total: layers * rows * cols * 2, command: { VIA.requestKeymapBuffer(offset: $0, size: $1) }),
               let map = VIAKeymap(layers: layers, rows: rows, cols: cols, bytes: bytes) {
                let custom = (d.customKeycodes ?? []).map { $0.shortName ?? $0.name }
                var unlabelled = Set<UInt16>()
                out += "Keymap: \(layers) layers, \(rows) x \(cols)\n"
                for l in 0..<layers {
                    out += "  layer \(l):\n"
                    for r in 0..<rows {
                        let codes = (0..<cols).map { map.code(layer: l, row: r, col: $0) ?? 0 }
                        for c in codes where QMKKeycode.label(c, custom: custom).kind == .unknown { unlabelled.insert(c) }
                        out += "    " + codes.map { String(format: "%04x", $0) }.joined(separator: " ") + "   " + codes.map { QMKKeycode.label($0, custom: custom).main.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + "\n"
                    }
                }
                out += unlabelled.isEmpty ? "Every keycode has a label.\n" : "Keycodes with no label: \(unlabelled.sorted().map { String(format: "0x%04x", $0) }.joined(separator: " "))\n"
            } else { out += "Keymap: could not be read\n" }
        } else { out += "Keymap: not read (no layer count or definition)\n" }

        // RMK native key actions, decoded (reads only: the scans and the single-key read).
        if let d = vialDefinition?.definition, let layers = transport.transact(VIA.requestLayerCount()).flatMap(VIA.layerCount(from:)) {
            out += nativeReport(transport, layers: layers, rows: d.matrix.rows, cols: d.matrix.cols, combos: transport.transact(Vial.requestDynamicEntryCounts()).flatMap(Vial.dynamicEntryCounts(from:))?.combos ?? 0)
        }

        // The settings pages' current values, read one by one.
        if let groups = vialDefinition?.extras.settings, !groups.isEmpty {
            out += "QMK settings (read only):\n"
            for group in groups {
                out += "  \(group.name)\n"
                for field in group.fields {
                    let reply = transport.transact(Vial.requestSetting(qsid: field.qsid), timeout: 0.5, retries: 1).flatMap(Vial.setting(from:))
                    var width = 1
                    if case .integer(_, _, let w) = field.kind { width = w }
                    let value = reply?.value(width: width).map(String.init) ?? "no value (status \(reply.map { String($0.status) } ?? "none"))"
                    out += "    \(field.title) [qsid \(field.qsid)]: \(value)\n"
                }
            }
        }
        return out
    }

    /// Every native key action and every native combo or tap dance action the keyboard holds, as bytes and as words, and the combo layers. Read only.
    private static func nativeReport(_ transport: VIATransport, layers: Int, rows: Int, cols: Int, combos: Int) -> String {
        var out = "Native key actions (read only):\n"
        guard let caps = transport.transact(Ergohaven.requestCapabilities(), timeout: 0.5, retries: 1).flatMap(Ergohaven.capabilities(from:)) else {
            return out + "  the keyboard does not report Ergohaven capabilities, so none are asked for\n"
        }
        out += "  capabilities: \(String(format: "0x%04X", caps.rawValue)) = \(caps.names.joined(separator: ", "))\n"
        guard caps.contains(.keyActions) else { return out + "  native key actions are not supported\n" }
        let found = Ergohaven.scanKeyActions(rows: rows, cols: cols) { transport.transact($0, timeout: 0.6, retries: 1) }
        out += "  keys holding a native action: \(found.count)\n"
        var unread = 0
        for f in found {
            let action = RMK.KeyAction.decode(f.payload)
            if action.isRaw { unread += 1 }
            out += "    layer \(f.layer) row \(f.row) col \(f.col): \(f.payload.map { String(format: "%02x", $0) }.joined(separator: " ")) = \(RMK.rustName(action)) (\(action.title()))\(action.isRaw ? "   <-- NOT DECODED" : "")\n"
        }
        if unread > 0 { out += "  \(unread) payload(s) above could not be decoded by Perch: they are kept as raw bytes and shown as \"Native\".\n" }
        // One single-key read, to see what the keyboard says for a key: the first native key if there is one, else layer 0, row 0, column 0.
        let probe = found.first.map { ($0.layer, $0.row, $0.col) } ?? (0, 0, 0)
        let request = Ergohaven.requestKeyAction(layer: probe.0, row: probe.1, col: probe.2)
        if let reply = transport.transact(request, timeout: 0.6, retries: 1) {
            if let answer = Ergohaven.keyActionReply(from: reply, to: request) {
                out += "  single-key read (08 E8 03) of layer \(probe.0) row \(probe.1) col \(probe.2): status \(answer.status)\(answer.payload.isEmpty ? "" : ", " + answer.payload.map { String(format: "%02x", $0) }.joined(separator: " ") + " = " + RMK.rustName(RMK.KeyAction.decode(answer.payload)))\n"
            } else { out += "  single-key read: an answer Perch does not recognise: \(hex(reply, 14))\n" }
        } else { out += "  single-key read: no reply\n" }
        if caps.contains(.comboOutput) || caps.contains(.morse) {
            let dynamic = Ergohaven.scanDynamicActions { transport.transact($0, timeout: 0.6, retries: 1) }
            out += "  combo outputs and tap dance (morse) fields holding a native action: \(dynamic.count)\n"
            for d in dynamic {
                let action = RMK.KeyAction.decode(d.payload)
                let target = Ergohaven.dynamicTarget(ofFlatIndex: d.index, comboCount: combos)
                let where_: String
                switch target {
                case .comboOutput(let i)?: where_ = "combo \(i) output"
                case .morse(let i, let f)?: where_ = "tap dance \(i), \(f.title.lowercased())"
                case nil: where_ = "flat index \(d.index)"
                }
                out += "    \(where_): \(d.payload.map { String(format: "%02x", $0) }.joined(separator: " ")) = \(RMK.rustName(action)) (\(action.title()))\(action.isRaw ? "   <-- NOT DECODED" : "")\n"
            }
        }
        if caps.contains(.comboLayers) {
            var limited: [String] = []
            for i in 0..<combos {
                let request = Ergohaven.requestComboLayer(index: i)
                if let r = transport.transact(request, timeout: 0.4, retries: 1).flatMap({ Ergohaven.comboLayerReply(from: $0, index: i) }), r.status == .ok, let layer = r.layer { limited.append("combo \(i): layer \(layer)") }
            }
            out += "  combos limited to one layer: \(limited.isEmpty ? "none" : limited.joined(separator: ", "))\n"
        }
        return out
    }
}
