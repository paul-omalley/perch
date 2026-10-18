import Foundation

/// What each control does when nothing is bound to it: ELECOM's standard layout.
/// The settings window shows these as the selected option, and choosing the default
/// stores no binding at all, so the button is never swallowed or re-posted.
public enum ControlDefaults {
    public static func actionID(for trigger: Trigger) -> String {
        switch trigger.kind {
        case .hidBit:
            switch trigger.value {
            case 0: return "leftClick"
            case 1: return "rightClick"
            case 2: return "middleClick"
            case 3: return "mouseBack"
            case 4: return "mouseForward"
            default: return ActionCatalog.none      // buttons 6 to 8 / HUGE Fn1 to Fn3
            }
        case .wheel:
            switch WheelDirection(rawValue: trigger.value) {
            case .up: return "scrollUp"
            case .down: return "scrollDown"
            case .tiltLeft: return "scrollLeft"
            case .tiltRight: return "scrollRight"
            case nil: return ActionCatalog.none
            }
        case .key, .gesture:
            return ActionCatalog.none
        case .control:
            return LogitechControls.defaultActionID(cid: trigger.value)
        }
    }
}
