import Foundation
import Testing
@testable import RemapperCore

/// The pure enforcement rules: what to write to keep a listed device muted, what to give back on release, and the echo guard.
struct AudioEnforcementTests {
    private func device(_ uid: String, out: Bool = true, inp: Bool = false,
                        outMute: MuteControl = .mute, inMute: MuteControl = .mute) -> AudioDevice {
        AudioDevice(uid: uid, name: uid, hasOutput: out, hasInput: inp, outputMute: outMute, inputMute: inMute)
    }
    private func out(_ uid: String) -> AudioKey { AudioKey(uid: uid, scope: .output) }
    private func inp(_ uid: String) -> AudioKey { AudioKey(uid: uid, scope: .input) }

    @Test func muteCapableDeviceThatIsUnmutedGetsMuted() {
        let plan = AudioEnforcement.mutePlan(devices: [device("a")], levels: [out("a"): AudioLevel(muted: false, volume: 0.5)],
                                             settings: AudioSettings(mutedOutputs: ["a"]))
        #expect(plan == [.setMuted(out("a"), true)])
    }

    @Test func alreadyMutedGetsNothing() {
        let plan = AudioEnforcement.mutePlan(devices: [device("a")], levels: [out("a"): AudioLevel(muted: true, volume: 0.5)],
                                             settings: AudioSettings(mutedOutputs: ["a"]))
        #expect(plan.isEmpty)
    }

    @Test func volumeOnlyDeviceAboveZeroGetsVolumeZero() {
        let d = device("a", outMute: .volumeOnly)
        let settings = AudioSettings(mutedOutputs: ["a"])
        #expect(AudioEnforcement.mutePlan(devices: [d], levels: [out("a"): AudioLevel(muted: nil, volume: 0.3)], settings: settings)
                == [.setVolume(out("a"), 0)])
        #expect(AudioEnforcement.mutePlan(devices: [d], levels: [out("a"): AudioLevel(muted: nil, volume: 0)], settings: settings).isEmpty)
    }

    @Test func aControlThatIsIgnoredOrNeedsWaveLinkGetsNothing() {
        for control in [MuteControl.ignored, .needsWaveLink] {
            let d = device("a", outMute: control, inMute: control)
            let levels = [out("a"): AudioLevel(muted: false, volume: 0.5), inp("a"): AudioLevel(muted: false, volume: 0.5)]
            let plan = AudioEnforcement.mutePlan(devices: [d], levels: levels, settings: AudioSettings(mutedOutputs: ["a"], mutedInputs: ["a"]))
            #expect(plan.isEmpty)
            #expect(AudioEnforcement.releasePlan(key: out("a"), device: d, level: AudioLevel(muted: true, volume: 0), saved: 0.6).isEmpty)
            #expect(AudioEnforcement.releasePlan(key: inp("a"), device: d, level: AudioLevel(muted: true, volume: 0), saved: nil).isEmpty)
        }
    }

    @Test func noControlGetsNothing() {
        let d = device("a", outMute: .none)
        let plan = AudioEnforcement.mutePlan(devices: [d], levels: [out("a"): AudioLevel(muted: false, volume: 0.5)],
                                             settings: AudioSettings(mutedOutputs: ["a"]))
        #expect(plan.isEmpty)
    }

    @Test func unknownLevelGetsNothing() {
        let settings = AudioSettings(mutedOutputs: ["a"])
        #expect(AudioEnforcement.mutePlan(devices: [device("a")], levels: [:], settings: settings).isEmpty)
        #expect(AudioEnforcement.mutePlan(devices: [device("a")], levels: [out("a"): AudioLevel(muted: nil, volume: nil)], settings: settings).isEmpty)
        // A listed device that is not connected is not planned either.
        #expect(AudioEnforcement.mutePlan(devices: [], levels: [out("a"): AudioLevel(muted: false, volume: 1)], settings: settings).isEmpty)
    }

    @Test func keepMutedOffAndEnabledOffPlanNothing() {
        let devices = [device("a")]
        let levels = [out("a"): AudioLevel(muted: false, volume: 0.5)]
        #expect(AudioEnforcement.mutePlan(devices: devices, levels: levels,
                                          settings: AudioSettings(keepMuted: false, mutedOutputs: ["a"])).isEmpty)
        #expect(AudioEnforcement.mutePlan(devices: devices, levels: levels,
                                          settings: AudioSettings(enabled: false, mutedOutputs: ["a"])).isEmpty)
    }

    @Test func muteOnTheOutputScopeLeavesTheInputAlone() {
        let headset = device("h", inp: true)
        let levels = [out("h"): AudioLevel(muted: false, volume: 0.5), inp("h"): AudioLevel(muted: false, volume: 0.5)]
        let outputOnly = AudioEnforcement.mutePlan(devices: [headset], levels: levels, settings: AudioSettings(mutedOutputs: ["h"]))
        #expect(outputOnly == [.setMuted(out("h"), true)])
        let both = AudioEnforcement.mutePlan(devices: [headset], levels: levels, settings: AudioSettings(mutedOutputs: ["h"], mutedInputs: ["h"]))
        #expect(both == [.setMuted(out("h"), true), .setMuted(inp("h"), true)])
    }

    @Test func releaseRestoresSavedVolumeOnlyWhenStillZero() {
        let d = device("a", outMute: .volumeOnly)
        #expect(AudioEnforcement.releasePlan(key: out("a"), device: d, level: AudioLevel(muted: nil, volume: 0), saved: 0.6)
                == [.setVolume(out("a"), 0.6)])
        #expect(AudioEnforcement.releasePlan(key: out("a"), device: d, level: AudioLevel(muted: nil, volume: 0), saved: nil).isEmpty)
        let m = device("a", outMute: .mute)
        #expect(AudioEnforcement.releasePlan(key: out("a"), device: m, level: AudioLevel(muted: true, volume: 0.5), saved: nil)
                == [.setMuted(out("a"), false)])
        let none = device("a", outMute: .none)
        #expect(AudioEnforcement.releasePlan(key: out("a"), device: none, level: AudioLevel(muted: nil, volume: 0), saved: 0.6).isEmpty)
    }

    @Test func releaseNeverStompsAChangedVolume() {
        let d = device("a", outMute: .volumeOnly)
        #expect(AudioEnforcement.releasePlan(key: out("a"), device: d, level: AudioLevel(muted: nil, volume: 0.2), saved: 0.6).isEmpty)
        #expect(AudioEnforcement.releasePlan(key: out("a"), device: d, level: AudioLevel(muted: nil, volume: nil), saved: 0.6).isEmpty)
    }

    @Test func echoGuardIgnoresOwnWritesWithinTheWindowOnly() {
        var guardrail = AudioEchoGuard()
        let t0 = Date(timeIntervalSince1970: 1_000)
        #expect(!guardrail.isEcho(out("a"), at: t0))
        guardrail.noteWrite(out("a"), at: t0)
        #expect(guardrail.isEcho(out("a"), at: t0.addingTimeInterval(0.1)))
        #expect(guardrail.isEcho(out("a"), at: t0.addingTimeInterval(0.4)))
        #expect(!guardrail.isEcho(out("a"), at: t0.addingTimeInterval(0.5)))
        // Another key, and the same device in the other scope, are not echoes.
        #expect(!guardrail.isEcho(out("b"), at: t0.addingTimeInterval(0.1)))
        #expect(!guardrail.isEcho(inp("a"), at: t0.addingTimeInterval(0.1)))
    }
}
