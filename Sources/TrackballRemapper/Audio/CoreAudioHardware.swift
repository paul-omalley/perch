import CoreAudio
import Foundation
import RemapperCore

/// The only CoreAudio code in Perch: the real `AudioHardware`. It lists the visible devices, reads and writes the defaults and each
/// key's mute and volume, and reports every change as one coalesced `onChange` on the main queue.
///
/// A device is named by its UID; the numeric `AudioObjectID` is looked up fresh for each call, because it changes when a device is
/// replugged. Hidden devices and devices with no streams in either scope are left out.
///
/// `@unchecked Sendable`: the CoreAudio listener blocks are `@Sendable` and capture this object, but every listener is registered on
/// `DispatchQueue.main` and the `AudioHardware` seam is main-thread only, so all of the mutable state below is only ever touched on the
/// main thread.
final class CoreAudioHardware: AudioHardware, @unchecked Sendable {
    var onChange: (() -> Void)?

    /// How long a burst of CoreAudio notifications is gathered before one `onChange`.
    static let coalesceDelay: TimeInterval = 0.1

    private struct Registration {
        var object: AudioObjectID
        var address: AudioObjectPropertyAddress
        var block: AudioObjectPropertyListenerBlock
    }

    private var systemListeners: [Registration] = []
    private var deviceListeners: [Registration] = []
    private var flushScheduled = false
    private var deviceListChanged = false

    /// The channels checked when a device has no mute or volume control on its main element (left and right).
    private static let channelElements: [AudioObjectPropertyElement] = [1, 2]

    init() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            let isDeviceList = selector == kAudioHardwarePropertyDevices
            if let r = listen(system, Self.address(selector), { [weak self] in self?.changed(deviceList: isDeviceList) }) {
                systemListeners.append(r)
            }
        }
        registerDeviceListeners()
    }

    deinit {
        for r in systemListeners + deviceListeners { remove(r) }
    }

    // MARK: AudioHardware

    func devices() -> [AudioDevice] {
        Self.deviceIDs().compactMap(Self.device)
    }

    func defaultUID(_ scope: AudioScope) -> String? {
        let selector = scope == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
        guard let id: AudioObjectID = Self.get(AudioObjectID(kAudioObjectSystemObject), Self.address(selector)), id != kAudioObjectUnknown
        else { return nil }
        return Self.string(id, Self.address(kAudioDevicePropertyDeviceUID))
    }

    func setDefault(uid: String, scope: AudioScope) -> Bool {
        guard let id = Self.visibleID(uid: uid), Self.hasStreams(id, scope) else { return false }
        let system = AudioObjectID(kAudioObjectSystemObject)
        // Alerts and sound effects follow the output when the device can take them (AudioDefaultWrite has the rule). Only the default
        // write decides the result, so a refused system-output write is logged rather than reported as a failed switch.
        let canBeSystemDefault: UInt32? = scope == .output
            ? Self.get(id, Self.address(kAudioDevicePropertyDeviceCanBeDefaultSystemDevice, kAudioObjectPropertyScopeOutput)) : nil
        var results: [AudioDefaultWrite.Target: Bool] = [:]
        for target in AudioDefaultWrite.plan(scope: scope, canBeSystemDefault: canBeSystemDefault.map { $0 != 0 }) {
            let selector: AudioObjectPropertySelector = switch target {
            case .defaultOutput: kAudioHardwarePropertyDefaultOutputDevice
            case .systemOutput: kAudioHardwarePropertyDefaultSystemOutputDevice
            case .defaultInput: kAudioHardwarePropertyDefaultInputDevice
            }
            let ok = Self.set(system, Self.address(selector), id)
            results[target] = ok
            if target == .systemOutput, !ok { Log.info("audio: the system output (alerts) did not follow the new default output") }
            // Nothing else is moved when the default itself was refused.
            if target != .systemOutput, !ok { break }
        }
        return AudioDefaultWrite.succeeded(results)
    }

    func level(_ key: AudioKey) -> AudioLevel {
        guard let id = Self.visibleID(uid: key.uid) else { return AudioLevel(muted: nil, volume: nil) }
        let scope = Self.scope(key.scope)
        let mutes: [UInt32]? = Self.read(id, kAudioDevicePropertyMute, scope)
        let volumes: [Float32]? = Self.read(id, kAudioDevicePropertyVolumeScalar, scope)
        return AudioLevel(muted: mutes.map { $0.allSatisfy { $0 != 0 } },
                          volume: volumes.map { $0.reduce(0, +) / Float($0.count) })
    }

    func setMuted(_ muted: Bool, key: AudioKey) -> Bool {
        guard let id = Self.visibleID(uid: key.uid) else { return false }
        return Self.write(id, kAudioDevicePropertyMute, Self.scope(key.scope), UInt32(muted ? 1 : 0))
    }

    func setVolume(_ volume: Float, key: AudioKey) -> Bool {
        guard let id = Self.visibleID(uid: key.uid) else { return false }
        return Self.write(id, kAudioDevicePropertyVolumeScalar, Self.scope(key.scope), Float32(min(max(volume, 0), 1)))
    }

    // MARK: Change reporting

    /// Every listener lands here, on the main queue. A burst is folded into one `onChange` after `coalesceDelay`; a fixed window rather
    /// than a sliding one, so a device that never stops reporting cannot hold the change back for ever.
    private func changed(deviceList: Bool) {
        if deviceList { deviceListChanged = true }
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coalesceDelay) { [weak self] in self?.flush() }
    }

    private func flush() {
        flushScheduled = false
        if deviceListChanged {
            deviceListChanged = false
            registerDeviceListeners()
        }
        onChange?()
    }

    /// Drops every per-device listener and listens again to each visible device's mute and volume, per scope and per element it has.
    private func registerDeviceListeners() {
        for r in deviceListeners { remove(r) }
        deviceListeners.removeAll()
        for id in Self.deviceIDs() where Self.isListed(id) {
            for scope in [kAudioObjectPropertyScopeOutput, kAudioObjectPropertyScopeInput] {
                for selector in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
                    for element in [kAudioObjectPropertyElementMain] + Self.channelElements {
                        var address = Self.address(selector, scope, element)
                        guard AudioObjectHasProperty(id, &address) else { continue }
                        if let r = listen(id, address, { [weak self] in self?.changed(deviceList: false) }) { deviceListeners.append(r) }
                    }
                }
            }
        }
    }

    private func listen(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ action: @escaping @Sendable () -> Void) -> Registration? {
        var address = address
        let block: AudioObjectPropertyListenerBlock = { _, _ in action() }
        guard AudioObjectAddPropertyListenerBlock(object, &address, DispatchQueue.main, block) == noErr else { return nil }
        return Registration(object: object, address: address, block: block)
    }

    /// A device that has gone away has already dropped its listeners, so a failure here is expected and ignored.
    private func remove(_ r: Registration) {
        var address = r.address
        _ = AudioObjectRemovePropertyListenerBlock(r.object, &address, DispatchQueue.main, r.block)
    }

    // MARK: Devices

    private static func deviceIDs() -> [AudioObjectID] {
        get(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDevices)) ?? []
    }

    /// The visible device with this UID, if it is connected.
    private static func visibleID(uid: String) -> AudioObjectID? {
        deviceIDs().first { isListed($0) && string($0, address(kAudioDevicePropertyDeviceUID)) == uid }
    }

    private static func isListed(_ id: AudioObjectID) -> Bool {
        let hidden: UInt32 = get(id, address(kAudioDevicePropertyIsHidden)) ?? 0
        return hidden == 0 && (hasStreams(id, .output) || hasStreams(id, .input))
    }

    private static func device(_ id: AudioObjectID) -> AudioDevice? {
        guard isListed(id), let uid = string(id, address(kAudioDevicePropertyDeviceUID)), !uid.isEmpty else { return nil }
        let name = string(id, address(kAudioObjectPropertyName)) ?? uid
        let hasOutput = hasStreams(id, .output), hasInput = hasStreams(id, .input)
        return AudioDevice(uid: uid, name: name, hasOutput: hasOutput, hasInput: hasInput,
                           outputMute: hasOutput ? muteControl(id, .output) : .none,
                           inputMute: hasInput ? muteControl(id, .input) : .none)
    }

    private static func hasStreams(_ id: AudioObjectID, _ scope: AudioScope) -> Bool {
        var address = address(kAudioDevicePropertyStreams, self.scope(scope))
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return false }
        return size >= UInt32(MemoryLayout<AudioStreamID>.size)
    }

    /// A real mute when the mute switch can be set on the main element or on every channel; else a volume control set the same way;
    /// else nothing Perch can silence.
    static func muteControl(_ id: AudioObjectID, _ scope: AudioScope) -> MuteControl {
        let s = self.scope(scope)
        if settableElements(id, kAudioDevicePropertyMute, s) != nil { return .mute }
        if settableElements(id, kAudioDevicePropertyVolumeScalar, s) != nil { return .volumeOnly }
        return .none
    }

    // MARK: Property access

    /// The elements a mute or volume read or write goes to: the main element when it has the property and it can be set, else the
    /// channels (1 and 2) that have it, when there is at least one and every one of them can be set. `nil` when neither holds.
    private static func settableElements(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                         _ scope: AudioObjectPropertyScope) -> [AudioObjectPropertyElement]? {
        if isSettable(id, address(selector, scope, kAudioObjectPropertyElementMain)) { return [kAudioObjectPropertyElementMain] }
        let channels = channelElements.filter { element in
            var a = address(selector, scope, element)
            return AudioObjectHasProperty(id, &a)
        }
        guard !channels.isEmpty, channels.allSatisfy({ isSettable(id, address(selector, scope, $0)) }) else { return nil }
        return channels
    }

    /// The elements a read comes from: the main element when it has the property, else the channels that have it.
    private static func readableElements(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                         _ scope: AudioObjectPropertyScope) -> [AudioObjectPropertyElement] {
        var main = address(selector, scope, kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(id, &main) { return [kAudioObjectPropertyElementMain] }
        return channelElements.filter { element in
            var a = address(selector, scope, element)
            return AudioObjectHasProperty(id, &a)
        }
    }

    /// One value per element read; `nil` when the device has no such property or any read fails.
    private static func read<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> [T]? {
        let elements = readableElements(id, selector, scope)
        guard !elements.isEmpty else { return nil }
        var values: [T] = []
        for element in elements {
            guard let v: T = get(id, address(selector, scope, element)) else { return nil }
            values.append(v)
        }
        return values
    }

    /// Writes the value to each settable element. False when there is none or any write is refused.
    private static func write<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                 _ value: T) -> Bool {
        guard let elements = settableElements(id, selector, scope) else { return false }
        var ok = true
        for element in elements where !set(id, address(selector, scope, element), value) { ok = false }
        return ok
    }

    private static func isSettable(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        guard AudioObjectHasProperty(id, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &address, &settable) == noErr && settable.boolValue
    }

    /// A fixed-size value, or an array of them when `T` is an array of `AudioObjectID`.
    private static func get<T: BitwiseCopyable>(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> T? {
        var address = address
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, value) == noErr, size == UInt32(MemoryLayout<T>.size) else { return nil }
        return value.pointee
    }

    private static func get(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID]? {
        var address = address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioObjectID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard !ids.isEmpty else { return [] }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ids) == noErr else { return nil }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func string(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> String? {
        var address = address
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func set<T: BitwiseCopyable>(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var address = address
        var value = value
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    private static func scope(_ scope: AudioScope) -> AudioObjectPropertyScope {
        scope == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }
}
