import Foundation
import Testing
@testable import RemapperCore

// The Mac app target cannot be imported by these tests, so the rules about what the app may send to a mouse are held to
// its source, the way MaterialThemeSourceTests holds the colour rules. The policy itself is HIDPPPolicy; these tests make
// sure the two Logitech files that talk to a mouse stay inside it.

private func logitechSource(_ name: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/Logitech/\(name)"), encoding: .utf8)
}

private func integer(_ text: String) -> Int? {
    text.hasPrefix("0x") || text.hasPrefix("0X") ? Int(text.dropFirst(2), radix: 16) : Int(text)
}

/// Every `<opener>0xFEATURE, FUNCTION` in the text, as (feature, function).
private func literalCalls(in text: String, opener: String) throws -> [(feature: UInt16, function: UInt8)] {
    let pattern = try Regex(#"\#(opener)\s*(0[xX][0-9A-Fa-f]+)\s*,\s*(0[xX][0-9A-Fa-f]+|\d+)"#)
    return text.matches(of: pattern).compactMap { m in
        guard let f = m.output[1].substring.flatMap({ integer(String($0)) }),
              let n = m.output[2].substring.flatMap({ integer(String($0)) }) else { return nil }
        return (UInt16(f), UInt8(n))
    }
}

@Suite struct HIDPPSourceTests {
    @Test func everyCallInTheServiceIsAllowed() throws {
        let service = try logitechSource("LogitechService.swift")
        let calls = try literalCalls(in: service, opener: #"call\(dev,"#)
        #expect(calls.count >= 30, "the pattern found only \(calls.count) calls; it has stopped matching the service")
        for c in calls {
            let call = HIDPPCall(feature: c.feature, function: c.function)
            #expect(HIDPPPolicy.mayCall(call), "LogitechService sends 0x\(String(c.feature, radix: 16, uppercase: true)) fn\(c.function), which the policy does not allow")
        }
        // The one non-literal call: the haptic play. It is a constant, with no way to override it from the environment.
        let decl = try #require(service.split(separator: "\n").first { $0.contains("static let hapticPlayFunction") }.map(String.init))
        #expect(!decl.contains("environment") && !decl.contains("HIDPP_HAPTIC_FN"), "hapticPlayFunction can be overridden: \(decl)")
        #expect(!service.contains("HIDPP_HAPTIC_FN"))
        let fn = try #require(try Regex(#"hapticPlayFunction\s*(?::\s*UInt8)?\s*=\s*(?:UInt8\()?(\d+)\)?\s*$"#).firstMatch(in: decl)?.output[1].substring.flatMap { Int($0) })
        #expect(HIDPPPolicy.mayCall(HIDPPCall(feature: 0x19B0, function: UInt8(fn))))
        #expect(fn == 4, "the haptic play is 0x19B0 fn4")
        // Direct requests that are not routed through call(): the feature index lookup is guarded, and so is every call.
        #expect(service.contains("HIDPPPolicy.mayLookUp("), "featureIndex does not ask the policy")
        #expect(service.contains("HIDPPPolicy.mayCall("), "call does not ask the policy")
        #expect(service.contains("HIDPPPolicy.nextSoftwareID(after:"), "request does not skip the reserved software IDs")
        #expect(!service.contains("swID % 15 + 1"))
    }

    @Test func discoverClaimsBeforeRecordingADevice() throws {
        // A receiver that shows two HID++ interfaces must have each slot looked after through one of them only, so
        // discover() claims the slot (HIDPPSlotClaims) before it records the device.
        let service = try logitechSource("LogitechService.swift")
        let start = try #require(service.range(of: "private func discover("))
        let end = try #require(service.range(of: "// MARK: Taking controls over", range: start.upperBound..<service.endIndex))
        let body = service[start.upperBound..<end.lowerBound]
        let claim = try #require(body.range(of: "claim("), "discover() does not claim the slot")
        let record = try #require(body.range(of: "devices[key] = dev"), "discover() no longer records the device as devices[key] = dev")
        #expect(claim.lowerBound < record.lowerBound, "discover() records the device before it claims the slot")
        // Removing an interface gives its slots up, so the other interface of the same receiver can take them.
        #expect(service.contains("slotClaims.release(link:"), "interfaceRemoved does not release the slots")
    }

    @Test func noForbiddenFeatureLiteral() throws {
        let hex = try Regex(#"0[xX]([0-9A-Fa-f]+)"#)
        for name in ["LogitechService.swift", "HIDPPProbe.swift"] {
            let text = try logitechSource(name)
            for m in text.matches(of: hex) {
                guard let digits = m.output[1].substring, let value = UInt16(digits, radix: 16) else { continue }
                #expect(!HIDPPPolicy.forbiddenFeatures.contains(value), "\(name) has the literal 0x\(digits), a forbidden feature")
            }
        }
    }

    /// The text of the HIDPP_STATE block of the probe: from its environment test to the next block.
    private func stateBlock() throws -> String {
        let probe = try logitechSource("HIDPPProbe.swift")
        let start = try #require(probe.range(of: "environment[\"HIDPP_STATE\"]"))
        let end = try #require(probe.range(of: "HIDPP_TRY_DPI", range: start.upperBound..<probe.endIndex))
        return String(probe[start.lowerBound..<end.lowerBound])
    }

    @Test func stateProbeOnlyReads() throws {
        let block = try stateBlock()
        let shows = try literalCalls(in: block, opener: #"show\("[^"]*","#)
        #expect(shows.count >= 14, "the pattern found only \(shows.count) show calls in the HIDPP_STATE block")
        for s in shows {
            #expect(HIDPPPolicy.getters.contains(HIDPPCall(feature: s.feature, function: s.function)),
                    "the HIDPP_STATE block reads 0x\(String(s.feature, radix: 16, uppercase: true)) fn\(s.function), which is not a getter")
        }
        // No loop that walks function numbers, which is how the forbidden fn5 of 0x19B0 was reached.
        #expect(block.range(of: #"for\s+\w+\s+in\s+\d+\s*\.\.\."#, options: .regularExpression) == nil, "the HIDPP_STATE block loops over function numbers")
        #expect(!block.contains("UInt8(f)"))
        // show() itself refuses anything that is not a getter.
        #expect(block.contains("HIDPPPolicy.getters.contains"), "show() does not check the getters")
        // The specific functions the brief asks for.
        let wanted: Set<[UInt16]> = [[0x19B0, 0], [0x19B0, 1], [0x19B0, 3], [0x19C0, 0], [0x19C0, 1], [0x19C0, 2],
                                     [0x2111, 0], [0x2111, 1], [0x1814, 0], [0x1815, 0]]
        let have = Set(shows.map { [$0.feature, UInt16($0.function)] })
        #expect(wanted.isSubset(of: have), "missing: \(wanted.subtracting(have))")
        #expect(!shows.contains { $0.feature == 0x19B0 && ![0, 1, 3].contains($0.function) })
        #expect(!shows.contains { $0.feature == 0x19C0 && ![0, 1, 2].contains($0.function) })
    }

    @Test func everyProbeShowRefusesWhatIsNotAGetter() throws {
        // The probe has more than one local show(); each one must check the getters before it sends anything. This is what
        // keeps a call such as 0x2251 fn0 (a feature the MX Master 4 has and nothing documents) from ever being sent.
        let probe = try logitechSource("HIDPPProbe.swift")
        let lines = probe.components(separatedBy: "\n")
        let heads = lines.indices.filter { lines[$0].contains("func show(") }
        #expect(heads.count >= 2, "found \(heads.count) show() functions in the probe")
        for h in heads {
            let body = lines[h..<min(h + 4, lines.count)].joined(separator: "\n")
            #expect(body.contains("HIDPPPolicy.getters.contains"), "the show() at HIDPPProbe.swift line \(h + 1) sends without checking the getters")
        }
        #expect(!HIDPPPolicy.mayCall(HIDPPCall(feature: 0x2251, function: 0)))
    }

    @Test func probeExperimentsOnlyRunOnDevicesWithOnboardProfiles() throws {
        // The gaming-mouse branches of the probe (all opt-in through an environment variable) send writes and exploratory
        // reads. None of them may run on a device without 0x8100, which an MX Master 4 does not have.
        let probe = try logitechSource("HIDPPProbe.swift")
        for key in ["HIDPP_ONBOARD", "HIDPP_TRY_DPI", "HIDPP_TRY_HOST", "HIDPP_TRY_RATE", "HIDPP_RELOAD"] {
            let start = try #require(probe.range(of: "environment[\"\(key)\"]"), "\(key) is not in the probe")
            let end = try #require(probe.range(of: "{\n", range: start.upperBound..<probe.endIndex))
            let condition = String(probe[start.lowerBound..<end.lowerBound])
            #expect(condition.contains("featureIndex(link, index, 0x8100)"), "the \(key) branch is not gated on 0x8100: \(condition)")
        }
    }

    @Test func probeFeatureLookupAndListingStayInsidePolicy() throws {
        let probe = try logitechSource("HIDPPProbe.swift")
        #expect(probe.contains("HIDPPPolicy.mayLookUp("), "the probe's featureIndex does not ask the policy")
        #expect(probe.contains("HIDPPPolicy.isHiddenOrEngineering("), "the feature listing does not mark hidden and engineering features")
        #expect(probe.contains("0x01A0: \"Haptic panel\"") || probe.contains("0x1A0: \"Haptic panel\""))
        #expect(probe.contains("0xD7: \"Virtual gesture button\""))
        #expect(!probe.contains("0xD7: \"DPI change\""))
    }

    @Test func probeSoftwareIDIsReserved() throws {
        let probe = try logitechSource("HIDPPProbe.swift")
        let m = try #require(try Regex(#"softwareID:\s*UInt8\s*=\s*(0[xX][0-9A-Fa-f]+|\d+)"#).firstMatch(in: probe))
        let id = try #require(m.output[1].substring.flatMap { integer(String($0)) })
        #expect(id == 0x0A)
        #expect(HIDPPPolicy.reservedSoftwareIDs.contains(UInt8(id)))
    }
}

@Suite struct ReleaseSoftwareIDTests {
    @Test func theQuitTimeReleaseIDIsReserved() throws {
        // releaseNow() sends and matches replies on one fixed software ID; ordinary requests must never cycle onto it.
        let service = try logitechSource("LogitechService.swift")
        let start = try #require(service.range(of: "func releaseNow()"))
        let body = service[start.upperBound...].prefix(4000)
        let ids = Set(body.matches(of: try Regex(#"\|\s*(0[xX][0-9A-Fa-f]+)"#)).compactMap { $0.output[1].substring.flatMap { integer(String($0)) } })
        #expect(ids.contains(0x0E), "releaseNow no longer uses 0x0E; update this test and the reserved set together")
        #expect(HIDPPPolicy.reservedSoftwareIDs.contains(0x0E))
    }
}

@Suite struct EasySwitchSourceTests {
    /// The text of one function in the service: from its `func` line to the next `func` or `// MARK:` at the same indent.
    private func body(of signature: String, in service: String) throws -> Substring {
        let start = try #require(service.range(of: signature), "\(signature) is not in LogitechService.swift")
        let end = service.range(of: #"\n    (private |nonisolated |static )*(func |// MARK:)"#, options: .regularExpression,
                                range: start.upperBound..<service.endIndex)?.lowerBound ?? service.endIndex
        return service[start.upperBound..<end]
    }

    @Test func hostReadsAreOnlyTheDocumentedGetters() throws {
        let service = try logitechSource("LogitechService.swift")
        let switchCalls = try literalCalls(in: service, opener: #"call\(dev,"#).filter { $0.feature == 0x1814 }
        let infoCalls = try literalCalls(in: service, opener: #"call\(dev,"#).filter { $0.feature == 0x1815 }
        #expect(switchCalls.count >= 1 && infoCalls.count >= 3, "the pattern found \(switchCalls.count) ChangeHost and \(infoCalls.count) HostsInfo calls")
        #expect(switchCalls.allSatisfy { [0, 4].contains($0.function) }, "ChangeHost may only be read (fn0, fn4), never switched (fn1)")
        #expect(infoCalls.allSatisfy { [0, 1, 3].contains($0.function) }, "HostsInfo may only be read (fn0, fn1, fn3)")
        #expect(!service.lowercased().contains("changehost("))
    }

    @Test func optInHostSwitchIsGuardedByPolicyAndPairing() throws {
        let service = try logitechSource("LogitechService.swift")
        let send = try body(of: "private func sendHostSwitch(", in: service)
        #expect(send.contains("guard allowed"), "sendHostSwitch must require allowed == true")
        #expect(send.contains("HIDPPPolicy.mayCall(HIDPPPolicy.optInHostSwitch, allowHostSwitch: true)"), "sendHostSwitch must consult the opt-in policy")
        let api = try body(of: "func switchEasySwitchHost(", in: service)
        #expect(api.contains("guard allowed"), "switchEasySwitchHost must require allowed == true")
        #expect(api.contains("paired"), "switchEasySwitchHost must refuse unpaired slots")
        for sig in ["private func discover(", "func refreshAll()", "private func readStatus(", "func reapplySettings(", "private func readHosts("] {
            let fnBody = try body(of: sig, in: service)
            #expect(!fnBody.contains("sendHostSwitch") && !fnBody.contains("switchEasySwitchHost"), "\(sig) must never switch hosts automatically")
        }
    }

    @Test func hostsAreReadOnDiscoveryAndReconnectOnly() throws {
        let service = try logitechSource("LogitechService.swift")
        #expect(try body(of: "private func discover(", in: service).contains("readHosts(dev)"), "discover() does not read the hosts")
        let reconnect = try #require(service.range(of: #"log("\(dev.name) reconnected")"#))
        #expect(service[reconnect.upperBound...].prefix(500).contains("readHosts(dev)"), "the 0x1D4B reconnect path does not read the hosts")
        // Not on the two-minute refresh, and not as part of readStatus which that refresh runs.
        #expect(!(try body(of: "func refreshAll()", in: service)).contains("readHosts"), "refreshAll reads the hosts")
        #expect(!(try body(of: "private func readStatus(", in: service)).contains("readHosts"), "readStatus reads the hosts")
        #expect(!(try body(of: "func reapplySettings(", in: service)).contains("readHosts"))
        #expect(service.components(separatedBy: "readHosts(dev)").count - 1 == 2, "readHosts is called from somewhere else too")
    }
}

@Suite struct LogitechTakeOverSourceTests {
    /// Every place the service picks a control to take over or to clear asks `mayTakeOver`, so 0xD7 can never slip through.
    @Test func serviceAsksTheTakeOverRuleEverywhere() throws {
        let service = try logitechSource("LogitechService.swift")
        let body = try #require(service.range(of: "private func applyDiverts"))
        let text = String(service[body.lowerBound...].prefix(3600))
        #expect(!text.contains("where c.divertable") && !text.contains("?.divertable == true"), "applyDiverts reads divertable directly")
        #expect(text.components(separatedBy: "LogitechControls.mayTakeOver").count - 1 >= 3, "applyDiverts must ask mayTakeOver in its three selections")
    }

    @Test func releaseHeldInterruptsBeforeReleasing() throws {
        // A device that drops mid-press must not run what the press was choosing (an Actions Ring slot): releaseHeld says
        // the control was interrupted before it reports the release, so the engine can cancel first.
        let service = try logitechSource("LogitechService.swift")
        let start = try #require(service.range(of: "private func releaseHeld("))
        let end = try #require(service.range(of: "// MARK: Discovery", range: start.upperBound..<service.endIndex))
        let body = service[start.upperBound..<end.lowerBound]
        let interrupt = try #require(body.range(of: "onControlInterrupted?("), "releaseHeld does not call onControlInterrupted")
        let release = try #require(body.range(of: "onControl?(kind, cid, false)"), "releaseHeld no longer releases with onControl?(kind, cid, false)")
        #expect(interrupt.lowerBound < release.lowerBound, "releaseHeld releases a control before it says it was interrupted")
    }
}
