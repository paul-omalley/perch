import Foundation

// What the macros area needs from the app (docs/cli-api-v2.md section 15.1). Macros cross this line as JSON in the shared file format
// (docs/perch-macros-format.md), so the pure module never sees `PerchMacro` and the Windows module can be written the same way. Every method may be called
// from any thread; the app's implementation hops to the main thread itself.

/// What an edit of the macro list did, as the module describes it.
public struct MacroEdit {
    /// The whole new list in file order, or nil when nothing changed (a dry run, or a no-op).
    public var newList: [JSONValue]?
    /// The reply's data.
    public var data: JSONValue
    /// When set, the app offers Undo for the edit with this message (a delete, a replacing import), exactly as its Macros page does.
    public var undoMessage: String?
    /// Macros to stop before the list changes (a deleted macro stops playing, as it does in the app).
    public var stop: [String] = []
    /// What to tell event clients: `{action, id, name}` for each macro that changed.
    public var changes: [JSONValue] = []
    public init(newList: [JSONValue]?, data: JSONValue, undoMessage: String? = nil, stop: [String] = [], changes: [JSONValue] = []) {
        self.newList = newList; self.data = data; self.undoMessage = undoMessage; self.stop = stop; self.changes = changes
    }
}

/// Why a run did not start.
public enum MacroRunStart: Equatable, Sendable {
    case started
    /// Eight macros are playing already.
    case busy
    /// None of the macro's steps can play.
    case empty
    /// Perch is paused.
    case paused
    /// The OS permission that posting keys and clicks needs is off (Mac: accessibility).
    case needsPermission(String)
}

/// How a keyboard macro's action is shown. `type` is `text`, `tap`, `down`, `up`, `delay` or `raw`.
public struct KeyboardMacroAction: Equatable, Sendable {
    public var type: String
    public var text: String?
    public var keycode: Int?
    public var key: String?
    public var ms: Int?
    public var bytes: [Int]?
    public init(type: String, text: String? = nil, keycode: Int? = nil, key: String? = nil, ms: Int? = nil, bytes: [Int]? = nil) {
        self.type = type; self.text = text; self.keycode = keycode; self.key = key; self.ms = ms; self.bytes = bytes
    }
}

/// A connected VIA or Vial keyboard and the macros read from it.
public struct KeyboardBoardInfo: Equatable, Sendable {
    public var id: String
    public var name: String
    public var vendorId: Int
    public var productId: Int
    /// Whether the keyboard's macro memory has been read yet.
    public var macrosRead: Bool
    public var macroCount: Int?
    public var macroBufferSize: Int?
    /// One list of actions for each slot, in slot order. Empty when they have not been read.
    public var slots: [[KeyboardMacroAction]]
    public init(id: String, name: String, vendorId: Int, productId: Int, macrosRead: Bool, macroCount: Int?, macroBufferSize: Int?, slots: [[KeyboardMacroAction]]) {
        self.id = id; self.name = name; self.vendorId = vendorId; self.productId = productId; self.macrosRead = macrosRead
        self.macroCount = macroCount; self.macroBufferSize = macroBufferSize; self.slots = slots
    }
}

public protocol MacrosHost: AnyObject {
    /// The saved macros in file order, each as the shared file format's JSON object. A failure when the saved list cannot be read.
    func macros() -> Result<[JSONValue], Failure>
    /// How many bindings play each macro, by lower-case id.
    func bindingCounts() -> [String: Int]
    /// A new lower-case UUID for a macro.
    func newMacroId() -> String
    /// Change the list on the main thread, through the same store the Macros page binds to (one undo step, the revision bump and `setting.changed` follow from that).
    /// `body` sees the current list and binding counts and says what to do; with `apply` false nothing is written (a dry run).
    func edit(source: String, apply: Bool, _ body: ([JSONValue], [String: Int]) -> Result<MacroEdit, Failure>) -> Result<MacroEdit, Failure>

    /// Lower-case ids of the macros playing now (from any cause).
    func runningIds() -> Set<String>
    /// Start a macro the way a wheel notch would. `onStep` hears the step (1-based) and its type word, `onEnd` is told once, after everything held is let go.
    func startRun(macro: JSONValue, onStep: @escaping (_ step: Int, _ of: Int, _ type: String) -> Void, onEnd: @escaping (_ ending: String, _ passes: Int, _ durationMs: Int) -> Void) -> MacroRunStart
    /// Stop one macro now and let go of everything it holds, before this returns. True when it was playing.
    @discardableResult func stopRun(id: String) -> Bool
    /// Stop everything, as the app's Stop All Macros does. Returns how many were playing.
    @discardableResult func stopAllRuns() -> Int

    /// The connected keyboards with their macros, in a stable order.
    func keyboards() -> [KeyboardBoardInfo]
}
