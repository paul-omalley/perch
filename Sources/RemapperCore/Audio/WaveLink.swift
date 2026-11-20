import Foundation

// Elgato Wave Link's local API, as plain values. The Wave XLR and Wave:3 accept CoreAudio mute and volume writes and ignore them: their
// real mute lives in Wave Link (an app that serves JSON-RPC 2.0 over a WebSocket on 127.0.0.1). Here is only the wire format, the parsing
// and the matching of a Wave Link device to a CoreAudio one, so all of it is tested with real captured messages and no socket. The socket
// itself is `WaveLinkClient` in the app target.

/// One input of one Wave Link device that reports a mute. Inputs that report no `isMuted` are left out: there is nothing to mirror.
public struct WaveLinkInput: Equatable, Sendable {
    public var deviceID: String
    public var inputID: String
    /// False for an ordinary device (a webcam, the Mac's own microphone) that Wave Link mirrors from macOS: its mute is macOS's, not Wave Link's.
    public var isWaveDevice: Bool
    public var isMuted: Bool

    public init(deviceID: String, inputID: String, isWaveDevice: Bool, isMuted: Bool) {
        self.deviceID = deviceID; self.inputID = inputID; self.isWaveDevice = isWaveDevice; self.isMuted = isMuted
    }
}

/// Wave Link as the audio layer sees it. The real one is `WaveLinkClient`; tests use a fake. Main thread only.
public protocol WaveLinkService: AnyObject {
    /// True while Wave Link is connected and `inputs` is a fresh snapshot.
    var isReachable: Bool { get }
    /// The inputs that report a mute; empty when Wave Link is not reachable.
    var inputs: [WaveLinkInput] { get }
    /// Asks Wave Link to mute or unmute the input. False when it cannot be sent (not reachable, or held back after an error reply).
    func setMuted(_ muted: Bool, deviceID: String, inputID: String) -> Bool
    /// Set by `RoutedAudioHardware`: true while a Wave device is connected. The service connects (and retries) only while this is true.
    var wantsConnection: Bool { get set }
    /// Fires on the main queue when `isReachable` or `inputs` changes.
    var onChange: (() -> Void)? { get set }
}

public enum WaveLinkWire {
    /// The default port Wave Link serves on, and how many ports above it are tried (it moves up when the first is taken).
    public static let firstPort = 1884
    public static let portCount = 10

    public enum WireMessage: Equatable, Sendable {
        /// A reply to a request. `ok` is false for a JSON-RPC error reply.
        case response(id: Int, ok: Bool)
        /// A message with a method and no id.
        case notification(method: String)
        case other
    }

    // MARK: Requests

    public static func applicationInfoRequest(id: Int) -> String { request(id: id, method: "getApplicationInfo", params: nil) }
    public static func inputDevicesRequest(id: Int) -> String { request(id: id, method: "getInputDevices", params: nil) }

    public static func setMutedRequest(id: Int, deviceID: String, inputID: String, muted: Bool) -> String {
        request(id: id, method: "setInputDevice", params: ["id": deviceID, "inputs": [["id": inputID, "isMuted": muted]]])
    }

    /// Keys are sorted so the text is stable; the server reads it as JSON, so their order does not matter to it.
    private static func request(id: Int, method: String, params: [String: Any]?) -> String {
        var object: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params { object["params"] = params }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Replies

    /// Whether a `getApplicationInfo` reply is Wave Link (its `appID` is "EWL"), so another program on one of the ports is never talked to.
    public static func isWaveLink(applicationInfo data: Data) -> Bool {
        guard let object = json(data), let result = object["result"] as? [String: Any] else { return false }
        return result["appID"] as? String == "EWL"
    }

    /// The inputs in a `getInputDevices` reply (the whole reply, or just its result). Parsed as JSON, never matched as text: the key order
    /// differs between replies. A device without an id, or an input without an id or an `isMuted`, is skipped.
    public static func parseInputs(_ data: Data) -> [WaveLinkInput] {
        guard let object = json(data) else { return [] }
        let result = object["result"] as? [String: Any] ?? object
        guard let devices = result["inputDevices"] as? [[String: Any]] else { return [] }
        var inputs: [WaveLinkInput] = []
        for device in devices {
            guard let deviceID = device["id"] as? String else { continue }
            let isWave = device["isWaveDevice"] as? Bool ?? false
            for input in device["inputs"] as? [[String: Any]] ?? [] {
                guard let inputID = input["id"] as? String, let muted = input["isMuted"] as? Bool else { continue }
                inputs.append(WaveLinkInput(deviceID: deviceID, inputID: inputID, isWaveDevice: isWave, isMuted: muted))
            }
        }
        return inputs
    }

    /// The inputs after an `inputDeviceChanged` notification (the whole notification, or just its params): each input it names that is
    /// already known takes the new mute. A device or input not in `inputs` is ignored, and so is one that reports no `isMuted`.
    public static func applyChange(_ data: Data, to inputs: [WaveLinkInput]) -> [WaveLinkInput] {
        guard let object = json(data) else { return inputs }
        let params = object["params"] as? [String: Any] ?? object
        guard let deviceID = params["id"] as? String else { return inputs }
        var next = inputs
        for input in params["inputs"] as? [[String: Any]] ?? [] {
            guard let inputID = input["id"] as? String, let muted = input["isMuted"] as? Bool,
                  let i = next.firstIndex(where: { $0.deviceID == deviceID && $0.inputID == inputID }) else { continue }
            next[i].isMuted = muted
        }
        return next
    }

    /// What kind of message this is. A reply is told by its numeric id; a notification by a method and no id.
    public static func message(_ data: Data) -> WireMessage {
        guard let object = json(data) else { return .other }
        if let number = object["id"] as? NSNumber {
            return .response(id: number.intValue, ok: object["error"] == nil)
        }
        if let method = object["method"] as? String { return .notification(method: method) }
        return .other
    }

    /// Whether a notification means the whole input list should be fetched again: any `inputDevice...` or `inputDevices...` notification
    /// other than `inputDeviceChanged`, which carries what changed.
    public static func needsRefetch(method: String) -> Bool {
        method != "inputDeviceChanged" && method.hasPrefix("inputDevice")
    }

    private static func json(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

public enum WaveLinkMatch {
    /// The Wave Link input that belongs to a CoreAudio device, or nil. Only a Wave device matches (Wave Link mirrors the macOS mute of
    /// every other device, and those stay on CoreAudio). A CoreAudio UID is `AppleUSBAudioEngine:Elgato:Elgato Wave XLR MK.2:<serial>:1,2`,
    /// a Wave Link id is `Wave XLR MK.2 <serial>`: they match when the id's last space-separated word is one of the UID's `:` parts, as a
    /// whole part, so two devices with different serials never match each other.
    public static func input(forUID uid: String, in inputs: [WaveLinkInput]) -> WaveLinkInput? {
        let parts = Set(uid.split(separator: ":", omittingEmptySubsequences: true).map(String.init))
        return inputs.first { input in
            guard input.isWaveDevice, let serial = input.deviceID.split(separator: " ").last.map(String.init), !serial.isEmpty else { return false }
            return parts.contains(serial)
        }
    }

    /// Whether a CoreAudio device is an Elgato Wave device, judged by what CoreAudio says alone (so it works while Wave Link is away).
    /// Wave Link's own virtual devices have other UIDs.
    public static func looksLikeWaveDevice(uid: String, name: String) -> Bool {
        uid.hasPrefix("AppleUSBAudioEngine:Elgato:") && name.contains("Wave")
    }
}
