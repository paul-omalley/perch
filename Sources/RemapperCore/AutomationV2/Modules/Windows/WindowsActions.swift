import Foundation

// The action descriptors (docs/cli-api-v2.md section 9, "Actions"), built from the catalogue the app already has, plus what is true of each
// action on each platform. The tables below are copied into the C# module; the conformance cases and the unit tests on both sides check the same ids.

public struct ActionInfo: Equatable, Sendable {
    public var id: String
    public var title: String
    public var category: String
    public var runnable: Bool
    /// `needs-parameter`, `needs-held-button` or `use-macro-run` when not runnable.
    public var notRunnableReason: String?
    public var targetable: Bool
    public var macAvailable: Bool
    public var windowsAvailable: Bool
    /// Why Windows cannot do it, when it cannot.
    public var windowsReason: String?
    public var needs: [String]
    public var parameters: [JSONValue]
    /// The readable command that does the same (`window snap left`), when there is one.
    public var cli: String?
    /// The `WindowLayout` name the action puts a window at, for the layout actions.
    public var layout: String?

    public func available(on platform: String) -> Bool { platform == "windows" ? windowsAvailable : macAvailable }

    public var json: JSONValue {
        var o: [String: JSONValue] = [
            "id": .string(id), "title": .string(title), "category": .string(category), "runnable": .bool(runnable), "targetable": .bool(targetable),
            "tier": "guarded", "platforms": ["mac": .bool(macAvailable), "windows": .bool(windowsAvailable)],
            "parameters": .array(parameters),
        ]
        if let notRunnableReason { o["notRunnableReason"] = .string(notRunnableReason) }
        if !needs.isEmpty { o["needs"] = .array(needs.map { .string($0) }) }
        if targetable { o["target"] = ["members": .array(TargetSpec.members.map { .string($0) })] }
        if let cli { o["cli"] = .string(cli) }
        if let windowsReason, !windowsAvailable { o["windowsReason"] = .string(windowsReason) }
        return .object(o)
    }
}

public enum ActionTable {
    /// The catalogue ids that act on a window and so take a target.
    public static let layoutByAction: [String: String] = [
        "snapLeft": "leftHalf", "snapRight": "rightHalf", "snapTop": "topHalf", "snapBottom": "bottomHalf", "centreHalf": "centreHalf",
        "topLeft": "topLeft", "topRight": "topRight", "bottomLeft": "bottomLeft", "bottomRight": "bottomRight",
        "firstThird": "firstThird", "centreThird": "centreThird", "lastThird": "lastThird",
        "firstTwoThirds": "firstTwoThirds", "centreTwoThirds": "centreTwoThirds", "lastTwoThirds": "lastTwoThirds",
        "maximise": "maximise", "almostMaximise": "almostMaximise", "maximiseHeight": "maximiseHeight", "centreWindow": "centre",
        "makeSmaller": "makeSmaller", "makeLarger": "makeLarger", "moveLeft": "moveLeft", "moveRight": "moveRight", "moveUp": "moveUp", "moveDown": "moveDown",
        "nextDisplay": "nextDisplay", "previousDisplay": "previousDisplay", "restoreWindow": "restoreWindow",
    ]
    /// Other targetable actions: minimise the window; pin or unpin it.
    public static let minimise = "minimise"
    public static let togglePin = "toggleAlwaysOnTop"

    /// What Windows cannot do, and why (the catalogue entries `WindowsTable` marks unavailable).
    public static let windowsReasons: [String: String] = [
        "appExpose": "Windows has no App Exposé equivalent",
        "nextWindow": "Windows has no next-window-of-this-app key",
        "previousWindow": "Windows has no previous-window-of-this-app key",
        "hideApp": "Windows cannot hide an app",
        "hideOthers": "Windows cannot hide other apps",
        "toggleDock": "No equivalent of hiding the Dock",
        "lookUp": "No equivalent of Look Up",
        "screenshotTimer": "The Snipping Tool delay needs its own window",
        "ring": "Windows does not have the Actions Ring yet",
        "teleprompterToggle": "The teleprompter is Mac only", "teleprompterPlayPause": "The teleprompter is Mac only",
        "teleprompterFaster": "The teleprompter is Mac only", "teleprompterSlower": "The teleprompter is Mac only",
        "teleprompterBack": "The teleprompter is Mac only", "teleprompterForward": "The teleprompter is Mac only",
        "teleprompterPrevSection": "The teleprompter is Mac only", "teleprompterNextSection": "The teleprompter is Mac only",
    ]

    static let heldButton: Set<String> = ["highlighter", "slowPointer", "scrollMode", "gesture", "press", "ring", "haptic"]
    static let needsParameter: Set<String> = ["shortcut", "launch", "shell", "text"]

    /// The readable CLI spelling of the actions that have one (docs/cli-api-v2.md section 9, "Readable aliases").
    public static let cli: [String: String] = [
        "snapLeft": "window snap left", "snapRight": "window snap right", "snapTop": "window snap top", "snapBottom": "window snap bottom",
        "firstThird": "window snap first-third", "centreThird": "window snap centre-third", "lastThird": "window snap last-third",
        "firstTwoThirds": "window snap first-two-thirds", "centreTwoThirds": "window snap centre-two-thirds", "lastTwoThirds": "window snap last-two-thirds",
        "topLeft": "window snap top-left", "topRight": "window snap top-right", "bottomLeft": "window snap bottom-left", "bottomRight": "window snap bottom-right",
        "centreHalf": "window snap centre-half",
        "moveLeft": "window move left", "moveRight": "window move right", "moveUp": "window move up", "moveDown": "window move down",
        "makeSmaller": "window resize smaller", "makeLarger": "window resize larger",
        "maximise": "window maximise", "almostMaximise": "window almost-maximise", "maximiseHeight": "window maximise-height", "centreWindow": "window centre",
        "restoreWindow": "window restore", "nextDisplay": "window next-display", "previousDisplay": "window previous-display",
        "minimise": "window minimise", "toggleAlwaysOnTop": "window pin",
    ]

    static func parameters(for id: String) -> [JSONValue] {
        func p(_ name: String, _ type: String, required: Bool = false, allowed: [String]? = nil) -> JSONValue {
            var o: [String: JSONValue] = ["name": .string(name), "type": .string(type), "required": .bool(required)]
            if let allowed { o["enum"] = .array(allowed.map { .string($0) }) }
            return .object(o)
        }
        switch id {
        case "highlighter", "slowPointer", "scrollMode": return [p("mode", "string", allowed: ["hold", "toggle"])]
        case "gesture": return [p("swipes", "object", required: true)]
        case "press": return [p("short", "object", required: true), p("long", "object", required: true)]
        case "ring": return [p("slots", "array", required: true)]
        case "haptic": return [p("pattern", "string", required: true)]
        case "shortcut": return [p("keyCode", "integer", required: true), p("modifiers", "array", allowed: ["control", "option", "command", "shift"])]
        case "launch": return [p("target", "string", required: true)]
        case "shell": return [p("command", "string", required: true)]
        case "text": return [p("text", "string", required: true)]
        case "macro": return [p("macro", "string", required: true)]
        default: return []
        }
    }

    /// Everything in the catalogue, in catalogue order.
    public static func all() -> [ActionInfo] {
        ActionCatalog.entries.map { entry in
            let id = entry.id
            let runnable = entry.spec != nil
            var reason: String?
            if !runnable { reason = id == ActionCatalog.macro ? "use-macro-run" : (heldButton.contains(id) ? "needs-held-button" : "needs-parameter") }
            let layout = layoutByAction[id]
            let targetable = layout != nil || id == minimise || id == togglePin
            var needs: [String] = []
            if layout != nil || id == minimise { needs = ["accessibility", "unelevated-window"] }
            if id == togglePin { needs = ["screen-recording"] }
            return ActionInfo(id: id, title: entry.title, category: entry.category.rawValue, runnable: runnable, notRunnableReason: reason, targetable: targetable,
                              macAvailable: true, windowsAvailable: windowsReasons[id] == nil, windowsReason: windowsReasons[id], needs: needs,
                              parameters: runnable ? [] : parameters(for: id), cli: cli[id], layout: layout)
        }
    }
}

/// The names `place` and `layouts` accept for a layout: the `WindowLayout` name, the catalogue action id, or the kebab-case words.
public enum LayoutNames {
    /// The layout names in the order the catalogue lists them.
    public static let all: [String] = [
        "leftHalf", "rightHalf", "centreHalf", "topHalf", "bottomHalf", "topLeft", "topRight", "bottomLeft", "bottomRight",
        "firstThird", "centreThird", "lastThird", "firstTwoThirds", "centreTwoThirds", "lastTwoThirds",
        "maximise", "almostMaximise", "maximiseHeight", "centre", "makeSmaller", "makeLarger", "moveLeft", "moveRight", "moveUp", "moveDown",
        "nextDisplay", "previousDisplay", "restoreWindow",
    ]
    /// Layouts whose rectangle depends on where the window is now (or, for the display moves and restore, which window it is).
    public static let relative: Set<String> = ["maximiseHeight", "centre", "makeSmaller", "makeLarger", "moveLeft", "moveRight", "moveUp", "moveDown", "nextDisplay", "previousDisplay", "restoreWindow"]

    public static func kebab(_ name: String) -> String {
        var out = ""
        for ch in name { if ch.isUppercase { out += "-" + ch.lowercased() } else { out.append(ch) } }
        return out
    }

    /// The layout name for text typed by a person, or nil.
    public static func normalise(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let hit = all.first(where: { $0.lowercased() == t.lowercased() }) { return hit }
        if let action = ActionTable.layoutByAction.first(where: { $0.key.lowercased() == t.lowercased() }) { return action.value }
        let folded = t.lowercased()
        return all.first { kebab($0) == folded }
    }

    /// The catalogue action that does a layout.
    public static func action(for layout: String) -> String? { ActionTable.layoutByAction.first { $0.value == layout }?.key }
}

/// The geometry of the named layouts, from the same pure code the keyboard shortcuts use (`WindowLayout`), in `WRect`s.
public enum LayoutMath {
    /// The frame a layout gives a window now at `current`, in a display's usable area; nil for the layouts with no fixed place (restore, the display moves).
    public static func target(_ layout: String, in area: WRect, current: WRect) -> WRect? {
        guard let l = WindowLayout(rawValue: layout), let r = l.target(in: area.cg, current: current.cg) else { return nil }
        return WRect(r)
    }

    /// A window moved from one display's usable area to another's: the same relative place and size, kept inside the new area.
    public static func moved(_ frame: WRect, from: WRect, to: WRect) -> WRect {
        guard from.w > 0, from.h > 0 else { return frame }
        let rx = (frame.x - from.x) / from.w, ry = (frame.y - from.y) / from.h
        let w = min(frame.w / from.w * to.w, to.w), h = min(frame.h / from.h * to.h, to.h)
        let x = max(to.x, min(to.x + rx * to.w, to.x + to.w - w)), y = max(to.y, min(to.y + ry * to.h, to.y + to.h - h))
        return WRect(x: x, y: y, w: w, h: h)
    }
}
