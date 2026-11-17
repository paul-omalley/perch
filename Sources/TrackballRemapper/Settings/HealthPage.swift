import AppKit
import Charts
import RemapperCore
import SwiftUI

/// How a device is doing: its battery over time, how fast a mouse reports, and (if you switch it on) how a keyboard is used.
/// Everything is measured and kept on this Mac.
struct HealthPage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var health = HealthService.shared
    @ObservedObject private var service = KeyboardService.shared
    @Environment(\.material) private var material      // chart marks take a concrete Color
    @State private var batteryDays = 7
    @State private var heatDays = 30

    private var board: KeyboardBoard? { service.board(for: kind) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Health").perchFont(.title2, .bold)
                Text("Measured and kept on this Mac only. Nothing here needs an account or sends anything anywhere.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                batterySection
                if kind.isKeyboard { keySection } else { pollingSection }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { _ in if kind.isKeyboard { health.refresh() } }
    }

    // MARK: Battery

    @ViewBuilder private var batterySection: some View {
        let all = health.batterySamples(for: kind)
        let cutoff = Date().addingTimeInterval(-Double(batteryDays) * 86_400)
        let shown = all.filter { $0.date >= cutoff }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Battery").perchFont(.headline)
                Spacer()
                if !all.isEmpty {
                    Picker("", selection: $batteryDays) { Text("7 days").tag(7); Text("30 days").tag(30); Text("90 days").tag(90) }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                }
            }
            if all.isEmpty {
                Text("No readings yet. Perch notes the battery whenever \(kind.title) reports it: Logitech mice, and Bluetooth devices that macOS reads the battery of. A wired keyboard or mouse has none.")
                    .foregroundStyle(.perchSecondary)
            } else {
                if let last = all.last {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(last.percent)%").font(.system(size: 34, weight: .semibold)).monospacedDigit()
                        Text(last.charging ? "charging" : "now").foregroundStyle(.perchSecondary)
                    }
                }
                if let e = BatteryTrend.estimate(from: all) {
                    Text(estimateText(e)).foregroundStyle(.perchSecondary)
                } else {
                    Text("A battery-life estimate appears once there are a few hours of readings since the last charge.").perchFont(.caption).foregroundStyle(.perchSecondary)
                }
                Chart(shown, id: \.date) { s in
                    LineMark(x: .value("Time", s.date), y: .value("Charge", s.percent)).interpolationMethod(.monotone)
                    AreaMark(x: .value("Time", s.date), y: .value("Charge", s.percent)).foregroundStyle(.linearGradient(colors: [material.color(PerchRoles.accent).opacity(0.25), .clear], startPoint: .top, endPoint: .bottom))
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { AxisGridLine(); AxisValueLabel("\($0.as(Int.self) ?? 0)%") } }
                .frame(height: 170)
                Text("\(all.count) readings since \(all.first?.date.formatted(date: .abbreviated, time: .omitted) ?? "")").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .padding(16)
        .perchCardSurface()
    }

    private func estimateText(_ e: BatteryTrend.Estimate) -> String {
        let rate = e.percentPerHour * 24
        let left = e.hoursLeft >= 48 ? "about \(Int(e.daysLeft.rounded())) days" : "about \(Int(e.hoursLeft.rounded())) hours"
        return "Running down by about \(String(format: rate >= 10 ? "%.0f" : "%.1f", rate))% a day, so roughly \(left) left at that rate."
    }

    // MARK: Polling rate

    @ViewBuilder private var pollingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Report rate").perchFont(.headline)
            Text("How often a mouse reports its movement to the Mac. Press Test, then move the mouse you want to check in circles for a few seconds. Perch listens to every mouse and reports the busiest. A wired gaming mouse is usually 1000 Hz or more; Bluetooth is much lower by design.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
            switch health.probe {
            case .idle:
                Button("Test…") { health.startPollingTest() }
            case .listening(let seconds):
                HStack { ProgressView().controlSize(.small); Text("Move the mouse now… (\(Int(seconds)) seconds)") }
            case .failed(let why):
                Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Button("Try Again") { health.resetPollingTest(); health.startPollingTest() }
            case .done(let results):
                ForEach(results) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(r.name)\(r.transport.isEmpty ? "" : " · \(r.transport)")").fontWeight(.medium)
                        if let p = r.result {
                            Text(String(format: "%.0f Hz (a report every %.2f ms)", p.hertz, p.medianMilliseconds)).font(.title3.weight(.semibold)).monospacedDigit()
                            Text(String(format: "Slowest 1%% of gaps: %.1f ms. %.0f%% of reports came late.", p.p99Milliseconds, p.lateShare * 100)).perchFont(.caption).foregroundStyle(.perchSecondary)
                        } else {
                            Text("Heard \(r.reports) reports, too few to say. Move it more.").foregroundStyle(.perchSecondary)
                        }
                    }
                }
                Text("Measured as the Mac receives the reports, so it includes a little scheduling noise. Wireless links also batch reports, which reads as late ones.").perchFont(.caption).foregroundStyle(.perchSecondary)
                Button("Test Again") { health.resetPollingTest(); health.startPollingTest() }
            }
        }
        .padding(16)
        .perchCardSurface()
    }

    // MARK: Key use

    @ViewBuilder private var keySection: some View {
        let enabled = health.keyActivityEnabled(kind)
        VStack(alignment: .leading, spacing: 10) {
            Text("Key use").perchFont(.headline)
            Toggle("Count my key presses on \(kind.title)", isOn: Binding(get: { enabled }, set: { health.setKeyActivity(kind, enabled: $0) }))
            Text("This counts how many times each key is pressed, to show where your fingers work hardest and to spot a switch that types twice. It never records what you type, the order, or when: only a total for each key for each day. It stops whenever a password field is active. It needs Input Monitoring, and it sees nothing from a keyboard that Karabiner-Elements has taken over.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
            if enabled { keyResults }
        }
        .padding(16)
        .perchCardSurface()
    }

    @ViewBuilder private var keyResults: some View {
        let log = health.keyLog(for: kind)
        let totals = log.totals(lastDays: heatDays)
        let total = totals.presses.values.reduce(0, +)
        if total == 0 {
            Text("Nothing counted yet. Type as usual and come back.").foregroundStyle(.perchSecondary)
        } else {
            HStack {
                Text("\(total.formatted()) presses over \(log.days.count) day\(log.days.count == 1 ? "" : "s")").foregroundStyle(.perchSecondary)
                Spacer()
                Picker("", selection: $heatDays) { Text("7 days").tag(7); Text("30 days").tag(30); Text("90 days").tag(90) }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            heatmap(totals)
                .searchAnchor("device.heatmap")
            topKeys(totals, total: total)
            chatter(totals)
            unused(totals, total: total, days: log.days.count)
                .searchAnchor("device.never-pressed")
        }
    }

    @ViewBuilder private func heatmap(_ totals: KeyActivityDay) -> some View {
        if let board, let map = board.keymap {
            let heat = KeyHeat.heat(presses: totals.presses, codes: map.codes, layer: 0, rows: map.rows, cols: map.cols)
            KeyboardCanvas(definition: board.definition, options: board.layoutOptions,
                           label: { key in board.nativeLabel(layer: 0, row: key.row, col: key.col) ?? map.code(layer: 0, row: key.row, col: key.col).map { QMKKeycode.label($0, custom: board.customNames) } },
                           heat: { key in heat[key.row * map.cols + key.col] })
                .frame(maxWidth: .infinity).padding(10)
            Text("Base layer. Orange is busier. Keys on other layers are counted too but only the base layer is drawn.").perchFont(.caption).foregroundStyle(.perchSecondary)
        } else {
            Text("Plug the keyboard in by cable to see the counts on its layout.").foregroundStyle(.perchSecondary)
        }
    }

    private func keyName(_ usage: Int) -> String { QMKKeycode.label(UInt16(usage), custom: board?.customNames ?? []).main }

    @ViewBuilder private func topKeys(_ totals: KeyActivityDay, total: Int) -> some View {
        let top = totals.presses.sorted { $0.value > $1.value }.prefix(8)
        VStack(alignment: .leading, spacing: 4) {
            Text("Most pressed").perchFont(.caption).foregroundStyle(.perchSecondary)
            ForEach(Array(top), id: \.key) { usage, count in
                HStack {
                    Text(keyName(usage)).frame(width: 70, alignment: .leading).fontWeight(.medium)
                    ProgressView(value: Double(count), total: Double(top.first?.value ?? 1)).frame(maxWidth: 260)
                    Text("\(count.formatted()) · \(String(format: "%.1f", Double(count) / Double(total) * 100))%").monospacedDigit().foregroundStyle(.perchSecondary)
                }
            }
        }
    }

    @ViewBuilder private func chatter(_ totals: KeyActivityDay) -> some View {
        let flagged = totals.chatter.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(6)
        VStack(alignment: .leading, spacing: 4) {
            Text("Keys that may type twice").perchFont(.caption).foregroundStyle(.perchSecondary)
            if flagged.isEmpty {
                Label("No key came back down within 30 ms of being let go. That is what a healthy switch looks like.", systemImage: "checkmark.circle").foregroundStyle(.perchSecondary)
            } else {
                ForEach(Array(flagged), id: \.key) { usage, count in
                    let presses = totals.presses[usage] ?? count
                    Text("\(keyName(usage)): \(count) suspected double-type\(count == 1 ? "" : "s") in \(presses.formatted()) presses (\(String(format: "%.1f", Double(count) / Double(max(presses, 1)) * 100))%)")
                }
                if let debounce = board?.keychron?.debounce {
                    Text("This keyboard debounces at \(debounce.milliseconds) ms. Raising it by a few milliseconds on the Keychron tab of Lighting can stop a worn switch repeating, but it slows every key a little, so change it in small steps.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    Button("Open Lighting & Settings") { nav.page = .menus }
                } else {
                    Text("A key that does this is usually a worn or dirty switch. If this keyboard's switches are hot-swappable, replacing that one is the fix.").perchFont(.caption).foregroundStyle(.perchSecondary)
                }
            }
        }
    }

    @ViewBuilder private func unused(_ totals: KeyActivityDay, total: Int, days: Int) -> some View {
        if days >= 3, total >= 300, let board, let map = board.keymap {
            let positions = KeyHeat.unused(presses: totals.presses, codes: map.codes, layer: 0, rows: map.rows, cols: map.cols)
            if !positions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Never pressed").perchFont(.caption).foregroundStyle(.perchSecondary)
                    Text(positions.prefix(14).map { QMKKeycode.label(map.codes[$0], custom: board.customNames).main }.joined(separator: "   "))
                    Text("These keys on the base layer were not pressed in this period. A key that never gets used could become something you do use, such as a macro or a layer.").perchFont(.caption).foregroundStyle(.perchSecondary)
                    Button("Open Keys") { nav.page = .keys }
                }
            }
        }
    }
}
