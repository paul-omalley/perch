import Foundation

// Sends a Wave device's input mute to Wave Link and everything else to the system. Wave devices ignore CoreAudio mute writes, so for
// them the real mute is Wave Link's. This wraps the CoreAudio hardware: the controller above it neither knows nor cares. Main thread only.

public final class RoutedAudioHardware: AudioHardware {
    private let base: AudioHardware
    private let waveLink: WaveLinkService
    public var onChange: (() -> Void)?

    public init(base: AudioHardware, waveLink: WaveLinkService) {
        self.base = base; self.waveLink = waveLink
        base.onChange = { [weak self] in self?.changed() }
        waveLink.onChange = { [weak self] in self?.changed() }
        updateWantsConnection(base.devices())
    }

    // MARK: AudioHardware

    public func devices() -> [AudioDevice] {
        let list = base.devices()
        updateWantsConnection(list)
        return list.map { device in
            guard device.hasInput, Self.looksLikeWave(device) else { return device }
            var routed = device
            switch route(device) {
            case .waveLink: routed.inputMute = .mute
            case .away: routed.inputMute = .needsWaveLink
            case .system: break
            }
            return routed
        }
    }

    public func defaultUID(_ scope: AudioScope) -> String? { base.defaultUID(scope) }
    public func setDefault(uid: String, scope: AudioScope) -> Bool { base.setDefault(uid: uid, scope: scope) }

    public func level(_ key: AudioKey) -> AudioLevel {
        if case let .waveLink(input) = route(key) { return AudioLevel(muted: input.isMuted, volume: nil) }
        return base.level(key)
    }

    public func setMuted(_ muted: Bool, key: AudioKey) -> Bool {
        switch route(key) {
        case let .waveLink(input): return waveLink.setMuted(muted, deviceID: input.deviceID, inputID: input.inputID)
        case .away: return false
        case .system: return base.setMuted(muted, key: key)
        }
    }

    public func setVolume(_ volume: Float, key: AudioKey) -> Bool {
        switch route(key) {
        case .waveLink, .away: return false     // Wave Link has no level to write that Perch uses; the system's is ignored by these devices
        case .system: return base.setVolume(volume, key: key)
        }
    }

    // MARK: Routing

    private enum Route {
        /// The mute is Wave Link's, through this input.
        case waveLink(WaveLinkInput)
        /// A Wave device input while Wave Link is not reachable: nothing can be written, and the system's control is the one that is ignored.
        case away
        /// Everything else, and a Wave device Wave Link is running without (its input is not listed): the system's own control. If the
        /// device ignores it, the readback in `CoreAudioHardware` finds that out.
        case system
    }

    private func route(_ key: AudioKey) -> Route {
        guard key.scope == .input, let device = base.devices().first(where: { $0.uid == key.uid }), device.hasInput else { return .system }
        return route(device)
    }

    private func route(_ device: AudioDevice) -> Route {
        guard Self.looksLikeWave(device) else { return .system }
        guard waveLink.isReachable else { return .away }
        if let input = WaveLinkMatch.input(forUID: device.uid, in: waveLink.inputs) { return .waveLink(input) }
        return .system
    }

    private static func looksLikeWave(_ device: AudioDevice) -> Bool {
        WaveLinkMatch.looksLikeWaveDevice(uid: device.uid, name: device.name)
    }

    private func updateWantsConnection(_ list: [AudioDevice]) {
        let wants = list.contains { Self.looksLikeWave($0) }
        if waveLink.wantsConnection != wants { waveLink.wantsConnection = wants }
    }

    private func changed() {
        updateWantsConnection(base.devices())
        onChange?()
    }
}
