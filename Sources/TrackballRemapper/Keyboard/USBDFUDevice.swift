import Foundation
import IOKit
import IOUSBHost
import RemapperCore

/// A keyboard sitting in STM32's USB bootloader, reached with ordinary control transfers (no driver or special permission:
/// the bootloader has no driver of its own for macOS to get in the way).
final class USBDFUDevice: DFUTransport, @unchecked Sendable {
    /// One device in update mode, identified by where it is plugged in and its serial number, so a keyboard Perch put into update
    /// mode can be told apart from anything else that happens to be in that mode.
    struct Candidate: Hashable {
        let locationID: Int
        let serial: String
    }

    let candidate: Candidate
    let device: IOUSBHostDevice
    let info: DFUInterfaceInfo
    /// The main flash: the alternate setting 0, named "Internal Flash".
    let memory: DfuSeMemory
    let memoryText: String

    // MARK: Finding devices

    /// Every STM32 bootloader on USB right now.
    static func present(vendorID: Int = DFU.stmVendorID, productID: Int = DFU.stmProductID) -> [Candidate] {
        services(vendorID, productID).map { service in
            defer { IOObjectRelease(service) }
            return identity(service)
        }
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func identity(_ service: io_service_t) -> Candidate {
        Candidate(locationID: property(service, "locationID") as? Int ?? 0, serial: property(service, "USB Serial Number") as? String ?? "")
    }

    /// The matching services; the caller releases each.
    private static func services(_ vendorID: Int, _ productID: Int) -> [io_service_t] {
        let match = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        match["idVendor"] = vendorID; match["idProduct"] = productID
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [io_service_t] = []
        while case let service = IOIteratorNext(iterator), service != 0 { out.append(service) }
        return out
    }

    /// Open one device in update mode. With no `candidate` there must be exactly one, so Perch never guesses between two.
    init(candidate wanted: Candidate? = nil, vendorID: Int = DFU.stmVendorID, productID: Int = DFU.stmProductID) throws {
        let all = Self.services(vendorID, productID)
        defer { all.forEach { IOObjectRelease($0) } }
        let chosen: io_service_t
        if let wanted {
            guard let match = all.first(where: { Self.identity($0) == wanted }) else { throw DFUError("The keyboard that was put into update mode is no longer there.") }
            chosen = match
        } else {
            guard !all.isEmpty else { throw DFUError("The keyboard is not in update mode (no STM32 bootloader found on USB).") }
            guard all.count == 1 else { throw DFUError("More than one device is in update mode. Unplug the others (or put only this keyboard into update mode) so Perch cannot write to the wrong one.") }
            chosen = all[0]
        }
        candidate = Self.identity(chosen)
        do { device = try IOUSBHostDevice(__ioService: chosen, options: [], queue: nil, interestHandler: nil) }
        catch { throw DFUError("Perch could not open the bootloader: \(error.localizedDescription)") }
        if device.configurationDescriptor == nil { _ = try? device.__configure(withValue: 1, matchInterfaces: false) }
        // The configuration descriptor says where the DFU interface is and how big a transfer can be.
        let head = try Self.descriptor(device, type: 0x02, index: 0, language: 0, length: 9)
        guard head.count >= 4 else { throw DFUError("The bootloader gave no configuration.") }
        let total = Int(head[2]) | Int(head[3]) << 8
        let config = try Self.descriptor(device, type: 0x02, index: 0, language: 0, length: min(max(total, 9), 1024))
        guard let parsed = DFUDescriptors.parse(configuration: config) else { throw DFUError("This USB device is not an STM32-style (DfuSe) update device, so Perch will not write to it.") }
        // Alternate setting 0 is the main flash. Others are option bytes, one-time-programmable memory and so on, never to be written.
        guard let main = parsed.alternates.first(where: { $0.setting == 0 }) else { throw DFUError("The bootloader has no main-flash memory to write.") }
        info = parsed
        let name = try Self.descriptor(device, type: 0x03, index: main.nameIndex, language: 0x0409, length: 255)
        guard let text = DFUDescriptors.string(from: name), text.lowercased().hasPrefix("@internal flash"), let layout = DfuSeMemory.parse(text) else {
            throw DFUError("This bootloader's first memory is not its internal flash, so Perch will not write to it.")
        }
        memoryText = text; memory = layout
        try selectMainFlash()
    }

    /// Make sure setting 0 is the active one: a previous tool may have left another selected.
    private func selectMainFlash() throws {
        let set = IOUSBDeviceRequest(bmRequestType: 0x01, bRequest: 11, wValue: 0, wIndex: UInt16(info.interface), wLength: 0)
        var transferred = 0
        let setWorked = (try? device.__send(set, data: nil, bytesTransferred: &transferred, completionTimeout: 2.0)) != nil
        let get = IOUSBDeviceRequest(bmRequestType: 0x81, bRequest: 10, wValue: 0, wIndex: UInt16(info.interface), wLength: 1)
        let data = NSMutableData(length: 1)!
        if (try? device.__send(get, data: data, bytesTransferred: &transferred, completionTimeout: 2.0)) != nil, transferred == 1, [UInt8](data as Data)[0] != 0 {
            throw DFUError("The bootloader has a memory other than the main flash selected, and Perch could not switch it. Unplug the keyboard and put it back into update mode.")
        }
        if !setWorked { Log.info("firmware: could not send SET_INTERFACE; relying on the default setting 0") }
    }

    private static func descriptor(_ device: IOUSBHostDevice, type: UInt8, index: Int, language: UInt16, length: Int) throws -> [UInt8] {
        let request = IOUSBDeviceRequest(bmRequestType: 0x80, bRequest: 6, wValue: UInt16(type) << 8 | UInt16(index), wIndex: language, wLength: UInt16(length))
        let data = NSMutableData(length: length)!
        var transferred = 0
        do { try device.__send(request, data: data, bytesTransferred: &transferred, completionTimeout: 2.0) }
        catch { throw DFUError("The bootloader did not answer a description request: \(error.localizedDescription)") }
        return Array([UInt8](data as Data).prefix(transferred))
    }

    func out(_ request: UInt8, value: UInt16, data: [UInt8]) throws {
        let message = IOUSBDeviceRequest(bmRequestType: 0x21, bRequest: request, wValue: value, wIndex: UInt16(info.interface), wLength: UInt16(data.count))
        let buffer = data.isEmpty ? nil : NSMutableData(data: Data(data))
        var transferred = 0
        do { try device.__send(message, data: buffer, bytesTransferred: &transferred, completionTimeout: 5.0) }
        catch { throw DFUError("A message to the bootloader failed: \(error.localizedDescription)") }
    }

    func `in`(_ request: UInt8, value: UInt16, length: Int) throws -> [UInt8] {
        let message = IOUSBDeviceRequest(bmRequestType: 0xA1, bRequest: request, wValue: value, wIndex: UInt16(info.interface), wLength: UInt16(length))
        let data = NSMutableData(length: length)!
        var transferred = 0
        do { try device.__send(message, data: data, bytesTransferred: &transferred, completionTimeout: 5.0) }
        catch { throw DFUError("The bootloader did not answer: \(error.localizedDescription)") }
        return Array([UInt8](data as Data).prefix(transferred))
    }
}
