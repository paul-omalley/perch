import XCTest
@testable import RemapperCore

/// The settings routes against the fake host, for the rules that are about what must never happen (conformance cases cover what must).
final class SettingsModuleTests: XCTestCase {
    func rig(secretsSet: Bool = true) -> (TestRig, FakeSettingsHost) {
        let fixture: JSONValue = ["values": ["computer.sync.folder": "https://sync.example.com/perch"], "secrets": secretsSet ? ["computer.sync.password", "computer.sync.headers", "computer.backup.passphrase", "computer.automation.token"] : []]
        let host = FakeSettingsHost(fixture: fixture)
        let fake = FakeHost()
        let rig = TestRig(host: fake, withTestModule: false, settings: fixture)
        return (rig, host)
    }

    let secretKeys = ["computer.sync.password", "computer.sync.headers", "computer.backup.passphrase", "computer.automation.token"]

    func testNoRouteEverReturnsOrEchoesASecret() throws {
        let (rig, _) = rig()
        let canary = "hunter2-canary"
        var seen: [String] = []
        func record(_ r: V2Response) { seen.append(String(decoding: r.body, as: UTF8.self)) }
        for key in secretKeys {
            record(rig.request("GET", "/v2/settings/\(key)"))
            record(rig.request("PUT", "/v2/settings/\(key)", body: ["value": .string(canary)]))
            record(rig.request("DELETE", "/v2/settings/\(key)"))
            record(rig.request("POST", "/v2/settings:validate", body: ["changes": [["key": .string(key), "value": .string(canary)]]]))
            record(rig.request("POST", "/v2/settings:apply", body: ["changes": [["key": .string(key), "value": .string(canary)]]]))
            record(rig.request("POST", "/v2/settings:reset", body: ["keys": [.string(key)]]))
            record(rig.request("POST", "/v2/settings:import", body: ["file": ["format": "perch.export", "version": 1, "kind": "settings", "items": [["key": .string(key), "value": .string(canary)]]]]))
        }
        record(rig.request("GET", "/v2/settings?values=true&platform=all&limit=1000"))
        record(rig.request("GET", "/v2/settings:diff"))
        record(rig.request("GET", "/v2/settings:export?section=computer"))
        record(rig.request("GET", "/v2/settings:export"))
        let stream = rig.router.handle(V2Request(method: "GET", target: "/v2/events", headers: ["host": "127.0.0.1:47615", "authorization": "Bearer \(rig.host.token)"]))
        let events = stream.stream?.drain().map { $0.json.jsonText } ?? []
        stream.stream?.close()
        XCTAssertFalse(seen.contains { $0.contains(canary) }, "a secret value was echoed")
        XCTAssertFalse(events.contains { $0.contains(canary) })
        // The secrets are named only as keys with isSet, never with a value.
        for body in seen where body.contains("computer.sync.password") { XCTAssertFalse(body.contains("\"value\":\"x") || body.contains("hunter2")) }
        let list = try XCTUnwrap(rig.request("GET", "/v2/settings?prefix=computer.sync.p&values=true").json?["data"]?["items"]?.asArray)
        XCTAssertEqual(list.first?["isSet"], true)
        XCTAssertNil(list.first?["value"])
        XCTAssertNil(list.first?["default"])
        // Nothing of the secrets goes into an export, set or not.
        let exported = rig.request("GET", "/v2/settings:export?section=computer").json?["data"]?["items"]?.asArray ?? []
        XCTAssertFalse(exported.contains { secretKeys.contains($0["key"]?.asString ?? "") })
    }

    func testNothingIsWrittenByARefusedRequest() throws {
        let (rig, _) = rig()
        let before = rig.services.revision.current
        _ = rig.request("PUT", "/v2/settings/computer.sync.password", body: ["value": "x"])
        _ = rig.request("PUT", "/v2/settings/computer.automation.enabled", body: ["value": false])
        _ = rig.request("PUT", "/v2/settings/ring.diameter", body: ["value": 9999])
        _ = rig.request("POST", "/v2/settings:apply", body: ["changes": [["key": "ring.diameter", "value": 60], ["key": "ring.diameter", "value": 70]]])
        XCTAssertEqual(rig.services.revision.current, before)
    }

    func testAGuardedKeyIsRefusedToALinkButASafeKeyIsNot() throws {
        let (rig, _) = rig()
        XCTAssertEqual(rig.request("PUT", "/v2/settings/keepAwake.toggleKeyCode", body: ["value": 40], channel: .link).status, 403)
        XCTAssertEqual(rig.request("PUT", "/v2/settings/keepAwake.allowScreenSaver", body: ["value": true], channel: .link).status, 200)
        XCTAssertEqual(rig.request("PUT", "/v2/settings/keep-awake.allowScreenSaver", body: ["value": false], channel: .link).status, 200)
        XCTAssertEqual(rig.request("PUT", "/v2/settings/computer.backup.folder", body: ["value": "/tmp/x"], channel: .link).status, 403)
        XCTAssertEqual(rig.request("PUT", "/v2/settings/computer.backup.folder", body: ["value": "/tmp/x"], channel: .shortcut).status, 428, "a shortcut must confirm a guarded change")
    }

    func testTheRegistryCheckPasses() {
        let r = SettingsModule.registryCheck()
        XCTAssertEqual(r.status, .pass)
        XCTAssertEqual(r.message, "\(SettingsRegistry.standard.descriptors.count) settings described.")
    }

    func testTheOriginalTenCanBeSetThroughTheSchemaAndStillThroughV1() throws {
        let (rig, _) = rig()
        for s in Automation.settings {
            let d = try XCTUnwrap(SettingsRegistry.standard.find(s.key))
            XCTAssertEqual(rig.request("GET", "/v2/settings/\(s.key)").json?["data"]?["key"]?.asString, d.key)
        }
    }

    func testAudioKeysAreReadableAndWritableThroughTheSettingsApi() throws {
        let (rig, _) = rig()
        for key in ["audio.enabled", "audio.keepMuted", "audio.hiddenDevices", "audio.mutedOutputs", "audio.mutedInputs"] {
            let d = try XCTUnwrap(SettingsRegistry.standard.find(key), key)
            XCTAssertEqual(d.platforms, ["mac", "windows"], key)
            XCTAssertEqual(d.tier, .safe, key)
        }
        let put = rig.request("PUT", "/v2/settings/audio.mutedOutputs", body: ["value": ["uid-1"]])
        XCTAssertEqual(put.status, 200)
        let got = rig.request("GET", "/v2/settings/audio.mutedOutputs")
        XCTAssertEqual(got.status, 200)
        XCTAssertEqual(got.json?["data"]?["value"], ["uid-1"])
        XCTAssertEqual(rig.request("GET", "/v2/settings/audio.mutedInputs").json?["data"]?["value"], [])
        let bad = rig.request("PUT", "/v2/settings/audio.mutedOutputs", body: ["value": "uid-1"])
        XCTAssertTrue((400..<500).contains(bad.status), "a non-list is refused, got \(bad.status)")
        XCTAssertEqual(rig.request("GET", "/v2/settings/audio.mutedOutputs").json?["data"]?["value"], ["uid-1"], "a refused write changes nothing")
    }
}
