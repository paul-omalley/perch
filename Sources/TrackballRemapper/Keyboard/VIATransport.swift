import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// Talks VIA to one keyboard over its raw-HID interface: send a 32-byte packet, wait for the reply that echoes the
/// command. Calls block, so make them from a worker queue, one at a time.
final class VIATransport {
    /// The keyboard's raw-HID interface. Nil for a simulated keyboard (the demo Velvet), which answers from `simulator` and touches no hardware.
    let device: IOHIDDevice?
    private let simulator: (([UInt8]) -> [UInt8]?)?
    private let reportBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private let lock = NSLock()
    private let arrived = DispatchSemaphore(value: 0)
    private var inbox: [[UInt8]] = []
    private var opened = false
    /// A read-only transport refuses to send anything that changes the keyboard (for checks that must never write).
    var readOnly = false
    /// For a Vial keyboard: what its lock is. Changes to a locked keyboard are held back here (it would refuse them anyway). Nil for a VIA keyboard.
    var lockState: (() -> Vial.LockState?)?

    init(device: IOHIDDevice) {
        self.device = device
        self.simulator = nil
        reportBuffer.initialize(repeating: 0, count: 64)
    }

    /// A pretend keyboard: every request is answered by `simulator` (nil is "no answer"). The same refusals apply, so a locked or read-only connection still holds writes back.
    init(simulator: @escaping ([UInt8]) -> [UInt8]?) {
        self.device = nil
        self.simulator = simulator
        reportBuffer.initialize(repeating: 0, count: 64)
    }

    deinit { close(); reportBuffer.deallocate() }

    func open() -> Bool {
        guard !opened else { return true }
        if simulator != nil { opened = true; return true }
        guard let device, IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return false }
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
        if let device { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        opened = false
    }

    private func received(_ report: [UInt8]) {
        lock.lock(); inbox.append(report); lock.unlock()
        arrived.signal()
    }

    /// Send `request` and return the reply that answers it, or nil on a timeout or error.
    /// A VIA reply repeats the command byte, so that is how it is told from a stale one. A Vial (`0xFE`) reply does not, so the next report is the answer.
    /// `accept` can narrow it further, so a report that is another client's answer (the running app asks too) is skipped.
    func transact(_ request: [UInt8], timeout: TimeInterval = 0.7, retries: Int = 2, accept: (([UInt8]) -> Bool)? = nil) -> [UInt8]? {
        guard opened else { return nil }
        if readOnly, Vial.isWrite(request) { Log.info("keyboard: refused to send a write on a read-only connection"); return nil }
        if let lockState, Vial.refuses(request, whileLock: lockState()) { Log.info("keyboard: refused to send a change to a locked keyboard"); return nil }
        if let simulator { return simulator(request) }
        guard let device else { return nil }
        let echoes = !Vial.isVialRequest(request)
        for _ in 0...retries {
            lock.lock(); inbox.removeAll(); lock.unlock()
            while arrived.wait(timeout: .now()) == .success {}              // clear stale signals
            let rc = request.withUnsafeBufferPointer { IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, request.count) }
            guard rc == kIOReturnSuccess else { continue }
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                if arrived.wait(timeout: .now() + max(0.01, deadline.timeIntervalSinceNow)) != .success { break }
                lock.lock(); let replies = inbox; inbox.removeAll(); lock.unlock()
                if let match = replies.first(where: { (!echoes || VIA.isReply($0, to: request)) && (accept?($0) ?? true) }) { return match }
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
