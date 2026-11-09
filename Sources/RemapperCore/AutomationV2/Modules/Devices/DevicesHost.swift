import Foundation

// What the devices area needs from the app (docs/cli-api-v2.md sections 9 and 15.1): the devices Perch knows, the bindings in the shared file format's JSON
// (the same shapes `config.json` holds), and the services the Devices and Buttons pages use (rename, forget with Undo). The pure module never sees the app's
// `ButtonBinding` or `DeviceKind`, so the Windows module can be written the same way. Every method may be called from any thread; the app hops to the main
// thread itself. Mirrors windows/src/Perch.Pointer.Core/AutomationV2/Modules/Devices/IDevicesHost.cs.

/// One control of a device (a button, a wheel notch, a Logitech control, a gesture) as the app lists it for the Buttons page.
public struct ControlFact: Equatable, Sendable {
    public var kind: String
    public var value: Int
    public var name: String
    public init(kind: String, value: Int, name: String) { self.kind = kind; self.value = value; self.name = name }
}

/// What the app knows about one device. The module adds binding counts and the pages and setting commands that apply.
public struct DeviceFact: Equatable, Sendable {
    public var id: String
    public var name: String
    public var maker: String
    /// `mouse`, `trackball`, `keyboard`, `trackpad` or `other`.
    public var family: String
    public var connected: Bool
    /// How it reaches this computer when that is known: `usb`, `bluetooth`, `receiver`, `built-in`, `hid++`. Nil when the app cannot say.
    public var transport: String?
    /// Perch has it in its registry (built in, or set up by the person).
    public var registered: Bool
    public var builtIn: Bool
    /// The Devices page lets the person rename it / forget it.
    public var renamable: Bool
    public var forgettable: Bool
    public var vendorId: Int?
    public var productId: Int?
    public var batteryPercent: Int?
    public var charging: Bool?
    public var firmware: String?
    /// The app's own page ids for this device (`buttons`, `pointer`, `effects`, `device`, `keys`...).
    public var pages: [String]
    public var controls: [ControlFact]
    /// The device has settings of its own in the config (`deviceSettings` or `deviceOverrides`).
    public var hasOwnSettings: Bool
    /// Whether a rename or a forget is something the host can do for this id on this platform.
    public var notes: [String]
    public init(id: String, name: String, maker: String = "", family: String = "mouse", connected: Bool = false, transport: String? = nil, registered: Bool = true,
                builtIn: Bool = false, renamable: Bool = false, forgettable: Bool = false, vendorId: Int? = nil, productId: Int? = nil, batteryPercent: Int? = nil,
                charging: Bool? = nil, firmware: String? = nil, pages: [String] = [], controls: [ControlFact] = [], hasOwnSettings: Bool = false, notes: [String] = []) {
        self.id = id; self.name = name; self.maker = maker; self.family = family; self.connected = connected; self.transport = transport; self.registered = registered
        self.builtIn = builtIn; self.renamable = renamable; self.forgettable = forgettable; self.vendorId = vendorId; self.productId = productId
        self.batteryPercent = batteryPercent; self.charging = charging; self.firmware = firmware; self.pages = pages; self.controls = controls
        self.hasOwnSettings = hasOwnSettings; self.notes = notes
    }
}

/// The bindings in the shared file format: the top-level `bindings` and the `profiles` (each `{device?, app?, appName?, bindings:[...]}`).
public struct BindingSnapshot: Equatable, Sendable {
    public var base: [JSONValue]
    public var profiles: [JSONValue]
    public init(base: [JSONValue] = [], profiles: [JSONValue] = []) { self.base = base; self.profiles = profiles }
}

/// What an edit of the bindings did, as the module describes it.
public struct BindingEdit {
    /// The whole new base list, or nil when it did not change.
    public var newBase: [JSONValue]?
    /// The whole new profile list, or nil when it did not change. Either one set means "write".
    public var newProfiles: [JSONValue]?
    public var data: JSONValue
    /// When set, the app offers Undo for the edit with this message, as its pages do.
    public var undoMessage: String?
    /// For `binding.changed`: `{action, id, device?, app?}` for each binding that changed.
    public var changes: [JSONValue]
    public init(newBase: [JSONValue]? = nil, newProfiles: [JSONValue]? = nil, data: JSONValue, undoMessage: String? = nil, changes: [JSONValue] = []) {
        self.newBase = newBase; self.newProfiles = newProfiles; self.data = data; self.undoMessage = undoMessage; self.changes = changes
    }
    public var writes: Bool { newBase != nil || newProfiles != nil }
}

/// What the person has in front of them: which device last sent a press and which app is in front, for `profile active`.
public struct ActiveContext: Equatable, Sendable {
    public var app: String?
    public var appName: String?
    /// The device that last sent a press (the one a profile would be chosen for), when the app knows it.
    public var device: String?
    public var paused: Bool
    public init(app: String? = nil, appName: String? = nil, device: String? = nil, paused: Bool = false) { self.app = app; self.appName = appName; self.device = device; self.paused = paused }
}

/// A keyboard's keymap as the app holds it (read only): layers of rows of key labels.
public struct KeymapInfo: Equatable, Sendable {
    public var board: String
    public var name: String
    public var layers: Int
    public var rows: Int
    public var columns: Int
    /// `[layer][row][column]` key labels (nil for a position with no key).
    public var keys: [[[String?]]]
    public init(board: String, name: String, layers: Int, rows: Int, columns: Int, keys: [[[String?]]]) {
        self.board = board; self.name = name; self.layers = layers; self.rows = rows; self.columns = columns; self.keys = keys
    }
}

public enum KeymapResult: Equatable, Sendable {
    case keymap(KeymapInfo)
    /// The board is known but its keymap has not been read (or this platform does not hold one): the reason.
    case notAvailable(String)
    case unknownBoard
}

/// What forgetting a device removed.
public struct ForgetOutcome: Equatable, Sendable {
    public var name: String
    public var removedSettings: Bool
    public var removedBindings: Int
    public var removedProfiles: Int
    public init(name: String, removedSettings: Bool, removedBindings: Int, removedProfiles: Int) { self.name = name; self.removedSettings = removedSettings; self.removedBindings = removedBindings; self.removedProfiles = removedProfiles }
}

public protocol DevicesHost: AnyObject {
    /// Every device the app knows (connected, configured, registered), in no particular order. A failure when the registry cannot be read.
    func devices() -> Result<[DeviceFact], Failure>
    /// The bindings in the shared file format.
    func bindings() -> Result<BindingSnapshot, Failure>
    /// The saved macros as `(id, name)`, for `{kind:"macro", target}` and for naming a macro action.
    func macros() -> [(id: String, name: String)]
    /// Change the bindings on the main thread through the same store the Buttons page binds to (the revision bump and `setting.changed` follow from that, as does the config file and sync).
    /// `body` sees the current bindings and says what to do; with `apply` false nothing is written (a dry run).
    func editBindings(source: String, apply: Bool, _ body: (BindingSnapshot) -> Result<BindingEdit, Failure>) -> Result<BindingEdit, Failure>
    /// Rename a device as the Devices page does (a registered mouse; nothing else has a name to change). With `apply` false only checks.
    func renameDevice(id: String, name: String, source: String, apply: Bool) -> Result<Void, Failure>
    /// Forget a device with the Devices page's own service and Undo. With `apply` false it reports what would go.
    func forgetDevice(id: String, source: String, apply: Bool) -> Result<ForgetOutcome, Failure>
    /// Turns a shortcut written as text (`ctrl+alt+t`) into the members the shortcut action stores (`keyCode`, `modifiers` on the Mac; `target` on Windows), or nil when it cannot be read.
    func parseShortcut(_ text: String) -> [String: JSONValue]?
    /// The text for a stored shortcut action, or nil when it has no key this platform can name.
    func describeShortcut(_ action: JSONValue) -> String?
    /// Why a stored action cannot run on this platform, or nil when it can.
    func actionSupport(_ action: JSONValue) -> String?
    /// The app in front and the device that last sent a press.
    func activeContext() -> ActiveContext
    /// The keymap of a keyboard, when the app holds it.
    func keymap(board: String) -> KeymapResult
    /// Whether this app holds keyboard keymaps at all: nil when it does, else why not (for `/v2/capabilities`).
    func keymapSupport() -> String?
    /// An app as this computer names it, for a profile: a bundle id such as `com.apple.Safari` on the Mac, a program name such as `chrome.exe` on Windows. Nil when `text` is not one here.
    func normaliseApp(_ text: String) -> String?
    /// An example of what `normaliseApp` accepts, for messages.
    var appExample: String { get }
}
