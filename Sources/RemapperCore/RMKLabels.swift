import Foundation

/// How a native action reads: cap text for the key drawing (`label`), a one-line name (`title`, as "Layer 1 (hold)" or "Hold: Shift, tap: A")
/// and a sentence for the inspector (`detail`). Keys Perch already names (letters, F keys, media) share their text.
extension RMK.Action {

    /// Where Perch draws a Universal Symbol's character: small "Universal" under it.
    private static let universalCap = "Universal"

    public func label(naming: KeyNaming = .mac) -> QMKKeycode.Label {
        func joined(_ mods: RMK.Mods, _ main: String) -> String {
            let t = mods.text(naming)
            return naming == .mac || t.isEmpty ? t + main : t + "+" + main
        }
        switch self {
        case .no: return QMKKeycode.Label("", kind: .none)
        case .key(let k): return RMK.keyText(k, naming: naming).label
        case .modifier(let m): return QMKKeycode.Label(m.text(naming), kind: .modifier)
        case .keyWithModifier(let k, let m): return QMKKeycode.Label(joined(m, RMK.hidText(k, naming: naming).label.main), kind: .wrapped)
        case .layerOn(let n): return QMKKeycode.Label("MO \(n)", kind: .layer)
        case .layerOnWithModifier(let n, let m): return QMKKeycode.Label("LM \(n)", sub: m.text(naming), kind: .layerMod)
        case .layerOff(let n): return QMKKeycode.Label("Off \(n)", kind: .layer)
        case .layerToggle(let n): return QMKKeycode.Label("TG \(n)", kind: .layer)
        case .defaultLayer(let n): return QMKKeycode.Label("DF \(n)", kind: .layer)
        case .layerToggleOnly(let n): return QMKKeycode.Label("TO \(n)", kind: .layer)
        case .triLayerLower: return QMKKeycode.Label("Lower", kind: .quantum)
        case .triLayerUpper: return QMKKeycode.Label("Upper", kind: .quantum)
        case .triggerMacro(let n): return QMKKeycode.Label("M\(n)", kind: .macro)
        case .oneShotLayer(let n): return QMKKeycode.Label("OSL \(n)", kind: .layer)
        case .oneShotModifier(let m): return QMKKeycode.Label("OS " + m.text(naming), kind: .oneShotMod)
        case .oneShotKey(let k): return QMKKeycode.Label(RMK.hidText(k, naming: naming).label.main, sub: "one shot", kind: .oneShotMod)
        case .light(let i): return QMKKeycode.Label(RMK.lightText(i).cap, kind: .lighting)
        case .keyboardControl(let i): return QMKKeycode.Label(RMK.keyboardControlText(i).cap, kind: .quantum)
        case .special(let i): return QMKKeycode.Label(RMK.specialText(i).cap, kind: .quantum)
        case .persistentDefaultLayer(let n): return QMKKeycode.Label("DF \(n)", sub: "kept", kind: .layer)
        case .user(let id):
            if let s = RMK.Universal.symbol(id: id) { return QMKKeycode.Label(s.character, sub: Self.universalCap, kind: .custom) }
            if let l = RMK.Universal.letter(id: id) { return QMKKeycode.Label(l.character, sub: Self.universalCap, kind: .custom) }
            if let c = RMK.Universal.control(id: id) { return QMKKeycode.Label(c.cap, sub: Self.universalCap, kind: .custom) }
            return QMKKeycode.Label("User \(id)", kind: .custom)
        }
    }

    /// One line: "Layer 1 (hold)", "Ctrl+A", "Repeat key", "Universal: ,".
    public func title(naming: KeyNaming = .mac) -> String {
        switch self {
        case .no: return "No action"
        case .key(let k): return RMK.keyText(k, naming: naming).long
        case .modifier(let m): return RMK.words(m, naming: naming)
        case .keyWithModifier(let k, let m): return RMK.words(m, naming: naming) + " + " + RMK.hidText(k, naming: naming).long
        case .layerOn(let n): return "Layer \(n) (hold)"
        case .layerOnWithModifier(let n, let m): return "Layer \(n) (hold) with \(RMK.words(m, naming: naming))"
        case .layerOff(let n): return "Layer \(n) off"
        case .layerToggle(let n): return "Layer \(n) (toggle)"
        case .defaultLayer(let n): return "Default layer \(n)"
        case .layerToggleOnly(let n): return "Layer \(n) only"
        case .triLayerLower: return "Tri-layer lower"
        case .triLayerUpper: return "Tri-layer upper"
        case .triggerMacro(let n): return "Macro \(n)"
        case .oneShotLayer(let n): return "Layer \(n) (one shot)"
        case .oneShotModifier(let m): return "\(RMK.words(m, naming: naming)) (one shot)"
        case .oneShotKey(let k): return "\(RMK.hidText(k, naming: naming).long) (one shot)"
        case .light(let i): return RMK.lightText(i).long
        case .keyboardControl(let i): return RMK.keyboardControlText(i).long
        case .special(let i): return RMK.specialText(i).long
        case .persistentDefaultLayer(let n): return "Default layer \(n) (kept after a restart)"
        case .user(let id):
            if let s = RMK.Universal.symbol(id: id) { return "Universal: \(s.character)" }
            if let l = RMK.Universal.letter(id: id) { return "Universal: \(l.character)" }
            if let c = RMK.Universal.control(id: id) { return "Universal: \(c.name)" }
            return "User action \(id)"
        }
    }

    /// A sentence saying what the key does.
    public func detail(naming: KeyNaming = .mac) -> String {
        switch self {
        case .no: return "No action: this part of the key does nothing."
        case .key(let k): return RMK.keyText(k, naming: naming).long + "."
        case .modifier(let m): return "Holds \(RMK.words(m, naming: naming)) down."
        case .keyWithModifier: return title(naming: naming) + ", sent together."
        case .layerOn(let n): return "Layer \(n) while the key is held."
        case .layerOnWithModifier(let n, let m): return "Layer \(n) while the key is held, with \(RMK.words(m, naming: naming)) held too."
        case .layerOff(let n): return "Turns layer \(n) off."
        case .layerToggle(let n): return "Toggles layer \(n) on and off."
        case .defaultLayer(let n): return "Makes layer \(n) the default layer until the keyboard restarts."
        case .layerToggleOnly(let n): return "Turns layer \(n) on and every other layer off (the default layer stays)."
        case .triLayerLower: return "Tri-layer: the lower layer (with Upper, turns on the third layer)."
        case .triLayerUpper: return "Tri-layer: the upper layer (with Lower, turns on the third layer)."
        case .triggerMacro(let n): return "Runs macro \(n)."
        case .oneShotLayer(let n): return "Layer \(n) for the next key press only."
        case .oneShotModifier(let m): return "\(RMK.words(m, naming: naming)) for the next key press only."
        case .oneShotKey(let k): return "Types \(RMK.hidText(k, naming: naming).long) on the next key press only."
        case .light(let i): return RMK.lightText(i).long + "."
        case .keyboardControl(let i): return RMK.keyboardControlText(i).long + "."
        case .special(let i): return RMK.specialText(i).long + "."
        case .persistentDefaultLayer(let n): return "Makes layer \(n) the default layer and keeps that after a restart."
        case .user(let id):
            if let s = RMK.Universal.symbol(id: id) { return "Universal Symbols: types \(s.character) (\(s.name.lowercased())) in the English and the Russian input layout alike." }
            if let l = RMK.Universal.letter(id: id) { return "Universal Symbols: types \(l.character) in the Russian layout (hold Shift for the capital); does nothing in the English one." }
            if let c = RMK.Universal.control(id: id) { return "Universal Symbols: " + c.detail }
            return "A user action of the keyboard's firmware (number \(id)); Perch does not know what it does."
        }
    }

}

extension RMK.KeyAction {

    public func label(naming: KeyNaming = .mac) -> QMKKeycode.Label {
        switch self {
        case .no: return QMKKeycode.Label("", kind: .none)
        case .transparent: return QMKKeycode.Label("▽", kind: .transparent)
        case .single(let a): return a.label(naming: naming)
        case .tap(let a):
            let l = a.label(naming: naming)
            return QMKKeycode.Label(l.main, sub: l.sub ?? "tap", kind: l.kind)
        case .tapHold(let tap, let hold, _):
            let t = tap.label(naming: naming)
            let h: String
            var kind = QMKKeycode.Kind.modTap
            switch hold {
            case .modifier(let m): h = m.text(naming)
            case .layerOn(let n): h = "L\(n)"; kind = .layerTap
            default: h = hold.label(naming: naming).main
            }
            return QMKKeycode.Label(t.main.isEmpty ? h : t.main, sub: t.main.isEmpty ? nil : h, kind: kind)
        case .morse(let n): return QMKKeycode.Label("TD \(n)", kind: .tapDance)
        case .raw(let b): return QMKKeycode.Label("Native", sub: "\(b.count) B", kind: .custom)
        }
    }

    /// One line: "Ctrl+A", "Hold: Shift, tap: A", "Tap dance 4".
    public func title(naming: KeyNaming = .mac) -> String {
        switch self {
        case .no: return "No action"
        case .transparent: return "Transparent"
        case .single(let a): return a.title(naming: naming)
        case .tap(let a): return a.title(naming: naming) + " (quick tap)"
        case .tapHold(let tap, let hold, let profile):
            return "Hold: \(hold.title(naming: naming)), tap: \(tap.title(naming: naming))" + (profile.isDefault ? "" : " (own timing)")
        case .morse(let n): return "Tap dance \(n)"
        case .raw(let b): return "Native action, \(b.count) bytes"
        }
    }

    /// A sentence for the inspector.
    public func detail(naming: KeyNaming = .mac) -> String {
        switch self {
        case .no: return "No action: pressing the key does nothing."
        case .transparent: return "Transparent: uses whatever the layer below has for this key."
        case .single(let a): return a.detail(naming: naming)
        case .tap(let a): return a.detail(naming: naming) + " It is sent as a quick tap: it does not wait for the key to be let go."
        case .tapHold(let tap, let hold, let profile):
            return "Tap: \(tap.title(naming: naming)). Hold: \(hold.title(naming: naming))." + (profile.isDefault ? "" : " Timing: " + RMK.profileText(profile) + ".")
        case .morse(let n): return "Tap dance \(n): the keyboard's morse entry \(n), which has its own actions for a tap, a hold, a double tap and a tap then hold (see Combos & More)."
        case .raw(let b):
            return "A native action of this keyboard's firmware (RMK) that Perch cannot read yet. Its bytes are " + b.map { String(format: "%02x", $0) }.joined(separator: " ") + ". It is kept exactly as it is."
        }
    }

    /// Cap text in one piece, for a list.
    public func summary(naming: KeyNaming = .mac) -> String {
        let l = label(naming: naming)
        return l.sub.map { l.main + " " + $0 } ?? l.main
    }
}

extension RMK {
    /// "hold after 200 ms, permissive hold, gap 150 ms": only what the profile sets; the rest is the keyboard's default.
    public static func profileText(_ p: MorseProfile) -> String {
        var parts: [String] = []
        if let t = p.holdTimeout { parts.append("hold after \(t) ms") }
        if let g = p.gapTimeout { parts.append("gap \(g) ms") }
        switch p.mode {
        case .normal?: parts.append("decide by time only")
        case .permissiveHold?: parts.append("permissive hold")
        case .holdOnOtherPress?: parts.append("hold on other press")
        case nil: break
        }
        if let u = p.unilateralTap { parts.append(u ? "same-hand taps count as taps" : "same-hand taps not special") }
        if let f = p.flowTap { parts.append(f ? "flow tap on" : "flow tap off") }
        return parts.isEmpty ? "the keyboard's defaults" : parts.joined(separator: ", ")
    }
}
