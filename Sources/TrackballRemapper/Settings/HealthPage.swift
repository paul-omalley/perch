import UserNotifications
import AppKit
import Charts
import RemapperCore
import SwiftUI

// How a device is doing: its battery over time, how fast a mouse reports, and (if you switch it on) how a keyboard is used (Task 13 part 3: Material).
// Everything is measured and kept on this Mac. The measuring did not change; what changed is the look: the battery now as a big number with a chip that
// says when it is low, the chart on the page's own colours, the report rate as a big number, and key use as a heatmap, a ranked list and a calm verdict
// on switches that type twice (a card in the attention tone when one does, with the fix beside it).

/// What the Health page shows, as plain values: from the live services in the app, made up in the pictures and the accessibility check.
struct HealthModel {
    struct Heatmap {
        var definition: VIADefinition
        var options: [Int]
        var label: (VIADefinition.Key) -> QMKKeycode.Label?
        var heat: (VIADefinition.Key) -> Double?
    }
    struct KeyUse {
        var total: Int
        var dayCount: Int
        var heatmap: Heatmap?
        var top: [(name: String, count: Int)]
        /// Keys that came back down within 30 ms at least twice: the name, how many times, out of how many presses.
        var chatter: [(name: String, count: Int, presses: Int)]
        /// The keyboard's debounce, when it reports one: the fix for a repeating switch is on the Lighting & Settings page.
        var debounceMilliseconds: Int?
        /// Keys never pressed in the period, when there are enough days and presses to say.
        var unused: [String]?
    }

    var kindTitle: String
    var isKeyboard: Bool
    var samples: [BatterySample]
    var probe: HealthService.ProbeState = .idle
    var keyUseEnabled = false
    /// The counts for the last `days` days.
    var keyUse: (Int) -> KeyUse = { _ in KeyUse(total: 0, dayCount: 0, heatmap: nil, top: [], chatter: [], debounceMilliseconds: nil, unused: nil) }
}

/// What the page's controls do. In the app they drive the health service; in the pictures and the check they only write a line down.
@MainActor
struct HealthActions {
    var setKeyUse: (Bool) -> Void
    var startTest: () -> Void
    var restartTest: () -> Void
    var openLighting: () -> Void
    var openKeys: () -> Void

    static var recording: HealthActions {
        HealthActions(setKeyUse: { SystemPagesPictures.record("health.keyUse \($0)") }, startTest: { SystemPagesPictures.record("health.test") },
                      restartTest: { SystemPagesPictures.record("health.testAgain") }, openLighting: { SystemPagesPictures.record("health.openLighting") },
                      openKeys: { SystemPagesPictures.record("health.openKeys") })
    }
}

struct HealthPage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var health = HealthService.shared
    @ObservedObject private var service = KeyboardService.shared

    private var board: KeyboardBoard? { service.board(for: kind) }

    var body: some View {
        if let demo = SystemPagesPictures.health {
            // Pictures and the accessibility check: made-up state; nothing is read from a device and no key is counted.
            HealthContent(model: demo, actions: .recording)
        } else {
            HealthContent(model: model, actions: actions)
                .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { _ in if kind.isKeyboard { health.refresh() } }
        }
    }

    private var actions: HealthActions {
        HealthActions(setKeyUse: { health.setKeyActivity(kind, enabled: $0) },
                      startTest: { health.startPollingTest() },
                      restartTest: { health.resetPollingTest(); health.startPollingTest() },
                      openLighting: { nav.page = .menus },
                      openKeys: { nav.page = .keys })
    }

    private var model: HealthModel {
        let board = board
        let health = health
        let kind = kind
        var m = HealthModel(kindTitle: kind.title, isKeyboard: kind.isKeyboard, samples: health.batterySamples(for: kind))
        m.probe = health.probe
        m.keyUseEnabled = health.keyActivityEnabled(kind)
        m.keyUse = { days in
            let log = health.keyLog(for: kind)
            let totals = log.totals(lastDays: days)
            let total = totals.presses.values.reduce(0, +)
            func name(_ usage: Int) -> String { QMKKeycode.label(UInt16(usage), custom: board?.customNames ?? []).main }
            var use = HealthModel.KeyUse(total: total, dayCount: log.days.count, heatmap: nil, top: [], chatter: [], debounceMilliseconds: board?.keychron?.debounce?.milliseconds, unused: nil)
            use.top = totals.presses.sorted { $0.value > $1.value }.prefix(8).map { (name($0.key), $0.value) }
            use.chatter = totals.chatter.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(6).map { (name($0.key), $0.value, totals.presses[$0.key] ?? $0.value) }
            if let board, let map = board.keymap {
                let heat = KeyHeat.heat(presses: totals.presses, codes: map.codes, layer: 0, rows: map.rows, cols: map.cols)
                use.heatmap = HealthModel.Heatmap(definition: board.definition, options: board.layoutOptions,
                                                  label: { key in board.nativeLabel(layer: 0, row: key.row, col: key.col) ?? map.code(layer: 0, row: key.row, col: key.col).map { QMKKeycode.label($0, custom: board.customNames) } },
                                                  heat: { key in heat[key.row * map.cols + key.col] })
                if log.days.count >= 3, total >= 300 {
                    let positions = KeyHeat.unused(presses: totals.presses, codes: map.codes, layer: 0, rows: map.rows, cols: map.cols)
                    if !positions.isEmpty { use.unused = positions.prefix(14).map { QMKKeycode.label(map.codes[$0], custom: board.customNames).main } }
                }
            }
            return use
        }
        return m
    }
}

// MARK: - The page

struct HealthContent: View {
    let model: HealthModel
    let actions: HealthActions
    @State private var batteryDays = 7
    @State private var heatDays = 30
    @AppStorage(HealthService.lowBatteryKey) private var lowBatteryNotices = false
    @State private var noticesDenied = false
    @Environment(\.material) private var material      // chart marks take a concrete Color
    @PerchTypeface private var interfaceFont

    var body: some View {
        MaterialSettingsPage {
            Label {
                Text("Measured and kept on this Mac only. Nothing here needs an account or sends anything anywhere.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: "lock.shield").accessibilityHidden(true) }
            .font(interfaceFont.materialFont(.bodyMedium))
            .foregroundStyle(material.color(.onSurfaceVariant))
            .padding(.horizontal, MaterialListMetrics.leadingSpace)
            .accessibilityElement(children: .combine)
            batterySection
            Toggle("Tell me when a mouse battery is low (at 20% and 10%)", isOn: $lowBatteryNotices)
                .padding(.horizontal, MaterialListMetrics.leadingSpace)
                .onChange(of: lowBatteryNotices) {
                    HealthService.shared.forgetLowBatteryWarnings()
                    noticesDenied = false
                    if lowBatteryNotices {
                        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
                            DispatchQueue.main.async { noticesDenied = !granted }
                        }
                    }
                }
            if noticesDenied {
                Text("Notifications are off for Perch. Turn them on in System Settings, under Notifications.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, MaterialListMetrics.leadingSpace)
            }
            if model.isKeyboard { keySection } else { pollingSection }
        }
    }

    private func periodPicker(_ label: String, days: Binding<Int>) -> some View {
        MaterialButtonGroup(label: label, items: [MaterialButtonGroupItem(id: 7, title: "7 days"), MaterialButtonGroupItem(id: 30, title: "30 days"), MaterialButtonGroupItem(id: 90, title: "90 days")],
                            selected: Binding(get: { days.wrappedValue }, set: { if let v = $0 { days.wrappedValue = v } }))
    }

    /// A section title for a group of cards (a list section draws its own).
    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(interfaceFont.materialFont(MaterialListMetrics.sectionTitleRole)).foregroundStyle(material.color(.onSurfaceVariant))
            .padding(.horizontal, MaterialListMetrics.leadingSpace).accessibilityAddTraits(.isHeader)
    }

    // MARK: Battery

    @ViewBuilder private var batterySection: some View {
        let all = model.samples
        if all.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Battery")
                SystemStatusCard(tone: .quiet, symbol: "battery.0percent", title: "No battery readings yet",
                                 message: "Perch notes the battery whenever \(model.kindTitle) reports it: Logitech mice, and Bluetooth devices that macOS reads the battery of. A wired keyboard or mouse has none.")
            }
        } else if let last = all.last {
            let cutoff = Date().addingTimeInterval(-Double(batteryDays) * 86_400)
            let shown = all.filter { $0.date >= cutoff }
            let tone = SystemPagesMetrics.batteryTone(percent: last.percent, charging: last.charging)
            VStack(alignment: .leading, spacing: 16) {
                if tone == .attention {
                    SystemStatusCard(tone: .attention, symbol: "battery.25percent", title: "The battery is low",
                                     message: "\(model.kindTitle) is at \(last.percent)% and is not charging. Charge it soon.")
                }
                MaterialSettingsSection("Battery") {
                    MaterialListBlock(spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(last.percent)%").font(interfaceFont.materialFont(.displayMedium, emphasised: true)).monospacedDigit().foregroundStyle(material.color(.onSurface))
                            if last.charging { SystemChip(text: "Charging", systemImage: "bolt.fill", tone: .good) }
                            else { Text("now").font(interfaceFont.materialFont(.titleMedium)).foregroundStyle(material.color(.onSurfaceVariant)) }
                            if tone == .attention { SystemChip(text: "Low", systemImage: "exclamationmark.triangle", tone: .attention) }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Battery \(last.percent) percent\(last.charging ? ", charging" : "")\(tone == .attention ? ", low" : "")")
                        if let e = BatteryTrend.estimate(from: all) {
                            Text(estimateText(e)).foregroundStyle(material.color(.onSurfaceVariant))
                        } else {
                            MaterialRowNote(text: "A battery-life estimate appears once there are a few hours of readings since the last charge.")
                        }
                    }
                    MaterialListBlock(spacing: 12) {
                        periodPicker("Battery period", days: $batteryDays)
                        chart(shown, last: last, total: all.count, days: batteryDays)
                        Text("\(all.count) readings since \(all.first?.date.formatted(date: .abbreviated, time: .omitted) ?? "")")
                            .font(interfaceFont.materialFont(MaterialListMetrics.supportingRole)).foregroundStyle(material.color(.onSurfaceVariant))
                    }
                }
            }
        }
    }

    private func chart(_ shown: [BatterySample], last: BatterySample, total: Int, days: Int) -> some View {
        let line = material.color(SystemPagesMetrics.chartLine)
        let grid = material.color(SystemPagesMetrics.chartGrid)
        let words = material.color(SystemPagesMetrics.chartLabel)
        return Chart(shown, id: \.date) { s in
            LineMark(x: .value("Time", s.date), y: .value("Charge", s.percent)).interpolationMethod(.monotone)
                .foregroundStyle(line).lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            AreaMark(x: .value("Time", s.date), y: .value("Charge", s.percent)).interpolationMethod(.monotone)
                .foregroundStyle(.linearGradient(colors: [line.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom))
        }
        .chartYScale(domain: 0...100)
        .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { AxisGridLine().foregroundStyle(grid); AxisValueLabel("\($0.as(Int.self) ?? 0)%").foregroundStyle(words) } }
        .chartXAxis {
            // A tick at midnight (every day, week or month, by the period) so the last label never sits on the plot's edge.
            // A tick too near the end would put its words over the plot's edge, so it is left out.
            AxisMarks(values: .stride(by: days <= 7 ? .day : (days <= 30 ? .weekOfYear : .month))) { value in
                AxisGridLine().foregroundStyle(grid)
                if let date = value.as(Date.self), date < (shown.last?.date ?? .distantFuture).addingTimeInterval(-Double(days) * 86_400 * 0.09) {
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(words)
                }
            }
        }
        .frame(height: 180)
        .accessibilityLabel("Battery over time")
        .accessibilityValue("\(last.percent) percent now, \(shown.count) of \(total) readings shown")
    }

    private func estimateText(_ e: BatteryTrend.Estimate) -> String {
        let rate = e.percentPerHour * 24
        let left = e.hoursLeft >= 48 ? "about \(Int(e.daysLeft.rounded())) days" : "about \(Int(e.hoursLeft.rounded())) hours"
        return "Running down by about \(String(format: rate >= 10 ? "%.0f" : "%.1f", rate))% a day, so roughly \(left) left at that rate."
    }

    // MARK: Polling rate

    @ViewBuilder private var pollingSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            MaterialSettingsSection("Report rate") {
                MaterialNoteItem(text: "How often a mouse reports its movement to the Mac. Press Test, then move the mouse you want to check in circles for a few seconds. Perch listens to every mouse and reports the busiest. A wired gaming mouse is usually 1000 Hz or more; Bluetooth is much lower by design.")
                SystemActionsBlock {
                    switch model.probe {
                    case .idle: MaterialButton(title: "Test…", systemImage: "speedometer", style: .filled) { actions.startTest() }
                    case .listening: MaterialButton(title: "Testing…", systemImage: "speedometer", style: .filled) {}.disabled(true)
                    case .failed: MaterialButton(title: "Try Again", systemImage: "arrow.clockwise", style: .filled) { actions.restartTest() }
                    case .done: MaterialButton(title: "Test Again", systemImage: "arrow.clockwise", style: .tonal) { actions.restartTest() }
                    }
                }
            }
            switch model.probe {
            case .idle: EmptyView()
            case .listening(let seconds):
                SystemStatusCard(tone: .info, loading: true, loadingLabel: "Listening to the mouse", title: "Move the mouse now… (\(Int(seconds)) seconds)",
                                 message: "Move it in circles until the time is up.")
            case .failed(let why):
                SystemStatusCard(tone: .attention, symbol: "exclamationmark.triangle", title: "The test heard nothing", message: why)
            case .done(let results):
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(results) { r in
                        SystemHero(symbol: "computermouse") {
                            Text("\(r.name)\(r.transport.isEmpty ? "" : " · \(r.transport)")").font(interfaceFont.materialFont(.titleMedium, emphasised: true)).foregroundStyle(material.color(.onSurface))
                            if let p = r.result {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(String(format: "%.0f Hz", p.hertz)).font(interfaceFont.materialFont(SystemPagesMetrics.bigNumberRole, emphasised: true)).monospacedDigit().foregroundStyle(material.color(.onSurface))
                                    Text(String(format: "A report every %.2f ms", p.medianMilliseconds)).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant))
                                }
                                .accessibilityElement(children: .combine)
                                Text(String(format: "Slowest 1%% of gaps: %.1f ms. %.0f%% of reports came late.", p.p99Milliseconds, p.lateShare * 100))
                                    .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant))
                            } else {
                                Text("Heard \(r.reports) reports, too few to say. Move it more.").foregroundStyle(material.color(.onSurfaceVariant))
                            }
                        }
                    }
                    Text("Measured as the Mac receives the reports, so it includes a little scheduling noise. Wireless links also batch reports, which reads as late ones.")
                        .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, MaterialListMetrics.leadingSpace)
                }
            }
        }
    }

    // MARK: Key use

    @ViewBuilder private var keySection: some View {
        VStack(alignment: .leading, spacing: 28) {
            MaterialSettingsSection("Key use", footer: "This counts how many times each key is pressed, to show where your fingers work hardest and to spot a switch that types twice. It never records what you type, the order, or when: only a total for each key for each day. It stops whenever a password field is active. It needs Input Monitoring, and it sees nothing from a keyboard that Karabiner-Elements has taken over.") {
                MaterialSwitchItem("Count my key presses on \(model.kindTitle)", isOn: Binding(get: { model.keyUseEnabled }, set: { actions.setKeyUse($0) }))
            }
            if model.keyUseEnabled { keyResults }
        }
    }

    @ViewBuilder private var keyResults: some View {
        let use = model.keyUse(heatDays)
        if use.total == 0 {
            SystemStatusCard(tone: .quiet, symbol: "keyboard", title: "Nothing counted yet", message: "Type as usual and come back.")
        } else {
            VStack(alignment: .leading, spacing: 28) {
                MaterialSettingsSection("Where your fingers work") {
                    MaterialListBlock(spacing: 12) {
                        let words = Text("\(use.total.formatted()) presses over \(use.dayCount) day\(use.dayCount == 1 ? "" : "s")").foregroundStyle(material.color(.onSurfaceVariant))
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .center, spacing: 12) { words.fixedSize(); Spacer(minLength: 8); periodPicker("Key use period", days: $heatDays).fixedSize() }
                            VStack(alignment: .leading, spacing: 8) { words; periodPicker("Key use period", days: $heatDays).fixedSize() }
                        }
                        heatmap(use)
                            .searchAnchor("device.heatmap")
                    }
                }
                topKeys(use)
                chatter(use)
                unused(use)
                    .searchAnchor("device.never-pressed")
            }
        }
    }

    @ViewBuilder private func heatmap(_ use: HealthModel.KeyUse) -> some View {
        if let map = use.heatmap {
            KeyboardCanvas(definition: map.definition, options: map.options, label: map.label, heat: map.heat)
                .frame(maxWidth: .infinity).padding(10)
            MaterialRowNote(text: "Base layer. Orange is busier. Keys on other layers are counted too but only the base layer is drawn.")
        } else {
            MaterialRowNote(text: "Plug the keyboard in by cable to see the counts on its layout.")
        }
    }

    @ViewBuilder private func topKeys(_ use: HealthModel.KeyUse) -> some View {
        let top = use.top
        MaterialSettingsSection("Most pressed") {
            MaterialListBlock(spacing: 6) {
                ForEach(Array(top.enumerated()), id: \.offset) { _, key in
                    HStack(spacing: 12) {
                        Text(key.name).font(interfaceFont.materialFont(.bodyMedium, emphasised: true)).frame(width: 72, alignment: .leading)
                        MaterialLinearProgress(value: Double(key.count) / Double(max(top.first?.count ?? 1, 1)), label: "\(key.name) presses")
                        Text("\(key.count.formatted()) · \(String(format: "%.1f", Double(key.count) / Double(max(use.total, 1)) * 100))%")
                            .font(interfaceFont.materialFont(.bodyMedium)).monospacedDigit().foregroundStyle(material.color(.onSurfaceVariant))
                            .frame(minWidth: 96, alignment: .trailing)
                    }
                    .frame(minHeight: 28)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(key.name): \(key.count.formatted()) presses, \(String(format: "%.1f", Double(key.count) / Double(max(use.total, 1)) * 100)) percent")
                }
            }
        }
    }

    @ViewBuilder private func chatter(_ use: HealthModel.KeyUse) -> some View {
        if use.chatter.isEmpty {
            MaterialSettingsSection("Keys that may type twice") {
                MaterialListBlock {
                    HStack(alignment: .top, spacing: 12) {
                        SystemChip(text: "Healthy", systemImage: "checkmark.circle", tone: .good)
                        Text("No key came back down within 30 ms of being let go. That is what a healthy switch looks like.").foregroundStyle(material.color(.onSurfaceVariant))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Keys that may type twice")
                SystemStatusCard(tone: .attention, symbol: "exclamationmark.triangle", title: "\(use.chatter.count) key\(use.chatter.count == 1 ? "" : "s") may be typing twice",
                                 message: use.debounceMilliseconds.map { "This keyboard debounces at \($0) ms. Raising it by a few milliseconds on the Keychron tab of Lighting can stop a worn switch repeating, but it slows every key a little, so change it in small steps." }
                                     ?? "A key that does this is usually a worn or dirty switch. If this keyboard's switches are hot-swappable, replacing that one is the fix.",
                                 detail: use.chatter.map { "\($0.name): \($0.count) suspected double-type\($0.count == 1 ? "" : "s") in \($0.presses.formatted()) presses (\(String(format: "%.1f", Double($0.count) / Double(max($0.presses, 1)) * 100))%)" }) {
                    if use.debounceMilliseconds != nil { MaterialButton(title: "Open Lighting & Settings", systemImage: "slider.horizontal.3", style: .filled, size: .small) { actions.openLighting() } }
                }
            }
        }
    }

    @ViewBuilder private func unused(_ use: HealthModel.KeyUse) -> some View {
        if let keys = use.unused {
            MaterialSettingsSection("Never pressed") {
                MaterialListBlock {
                    Text(keys.joined(separator: "   ")).font(interfaceFont.materialFont(.titleMedium)).foregroundStyle(material.color(.onSurface))
                    MaterialRowNote(text: "These keys on the base layer were not pressed in this period. A key that never gets used could become something you do use, such as a macro or a layer.")
                }
                SystemActionsBlock { MaterialButton(title: "Open Keys", systemImage: "keyboard", style: .tonal) { actions.openKeys() } }
            }
        }
    }
}
