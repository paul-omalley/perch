import Foundation
import Network
import RemapperCore

/// The transport of the control server (docs/cli-api-v2.md section 2): hand-written HTTP/1.1, one request per connection, `Connection: close`,
/// except the event stream that holds its connection open. Everything that decides an answer is in RemapperCore (`V2Router`, `V1Handler`); this
/// file only reads bytes, enforces the limits and timeouts, and writes bytes.
final class AutomationHTTP {
    static let shared = AutomationHTTP()

    private let queue = DispatchQueue(label: "perch.automation.io", attributes: .concurrent)
    private let work = DispatchQueue(label: "perch.automation.work", attributes: .concurrent)
    private let lock = NSLock()
    private var open = 0
    /// A session lives until it closes (its callbacks hold it weakly).
    private var sessions: [ObjectIdentifier: Session] = [:]

    func accept(_ connection: NWConnection) {
        lock.lock()
        let full = open >= AutomationAPI.maxConnections
        if !full { open += 1 }
        lock.unlock()
        connection.start(queue: queue)
        if full {
            if let router = AutomationV2.router { write(connection, router.busyResponse(), then: {}) } else { connection.cancel() }
            return
        }
        let session = Session(http: self, connection: connection)
        lock.lock(); sessions[ObjectIdentifier(session)] = session; lock.unlock()
        session.begin()
    }

    fileprivate func finished(_ session: Session) { lock.lock(); open -= 1; sessions[ObjectIdentifier(session)] = nil; lock.unlock() }

    fileprivate func write(_ connection: NWConnection, _ response: V2Response, then: @escaping () -> Void) {
        var head = HTTPWire.responseHead(status: response.status, headers: response.headers, length: response.body.count)
        head.append(response.body)
        connection.send(content: head, completion: .contentProcessed { _ in then(); connection.cancel() })
    }

    /// One connection.
    fileprivate final class Session {
        let http: AutomationHTTP
        let connection: NWConnection
        var buffer = Data()
        var head: HTTPWire.Head?
        var finishedOnce = false
        var started = Date()
        var timer: DispatchWorkItem?
        var sentContinue = false

        init(http: AutomationHTTP, connection: NWConnection) { self.http = http; self.connection = connection }

        func begin() {
            armTimeout(AutomationAPI.headerTimeout)
            receive()
        }

        /// Close the connection if the request is not complete in time (a stalled client must not hold a slot).
        func armTimeout(_ seconds: TimeInterval) {
            timer?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.close() }
            timer = item
            http.queue.asyncAfter(deadline: .now() + seconds, execute: item)
        }

        func close() {
            guard !finishedOnce else { return }
            finishedOnce = true
            timer?.cancel()
            connection.cancel()
            http.finished(self)
        }

        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                guard let self, !self.finishedOnce else { return }
                if let data { self.buffer.append(data) }
                if self.head == nil {
                    switch HTTPWire.parseHead(self.buffer) {
                    case .invalid(let why): self.fail(Failure.invalid(why, reason: "bad-request"), status: 400); return
                    case .incomplete: break
                    case .head(let h):
                        self.head = h
                        if h.chunked { self.fail(Failure.invalid("Chunked bodies are not supported. Send a Content-Length.", reason: "chunked"), status: 400); return }
                        let isV2 = h.target.hasPrefix("/v2/") || h.target == "/v2"
                        let limit = isV2 ? AutomationAPI.bodyLimit : AutomationAPI.v1BodyLimit
                        if h.contentLength > limit {
                            if isV2 { self.fail(Failure.invalid("The request body is too large (the limit is 5 MiB).", reason: "body-too-large", status: 413), status: 413) }
                            else { self.plain(413, "Request too large.") }
                            return
                        }
                        self.armTimeout(AutomationAPI.bodyTimeout)
                        if h.expectsContinue && h.contentLength > 0 && !self.sentContinue {
                            self.sentContinue = true
                            self.connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                        }
                    }
                }
                if let h = self.head, self.buffer.count >= h.length + h.contentLength {
                    self.timer?.cancel()
                    self.dispatch(h, body: Data(self.buffer[h.length..<(h.length + h.contentLength)]))
                    return
                }
                if error != nil || isComplete { self.close(); return }
                self.receive()
            }
        }

        func plain(_ status: Int, _ text: String) {
            let body = JSONValue.object(["ok": false, "error": .string(text)]).serialized()
            let r = V2Response(status: status, headers: ["Content-Type": "application/json; charset=utf-8", "Connection": "close"], body: body, requestId: "-", template: "-")
            http.write(connection, r) { [weak self] in self?.close() }
        }

        func fail(_ failure: Failure, status: Int) {
            var f = failure; f.status = status
            guard let router = AutomationV2.router else { plain(status, failure.message); return }
            http.write(connection, router.plainFailure(f)) { [weak self] in self?.close() }
        }

        func dispatch(_ h: HTTPWire.Head, body: Data) {
            let request = V2Request(method: h.method, target: h.target, headers: h.headers, body: body, channel: .token)
            let (path, _) = V2Router.split(h.target)
            let isV2 = path.hasPrefix("/v2/") || path == "/v2"
            guard AutomationV2.router != nil, AutomationV2.v1 != nil else { plain(503, "Perch is still starting."); return }
            let started = Date()
            let longPoll = path.hasSuffix("/wait")
            let limit = longPoll ? Double(AutomationAPI.maxWait + 10) : AutomationAPI.handlerTimeout
            let lock = NSLock()
            var answered = false
            func respond(_ r: V2Response) {
                lock.lock(); if answered { lock.unlock(); return }; answered = true; lock.unlock()
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                Log.info("automation \(h.method) \(r.template) \(r.status) \(ms)ms \(r.requestId)")
                if let stream = r.stream { self.stream(r, stream); return }
                let send = { self.http.write(self.connection, r) { [weak self] in self?.close() } }
                if r.delayMs > 0 { self.http.queue.asyncAfter(deadline: .now() + .milliseconds(r.delayMs), execute: send) } else { send() }
            }
            http.work.async {
                if isV2, let router = AutomationV2.router { respond(router.handle(request)) }
                else if let v1 = AutomationV2.v1 { respond(v1.handle(request)) }
            }
            http.queue.asyncAfter(deadline: .now() + limit) {
                if isV2, let router = AutomationV2.router { respond(router.timeoutResponse(requestId: request.headers["x-request-id"] ?? "r_timeout", template: path)) }
                else { respond(V2Response(status: 504, headers: ["Content-Type": "application/json; charset=utf-8"], body: Data("{\"error\":\"Timed out.\",\"ok\":false}".utf8), requestId: "-", template: path)) }
            }
        }

        /// Server-Sent Events: write the head, then frames until the client leaves, is too slow (15 s to take a write) or the app quits.
        func stream(_ r: V2Response, _ stream: EventStream) {
            var headers = r.headers
            headers["Cache-Control"] = "no-store"; headers["Connection"] = "close"; headers["X-Accel-Buffering"] = "no"
            connection.stateUpdateHandler = { [weak self] state in
                switch state { case .failed, .cancelled: stream.close(); self?.closeAfterStream(); default: break }
            }
            // A pending read notices the client hanging up.
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, complete, error in
                if complete || error != nil { stream.close(); self?.closeAfterStream() }
            }
            http.work.async { [weak self] in
                guard let self else { return }
                func write(_ data: Data) -> Bool {
                    let done = DispatchSemaphore(value: 0)
                    nonisolated(unsafe) var ok = true
                    self.connection.send(content: data, completion: .contentProcessed { error in if error != nil { ok = false }; done.signal() })
                    return done.wait(timeout: .now() + 15) == .success && ok
                }
                guard write(HTTPWire.responseHead(status: 200, headers: headers, length: nil)) else { stream.close(); self.closeAfterStream(); return }
                loop: while true {
                    switch stream.next(timeout: TimeInterval(stream.request.heartbeat)) {
                    case .event(let e): if !write(Data(e.frame.utf8)) { break loop }
                    case .heartbeat: if !write(Data(": hb\n\n".utf8)) { break loop }
                    case .end: break loop
                    }
                }
                stream.close()
                self.closeAfterStream()
            }
        }

        func closeAfterStream() { http.queue.async { [weak self] in self?.close() } }
    }
}
