import AppKit
import SwiftUI
import RemapperCore

/// The hold-to-peek cheat sheet: a read-only panel over the screen with what each control does in the app in front.
/// It takes no clicks or keys and asks to be left out of screen shares (not yet checked). It changes nothing.
@MainActor
final class CheatSheetService {
    static let shared = CheatSheetService()

    private weak var store: SettingsStore?
    private var panel: NSPanel?
    /// Who is holding it open; it closes when the last one lets go.
    private var holders: Set<String> = []
    private var latched = false
    private var appObserver: NSObjectProtocol?

    private init() {}

    func attach(store: SettingsStore) {
        self.store = store
        // The sheet is about the app it opened over, so another app coming forward closes it.
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func down(_ holder: String) {
        holders.insert(holder)
        show()
    }

    func up(_ holder: String) {
        guard holders.remove(holder) != nil, holders.isEmpty, !latched else { return }
        hide()
    }

    func toggle() {
        if latched { close() } else { latched = true; show() }
    }

    func close() {
        holders.removeAll()
        latched = false
        hide()
    }

    private func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func show() {
        guard panel == nil, let store else { return }
        let config = store.config
        let front = NSWorkspace.shared.frontmostApplication
        var kinds = DeviceKind.allCases.filter { $0 != .trackpad && !$0.isKeyboard && store.isConnected($0) }
        for case let kind? in store.logitechStatuses.map(\.kind) where !kinds.contains(kind) && !kind.isKeyboard && store.isConnected(kind) { kinds.append(kind) }
        let devices = kinds.map { kind in
            CheatSheetDevice(kind: kind, title: kind.title, controls: DeviceLayout.layout(for: kind).controls.map { .init($0.trigger, $0.name) })
        }
        let sections = CheatSheet.sections(config: config, app: front?.bundleIdentifier, devices: devices)
        let boards = KeyboardService.shared.boards.map { board -> CheatSheetBoardView.Board in
            guard let map = board.keymap else {
                return .init(title: board.definition.name, layers: [], note: "Perch has not read this keyboard's keys yet. Its page shows why.")
            }
            let keys = board.visibleKeys.map { CheatSheetKeyPlace(x: $0.x, y: $0.y, w: $0.w, h: $0.h, r: $0.r, rx: $0.rx, ry: $0.ry, row: $0.row, col: $0.col) }
            // `keyLabel` is the cap the Keys page draws: a native action, the Alt/GUI swap and the layer's Mac or Windows names included.
            let layers = CheatSheet.layers(count: map.layers, keys: keys) { board.keyLabel(layer: $0, row: $1, col: $2)?.main ?? "" }
            return .init(title: board.definition.name, layers: layers, note: nil)
        }
        let view = CheatSheetView(appName: front?.localizedName, sections: sections, boards: boards)

        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let host = NSHostingView(rootView: view.perchWindowRoot(fillsSurface: false))
        let fit = host.fittingSize
        // Shrink to fit a small screen: the panel is click-through, so there is nothing to scroll with.
        let scale = min(1, (visible.width - 40) / max(fit.width, 1), (visible.height - 40) / max(fit.height, 1))
        let size = CGSize(width: fit.width * scale, height: fit.height * scale)
        let p = NSPanel(contentRect: CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = NSHostingView(rootView: view.scaleEffect(scale).frame(width: size.width, height: size.height).perchWindowRoot(fillsSurface: false))
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false       // it is for use while another app is in front
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.sharingType = .none
        p.isReleasedWhenClosed = false
        p.orderFrontRegardless()
        panel = p
    }
}

enum CheatSheetBoardView {
    struct Board {
        let title: String
        let layers: [CheatSheetLayer]
        let note: String?
    }
}

private struct CheatSheetView: View {
    let appName: String?
    let sections: [CheatSheetSection]
    let boards: [CheatSheetBoardView.Board]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(appName.map { "In \($0)" } ?? "Cheat sheet").font(.title2.weight(.semibold))
            if sections.isEmpty && boards.isEmpty { Text("No control does anything of its own here.").foregroundStyle(.secondary) }
            HStack(alignment: .top, spacing: 28) {
                ForEach(sections.indices, id: \.self) { section(sections[$0]) }
            }
            ForEach(boards.indices, id: \.self) { board(boards[$0]) }
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .fixedSize()
    }

    private func section(_ s: CheatSheetSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(s.title).font(.headline)
            ForEach(s.rows.indices, id: \.self) { i in
                HStack(spacing: 12) {
                    Text(s.rows[i].control).foregroundStyle(.secondary).frame(width: 170, alignment: .leading)
                    Text(s.rows[i].action).frame(width: 200, alignment: .leading)
                    if s.rows[i].fromApp { appBadge }
                }.lineLimit(1)
            }
            ForEach(s.rings.indices, id: \.self) { i in
                HStack { Text("Actions Ring on \(s.rings[i].control)").font(.subheadline.weight(.medium)); if s.rings[i].fromApp { appBadge } }
                    .padding(.top, 6)
                ring(s.rings[i].slots)
            }
        }
    }

    private var appBadge: some View {
        Text("This app").font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.material(PerchRoles.accent).opacity(0.22), in: Capsule())
    }

    /// The bubbles where the ring would put them: clockwise from the top.
    private func ring(_ slots: [String]) -> some View {
        ZStack {
            ForEach(slots.indices, id: \.self) { i in
                if !slots[i].isEmpty {
                    let angle = Double(i) / Double(slots.count) * 2 * .pi
                    Text(slots[i]).font(.caption).multilineTextAlignment(.center).lineLimit(2).frame(width: 90, height: 34)
                        .background(Color.secondary.opacity(0.18), in: Capsule())
                        .offset(x: sin(angle) * 130, y: -cos(angle) * 85)
                }
            }
        }
        .frame(width: 360, height: 210)
    }

    private func board(_ b: CheatSheetBoardView.Board) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(b.title).font(.headline)
            if let note = b.note { Text(note).font(.caption).foregroundStyle(.secondary) }
            HStack(alignment: .top, spacing: 18) {
                ForEach(b.layers, id: \.index) { layer($0) }
            }
        }
    }

    private func layer(_ layer: CheatSheetLayer) -> some View {
        let unit = 30.0
        let minX = layer.keys.map { $0.cx - $0.reach.x }.min() ?? 0, minY = layer.keys.map { $0.cy - $0.reach.y }.min() ?? 0
        let width = (layer.keys.map { $0.cx + $0.reach.x }.max() ?? 0) - minX, height = (layer.keys.map { $0.cy + $0.reach.y }.max() ?? 0) - minY
        return VStack(alignment: .leading, spacing: 4) {
            Text(layer.index == 0 ? "Base layer" : "Layer \(layer.index)").font(.caption.weight(.medium))
            ZStack(alignment: .topLeading) {
                ForEach(layer.keys.indices, id: \.self) { i in
                    let k = layer.keys[i]
                    Text(k.label).font(.system(size: 9)).lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                        .frame(width: k.w * unit - 2, height: k.h * unit - 2)
                        .background(Color.secondary.opacity(k.label.isEmpty ? 0.08 : 0.2), in: RoundedRectangle(cornerRadius: 5))
                        .rotationEffect(.degrees(k.r))
                        .position(x: (k.cx - minX) * unit, y: (k.cy - minY) * unit)
                }
            }
            .frame(width: width * unit, height: height * unit, alignment: .topLeading)
        }
    }
}
