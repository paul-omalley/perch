import Foundation

/// The frozen /v1 surface and /ping (docs/cli-api-v2.md section 1). Replies keep today's bodies; what changes is the status for a caller's mistake
/// (400, not 500), 405 for the wrong method, and `/ping` gaining `apiVersion` and `apis`. Shares the host and the executor with /v2.
public final class V1Handler {
    private let services: AutomationServices
    public var bodyLimit = AutomationAPI.v1BodyLimit
    public init(services: AutomationServices) { self.services = services }

    private func respond(_ status: Int, _ json: JSONValue, headers: [String: String] = [:], delayMs: Int = 0, template: String) -> V2Response {
        var h = ["Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "Connection": "close"]
        for (k, v) in headers { h[k] = v }
        return V2Response(status: status, headers: h, body: json.serialized(), stream: nil, delayMs: delayMs, requestId: "-", template: template)
    }
    private func error(_ status: Int, _ text: String, headers: [String: String] = [:], delayMs: Int = 0, template: String) -> V2Response {
        respond(status, ["ok": false, "error": .string(text)], headers: headers, delayMs: delayMs, template: template)
    }

    /// True for the paths this handler serves.
    public static func owns(_ path: String) -> Bool { path == "/ping" || path.hasPrefix("/v1/") || path == "/v1" }

    public func handle(_ request: V2Request) -> V2Response {
        let host = services.host
        let (path, _) = V2Router.split(request.target)
        if request.headers["origin"] != nil { return error(403, "Refused.", template: "-") }
        let hostHeader = request.headers["host"] ?? ""
        guard hostHeader == "127.0.0.1:\(host.port)" || hostHeader == "localhost:\(host.port)" else { return error(403, "Refused.", template: "-") }
        let known: [String: Set<String>] = ["/ping": ["GET"], "/v1/state": ["GET"], "/v1/commands": ["GET"], "/v1/command": ["POST"]]
        guard let methods = known[path] else { return error(404, "Not found.", template: "-") }
        if path == "/ping" {
            guard request.method == "GET" else { return error(405, "Method not allowed.", headers: ["Allow": "GET"], template: path) }
            return respond(200, ["app": "Perch", "version": .string(host.appVersion), "platform": .string(host.platform), "apiVersion": .string(AutomationAPI.version),
                                 "apis": .array(AutomationAPI.apis.map { .string($0) })], template: path)
        }
        guard V2Router.tokenMatches(request.headers["authorization"], host.token) else { return error(401, "Not authorised.", delayMs: 250, template: path) }
        guard methods.contains(request.method) else { return error(405, "Method not allowed.", headers: ["Allow": methods.sorted().joined(separator: ", ")], template: path) }
        if request.body.count > bodyLimit { return error(413, "Request too large.", template: path) }

        switch path {
        case "/v1/commands":
            let list: [JSONValue] = Automation.commands.map { ["id": .string($0.id), "title": .string($0.title), "safety": .string($0.safety.rawValue), "args": .array($0.args.map { .string($0) }), "summary": .string($0.summary)] }
            return respond(200, .array(list), template: path)
        case "/v1/state":
            guard let state = host.stateSnapshot(), let json = try? JSONValue.of(state) else { return error(500, "No state.", template: path) }
            return respond(200, json, template: path)
        default:
            guard let object = JSONValue.parse(request.body)?.asObject, let command = object["command"]?.asString else {
                return error(400, "Send {\"command\": \"...\", \"args\": {...}}.", template: path)
            }
            var args: [String: JSONValue] = [:]
            for (k, v) in object["args"]?.asObject ?? [:] { switch v { case .string, .number, .bool: args[k] = v; default: break } }
            let invocation = AutomationInvocation(command: command, args: args)
            if let problem = Automation.problem(with: invocation) { return error(400, problem, template: path) }
            switch host.run(invocation, channel: .token, source: "api") {
            case .success(let reply):
                var body: [String: JSONValue] = ["ok": true, "message": .string(reply.message)]
                if let v = reply.value { body["value"] = v }
                if let state = host.stateSnapshot(), let json = try? JSONValue.of(state) { body["state"] = json }
                return respond(200, .object(body), template: path)
            case .failure(let e):
                return error(e.v1Status, e.message, template: path)
            }
        }
    }
}
