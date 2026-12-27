import Foundation

/// What one control does, in the terms the settings window offers. A friendlier view
/// over `ButtonBinding`, kept in the core so the conversion in both directions is
/// unit-tested.
public struct ButtonRow: Equatable, Sendable {
    /// `ActionCatalog.none` (leave alone), one of the catalogue ids, or a parametric
    /// choice such as `highlighter`, `shortcut` or `launch`.
    public var actionID: String
    /// Hold or toggle, for the choices that support it.
    public var mode: ActivationMode
    /// Slow pointer only: speed while slow as a percentage, or nil for the global value.
    public var speedPercent: Double?
    /// Custom keyboard shortcut.
    public var keyCode: Int?
    public var modifiers: [String]
    /// App/URL to open, shell command, or text to type.
    public var target: String
    /// The text of a shortcut recorded on Windows, set only by loading one. It is written back unless the keys are changed.
    public var windowsChord: String?
    /// Gesture button settings, when `actionID` is the gesture choice.
    public var gesture = GestureRows()
    /// Short and long press settings, when `actionID` is the press choice.
    public var press = PressRows()
    /// Haptic pattern number, when `actionID` is the haptic choice.
    public var waveform = HapticPattern.defaultID
    /// Actions Ring settings, when `actionID` is the ring choice.
    public var ring = RingRows()

    public init(actionID: String = ActionCatalog.none, mode: ActivationMode = .toggle,
                speedPercent: Double? = nil, keyCode: Int? = nil,
                modifiers: [String] = [], target: String = "") {
        self.actionID = actionID
        if actionID == ActionCatalog.ring { ring = .defaults }
        self.mode = mode
        self.speedPercent = speedPercent
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.target = target
    }

    /// The gesture choice's own settings: what each swipe does, as rows like any other control's.
    public struct GestureRows: Equatable, Sendable {
        public var threshold = 100.0
        public var freezePointer = true
        public var showFeedback = true
        /// How the movement is read. Carried through every round trip so an edit in the window never turns a mouse gesture back into a ball one.
        public var style = GestureStyle.ball
        /// Keyed like `GestureSpec.actions`: "tap", "up", "down", "left", "right".
        public var actions: [String: ButtonRow] = [:]
        public init() {}
        public init(spec: GestureSpec) {
            threshold = spec.threshold
            freezePointer = spec.freezePointer
            showFeedback = spec.showFeedback
            style = spec.style
            actions = spec.actions.mapValues { ButtonRow(action: $0) }
        }

        public func row(_ key: String) -> ButtonRow { actions[key] ?? ButtonRow() }

        /// A mouse gesture as Options+ starts one: 120 counts, the pointer held still, no trail, and a preset's five actions. What a
        /// mouse's row starts with when the gesture is first chosen.
        public static func mouseDefaults(preset: GesturePreset = .windowNavigation) -> GestureRows { GestureRows(spec: .mouseDefaults(preset: preset)) }

        /// The preset the five actions amount to, or Custom. Worked out from the rows each time, so editing any one of them is what
        /// makes it Custom.
        public var preset: GesturePreset {
            let scratch = Trigger(.hidBit, 99)
            var specs: [String: ActionSpec] = [:]
            for (key, row) in actions {
                guard var action = row.makeBinding(trigger: scratch)?.action else { continue }
                action.preset = nil           // a stored catalogue action carries its entry's id as a label; a preset's own does not
                specs[key] = action
            }
            return GesturePreset.matching(specs)
        }

        /// Fills the tap and the four directions from a preset. Custom changes nothing: it is just whatever the actions are.
        public mutating func apply(_ preset: GesturePreset) {
            for (key, action) in preset.actions { actions[key] = ButtonRow(action: action) }
        }
    }

    /// The press choice's own settings: what a short and a long press do.
    public struct PressRows: Equatable, Sendable {
        public var longPressSeconds = PressSpec.defaultLongPress
        /// Keyed like `PressSpec.actions`: "short" and "long".
        public var actions: [String: ButtonRow] = [:]
        public init() {}
        public func row(_ key: String) -> ButtonRow { actions[key] ?? ButtonRow() }
    }

    /// The Actions Ring choice's own settings: what each slot does, clockwise from the top, as rows like any other control's.
    /// A row that is not the ring holds none; choosing the ring fills in the Options+ defaults (`init(actionID:)`, or `.defaults`
    /// where a row changes its choice to the ring). Not filled by default, since each default slot is itself a row.
    public struct RingRows: Equatable, Sendable {
        public var slots: [ButtonRow] = []
        public init() {}
        public init(spec: ActionsRingSpec) { slots = spec.slots.map { ButtonRow(action: $0) } }

        /// Cut, Copy, Paste, Forward, Back, Undo, Redo and Open Finder.
        public static var defaults: RingRows { RingRows(spec: .optionsPlusDefaults) }
    }

    public var supportsMode: Bool { ActionCatalog.modeIDs.contains(actionID) }

    /// A row for a bare action (a gesture's swipe actions are not tied to a control).
    public init(action: ActionSpec) {
        self.init(binding: ButtonBinding(Trigger(.hidBit, 99), action))
    }

    // MARK: Binding -> row

    public init(binding: ButtonBinding?) {
        guard let a = binding?.action else { self.init(); return }   // a nil binding: callers use `AppConfig.row(for:)`
        if a.kind == .passthrough, let t = binding?.trigger {
            self.init(actionID: ControlDefaults.actionID(for: t))
            return
        }

        if let preset = a.preset, ActionCatalog.entry(preset) != nil, ActionCatalog.entry(preset)?.spec != nil {
            self.init(actionID: preset)
            return
        }
        switch a.kind {
        case .effects:
            self.init(actionID: ActionCatalog.highlighter, mode: a.mode ?? .hold)
        case .pointerSpeed:
            self.init(actionID: ActionCatalog.slowPointer, mode: a.mode ?? .hold,
                      speedPercent: a.speedFactor.map { $0 * 100 })
        case .scrollMode:
            self.init(actionID: ActionCatalog.scrollMode, mode: a.mode ?? .hold)
        case .shortcut:
            // A shortcut that matches a catalogue entry shows as that entry.
            var bare = a; bare.preset = nil
            if let match = ActionCatalog.entries.first(where: { $0.spec == bare }) {
                self.init(actionID: match.id)
            } else {
                let mac = a.translatedForMac          // a Windows shortcut shows, and is edited, as the keys the Mac presses
                self.init(actionID: ActionCatalog.customShortcut, keyCode: mac.keyCode, modifiers: mac.modifiers ?? [])
                if a.keyCode == nil { windowsChord = a.target }
            }
        case .launch:
            // A target that matches a catalogue place (Finder, Downloads) shows as that entry.
            var bare = a; bare.preset = nil
            if let match = ActionCatalog.entries.first(where: { $0.spec == bare }) {
                self.init(actionID: match.id)
            } else {
                self.init(actionID: ActionCatalog.launch, target: a.target ?? "")
            }
        case .shell:
            self.init(actionID: ActionCatalog.shell, target: a.target ?? "")
        case .typeText:
            self.init(actionID: ActionCatalog.typeText, target: a.target ?? "")
        case .macro:
            self.init(actionID: ActionCatalog.macro, target: a.target ?? "")
        case .none:
            self.init(actionID: ActionCatalog.disable)
        case .passthrough:
            self.init()
        case .gesture:
            self.init(actionID: ActionCatalog.gesture)
            if let g = a.gesture {
                gesture.threshold = g.threshold
                gesture.freezePointer = g.freezePointer
                gesture.showFeedback = g.showFeedback
                gesture.style = g.style
                gesture.actions = g.actions.mapValues { ButtonRow(action: $0) }
            }
        case .haptic:
            self.init(actionID: ActionCatalog.haptic)
            waveform = a.waveform ?? HapticPattern.defaultID
        case .press:
            self.init(actionID: ActionCatalog.press)
            if let p = a.press {
                press.longPressSeconds = p.longPressSeconds
                press.actions = p.actions.mapValues { ButtonRow(action: $0) }
            }
        case .ring:
            self.init(actionID: ActionCatalog.ring)       // a ring with no slots stored is the defaults
            if let r = a.ring { ring = RingRows(spec: r) }
        case .system, .mouseClick, .media, .scrollStep:
            var bare = a; bare.preset = nil
            if let match = ActionCatalog.entries.first(where: { $0.spec == bare }) {
                self.init(actionID: match.id)
            } else {
                self.init()
            }
        }
    }

    // MARK: Row -> binding

    /// The binding for this row, or nil when the control should keep its normal behaviour.
    public func makeBinding(trigger: Trigger) -> ButtonBinding? {
        let title = ActionCatalog.title(for: actionID)
        func binding(_ spec: ActionSpec, _ note: String? = nil) -> ButtonBinding {
            ButtonBinding(trigger, spec, note: note ?? title)
        }
        switch actionID {
        case ActionCatalog.none:
            return nil
        case ActionCatalog.highlighter:
            return binding(ActionSpec(.effects, mode: mode), "\(title) (\(mode.rawValue))")
        case ActionCatalog.slowPointer:
            return binding(ActionSpec(.pointerSpeed, mode: mode, speedFactor: speedPercent.map { $0 / 100 }),
                           "\(title) (\(mode.rawValue))")
        case ActionCatalog.scrollMode:
            return binding(ActionSpec(.scrollMode, mode: mode), "\(title) (\(mode.rawValue))")
        // These four need a detail (a key, a target) that is filled in after choosing the action.
        // The binding is kept while the detail is still empty so the choice sticks and the
        // detail field appears; the engine does nothing for an empty one.
        case ActionCatalog.customShortcut:
            if let chord = windowsChord, !chord.isEmpty {
                let mac = WindowsShortcut.parse(chord)
                // Untouched (or with no Mac key at all), the Windows text is what stays in the file.
                if mac == nil ? keyCode == nil : (keyCode == mac?.keyCode && Set(modifiers) == Set(mac?.modifiers ?? [])) {
                    return binding(ActionSpec(.shortcut, target: chord))
                }
            }
            return binding(ActionSpec(.shortcut, keyCode: keyCode, modifiers: modifiers))
        case ActionCatalog.launch:
            return binding(ActionSpec(.launch, target: target))
        case ActionCatalog.shell:
            return binding(ActionSpec(.shell, target: target))
        case ActionCatalog.typeText:
            return binding(ActionSpec(.typeText, target: target))
        case ActionCatalog.macro:
            return binding(ActionSpec(.macro, target: target), "Run a macro")
        case ActionCatalog.disable:
            return binding(ActionSpec(.none), "Disabled")
        case ActionCatalog.gesture:
            var spec = GestureSpec(threshold: gesture.threshold, freezePointer: gesture.freezePointer,
                                   showFeedback: gesture.showFeedback, style: gesture.style)
            let scratch = Trigger(.hidBit, 99)
            for (key, row) in gesture.actions {
                if let action = row.makeBinding(trigger: scratch)?.action { spec.actions[key] = action }
            }
            return binding(ActionSpec(.gesture, gesture: spec), "Gesture")
        case ActionCatalog.haptic:
            return binding(ActionSpec(.haptic, waveform: waveform), "Haptic pulse: \(HapticPattern.named(waveform)?.title ?? "pattern \(waveform)")")
        case ActionCatalog.press:
            var spec = PressSpec(longPressSeconds: press.longPressSeconds)
            let scratch = Trigger(.hidBit, 99)
            for (key, row) in press.actions {
                if let action = row.makeBinding(trigger: scratch)?.action { spec.actions[key] = action }
            }
            return binding(ActionSpec(.press, press: spec), "Short and long press")
        case ActionCatalog.ring:
            // An empty slot (nothing chosen) keeps its place as `.none`. A kind a slot cannot hold (a ring inside a ring, a gesture,
            // a short and long press) is stored as an empty slot too, so the file never holds one.
            let scratch = Trigger(.hidBit, 99)
            let slots = ring.slots.map { row -> ActionSpec in
                guard let action = row.makeBinding(trigger: scratch)?.action, ActionsRingSpec.allowedInSlot(action.kind) else { return ActionSpec(.none) }
                return action
            }
            return binding(ActionSpec(.ring, ring: ActionsRingSpec(slots: slots)), "Actions Ring")
        default:
            guard var spec = ActionCatalog.entry(actionID)?.spec else { return nil }
            spec.preset = actionID
            return binding(spec)
        }
    }
}

public extension AppConfig {
    /// The settings-window view of `trigger` as seen from `scope`. A control with no binding
    /// reads as its real default (Main button: Left click), not as an anonymous "default".
    func row(for trigger: Trigger, in scope: BindingScope = .everything) -> ButtonRow {
        if let binding = effectiveBinding(for: trigger, in: scope) { return ButtonRow(binding: binding) }
        return ButtonRow(actionID: ControlDefaults.actionID(for: trigger))
    }

    /// Whether `scope` itself has something for the control other than leaving it as it is.
    /// (From the everything scope: something other than its hardware default.)
    func isCustomised(_ trigger: Trigger, in scope: BindingScope = .everything) -> Bool {
        ownBindings(in: scope).contains { $0.trigger == trigger }
    }

    /// The scope a control's behaviour is inherited from, if it is not this scope's own.
    func inheritedSource(for trigger: Trigger, in scope: BindingScope) -> BindingScope? {
        guard !isCustomised(trigger, in: scope),
              let source = bindingSource(for: trigger, in: scope),
              effectiveBinding(for: trigger, in: scope) != nil else { return nil }
        return source
    }

    /// Set what `trigger` does in `scope`, leaving every other binding untouched.
    /// Choosing what the control would do anyway (its hardware default, or what the more
    /// general scope already gives it) stores nothing; choosing the hardware default where a
    /// more general scope remaps the control stores a passthrough.
    mutating func setRow(_ row: ButtonRow, for trigger: Trigger, in scope: BindingScope = .everything) {
        var own = ownBindings(in: scope).filter { $0.trigger != trigger }
        let inherited = inheritedBinding(for: trigger, in: scope)

        if row.actionID == ControlDefaults.actionID(for: trigger) {
            if inherited != nil { own.append(ButtonBinding(trigger, ActionSpec(.passthrough), note: "Normal behaviour")) }
        } else if let new = row.makeBinding(trigger: trigger), inherited?.action != new.action {
            own.append(new)
        }
        setOwnBindings(own, in: scope)
    }

    /// Remove `scope`'s own binding for `trigger`, so it falls back to what the more general
    /// scope gives it (or to the hardware default).
    mutating func clearOwn(_ trigger: Trigger, in scope: BindingScope) {
        setOwnBindings(ownBindings(in: scope).filter { $0.trigger != trigger }, in: scope)
    }

    /// Drop any base binding that only restates its control's default. The earlier model saved
    /// one when you chose "Left click" for the Main button, which then swallowed the button.
    func removingRedundantBindings() -> AppConfig {
        var copy = self
        copy.bindings.removeAll { b in
            ButtonRow(binding: b).actionID == ControlDefaults.actionID(for: b.trigger)
                && b.action.kind != .none          // an explicit "do nothing" is never redundant
        }
        return copy
    }

    func row(forBit bit: Int) -> ButtonRow { row(for: Trigger(.hidBit, bit)) }
    mutating func setRow(_ row: ButtonRow, forBit bit: Int) { setRow(row, for: Trigger(.hidBit, bit)) }
}
