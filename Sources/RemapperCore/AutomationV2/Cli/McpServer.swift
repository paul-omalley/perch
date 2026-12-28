import Foundation

/// Perch's answer to one request the MCP server made.
public struct McpReply {
    public var ok: Bool
    public var body: JSONValue?
    public init(ok: Bool, body: JSONValue?) { self.ok = ok; self.body = body }
}

/// `perch mcp`: a Model Context Protocol server, one JSON-RPC message a line, so an assistant on this computer can use Perch. It has one tool for
/// every automation command and three that reach the other /v2 routes by method, so that a client can ask for, or refuse, each on its own.
/// It adds no rights: every call goes to Perch with the token, and Perch applies its tiers. The Windows tool is the same (McpServer.cs).
public struct McpServer {
    public static let protocolVersion = "2025-06-18"
    static let knownVersions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
    static let readOnlyCommands: Set<String> = ["audio.list", "desk-kvm.read", "setting.get"]

    struct Tool { var name, description: String; var schema: JSONValue; var readOnly, destructive: Bool; var command: String? }

    let call: (_ method: String, _ path: String, _ body: JSONValue?) -> McpReply
    let table: CliTable
    let version: String
    let tools: [Tool]
    /// Entries of --deny that match no tool or command.
    public let unknownDenials: [String]

    public init(table: CliTable = .standard, version: String, deny: [String] = [], readOnly: Bool = false,
                call: @escaping (_ method: String, _ path: String, _ body: JSONValue?) -> McpReply) {
        self.call = call; self.table = table; self.version = version
        let denied = deny.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        func matches(_ pattern: String, _ name: String?) -> Bool {
            guard let name = name?.lowercased() else { return false }
            return pattern.hasSuffix("*") ? name.hasPrefix(String(pattern.dropLast())) : name == pattern
        }
        let all = Self.allTools()
        func hits(_ pattern: String, _ t: Tool) -> Bool { matches(pattern, t.name) || matches(pattern, t.command) }
        unknownDenials = denied.filter { p in !all.contains { hits(p, $0) } }
        tools = all.filter { t in (!readOnly || t.readOnly) && !denied.contains { hits($0, t) } }
    }

    public static func toolName(_ command: String) -> String { command.replacingOccurrences(of: ".", with: "_") }

    // MARK: The tools

    private static func schema(_ properties: [(String, JSONValue, Bool)]) -> JSONValue {
        var o: [String: JSONValue] = ["type": .string("object"), "properties": .object(Dictionary(properties.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a }))]
        let required = properties.filter { $0.2 }.map { JSONValue.string($0.0) }
        if !required.isEmpty { o["required"] = .array(required) }
        return .object(o)
    }

    private static func property(_ type: String?, _ description: String, allowed: [String]? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["description": .string(description)]
        if let type { o["type"] = .string(type) }
        if let allowed { o["enum"] = .array(allowed.map { .string($0) }) }
        return .object(o)
    }

    private static func allTools() -> [Tool] {
        var all = Automation.descriptors().map { d -> Tool in
            let args = d.args.map { a -> (String, JSONValue, Bool) in
                var p = property(a.type == .any ? nil : a.type.rawValue, a.summary.isEmpty ? a.name : a.summary, allowed: a.allowed).asObject ?? [:]
                if let min = a.min { p["minimum"] = .number(min) }
                if let max = a.max { p["maximum"] = .number(max) }
                return (a.name, .object(p), a.required)
            }
            return Tool(name: toolName(d.id), description: "\(d.summary) (\(d.tier.rawValue))", schema: schema(args),
                        readOnly: readOnlyCommands.contains(d.id), destructive: d.tier != .safe, command: d.id)
        }
        all.append(Tool(name: "perch_state", description: "What Perch is doing now: which features are on, the active scene, the workspace and macros running.",
                        schema: schema([]), readOnly: true, destructive: false, command: nil))
        all.append(Tool(name: "perch_routes", description: "List the /v2 routes (devices, bindings, settings, workspaces, macros, windows, backups and more) for the perch_api tools. Give a word to narrow the list.",
                        schema: schema([("search", property("string", "A word to look for, such as workspace or binding"), false)]), readOnly: true, destructive: false, command: nil))
        let path = ("path", property("string", "A /v2 path, with any query, such as /v2/workspaces?limit=20"), true)
        let body = ("body", property("object", "The request body"), false)
        let confirm = ("confirm", property("boolean", "Set only when the person has agreed to what would be deleted or replaced. Without it Perch says what would happen."), false)
        all.append(Tool(name: "perch_api_read", description: "Read anything from Perch's API (GET).", schema: schema([path]), readOnly: true, destructive: false, command: nil))
        all.append(Tool(name: "perch_api_change", description: "Create or change something through Perch's API (POST, PUT or PATCH). Commands have tools of their own.",
                        schema: schema([("method", property("string", "The method", allowed: ["POST", "PUT", "PATCH"]), true), path, body, confirm]), readOnly: false, destructive: true, command: nil))
        all.append(Tool(name: "perch_api_delete", description: "Delete something through Perch's API (DELETE).", schema: schema([path, confirm]), readOnly: false, destructive: true, command: nil))
        return all
    }

    // MARK: The protocol

    /// The reply to one message, or nil when it wants none (a notification).
    public func handle(_ line: String) -> JSONValue? {
        guard let parsed = JSONValue.parse(Data(line.utf8)) else { return Self.error(.null, -32700, "That is not JSON.") }
        guard let message = parsed.asObject else { return Self.error(.null, -32600, "That is not a request.") }
        guard let id = message["id"], id != .null else { return nil }
        guard let method = message["method"]?.asString else {
            return message["result"] != nil || message["error"] != nil ? nil : Self.error(id, -32600, "That is not a request.")
        }
        let params = message["params"]?.asObject ?? [:]
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.asString ?? ""
            return Self.result(id, ["protocolVersion": .string(Self.knownVersions.contains(asked) ? asked : Self.protocolVersion),
                                    "capabilities": .object(["tools": .object([:])]),
                                    "serverInfo": .object(["name": .string("perch"), "version": .string(version)])])
        case "ping": return Self.result(id, [:])
        case "tools/list":
            return Self.result(id, ["tools": .array(tools.map { t in
                .object(["name": .string(t.name), "description": .string(t.description), "inputSchema": t.schema,
                         "annotations": .object(["readOnlyHint": .bool(t.readOnly), "destructiveHint": .bool(t.destructive), "openWorldHint": .bool(false)])])
            })])
        case "tools/call":
            let wanted = params["name"]?.asString ?? ""
            guard let tool = tools.first(where: { $0.name == wanted }) else { return Self.error(id, -32602, "There is no tool \"\(wanted)\" (it may have been denied).") }
            let (ok, text) = run(tool, params["arguments"]?.asObject ?? [:])
            return Self.result(id, ["content": .array([.object(["type": .string("text"), "text": .string(text)])]), "isError": .bool(!ok)])
        default: return Self.error(id, -32601, "Perch has no method \"\(method)\".")
        }
    }

    private static func result(_ id: JSONValue, _ result: [String: JSONValue]) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": id, "result": .object(result)])
    }

    private static func error(_ id: JSONValue, _ code: Int, _ message: String) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": id, "error": .object(["code": .number(Double(code)), "message": .string(message)])])
    }

    // MARK: The calls

    private func say(_ reply: McpReply) -> (Bool, String) {
        (reply.ok, reply.body.map { String(decoding: $0.serialized(), as: UTF8.self) } ?? (reply.ok ? "Done." : "Perch did not answer."))
    }

    private func run(_ tool: Tool, _ args: [String: JSONValue]) -> (Bool, String) {
        if let command = tool.command {
            var reply = call("POST", "/v2/command", .object(["command": .string(command), "args": .object(args)]))
            // The whole state comes back with every command; perch_state gives it when it is wanted.
            // What desk-kvm.read read is only in that state, so its monitors are kept.
            if reply.ok, var data = reply.body?.asObject {
                if command == "desk-kvm.read", let monitors = data["state"]?.asObject?["deskKvm"] { data["deskKvm"] = monitors }
                data["state"] = nil
                reply.body = .object(data)
            }
            return say(reply)
        }
        if tool.name == "perch_state" { return say(call("GET", "/v2/state", nil)) }
        if tool.name == "perch_routes" { return (true, routes(args["search"]?.asString)) }

        let method = tool.name == "perch_api_read" ? "GET" : tool.name == "perch_api_delete" ? "DELETE" : (args["method"]?.asString ?? "").uppercased()
        if tool.name == "perch_api_change" && !["POST", "PUT", "PATCH"].contains(method) { return (false, "method is POST, PUT or PATCH.") }
        let path = args["path"]?.asString ?? ""
        if let why = Self.refusal(method: method, path: path) { return (false, why) }

        // Only the confirm argument confirms: one written into the path or the body does not count.
        let confirmed = args["confirm"]?.asBool == true
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        var query = parts.count > 1 ? parts[1].split(separator: "&").map(String.init).filter {
            let name = $0.split(separator: "=", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return (name.removingPercentEncoding ?? name).lowercased() != "confirm"
        } : []
        if confirmed && method == "DELETE" { query.append("confirm=true") }
        let target = query.isEmpty ? parts[0] : parts[0] + "?" + query.joined(separator: "&")

        var body: JSONValue?
        if ["POST", "PUT", "PATCH"].contains(method) {
            var o = args["body"]?.asObject ?? [:]
            o["confirm"] = nil
            if confirmed { o["confirm"] = .bool(true) }
            body = .object(o)
        }
        return say(call(method, target, body))
    }

    /// Why a path may not be called, or nil. Commands are refused here so that denying a command's tool cannot be got round.
    public static func refusal(method: String, path: String) -> String? {
        let raw = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        var route = raw.removingPercentEncoding ?? raw
        let odd = route.split(separator: "/").map(String.init).contains { $0 == "." || $0 == ".." || $0 != $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if path.contains(where: \.isWhitespace) || odd || !route.hasPrefix("/v2/") || route.contains("..") || route.contains("//") || route.contains("\\") || route.contains("#")
            || route.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return "path is a /v2 path, such as /v2/workspaces." }
        while route.hasSuffix("/") { route.removeLast() }
        if route.lowercased() == "/v2/events" { return "The event stream cannot be read this way; use perch_state." }
        if method != "GET" && route.lowercased() == "/v2/command" { return "Commands have tools of their own." }
        return nil
    }

    private func routes(_ search: String?) -> String {
        let wanted = (search ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        var seen: Set<String> = [], rows: [String] = []
        for c in table.commands {
            guard let r = c.request, r.rpc == nil, r.route.hasPrefix("/v2/") else { continue }
            var line = "\(r.method) \(r.route) - \(c.summary) (\(c.tier))."
            if let q = r.query, !q.isEmpty { line += " query: \(q.keys.sorted().joined(separator: ", "))." }
            if let b = r.body, !b.isEmpty { line += " body: \(b.keys.sorted().joined(separator: ", "))." }
            if (wanted.isEmpty || line.lowercased().contains(wanted)) && seen.insert(line).inserted { rows.append(line) }
        }
        return rows.isEmpty ? "No route matches." : rows.joined(separator: "\n")
    }
}
