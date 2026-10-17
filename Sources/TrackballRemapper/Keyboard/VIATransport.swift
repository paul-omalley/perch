import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// Talks VIA to one keyboard over its raw-HID interface: send a 32-byte packet, wait for the reply that echoes the
/// command. Calls block, so make them from a worker queue, one at a time.
final class VIATransport {
    let device: IOHIDDevice
    private let reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private let lock = NSLock()
    private let arrived = DispatchSemaphore(value: 0)
    private var inbox: [[UInt8]] = []
    private var opened = false

    init(device: IOHIDDevice) {
        self.device = device
        reportBuffer.initialize(repeating: 0, count: 64)
    }

    deinit { close(); reportBuffer.deallocate() }

    func open() -> Bool {
        guard !opened else { return true }
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return false }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, reportBuffer, 64, { context, _, _, _, _, report, length in
            guard let context else { return }
            Unmanaged<VIATransport>.fromOpaque(context).takeUnretainedValue().received(Array(UnsafeBufferPointer(start: report, count: length)))
        }, context)
        // The device is already on the main run loop (the keyboard service's manager put it there), so the replies
        // arrive on the main thread and wake the worker that is waiting for them.
        opened = true
        return true
    }

    func close() {
        guard opened else { return }
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        opened = false
    }

    private func received(_ report: [UInt8]) {
        lock.lock(); inbox.append(report); lock.unlock()
        arrived.signal()
    }

    /// Send `request` and return the reply that answers it, or nil on a timeout or error.
    func transact(_ request: [UInt8], timeout: TimeInterval = 0.7, retries: Int = 2) -> [UInt8]? {
        guard opened else { return nil }
        for _ in 0...retries {
            lock.lock(); inbox.removeAll(); lock.unlock()
            while arrived.wait(timeout: .now()) == .success {}              // clear stale signals
            let rc = request.withUnsafeBufferPointer { IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, request.count) }
            guard rc == kIOReturnSuccess else { continue }
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if arrived.wait(timeout: .now() + max(0.01, deadline.timeIntervalSinceNow)) != .success { break }
                lock.lock(); let replies = inbox; inbox.removeAll(); lock.unlock()
                if let match = replies.first(where: { VIA.isReply($0, to: request) }) { return match }
            }
        }
        return nil
    }

    // MARK: Whole-buffer helpers

    /// Read `total` bytes with a buffer read command (keymap or macro).
    func readBuffer(total: Int, command: (Int, Int) -> [UInt8], progress: ((Double) -> Void)? = nil) -> [UInt8]? {
        var out: [UInt8] = []
        for chunk in VIA.chunks(total: total) {
            guard let reply = transact(command(chunk.offset, chunk.size)), let data = VIA.bufferData(from: reply, size: chunk.size) else { return nil }
            out += data
            progress?(Double(out.count) / Double(total))
        }
        return out
    }

    func writeBuffer(_ bytes: [UInt8], command: (Int, [UInt8]) -> [UInt8]) -> Bool {
        for chunk in VIA.chunks(total: bytes.count) {
            let data = Array(bytes[chunk.offset..<(chunk.offset + chunk.size)])
            guard transact(command(chunk.offset, data)) != nil else { return false }
        }
        return true
    }
}
