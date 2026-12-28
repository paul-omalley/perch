import Darwin
import Foundation
import IOKit
import RemapperCore

/// Apple Silicon DDC/CI external monitor bridge using IOAVService resolved dynamically via dlsym.
/// Degrades gracefully to empty/unsupported on Intel Macs or when symbols are unavailable.
final class DdcMonitorBridge: @unchecked Sendable {
    private typealias CreateServiceFn = @convention(c) (CFAllocator?, io_service_t) -> UnsafeMutableRawPointer?
    private typealias WriteI2CFn = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32, UnsafePointer<UInt8>, UInt32) -> IOReturn
    private typealias ReadI2CFn = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32, UnsafeMutablePointer<UInt8>, UInt32) -> IOReturn

    private struct Symbols {
        let create: CreateServiceFn
        let write: WriteI2CFn
        let read: ReadI2CFn
    }

    private struct Entry {
        let id: String
        let name: String
        let service: UnsafeMutableRawPointer
    }

    private let queue = DispatchQueue(label: "com.perch.ddcci", qos: .userInitiated)
    private let symbols: Symbols? = {
        guard let handle = dlopen(nil, RTLD_LAZY) else { return nil }
        guard let cSym = dlsym(handle, "IOAVServiceCreateWithService"),
              let wSym = dlsym(handle, "IOAVServiceWriteI2C"),
              let rSym = dlsym(handle, "IOAVServiceReadI2C") else {
            return nil
        }
        return Symbols(
            create: unsafeBitCast(cSym, to: CreateServiceFn.self),
            write: unsafeBitCast(wSym, to: WriteI2CFn.self),
            read: unsafeBitCast(rSym, to: ReadI2CFn.self)
        )
    }()

    func readMonitors() async -> [DeskKvmMonitorSnapshot] {
        await withCheckedContinuation { cont in
            queue.async { [weak self] in
                cont.resume(returning: self?.readMonitorsSync() ?? [])
            }
        }
    }

    func setBrightness(displayID: String, percent: Int) async -> Bool {
        await writePercent(displayID: displayID, vcp: DdcVcp.brightness, percent: percent)
    }

    func setContrast(displayID: String, percent: Int) async -> Bool {
        await writePercent(displayID: displayID, vcp: DdcVcp.contrast, percent: percent)
    }

    func setInput(displayID: String, code: Int) async -> Bool {
        guard (0...255).contains(code) else { return false }
        return await withCheckedContinuation { cont in
            queue.async { [weak self] in
                guard let self else { cont.resume(returning: false); return }
                let ok = self.withEntries { entries in
                    guard let entry = entries.first(where: { $0.id.caseInsensitiveCompare(displayID) == .orderedSame }) else {
                        return false
                    }
                    return self.writeVcp(entry.service, code: DdcVcp.inputSource, value: UInt16(code))
                }
                cont.resume(returning: ok)
            }
        }
    }

    /// Write a percentage and read it back as one job, so another write cannot come between them. `took` is true when it cannot be read.
    func setPercentChecked(displayID: String, vcp: UInt8, percent: Int) async -> (sent: Bool, took: Bool, actual: Int) {
        await withCheckedContinuation { cont in
            queue.async { [weak self] in
                guard let self else { cont.resume(returning: (false, false, percent)); return }
                let result: (sent: Bool, took: Bool, actual: Int) = self.withEntries { entries in
                    guard let entry = entries.first(where: { $0.id.caseInsensitiveCompare(displayID) == .orderedSame }) else {
                        return (false, false, percent)
                    }
                    let maxVal = self.readVcp(entry.service, code: vcp)?.max ?? 100
                    let raw = DdcInputs.scalePercentToRaw(percent, max: maxVal)
                    guard self.writeVcp(entry.service, code: vcp, value: UInt16(clamping: Swift.max(0, raw))) else { return (false, false, percent) }
                    usleep(150_000)
                    guard let now = self.readVcp(entry.service, code: vcp) else { return (true, true, percent) }
                    let took = DeskKvmMonitorSnapshot.took(wantedPercent: percent, raw: now.current, max: now.max)
                    return (true, took, took ? percent : DdcInputs.scaleRawToPercent(now.current, max: now.max))
                }
                cont.resume(returning: result)
            }
        }
    }

    private func writePercent(displayID: String, vcp: UInt8, percent: Int) async -> Bool {
        await withCheckedContinuation { cont in
            queue.async { [weak self] in
                guard let self else { cont.resume(returning: false); return }
                let ok = self.withEntries { entries in
                    guard let entry = entries.first(where: { $0.id.caseInsensitiveCompare(displayID) == .orderedSame }) else {
                        return false
                    }
                    let maxVal = self.readVcp(entry.service, code: vcp)?.max ?? 100
                    let raw = DdcInputs.scalePercentToRaw(percent, max: maxVal)
                    return self.writeVcp(entry.service, code: vcp, value: UInt16(clamping: max(0, raw)))
                }
                cont.resume(returning: ok)
            }
        }
    }

    private func readMonitorsSync() -> [DeskKvmMonitorSnapshot] {
        withEntries { entries in
            entries.enumerated().map { idx, entry in
                let b = readVcp(entry.service, code: DdcVcp.brightness)
                let c = readVcp(entry.service, code: DdcVcp.contrast)
                let i = readVcp(entry.service, code: DdcVcp.inputSource)
                let supported = b != nil || c != nil || i != nil
                let inputCode = i.map { $0.current & 0xFF }
                return DeskKvmMonitorSnapshot(
                    id: entry.id,
                    name: entry.name,
                    isPrimary: idx == 0,
                    ddcSupported: supported,
                    brightness: b.map { DdcInputs.scaleRawToPercent($0.current, max: $0.max) },
                    contrast: c.map { DdcInputs.scaleRawToPercent($0.current, max: $0.max) },
                    inputCode: inputCode,
                    inputName: inputCode.map(DdcInputs.label)
                )
            }
        }
    }

    private func withEntries<T>(_ body: ([Entry]) -> T) -> T {
        guard let symbols else { return body([]) }
        var entries: [Entry] = []
        defer {
            for entry in entries {
                Unmanaged<AnyObject>.fromOpaque(entry.service).release()
            }
        }
        guard let matching = IOServiceMatching("DCPAVServiceProxy") else { return body([]) }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return body([])
        }
        defer { IOObjectRelease(iterator) }

        var index = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            let location = IORegistryEntryCreateCFProperty(service, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            guard location == "External" else { continue }
            guard let avService = symbols.create(kCFAllocatorDefault, service) else { continue }
            index += 1
            var registryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &registryID)
            let name = externalDisplayName(for: service, fallback: "External Display \(index)")
            let id = String(format: "mac-ddc-%llx", registryID)
            entries.append(Entry(id: id, name: name, service: avService))
        }
        return body(entries)
    }

    private func externalDisplayName(for service: io_service_t, fallback: String) -> String {
        if let attrs = IORegistryEntryCreateCFProperty(service, "ProductAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
           let name = attrs["ProductName"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return fallback
    }

    private func writeVcp(_ avService: UnsafeMutableRawPointer, code: UInt8, value: UInt16) -> Bool {
        guard let symbols else { return false }
        var packet = DdcPacket.buildWrite(vcpCode: code, value: value)
        for _ in 0..<2 {
            let status = packet.withUnsafeBufferPointer { buf in
                symbols.write(avService, UInt32(DdcPacket.chipAddress), UInt32(DdcPacket.dataAddress), buf.baseAddress!, UInt32(buf.count))
            }
            usleep(50_000)
            if status == kIOReturnSuccess { return true }
        }
        return false
    }

    private func readVcp(_ avService: UnsafeMutableRawPointer, code: UInt8) -> (current: Int, max: Int)? {
        guard let symbols else { return nil }
        let request = DdcPacket.buildRead(vcpCode: code)
        let writeStatus = request.withUnsafeBufferPointer { buf in
            symbols.write(avService, UInt32(DdcPacket.chipAddress), UInt32(DdcPacket.dataAddress), buf.baseAddress!, UInt32(buf.count))
        }
        guard writeStatus == kIOReturnSuccess else { return nil }
        usleep(50_000)
        var reply = [UInt8](repeating: 0, count: 12)
        let readStatus = reply.withUnsafeMutableBufferPointer { buf in
            symbols.read(avService, UInt32(DdcPacket.chipAddress), UInt32(DdcPacket.dataAddress), buf.baseAddress!, UInt32(buf.count))
        }
        guard readStatus == kIOReturnSuccess else { return nil }
        return DdcPacket.parseReadReply(reply, expectedVcp: code)
    }
}
