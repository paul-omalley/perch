import Foundation

// The Hyper key's behaviour as a pure state machine, so the rules are tested without a keyboard. The controller (Sources/TrackballRemapper/
// HyperKeyController.swift) feeds it what the event tap sees and does what it says.

/// What the event tap saw.
public enum HyperKeyEvent: Equatable, Sendable {
    /// The trigger key (F19, which the physical Hyper key has been remapped to) went down. Held down, it repeats: each repeat is another `triggerDown`.
    case triggerDown
    case triggerUp
    /// Any other key or mouse button went down or up while Hyper may be held.
    case otherKeyDown, otherKeyUp
    /// Stop everything: the tap was disabled, the Mac is going to sleep, the permission went. Anything held is let go.
    case reset
}

/// What to do about it, in order.
public enum HyperKeyOutput: Equatable, Sendable {
    /// Post Left Command, Option, Control and Shift going down.
    case modifiersDown
    /// Post the four going up, in the reverse order.
    case modifiersUp
    /// Post an Escape key press (a Hyper key tapped on its own, when that is set).
    case tapEscape
    /// Toggle Caps Lock (a Hyper key that is Caps Lock, tapped on its own, when that is set).
    case tapCapsLock
    /// Press the shortcut that is set for the tap (only ever sent when one is set).
    case tapShortcut
    /// Do not let the event reach apps (the trigger key never does).
    case swallow
}

public struct HyperKeyMachine: Sendable {
    public var tapAction: HyperTapAction
    /// Whether a shortcut is set for `.shortcut`. Without one that tap does nothing.
    public var shortcutConfigured: Bool
    /// Whether Hyper is down now.
    public private(set) var isHeld = false
    /// Whether another key or button went down while Hyper was held, which makes the press a chord and not a tap.
    private var used = false

    public init(tapAction: HyperTapAction, shortcutConfigured: Bool = false) { self.tapAction = tapAction; self.shortcutConfigured = shortcutConfigured }

    public mutating func handle(_ event: HyperKeyEvent) -> [HyperKeyOutput] {
        switch event {
        case .triggerDown:
            // A key held down sends repeats: the first one holds the modifiers, the rest are swallowed and do nothing.
            if isHeld { return [.swallow] }
            isHeld = true; used = false
            return [.swallow, .modifiersDown]
        case .triggerUp:
            guard isHeld else { return [.swallow] }
            isHeld = false
            // The modifiers come up first, so the tap is a plain key press and not one with Command, Option, Control and Shift on it.
            var out: [HyperKeyOutput] = [.swallow, .modifiersUp]
            if !used {
                switch tapAction {
                case .nothing: break
                case .escape: out.append(.tapEscape)
                case .capsLock: out.append(.tapCapsLock)
                case .shortcut: if shortcutConfigured { out.append(.tapShortcut) }
                }
            }
            used = false
            return out
        case .otherKeyDown:
            if isHeld { used = true }
            return []
        case .otherKeyUp:
            return []
        case .reset:
            guard isHeld else { return [] }
            isHeld = false; used = false
            return [.modifiersUp]
        }
    }
}
