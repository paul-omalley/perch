import Foundation
import RemapperCore

/// The real `WaveLinkService`: a JSON-RPC 2.0 client for Elgato Wave Link's local WebSocket API (`ws://127.0.0.1:<port>`). The wire
/// format and the parsing are `WaveLinkWire` in RemapperCore; this is only the socket, the connection rules and a cached snapshot.
///
/// Connection rules:
/// - It connects only while `wantsConnection` is true (a Wave device is plugged in), and stops completely when it turns false. While it is
///   true and Wave Link is not reachable it tries again every 5 seconds, never faster.
/// - Wave Link scans upward from port 1884, so ports 1884 to 1893 are tried in turn. Each is asked `getApplicationInfo` and must answer
///   as Wave Link ("EWL"), so another program on a port is never sent anything else. Each attempt gets 1.5 seconds.
/// - Wave Link only completes the WebSocket handshake for a request that carries an `Origin` header it knows. With no Origin, and with
///   `perch://`, the handshake is never answered; `streamdeck://` is accepted (checked against Wave Link 3.5.0).
/// - An error reply to a write never causes a retry: the cache is re-read once, and further writes to that device are refused for 5 seconds.
///   A dropped socket drops to disconnected (one `onChange`) and then follows the retry rule above.
///
/// Main thread only. The socket's callbacks arrive on a background queue and hop to the main queue before touching any state, tagged with
/// the socket's generation so a late callback from a closed socket is ignored. `@unchecked Sendable` for that reason: the closures capture
/// `self`, and every access to the mutable state is on the main thread.
final class WaveLinkClient: WaveLinkService, @unchecked Sendable {
    static let origin = "streamdeck://"
    static let attemptTimeout: TimeInterval = 1.5
    static let retryInterval: TimeInterval = 5
    static let holdOffAfterError: TimeInterval = 5
    static let pingInterval: TimeInterval = 10

    var onChange: (() -> Void)?
    private(set) var isReachable = false
    private(set) var inputs: [WaveLinkInput] = []

    var wantsConnection = false {
        didSet {
            guard wantsConnection != oldValue else { return }
            if wantsConnection {
                // Not inside the caller's stack: it is usually in the middle of listing devices.
                DispatchQueue.main.async { [weak self] in self?.connectIfNeeded() }
            } else {
                stop()
            }
        }
    }

    private enum Phase: Equatable {
        case idle
        /// Waiting for `getApplicationInfo` from the port at this index.
        case probing(Int)
        /// It is Wave Link; waiting for the first `getInputDevices`.
        case fetching
        case ready
    }

    private enum Purpose {
        case applicationInfo
        case inputs
        case write(deviceID: String)
    }

    private var phase: Phase = .idle
    private let session = URLSession(configuration: .ephemeral)
    private var socket: URLSessionWebSocketTask?
    /// Bumped for every socket and on `stop`, so a callback from a socket that is gone does nothing.
    private var generation = 0
    private var nextID = 1
    private var requests: [Int: Purpose] = [:]
    private var refetchInFlight = false
    private var retryScheduled = false
    private var awaitingPong = false
    /// Devices whose writes are refused until the date, after Wave Link answered one with an error.
    private var heldBack: [String: Date] = [:]
    private(set) var port: Int?

    // MARK: WaveLinkService

    func setMuted(_ muted: Bool, deviceID: String, inputID: String) -> Bool {
        guard isReachable, phase == .ready, let socket else { return false }
        if let until = heldBack[deviceID] {
            if until > Date() { Log.info("wave link: a mute was not sent, the device had an error reply less than \(Int(Self.holdOffAfterError)) seconds ago"); return false }
            heldBack[deviceID] = nil
        }
        guard let i = inputs.firstIndex(where: { $0.deviceID == deviceID && $0.inputID == inputID }) else { return false }
        let id = register(.write(deviceID: deviceID))
        send(WaveLinkWire.setMutedRequest(id: id, deviceID: deviceID, inputID: inputID, muted: muted), on: socket, generation: generation)
        // Optimistic: the cache says what was asked for. An error reply or the next notification corrects it.
        if inputs[i].isMuted != muted {
            inputs[i].isMuted = muted
            onChange?()
        }
        return true
    }

    // MARK: Connecting

    private func connectIfNeeded() {
        guard wantsConnection, phase == .idle, !retryScheduled else { return }
        tryPort(at: 0)
    }

    /// Opens a socket to the port at the index and asks it who it is. Past the last port, wait and start again.
    private func tryPort(at index: Int) {
        closeSocket()
        guard wantsConnection else { phase = .idle; return }
        guard index < WaveLinkWire.portCount else {
            phase = .idle
            scheduleRetry()
            return
        }
        let port = WaveLinkWire.firstPort + index
        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)")!)
        request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        request.timeoutInterval = Self.attemptTimeout * 2
        let task = session.webSocketTask(with: request)
        generation += 1
        let gen = generation
        socket = task
        self.port = port
        phase = .probing(index)
        task.resume()
        send(WaveLinkWire.applicationInfoRequest(id: register(.applicationInfo)), on: task, generation: gen)
        receive(on: task, generation: gen)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.attemptTimeout) { [weak self] in
            guard let self, gen == self.generation, self.phase != .ready else { return }
            // Nothing (a handshake that is never answered, or silence) within the time: the next port, or give up for now.
            if case let .probing(i) = self.phase { self.tryPort(at: i + 1) } else { self.lost() }
        }
    }

    private func scheduleRetry() {
        guard wantsConnection, !retryScheduled else { return }
        retryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryInterval) { [weak self] in
            guard let self else { return }
            self.retryScheduled = false
            self.connectIfNeeded()
        }
    }

    // MARK: Socket

    private func register(_ purpose: Purpose) -> Int {
        let id = nextID
        nextID += 1
        requests[id] = purpose
        return id
    }

    private func send(_ text: String, on task: URLSessionWebSocketTask, generation gen: Int) {
        task.send(.string(text)) { [weak self] error in
            guard error != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, gen == self.generation else { return }
                self.failed()
            }
        }
    }

    private func receive(on task: URLSessionWebSocketTask, generation gen: Int) {
        task.receive { [weak self] result in
            DispatchQueue.main.async { [weak self] in
                guard let self, gen == self.generation else { return }
                switch result {
                case let .success(message):
                    switch message {
                    case let .string(text): self.handle(Data(text.utf8))
                    case let .data(data): self.handle(data)
                    @unknown default: break
                    }
                    // `handle` can have closed this socket (a wrong application, say), so only a still-current one is listened to.
                    if gen == self.generation { self.receive(on: task, generation: gen) }
                case .failure:
                    self.failed()
                }
            }
        }
    }

    private func closeSocket() {
        generation += 1
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        requests.removeAll()
        refetchInFlight = false
        awaitingPong = false
    }

    // MARK: Messages

    private func handle(_ data: Data) {
        switch WaveLinkWire.message(data) {
        case let .response(id, ok):
            guard let purpose = requests.removeValue(forKey: id) else { return }
            switch purpose {
            case .applicationInfo:
                guard case let .probing(i) = phase else { return }
                if ok, WaveLinkWire.isWaveLink(applicationInfo: data) {
                    phase = .fetching
                    fetchInputs()
                } else {
                    tryPort(at: i + 1)
                }
            case .inputs:
                refetchInFlight = false
                inputsArrived(data, ok: ok)
            case let .write(deviceID):
                if !ok { writeRefused(deviceID: deviceID) }
            }
        case let .notification(method):
            guard phase == .ready else { return }
            if method == "inputDeviceChanged" {
                let next = WaveLinkWire.applyChange(data, to: inputs)
                if next != inputs { inputs = next; onChange?() }
            } else if WaveLinkWire.needsRefetch(method: method) {
                fetchInputs()
            }
        case .other:
            break
        }
    }

    private func fetchInputs() {
        guard let socket, !refetchInFlight else { return }
        refetchInFlight = true
        send(WaveLinkWire.inputDevicesRequest(id: register(.inputs)), on: socket, generation: generation)
    }

    private func inputsArrived(_ data: Data, ok: Bool) {
        switch phase {
        case .fetching:
            guard ok else { lost(); return }
            inputs = WaveLinkWire.parseInputs(data)
            phase = .ready
            isReachable = true
            Log.info("wave link: connected on port \(port ?? 0), \(inputs.count) inputs report a mute")
            startPinging(generation: generation)
            onChange?()
        case .ready:
            guard ok else { return }
            let next = WaveLinkWire.parseInputs(data)
            if next != inputs { inputs = next; onChange?() }
        case .idle, .probing:
            break
        }
    }

    /// An error reply to a write. Nothing is retried: the snapshot is read again once (which corrects the optimistic mute, with one
    /// `onChange` if it differs), and writes to that device are refused for a few seconds so enforcement cannot loop on it.
    private func writeRefused(deviceID: String) {
        Log.info("wave link: a mute was refused with an error reply, writes to that device are held back for \(Int(Self.holdOffAfterError)) seconds")
        heldBack[deviceID] = Date().addingTimeInterval(Self.holdOffAfterError)
        fetchInputs()
    }

    // MARK: Losing the connection

    /// A send, receive or ping failed on the current socket.
    private func failed() {
        if case let .probing(i) = phase { tryPort(at: i + 1) } else { lost() }
    }

    /// The connection is gone (or never got going): disconnected, one `onChange` if it had been reachable, then the retry rule.
    private func lost() {
        let was = isReachable
        closeSocket()
        phase = .idle
        isReachable = false
        inputs = []
        if was {
            Log.info("wave link: disconnected")
            onChange?()
        }
        scheduleRetry()
    }

    /// Wave Link quitting normally closes the socket (a receive failure); a ping catches a connection that went quiet instead.
    private func startPinging(generation gen: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pingInterval) { [weak self] in
            guard let self, gen == self.generation, self.phase == .ready, let socket = self.socket else { return }
            if self.awaitingPong { self.lost(); return }
            self.awaitingPong = true
            socket.sendPing { [weak self] error in
                DispatchQueue.main.async { [weak self] in
                    guard let self, gen == self.generation else { return }
                    if error != nil { self.failed() } else { self.awaitingPong = false }
                }
            }
            self.startPinging(generation: gen)
        }
    }

    /// `wantsConnection` went false: close, forget, and stop retrying. Silent: no Wave device is connected, so nothing is waiting on it.
    private func stop() {
        closeSocket()
        phase = .idle
        isReachable = false
        inputs = []
        heldBack.removeAll()
        port = nil
    }
}
