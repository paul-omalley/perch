import Foundation
import Testing
@testable import RemapperCore

/// Wave Link's wire format and the CoreAudio match, against messages captured from Wave Link 3.5.0. No socket, no device.
struct WaveLinkTests {
    // MARK: Fixtures (real shapes; the key order is deliberately different between them, as Wave Link's is)

    static let applicationInfo = #"{"id":1,"jsonrpc":"2.0","result":{"appID":"EWL","interfaceRevision":2,"name":"Wave Link 3"}}"#
    static let someOtherApp = #"{"jsonrpc":"2.0","id":1,"result":{"appID":"XYZ","name":"Something else"}}"#

    static let xlrID = "Wave XLR MK.2 AAY4I54811ZNBR"
    static let secondID = "Wave:3 BBZ9Q22222XXXX"
    static let xlrUID = "AppleUSBAudioEngine:Elgato:Elgato Wave XLR MK.2:AAY4I54811ZNBR:1,2"
    static let secondUID = "AppleUSBAudioEngine:Elgato:Elgato Wave:3:BBZ9Q22222XXXX:1,2"

    static let inputDevices = """
    {"id":2,"jsonrpc":"2.0","result":{"inputDevices":[
      {"id":"\(xlrID)","isWaveDevice":true,"name":"Wave XLR MK.2","deviceType":"commonWave",
       "inputs":[{"gain":{"value":10,"min":0,"max":75},"id":"xlr1","isMuted":false}]},
      {"inputs":[{"id":"generic","isMuted":true}],"name":"Insta360 Link","isWaveDevice":false,"id":"AppleUSBAudioEngine:Insta360:Insta360 Link:20231115:1"},
      {"name":"Wave:3","id":"\(secondID)","isWaveDevice":true,"inputs":[{"id":"mic1","isMuted":true}]},
      {"id":"AppleUSBAudioEngine:Other:Other Mic:1:1","isWaveDevice":false,"inputs":[{"id":"generic"}]}
    ]}}
    """

    private func data(_ s: String) -> Data { Data(s.utf8) }
    private func input(_ device: String, _ id: String, wave: Bool = true, muted: Bool = false) -> WaveLinkInput {
        WaveLinkInput(deviceID: device, inputID: id, isWaveDevice: wave, isMuted: muted)
    }

    // MARK: Requests

    private func object(_ s: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data(s))) as? [String: Any] ?? [:] }

    @Test func theRequestsAreJsonRpcWithTheirMethodAndId() {
        let a = object(WaveLinkWire.applicationInfoRequest(id: 7))
        #expect(a["jsonrpc"] as? String == "2.0" && a["id"] as? Int == 7 && a["method"] as? String == "getApplicationInfo")
        let b = object(WaveLinkWire.inputDevicesRequest(id: 8))
        #expect(b["id"] as? Int == 8 && b["method"] as? String == "getInputDevices")
    }

    @Test func theMuteRequestCarriesTheDeviceInputAndState() {
        let r = object(WaveLinkWire.setMutedRequest(id: 9, deviceID: Self.xlrID, inputID: "xlr1", muted: true))
        #expect(r["method"] as? String == "setInputDevice" && r["id"] as? Int == 9)
        let params = r["params"] as? [String: Any]
        #expect(params?["id"] as? String == Self.xlrID)
        let inputs = params?["inputs"] as? [[String: Any]]
        #expect(inputs?.count == 1 && inputs?[0]["id"] as? String == "xlr1" && inputs?[0]["isMuted"] as? Bool == true)
        let off = object(WaveLinkWire.setMutedRequest(id: 10, deviceID: Self.xlrID, inputID: "xlr1", muted: false))
        #expect(((off["params"] as? [String: Any])?["inputs"] as? [[String: Any]])?[0]["isMuted"] as? Bool == false)
    }

    // MARK: Replies

    @Test func onlyWaveLinkPassesTheApplicationCheck() {
        #expect(WaveLinkWire.isWaveLink(applicationInfo: data(Self.applicationInfo)))
        #expect(!WaveLinkWire.isWaveLink(applicationInfo: data(Self.someOtherApp)))
        #expect(!WaveLinkWire.isWaveLink(applicationInfo: data("not json")))
        #expect(!WaveLinkWire.isWaveLink(applicationInfo: data(#"{"id":1,"error":{"code":-32601,"message":"Method not found"}}"#)))
    }

    @Test func theInputsAreParsedWhateverTheKeyOrder() {
        let inputs = WaveLinkWire.parseInputs(data(Self.inputDevices))
        // The Mac's microphone mirror with no isMuted is left out; the three that report a mute are kept.
        #expect(inputs == [input(Self.xlrID, "xlr1", wave: true, muted: false),
                           input("AppleUSBAudioEngine:Insta360:Insta360 Link:20231115:1", "generic", wave: false, muted: true),
                           input(Self.secondID, "mic1", wave: true, muted: true)])
    }

    @Test func parsingAcceptsTheBareResultToo() {
        let bare = #"{"inputDevices":[{"id":"Wave XLR MK.2 S1","isWaveDevice":true,"inputs":[{"id":"xlr1","isMuted":true}]}]}"#
        #expect(WaveLinkWire.parseInputs(data(bare)) == [input("Wave XLR MK.2 S1", "xlr1", muted: true)])
    }

    @Test func junkParsesToNothing() {
        #expect(WaveLinkWire.parseInputs(data("nonsense")).isEmpty)
        #expect(WaveLinkWire.parseInputs(data(#"{"id":2,"result":{}}"#)).isEmpty)
        #expect(WaveLinkWire.parseInputs(data(#"{"id":2,"error":{"code":-32602,"message":"Invalid params"}}"#)).isEmpty)
    }

    @Test func aChangeUpdatesOneInputAndLeavesTheRestAlone() {
        let start = WaveLinkWire.parseInputs(data(Self.inputDevices))
        let note = #"{"jsonrpc":"2.0","method":"inputDeviceChanged","params":{"inputs":[{"isMuted":true,"id":"xlr1"}],"id":"\#(Self.xlrID)"}}"#
        let next = WaveLinkWire.applyChange(data(note), to: start)
        #expect(next[0].isMuted == true)
        #expect(Array(next.dropFirst()) == Array(start.dropFirst()))
        // The params alone work too.
        let params = #"{"id":"\#(Self.secondID)","inputs":[{"id":"mic1","isMuted":false}]}"#
        #expect(WaveLinkWire.applyChange(data(params), to: start)[2].isMuted == false)
    }

    @Test func aChangeForAnUnknownDeviceOrInputIsIgnored() {
        let start = WaveLinkWire.parseInputs(data(Self.inputDevices))
        let other = #"{"method":"inputDeviceChanged","params":{"id":"Never heard of it","inputs":[{"id":"xlr1","isMuted":true}]}}"#
        #expect(WaveLinkWire.applyChange(data(other), to: start) == start)
        let unknownInput = #"{"method":"inputDeviceChanged","params":{"id":"\#(Self.xlrID)","inputs":[{"id":"xlr9","isMuted":true}]}}"#
        #expect(WaveLinkWire.applyChange(data(unknownInput), to: start) == start)
        let noMute = #"{"method":"inputDeviceChanged","params":{"id":"\#(Self.xlrID)","inputs":[{"id":"xlr1","gain":{"value":5}}]}}"#
        #expect(WaveLinkWire.applyChange(data(noMute), to: start) == start)
        #expect(WaveLinkWire.applyChange(data("junk"), to: start) == start)
    }

    @Test func messagesAreToldApart() {
        #expect(WaveLinkWire.message(data(Self.applicationInfo)) == .response(id: 1, ok: true))
        #expect(WaveLinkWire.message(data(#"{"jsonrpc":"2.0","id":5,"result":{"id":"x","inputs":[]}}"#)) == .response(id: 5, ok: true))
        #expect(WaveLinkWire.message(data(#"{"id":4,"jsonrpc":"2.0","error":{"code":-32602,"message":"Invalid params"}}"#)) == .response(id: 4, ok: false))
        #expect(WaveLinkWire.message(data(#"{"jsonrpc":"2.0","method":"inputDeviceChanged","params":{}}"#)) == .notification(method: "inputDeviceChanged"))
        #expect(WaveLinkWire.message(data(#"{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Parse error"}}"#)) == .other)
        #expect(WaveLinkWire.message(data("[1,2]")) == .other)
        #expect(WaveLinkWire.message(data("junk")) == .other)
    }

    @Test func onlyTheOtherInputDeviceNotificationsRefetch() {
        #expect(!WaveLinkWire.needsRefetch(method: "inputDeviceChanged"))
        #expect(WaveLinkWire.needsRefetch(method: "inputDevicesChanged"))
        #expect(WaveLinkWire.needsRefetch(method: "inputDeviceAdded"))
        #expect(!WaveLinkWire.needsRefetch(method: "outputDeviceChanged"))
        #expect(!WaveLinkWire.needsRefetch(method: "channelsChanged"))
    }

    // MARK: Matching

    @Test func theXlrUIDMatchesOnlyItsOwnSerial() {
        let inputs = WaveLinkWire.parseInputs(data(Self.inputDevices))
        #expect(WaveLinkMatch.input(forUID: Self.xlrUID, in: inputs)?.deviceID == Self.xlrID)
        #expect(WaveLinkMatch.input(forUID: Self.secondUID, in: inputs)?.deviceID == Self.secondID)
        // A Wave device Wave Link does not list matches nothing, not its neighbour.
        #expect(WaveLinkMatch.input(forUID: "AppleUSBAudioEngine:Elgato:Elgato Wave XLR MK.2:ZZZ000:1,2", in: inputs) == nil)
    }

    @Test func aSerialMustBeAWholePartOfTheUID() {
        let inputs = [input("Wave XLR MK.2 ABC", "xlr1")]
        #expect(WaveLinkMatch.input(forUID: "AppleUSBAudioEngine:Elgato:Elgato Wave XLR MK.2:ABCD:1,2", in: inputs) == nil)
        #expect(WaveLinkMatch.input(forUID: "AppleUSBAudioEngine:Elgato:Elgato Wave XLR MK.2:XABC:1,2", in: inputs) == nil)
        #expect(WaveLinkMatch.input(forUID: "AppleUSBAudioEngine:Elgato:Elgato Wave XLR MK.2:ABC:1,2", in: inputs) != nil)
    }

    @Test func aMirroredNonWaveDeviceNeverMatches() {
        let inputs = WaveLinkWire.parseInputs(data(Self.inputDevices))
        #expect(WaveLinkMatch.input(forUID: "AppleUSBAudioEngine:Insta360:Insta360 Link:20231115:1", in: inputs) == nil)
        // Even when its serial would match, a device that is not a Wave device is not matched.
        let mirror = [input("Some Mic SER123", "generic", wave: false, muted: true)]
        #expect(WaveLinkMatch.input(forUID: "AppleUSBAudioEngine:Vendor:Some Mic:SER123:1", in: mirror) == nil)
    }

    @Test func aWaveDeviceIsRecognisedFromCoreAudioAlone() {
        #expect(WaveLinkMatch.looksLikeWaveDevice(uid: Self.xlrUID, name: "Elgato Wave XLR MK.2"))
        #expect(WaveLinkMatch.looksLikeWaveDevice(uid: Self.secondUID, name: "Elgato Wave:3"))
        #expect(!WaveLinkMatch.looksLikeWaveDevice(uid: "ElgatoWaveLink.virtual.system", name: "Elgato Wave Link System"))
        #expect(!WaveLinkMatch.looksLikeWaveDevice(uid: "AppleUSBAudioEngine:Insta360:Insta360 Link:20231115:1", name: "Insta360 Link Microphone"))
        #expect(!WaveLinkMatch.looksLikeWaveDevice(uid: "AppleUSBAudioEngine:Elgato:Elgato Facecam:1:1", name: "Elgato Facecam"))
        #expect(!WaveLinkMatch.looksLikeWaveDevice(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"))
    }
}
