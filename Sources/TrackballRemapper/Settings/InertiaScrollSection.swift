import RemapperCore
import SwiftUI

/// Inertia scrolling for one mouse, or with `kind` nil the choice every mouse starts from: a hard spin of the wheel (or a trackball in
/// scroll mode) keeps the page gliding. Off until switched on, and only for the mouse it is switched on for.
///
/// With `kind` nil it also carries the one switch that makes the trackpad's Inertia scrolling follow these settings.
///
/// Every edit goes through `AppConfig.editMomentum`, which stores nothing when the value is the default (so switching it on and back
/// off leaves no trace) and keeps an explicit default for a mouse that opts out of a shared choice.
struct InertiaScrollSection: View {
    /// nil edits the choice every mouse starts from.
    let kind: DeviceKind?
    @ObservedObject var store: SettingsStore

    private var current: MomentumSettings { store.config.momentumShown(for: kind) }
    private var enabled: Bool { current.scroll.enabled }

    /// The scroll-mode toggle belongs wherever `ScrollModeSection` is shown: a trackball, or the shared default (any mouse may be one).
    private var hasScrollMode: Bool { kind?.isTrackball ?? true }

    private var wheelOwner: String { kind == nil ? "each mouse's" : "this mouse's" }

    private func binding<T>(_ keyPath: WritableKeyPath<MomentumSettings, T>) -> Binding<T> {
        Binding(get: { current[keyPath: keyPath] },
                set: { new in store.config.editMomentum(for: kind) { $0[keyPath: keyPath] = new } })
    }

    private var onTrackpad: Binding<Bool> {
        Binding(get: { store.config.followsSharedInertia }, set: { store.config.setMomentumOnTrackpad($0) })
    }

    var body: some View {
        Section {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Inertia scrolling").perchFont(.headline)
                    Text("A hard spin keeps the page gliding.").perchFont(.callout).foregroundStyle(.perchSecondary)
                }
                Spacer(minLength: 8)
                Toggle("Inertia scrolling", isOn: binding(\.scroll.enabled)).labelsHidden().toggleStyle(.switch)
            }
            .searchAnchor("momentum.scroll")
            if kind == nil {
                // The one switch that carries these settings over to the trackpad. Coast stays the trackpad's own, and the trackpad's
                // own values are kept (just not used) while this is on.
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Also use these on the trackpad", isOn: onTrackpad)
                    Text("The trackpad's Inertia scrolling then uses these settings. Coast stays separate. Turn it off to give the trackpad its own settings.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                }
            }
            if enabled {
                MomentumTuningControls(tuning: binding(\.scroll.tuning), sensitivityTitle: "Spin sensitivity",
                                       sensitivityHelp: "How fast the wheel has to spin before the page keeps gliding on its own. Left needs a hard spin before the page keeps gliding, right starts from a gentle one.")
                Toggle("Stop on click", isOn: binding(\.scroll.stopOnClick))
                Text("Rolling the wheel (or moving the ball, on a trackball) always stops a glide. This also stops it when you click.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                if hasScrollMode {
                    Toggle("Keep gliding when the ball stops", isOn: binding(\.scroll.keepGlidingAfterBallRelease))
                    Text("In scroll mode, a fast roll that you stop keeps the page gliding. Roll the ball again to stop it.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                }
                MomentumAppListEditor(title: "Don't glide in these apps", apps: binding(\.disabledApps))
                SmoothScrollTryArea()
            }
        } footer: {
            Text("Inertia scrolling also smooths \(wheelOwner) wheel: it replaces the usual line-by-line scrolling on \(kind == nil ? "those mice" : "this mouse") with smooth pixel scrolling, and a hard spin keeps the page gliding. A mouse that already free-spins in hardware (an MX Master in free spin) is best left off. Slow, single clicks feel the same as Smooth scrolling. With Inertia scrolling on, Smooth scrolling's Distance per click, Acceleration and Tag scrolls still set how far a spin travels, and its Glide shapes slow clicks.")
        }
    }
}
