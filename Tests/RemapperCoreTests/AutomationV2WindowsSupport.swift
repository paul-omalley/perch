import Foundation
@testable import RemapperCore

/// A fake desktop for the windows area: displays and windows from the host fixture's `windows` member (docs/conformance/hosts/windows.json). It moves
/// windows with the same pure layout code the app uses, so the conformance cases are deterministic and need no real window.
final class FakeWindowsHost: WindowsAreaHost {
    var pinMode = "liveCopy"
    var titlesAvailable = true
    var elevatedWindowMove: Bool?
    var displayList: [DisplayRecord] = []
    var windowList: [WindowRecord] = []
    var front: String?
    var pinned: [String] = []
    /// The first frame of each window before a run of layouts, for `restoreWindow`.
    var originals: [String: WRect] = [:]
    var calls: [String] = []

    init() {}

    convenience init(fixture: JSONValue) {
        self.init()
        pinMode = fixture["pinMode"]?.asString ?? "liveCopy"
        titlesAvailable = fixture["titlesAvailable"]?.asBool ?? true
        elevatedWindowMove = fixture["elevatedWindowMove"]?.asBool
        front = fixture["front"]?.asString
        pinned = (fixture["pinned"]?.asArray ?? []).compactMap(\.asString)
        for d in fixture["displays"]?.asArray ?? [] {
            displayList.append(DisplayRecord(id: d["id"]?.asString ?? "", name: d["name"]?.asString ?? "", main: d["main"]?.asBool ?? false,
                                             frame: WRect.parse(d["frame"]) ?? WRect(x: 0, y: 0, w: 1, h: 1), usable: WRect.parse(d["usable"]), scale: d["scale"]?.asDouble ?? 1))
        }
        for w in fixture["windows"]?.asArray ?? [] {
            let app = w["app"] ?? [:]
            windowList.append(WindowRecord(id: w["id"]?.asString ?? "", appName: app["name"]?.asString ?? "", bundleId: app["bundleId"]?.asString, exe: app["exe"]?.asString,
                                           pid: app["pid"]?.asInt ?? 0, title: w["title"]?.asString ?? "", frame: WRect.parse(w["frame"]) ?? WRect(x: 0, y: 0, w: 100, h: 100),
                                           minimised: w["minimised"]?.asBool ?? false, fullscreen: w["fullscreen"]?.asBool ?? false, ordinary: w["ordinary"]?.asBool ?? true,
                                           layer: w["layer"]?.asInt ?? 0, canMove: w["canMove"]?.asBool ?? true, canResize: w["canResize"]?.asBool ?? true, elevated: w["elevated"]?.asBool))
        }
    }

    func displays() -> [DisplayRecord] { displayList }
    func windows(all: Bool) -> [WindowRecord] { all ? windowList : windowList.filter(\.ordinary) }
    func frontWindowId() -> String? { front }
    func pinnedWindowIds() -> [String] { pinned }

    private func index(_ id: String) -> Int? { windowList.firstIndex { $0.id == id } }
    private func missing(_ id: String) -> Failure { .notFound(kind: "window", ref: id) }

    func applyLayout(_ layout: String, to windowId: String) -> Result<WindowRecord, Failure> {
        calls.append("layout:\(layout):\(windowId)")
        guard let i = index(windowId) else { return .failure(missing(windowId)) }
        let numbered = DisplayCatalog.number(displayList)
        let w = windowList[i]
        guard let on = DisplayCatalog.holding(w.frame, in: numbered) else { return .failure(.internalError("No display.")) }
        let target: WRect
        if layout == "restoreWindow" {
            guard let original = originals[windowId] else { return .failure(Failure(.invalidArgument, "No previous window size to restore.", details: ["reason": "nothing-to-restore"])) }
            target = original
            originals[windowId] = nil
        } else if layout == "nextDisplay" || layout == "previousDisplay" {
            guard numbered.count > 1, let at = numbered.firstIndex(where: { $0.id == on.id }) else { return .failure(Failure(.invalidArgument, "Only one display.", details: ["reason": "one-display"])) }
            let step = layout == "nextDisplay" ? 1 : -1
            let other = numbered[(at + step + numbered.count) % numbered.count]
            if originals[windowId] == nil { originals[windowId] = w.frame }
            target = LayoutMath.moved(w.frame, from: on.record.usable, to: other.record.usable)
        } else {
            guard let rect = LayoutMath.target(layout, in: on.record.usable, current: w.frame) else { return .failure(.invalid("Unknown layout.", reason: "unknown-layout")) }
            if originals[windowId] == nil { originals[windowId] = w.frame }
            target = rect
        }
        windowList[i].frame = target
        return .success(windowList[i])
    }

    func place(frame: WRect, windowId: String) -> Result<WindowRecord, Failure> {
        calls.append("place:\(windowId)")
        guard let i = index(windowId) else { return .failure(missing(windowId)) }
        if originals[windowId] == nil { originals[windowId] = windowList[i].frame }
        windowList[i].frame = frame
        return .success(windowList[i])
    }

    func minimise(windowId: String) -> Result<WindowRecord, Failure> {
        calls.append("minimise:\(windowId)")
        guard let i = index(windowId) else { return .failure(missing(windowId)) }
        windowList[i].minimised = true
        return .success(windowList[i])
    }

    func focus(windowId: String) -> Result<WindowRecord, Failure> {
        calls.append("focus:\(windowId)")
        guard let i = index(windowId) else { return .failure(missing(windowId)) }
        windowList[i].minimised = false
        front = windowId
        // Front to back: the focused window goes first.
        let w = windowList.remove(at: i)
        windowList.insert(w, at: 0)
        return .success(w)
    }

    func pin(windowId: String) -> Result<PinOutcome, Failure> {
        calls.append("pin:\(windowId)")
        guard index(windowId) != nil else { return .failure(missing(windowId)) }
        if pinned.contains(windowId) { return .success(PinOutcome(changed: false)) }
        pinned.append(windowId)
        return .success(PinOutcome(changed: true))
    }

    func unpin(windowId: String) -> Result<PinOutcome, Failure> {
        calls.append("unpin:\(windowId)")
        guard pinned.contains(windowId) else { return .success(PinOutcome(changed: false)) }
        pinned.removeAll { $0 == windowId }
        return .success(PinOutcome(changed: true))
    }
}
