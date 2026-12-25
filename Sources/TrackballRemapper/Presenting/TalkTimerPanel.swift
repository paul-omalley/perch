import AppKit
import RemapperCore
import SwiftUI

/// Borderless, non-activating floating pill panel for Talk Timer on macOS.
/// Stays above full-screen apps across Spaces, supports screen-share exclusion (`sharingType = .none`), and can be dragged anywhere on screen.
@MainActor
final class TalkTimerPanel: NSPanel {
    private static let topLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
    private static let edgeMargin: CGFloat = 18

    private let viewModel = TalkTimerPillModel()
    private var userDragged = false
    private var currentPosition: TalkTimerPosition = .topCentre

    var onPauseResume: (() -> Void)? {
        get { viewModel.onPauseResume }
        set { viewModel.onPauseResume = newValue }
    }
    var onPlusOne: (() -> Void)? {
        get { viewModel.onPlusOne }
        set { viewModel.onPlusOne = newValue }
    }
    var onStop: (() -> Void)? {
        get { viewModel.onStop }
        set { viewModel.onStop = newValue }
    }

    init(settings: TalkTimerSettings) {
        let initialSize = NSSize(width: 248, height: 56)
        super.init(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = Self.topLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        isMovableByWindowBackground = true

        let hosting = NSHostingView(rootView: TalkTimerPillView(model: viewModel).perchWindowRoot(fillsSurface: false))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        contentView = hosting

        apply(settings, positionChanged: true)

        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: self,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isVisible else { return }
                self.userDragged = true
            }
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func apply(_ settings: TalkTimerSettings, positionChanged: Bool) {
        let s = settings.normalized()
        sharingType = s.excludeFromCapture ? .none : .readOnly
        alphaValue = CGFloat(s.pillOpacity)
        if positionChanged || s.pillPosition != currentPosition {
            currentPosition = s.pillPosition
            userDragged = false
            if let screen = Self.targetScreen() {
                place(position: currentPosition, on: screen)
            }
        }
    }

    func update(_ status: TalkTimerStatus) {
        viewModel.status = status
    }

    func resetCustomPosition() {
        userDragged = false
    }

    func present() {
        if !userDragged, let screen = Self.targetScreen() {
            place(position: currentPosition, on: screen)
        } else {
            ensureOnScreen()
        }
        orderFrontRegardless()
    }

    func ensureOnScreen() {
        guard let screen = Self.bestScreen(for: frame) ?? Self.targetScreen() else { return }
        if !userDragged {
            place(position: currentPosition, on: screen)
            return
        }
        let visible = screen.visibleFrame
        var origin = frame.origin
        origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
        origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
        if origin != frame.origin {
            setFrameOrigin(origin)
        }
    }

    func place(position: TalkTimerPosition, on screen: NSScreen) {
        currentPosition = position
        let visible = screen.visibleFrame
        let size = contentView?.fittingSize ?? frame.size
        let w = max(size.width, 220)
        let h = max(size.height, 52)
        let x: CGFloat
        switch position {
        case .topLeft, .bottomLeft:
            x = visible.minX + Self.edgeMargin
        case .topRight, .bottomRight:
            x = visible.maxX - w - Self.edgeMargin
        case .topCentre, .bottomCentre:
            x = visible.midX - w / 2
        }
        let y: CGFloat
        switch position {
        case .bottomLeft, .bottomCentre, .bottomRight:
            y = visible.minY + Self.edgeMargin
        case .topLeft, .topCentre, .topRight:
            y = visible.maxY - h - Self.edgeMargin
        }
        setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
    }

    private static func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func bestScreen(for frame: NSRect) -> NSScreen? {
        NSScreen.screens.max(by: { frame.intersection($0.visibleFrame).area < frame.intersection($1.visibleFrame).area })
    }
}

private extension NSRect {
    var area: CGFloat { isNull || isEmpty ? 0 : width * height }
}

@MainActor
private final class TalkTimerPillModel: ObservableObject {
    @Published var status: TalkTimerStatus = .idle
    var onPauseResume: (() -> Void)?
    var onPlusOne: (() -> Void)?
    var onStop: (() -> Void)?
}

private struct TalkTimerPillView: View {
    @ObservedObject var model: TalkTimerPillModel

    var body: some View {
        let colours = Self.colours(for: model.status.urgency)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(colours.accent)
                    .frame(width: 8, height: 8)

                Text(model.status.phase == .overtime ? "+\(model.status.clockText)" : model.status.clockText)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white)

                if model.status.phase == .paused {
                    Text("PAUSED")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.78))
                } else if model.status.phase == .overtime {
                    Text("OVER")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.88))
                }

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    Button(action: { model.onPauseResume?() }) {
                        Image(systemName: model.status.phase == .paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 22)
                            .foregroundStyle(Color.white)
                            .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.status.phase == .overtime)
                    .help(model.status.phase == .paused ? "Resume talk timer" : "Pause talk timer")

                    Button(action: { model.onPlusOne?() }) {
                        Text("+1m")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6)
                            .frame(height: 22)
                            .foregroundStyle(Color.white)
                            .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Add one minute")

                    Button(action: { model.onStop?() }) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 24, height: 22)
                            .foregroundStyle(Color.white)
                            .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("Stop talk timer")
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                    Capsule()
                        .fill(colours.accent)
                        .frame(width: max(0, min(1, model.status.progress)) * geo.size.width)
                }
            }
            .frame(height: 3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minWidth: 232)
        .background(colours.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(colours.accent.opacity(0.45), lineWidth: 1)
        )
    }

    private static func colours(for urgency: TalkTimerUrgency) -> (background: Color, accent: Color) {
        switch urgency {
        case .halfway:
            return (Color(red: 0.086, green: 0.188, blue: 0.239).opacity(0.92), Color(red: 0.22, green: 0.74, blue: 0.97))
        case .warning:
            return (Color(red: 0.239, green: 0.169, blue: 0.071).opacity(0.94), Color(red: 0.98, green: 0.75, blue: 0.14))
        case .critical:
            return (Color(red: 0.271, green: 0.102, blue: 0.122).opacity(0.94), Color(red: 0.97, green: 0.44, blue: 0.44))
        case .overtime:
            return (Color(red: 0.498, green: 0.114, blue: 0.114).opacity(0.96), Color(red: 0.99, green: 0.65, blue: 0.65))
        case .normal:
            return (Color(red: 0.118, green: 0.133, blue: 0.165).opacity(0.92), Color(red: 0.39, green: 0.82, blue: 1.0))
        }
    }
}
