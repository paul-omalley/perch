import AppKit
import RemapperCore
import SwiftUI

// The small pieces the Firmware, Health and History pages share (Task 13 part 3): a status chip, a status card on a tonal container, a neutral hero on
// the low container, a step badge, and the made-up state the pictures and the accessibility check draw instead of the live services. Colours come only
// from `SystemPagesMaterial` (RemapperCore), so every pairing is in the contrast tests.

/// A short fact in a pill: a tone's container and content colour, never the only signal (the words say it). Not a control, so it is 28 tall and is not
/// a Tab stop; VoiceOver reads it as text.
struct SystemChip: View {
    let text: String
    var systemImage: String?
    var tone: SystemStatusTone = .quiet
    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast
    @PerchTypeface private var interfaceFont

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 13, weight: .semibold)).accessibilityHidden(true) }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(interfaceFont.materialFont(.labelLarge))
        .foregroundStyle(material.color(tone.content))
        .padding(.horizontal, 12).padding(.vertical, 3)
        .frame(minHeight: SystemPagesMetrics.chipHeight)
        .background(material.color(tone.container), in: Capsule())
        .overlay { if contrast == .increased { Capsule().strokeBorder(material.color(.outline), lineWidth: 1) } }
        .accessibilityElement(children: .combine)
    }
}

/// The 56 point rounded square with a symbol in it that leads a hero (the hub cards' shape).
struct SystemIconShape: View {
    let symbol: String
    var tone: SystemStatusTone?
    @Environment(\.material) private var material

    var body: some View {
        let side = SystemPagesMetrics.iconShapeSize
        RoundedRectangle(cornerRadius: MaterialCorner.large.radius(forHeight: side), style: .continuous)
            .fill(material.color(tone?.container ?? SystemPagesMetrics.iconShapeContainer))
            .frame(width: side, height: side)
            .overlay {
                Image(systemName: symbol).font(.system(size: SystemPagesMetrics.iconSize))
                    .foregroundStyle(material.color(tone?.content ?? SystemPagesMetrics.iconShapeContent))
            }
            .accessibilityHidden(true)
    }
}

/// Something worth a look on a tonal container: a symbol (or, while Perch is working, the loading indicator), a title and the words under it, and the
/// actions that deal with it. Extra large corners. The words say what is going on; the tone only backs them up.
struct SystemStatusCard<Actions: View>: View {
    let tone: SystemStatusTone
    var symbol: String?
    var loading = false
    var loadingLabel = "Working"
    let title: String
    var message: String?
    var detail: [String] = []
    let actions: Actions
    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast
    @PerchTypeface private var interfaceFont

    init(tone: SystemStatusTone, symbol: String? = nil, loading: Bool = false, loadingLabel: String = "Working", title: String, message: String? = nil,
         detail: [String] = [], @ViewBuilder actions: () -> Actions) {
        self.tone = tone; self.symbol = symbol; self.loading = loading; self.loadingLabel = loadingLabel; self.title = title
        self.message = message; self.detail = detail; self.actions = actions()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SystemPagesMetrics.cardCorner.radius(forHeight: 0), style: .continuous)
        HStack(alignment: .top, spacing: 16) {
            Group {
                if loading { MaterialLoadingIndicator(contained: true, label: loadingLabel) } else if let symbol { Image(systemName: symbol).font(.system(size: 24, weight: .medium)) }
            }
            .frame(width: loading ? MaterialProgressMetrics.loadingContainerSize : 32, height: loading ? MaterialProgressMetrics.loadingContainerSize : 32)
            .padding(.top, loading ? 0 : 1)
            .foregroundStyle(material.color(tone.content))
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(interfaceFont.materialFont(.titleMedium, emphasised: true)).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let message { Text(message).font(interfaceFont.materialFont(.bodyMedium)).fixedSize(horizontal: false, vertical: true) }
                    ForEach(detail, id: \.self) { Text($0).font(interfaceFont.materialFont(.bodyMedium)).fixedSize(horizontal: false, vertical: true) }
                }
                .foregroundStyle(material.color(tone.content))
                .frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
        }
        .padding(.leading, 20).padding(.trailing, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(material.color(tone.container), in: shape)
        .overlay { if contrast == .increased { shape.strokeBorder(material.color(.outline), lineWidth: 1) } }
        .accessibilityElement(children: .contain)
    }
}

extension SystemStatusCard where Actions == EmptyView {
    init(tone: SystemStatusTone, symbol: String? = nil, loading: Bool = false, loadingLabel: String = "Working", title: String, message: String? = nil, detail: [String] = []) {
        self.init(tone: tone, symbol: symbol, loading: loading, loadingLabel: loadingLabel, title: title, message: message, detail: detail, actions: { EmptyView() })
    }
}

/// A neutral card on the low container with a leading shape: the firmware the keyboard runs, the battery now, how many snapshots there are. The page's
/// calm anchor; its content is the page's own.
struct SystemHero<Content: View>: View {
    let symbol: String
    @ViewBuilder var content: Content
    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SystemPagesMetrics.cardCorner.radius(forHeight: 0), style: .continuous)
        HStack(alignment: .top, spacing: 16) {
            SystemIconShape(symbol: symbol)
            VStack(alignment: .leading, spacing: 10) { content }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(material.color(SystemPagesMetrics.heroTier.role), in: shape)
        .overlay { if contrast == .increased { shape.strokeBorder(material.color(.outline), lineWidth: 1) } }
        .accessibilityElement(children: .contain)
    }
}

/// A step's badge: its number, or a tick when it is done, or a cross when it cannot be done.
struct SystemStepBadge: View {
    let number: Int
    let tone: SystemStepTone
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        Circle().fill(material.color(tone.container))
            .frame(width: SystemPagesMetrics.stepBadgeSize, height: SystemPagesMetrics.stepBadgeSize)
            .overlay {
                Group {
                    switch tone {
                    case .done: Image(systemName: "checkmark").font(.system(size: 15, weight: .bold))
                    case .blocked: Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                    case .current, .upcoming: Text("\(number)").font(interfaceFont.materialFont(.titleMedium, emphasised: true)).monospacedDigit()
                    }
                }
                .foregroundStyle(material.color(tone.content))
            }
            .accessibilityHidden(true)
    }
}

/// A step's heading: its badge, its title and a line saying where it stands. A heading for VoiceOver ("Step 2, Update mode, done").
struct SystemStepHeader: View {
    let number: Int
    let title: String
    let tone: SystemStepTone
    var status: String?
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        HStack(spacing: 14) {
            SystemStepBadge(number: number, tone: tone)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(interfaceFont.materialFont(.titleMedium, emphasised: true)).foregroundStyle(material.color(.onSurface))
                if let status { Text(status).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number), \(title)")
        .accessibilityValue(status ?? "")
        .accessibilityAddTraits(.isHeader)
    }
}

/// A row of buttons that is an item of a section: laid out from the leading edge and wrapping onto new lines when the column is narrow (a list item's own
/// `MaterialActionsBlock` stacks them all in a column as soon as they do not fit on one line).
struct SystemActionsBlock<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        MaterialListBlock { ChipFlow(spacing: 8, lineSpacing: 8) { Group { content }.fixedSize(horizontal: true, vertical: false) } }
    }
}

// MARK: - Made-up state for the pictures and the accessibility check

/// For the pictures and the accessibility check only: the state a page shows in place of the live services', and where its actions go instead of the
/// keyboard. Nothing in the app sets any of it. A page that is given a made-up model never starts reading a device, never opens a file panel and never
/// writes anything: its buttons put a line in `recorded`.
@MainActor
enum SystemPagesPictures {
    static var firmware: FirmwareModel?
    static var health: HealthModel?
    static var history: HistoryModel?
    /// What the page's buttons did while a made-up model was showing, in order ("firmware.flash", "history.restore 2026-11-12 ...").
    static var recorded: [String] = []

    static func reset() { firmware = nil; health = nil; history = nil; recorded = [] }
    static func record(_ what: String) { recorded.append(what) }
}

extension URL {
    /// Opens a web page in the browser (the firmware pages and guides).
    @MainActor func openInBrowser() { NSWorkspace.shared.open(self) }
}
